-- Preparação incremental do "Scrape All" (Classic e Consumer).
--
-- Antes, scrape_platforms lia caches, varria diretórios e validava o
-- checkpoint de uma vez, dentro do mesmo update: a tela congelava antes de a
-- janela de progresso aparecer. Aqui a preparação é dividida em fases
-- retomáveis que cedem a vez ao loop do LÖVE sempre que o orçamento do quadro
-- acaba (Controller), e o plano é só montado (staged): nada é registrado no
-- ledger/pipeline nem despachado ao motor antes de o plano inteiro estar
-- pronto. Cancelar ou falhar durante a preparação não despacha nada.
--
-- Módulo puro (sem love.*): dependências chegam por `ctx`, o que permite
-- comparar o plano com a versão síncrona em testes.
local M = {}

M.DEFAULT_BUDGET = 0.008 -- 8 ms por update; ajustar com dados do aparelho

-------------------------------------------------------------------------------
-- Controller: dono único do ciclo de vida da preparação.
--   idle -> preparing -> (done | failed | cancelled) -> idle
--   preparing -> stopping (cancel) -> cancelled -> idle
-------------------------------------------------------------------------------
local Controller = {}
Controller.__index = Controller

-- opts: clock (s), budget (s), send(request) para o worker de E/S, metrics
function M.controller(opts)
    opts = opts or {}
    return setmetatable({clock = opts.clock or os.clock, budget = opts.budget or M.DEFAULT_BUDGET,
        send = opts.send, metrics = opts.metrics, state = "idle", next_request = 0}, Controller)
end

function Controller:busy() return self.state ~= "idle" end

-- fn(ctl) roda numa corrotina; o valor devolvido é o plano. Recusa uma
-- segunda preparação enquanto a anterior não terminou de assentar.
function Controller:start(run_id, fn)
    if self.state ~= "idle" then return false, "preparation already " .. self.state end
    self.run_id = run_id
    self.state = "preparing"
    self.phase, self.discovered, self.platforms_done, self.platforms_total = "starting", 0, 0, nil
    self.waiting, self.reply, self.result, self.error = nil, nil, nil, nil
    self.steps, self.yields, self.max_step = 0, 0, 0
    self.co = coroutine.create(function() return fn(self) end)
    return true
end

function Controller:set_phase(name)
    self.phase = name
    if self.metrics then self.metrics:phase(name) end
end

-- Ponto seguro: cede a vez quando o orçamento deste update acabou.
function Controller:tick()
    if self.deadline and self.clock() >= self.deadline and coroutine.running() == self.co then
        self.yields = self.yields + 1
        coroutine.yield()
    end
end

-- Operação indivisível isolada no worker (leitura grande, rm, probe de rede).
-- Sem worker (testes, ou worker indisponível), `direct` executa no lugar.
function Controller:await(request, direct)
    self.next_request = self.next_request + 1
    request.id, request.run_id = self.next_request, self.run_id
    if not self.send or not self.send(request) then return direct and direct(request) end
    self.waiting, self.reply = request.id, nil
    while self.waiting do coroutine.yield() end
    local reply = self.reply
    self.reply = nil
    return reply
end

-- Resultado do worker. Só aceita a resposta esperada desta preparação; o
-- resto (execução cancelada, pedido antigo) é descartado.
function Controller:deliver(msg)
    if type(msg) ~= "table" or self.state ~= "preparing" or msg.run_id ~= self.run_id
        or not self.waiting or msg.id ~= self.waiting then
        return false
    end
    self.waiting, self.reply = nil, msg
    return true
end

function Controller:cancel()
    if self.state ~= "preparing" then return false end
    self.state = "stopping"
    if self.metrics then self.metrics:cancel_requested() end
    return true
end

local function settle(self, status)
    self.co, self.waiting, self.reply, self.deadline = nil, nil, nil, nil
    self.state = "idle"
    return status
end

-- Um passo por update. Devolve:
--   "running" | "waiting"        continua no próximo update
--   "done", plano                plano completo e validado
--   "failed", erro               nada foi despachado
--   "cancelled"                  nada foi despachado
--   "idle"                       nada em andamento
function Controller:step()
    if self.state == "idle" then return "idle" end
    if self.state == "stopping" then
        -- A corrotina é abandonada num ponto seguro: o plano em montagem é
        -- local e nunca chegou ao ledger, pipeline ou motor.
        local status = settle(self, "cancelled")
        if self.metrics then self.metrics:cancel_settled() end
        return status
    end
    if self.waiting then return "waiting" end
    local t0 = self.clock()
    self.deadline = t0 + self.budget
    self.steps = self.steps + 1
    local ok, result = coroutine.resume(self.co)
    local elapsed = self.clock() - t0
    if elapsed > self.max_step then self.max_step = elapsed end
    self.deadline = nil
    if not ok then
        self.error = tostring(result)
        return settle(self, "failed"), self.error
    end
    if coroutine.status(self.co) == "dead" then
        self.result = result
        return settle(self, "done"), result
    end
    return self.waiting and "waiting" or "running"
end

-------------------------------------------------------------------------------
-- Plano: mesma seleção, ordem e decisões do laço síncrono original.
-------------------------------------------------------------------------------

-- Diretório: lista ROMs na ordem original (arquivos que casam a extensão;
-- subpastas: pc usa o nome da pasta, demais escolhem m3u ou o 1º candidato).
local function discover_roms(ctx, ctl, platform_path, dest)
    local files = ctx.list_dir(platform_path)
    if not files or #files == 0 then return nil end
    local roms = {}
    for _, file in pairs(files) do
        local full_path = string.format("%s/%s", platform_path, file)
        local file_info = ctx.info(full_path)
        if file_info then
            if file_info.type == "file" then
                if ctx.matches_ext(file, dest) then
                    roms[#roms + 1] = file
                else
                    ctx.log(string.format(
                        "Skipping file %s because it doesn't match any supported extensions for %s", file, dest))
                end
            elseif file_info.type == "directory" and file:sub(1, 1) ~= "." then
                if dest == "pc" then
                    roms[#roms + 1] = file
                else
                    local sub_items = ctx.list_dir(full_path) or {}
                    local candidate, fallback
                    for _, sub in ipairs(sub_items) do
                        local rel = string.format("%s/%s", file, sub)
                        if ctx.matches_ext(sub, dest) or ctx.matches_ext(rel, dest) then
                            if sub:lower():match("%.m3u$") then candidate = rel; break end
                            if not fallback then fallback = rel end
                        end
                    end
                    if candidate or fallback then roms[#roms + 1] = candidate or fallback end
                end
            end
        end
        ctl.discovered = ctl.discovered + 1
        ctl:tick()
    end
    table.sort(roms)
    return roms
end

-- ctx: ver tests/test_scrape_prep.lua (fake) e scenes/main.lua (real).
-- Devolve o plano; não toca ledger, pipeline, checkpoint em disco nem motor.
function M.plan(ctx, ctl)
    local plan = {adds = {}, platforms = {}, map = {}, tasks = 0, failed = {}, resumed = 0, any_selected = false}
    ctl:set_phase("discovery")
    -- Ordem alfabética da pasta (sem diferenciar maiúsculas), igual nos dois
    -- modos: a posição "plataforma N de M" e a retomada dependem dela.
    local platforms = {}
    for i, p in ipairs(ctx.platforms) do platforms[i] = p end
    table.sort(platforms, function(a, b)
        local la, lb = a.src:lower(), b.src:lower()
        if la ~= lb then return la < lb end
        return a.src < b.src
    end)
    ctl.platforms_total = #platforms
    for _, p in ipairs(platforms) do
        local src, dest = p.src, p.dest
        local platform_path
        if not ctx.selected[src] or ctx.selected[src] == "0" or dest == "unmapped" then
            ctx.log("Skipping " .. src)
            goto skip
        end
        plan.any_selected = true
        platform_path = ctx.platform_path(src)
        if not platform_path or platform_path == "" then
            ctx.log("Skipping " .. src .. " because ROM path is unavailable")
            goto skip
        end
        do
            local roms = discover_roms(ctx, ctl, platform_path, dest)
            if not roms then
                ctx.log("No roms found in " .. platform_path)
                goto skip
            end
            ctl:set_phase("validation")
            local group = {src = src, dest = dest, platform_path = platform_path, game_list = {},
                fetch_rom_files = {}, uncached = false, force_refresh = false}
            local seen_sources = {}
            for _, rom in ipairs(roms) do
                local game_title = ctx.get_filename(rom)
                local source_path = ctx.source_of(platform_path, rom)
                local retry = ctx.retry_sources and ctx.retry_sources[source_path]
                if seen_sources[source_path] or plan.map[source_path] then goto continue_rom end
                seen_sources[source_path] = true

                if ctx.missing_only and not ctx.retry_sources then
                    local needs_scraping = false
                    for _, is_missing in pairs(ctx.missing_types(dest, game_title)) do
                        if is_missing then needs_scraping = true; break end
                    end
                    if not needs_scraping then goto continue_rom end
                end

                if ctx.checkpoint then
                    local verdict = ctx.checkpoint:plan(source_path, dest, ctx.cache_key(dest),
                        ctx.rom_attributes(source_path), src, rom, retry)
                    if ctx.retry_sources and not retry then goto continue_rom end
                    if verdict == "skip" or verdict == "failed" then
                        local resumed = verdict == "skip"
                        local entry = {
                            title = game_title, game_file = rom, filename = rom,
                            source_path = source_path, platform_path = platform_path,
                            input_folder = src, platform = dest, skipped = resumed, resumed = resumed,
                            outcome = resumed and "skipped" or "failed",
                            reason = resumed and "Resumed: verified catalogue output unchanged" or "Previous scrape failed"
                        }
                        plan.map[source_path] = entry
                        plan.adds[#plan.adds + 1] = {entry = entry, cache = ctx.cache_key(dest), cached = true}
                        if resumed then
                            plan.resumed = plan.resumed + 1
                        else
                            plan.failed[#plan.failed + 1] = source_path
                        end
                        goto continue_rom
                    elseif verdict ~= "pending" then
                        ctx.log(string.format("Checkpoint: %s needs %s", source_path, verdict))
                    end
                end
                if ctx.retry_sources and not retry then goto continue_rom end

                do
                    local cached_res = ctx.cache_lookup(dest, source_path)
                    local needs_fetch, refresh = ctx.fetch_requirements(cached_res)
                    if needs_fetch and not rom:find("[\r\n%z]") then
                        group.fetch_rom_files[#group.fetch_rom_files + 1] = rom
                        group.uncached = true
                        group.force_refresh = group.force_refresh or refresh
                    end
                    local entry = {
                        title = game_title, game_file = rom, filename = rom,
                        source_path = source_path, platform_path = platform_path,
                        input_folder = src, platform = dest, skipped = false, refresh = refresh,
                        cache_hit = not needs_fetch and cached_res ~= nil and cached_res.title == true
                    }
                    plan.map[source_path] = entry
                    plan.tasks = plan.tasks + 1
                    if rom:find("[\r\n%z]") then
                        entry.outcome, entry.reason = "skipped", "Unsupported include-list filename"
                        plan.tasks = plan.tasks - 1
                        plan.failed[#plan.failed + 1] = source_path
                    end
                    local add = {entry = entry}
                    if ctx.pipeline then
                        if ctx.offline and not entry.outcome and not (cached_res and cached_res.title) then
                            entry.outcome, entry.reason = "skipped", "No verified offline cache data"
                            plan.tasks = plan.tasks - 1
                            plan.failed[#plan.failed + 1] = source_path
                        end
                        add.cache = ctx.cache_key(dest)
                        add.cached = (not needs_fetch and cached_res and cached_res.title == true) == true
                    end
                    plan.adds[#plan.adds + 1] = add
                    group.game_list[#group.game_list + 1] = entry
                end
                ::continue_rom::
                ctl:tick()
            end
            plan.platforms[#plan.platforms + 1] = group
            -- Libera o índice do progresso anterior desta plataforma.
            if ctx.checkpoint and ctx.checkpoint.finish_platform then ctx.checkpoint:finish_platform(src) end
        end
        ::skip::
        ctl.platforms_done = ctl.platforms_done + 1
        ctl:set_phase("discovery")
        ctl:tick()
    end
    return plan
end

-- Pastas com trabalho planejado, na ordem do plano: a base da posição
-- "plataforma N de M". Plataforma sem ROMs ou só com ROMs retomadas não conta.
function M.work_order(plan)
    local order = {}
    for _, group in ipairs(plan.platforms or {}) do
        if #group.game_list > 0 then order[#order + 1] = group.src end
    end
    return order
end

-- Equivalente fatiado de artwork.process_cached_data: lê quickid/db de cada
-- plataforma (ctx.read pode ir ao worker) e indexa cedendo a vez entre
-- blocos de linhas. Devolve tabelas novas; quem chama instala no fim, então
-- um cancelamento nunca deixa o índice global pela metade.
-- ctx: cache_folder, list_dir, read(path), normalize(platform), log, length(t)
function M.load_caches(ctx, ctl)
    local CacheIndex = require("lib.cache_index")
    ctl:set_phase("cache")
    ctx.log("Processing cached data")
    local game_ids, source_ids = {}, {}
    if not ctx.cache_folder then return game_ids, source_ids end
    local items = ctx.list_dir(ctx.cache_folder)
    if not items then return game_ids, source_ids end
    local tick = function() ctl:tick() end
    for _, platform in ipairs(items) do
        local quickid = ctx.read(string.format("%s/%s/quickid.xml", ctx.cache_folder, platform))
        local db = quickid and ctx.read(string.format("%s/%s/db.xml", ctx.cache_folder, platform))
        if not quickid or not db then
            ctx.log("Missing quickid.xml or db.xml for " .. platform)
        else
            local quick, exact = CacheIndex.parse(quickid, db, tick)
            local pea_key = ctx.normalize(platform):lower()
            local n = ctx.length(quick)
            ctx.log(string.format("PLATFORM %s: Loaded %d cache entries (Pea key: %s)", platform, n, pea_key))
            game_ids[pea_key], source_ids[pea_key] = quick, exact
            ctx.log(string.format("Cached %d game entries for platform '%s'", n, platform))
        end
        ctl:tick()
    end
    ctx.log("Finished processing cached data")
    return game_ids, source_ids
end

-- Monta ledger e pipeline (objetos novos, ainda não instalados) na mesma
-- ordem de registro do laço original. pipeline pode ser nil (Classic).
function M.seal(plan, ledger, pipeline, ctl)
    if ctl then ctl:set_phase("sealing") end
    for i, add in ipairs(plan.adds) do
        ledger:add(add.entry)
        if pipeline then pipeline:add(add.entry, add.cache, add.cached) end
        if ctl and i % 64 == 0 then ctl:tick() end
    end
    if pipeline then pipeline:seal() end
    return ledger, pipeline
end

-- Linhas da janela durante a preparação: fase e contagem descoberta, nunca um
-- total final ou percentual ainda não verificados.
local PHASE_TEXT = {
    starting = "Starting", checkpoint = "Checking previous job", cache = "Loading cache",
    discovery = "Discovering ROMs", validation = "Validating ROMs", sealing = "Finalizing plan",
    workdir = "Clearing work folder",
}
function M.lines(ctl, stopping)
    local phase = PHASE_TEXT[ctl.phase] or tostring(ctl.phase)
    local platforms = ctl.platforms_total
        and string.format(" (platform %d/%d)", math.min(ctl.platforms_done + 1, ctl.platforms_total), ctl.platforms_total)
        or ""
    local lines = {
        cache = string.format("Preparing: %s%s", phase, platforms),
        output = string.format("Discovered: %d entries (total not known yet)", ctl.discovered or 0),
        outcome = "Press B to cancel; nothing has been sent to the scraper yet",
    }
    if stopping then lines.outcome = "Stopping safely... no scraping work will start" end
    return lines
end

return M

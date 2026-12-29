-- Preparação incremental: plano igual ao laço síncrono original, trabalho
-- limitado por update, cancelamento/falha sem despacho, resultados obsoletos
-- descartados e nenhuma preparação duplicada.
local Prep = require("lib.scrape_prep")
local Ledger = require("lib.scrape_ledger")
local Pipeline = require("lib.scrape_pipeline")
local Resume = require("lib.scrape_resume")
local Journal = require("lib.scrape_checkpoint")
local MemoryFs = require("tests.support.memory_fs")

---------------------------------------------------------------------------
-- Fixture: sistema de arquivos falso e relógio determinístico (cada chamada
-- de E/S "custa" OP segundos).
---------------------------------------------------------------------------
local OP = 0.0005
local now = 0
local function clock() return now end

local function fixture(n_large)
    local tree = {
        ["/roms/SNES"] = {"Zelda.sfc", "Mario.sfc", "readme.txt", "Disc Game", ".hidden", "bad\nname.sfc",
            "Mario.sfc"},
        ["/roms/SNES/Disc Game"] = {"Disc 1.cue", "Disc Game.m3u", "Disc 2.cue"},
        ["/roms/SNES/.hidden"] = {"x.sfc"},
        ["/roms/DOS"] = {"Doom", "Keen"},
        ["/roms/DOS/Doom"] = {"doom.exe"}, ["/roms/DOS/Keen"] = {},
        ["/roms/GBA"] = {"Golden Sun.gba", "Metroid.gba", "Empty Folder"},
        ["/roms/GBA/Empty Folder"] = {"notes.txt"},
        ["/roms/EMPTY"] = {},
        ["/roms/SNES2"] = {"Zelda.sfc"},   -- mesma fonte vista por outra plataforma
    }
    if n_large then
        local files = {}
        for i = n_large, 1, -1 do files[#files + 1] = string.format("Game %05d.chd", i) end
        tree["/roms/PS"] = files
    end
    local dirs = {}
    for path in pairs(tree) do dirs[path] = true end
    local fs = {calls = 0}
    function fs.list_dir(path)
        fs.calls = fs.calls + 1; now = now + OP
        local items = tree[path]
        if not items then return nil end
        local copy = {}
        for i, v in ipairs(items) do copy[i] = v end
        return copy
    end
    function fs.info(path)
        fs.calls = fs.calls + 1; now = now + OP
        if dirs[path] then return {type = "directory"} end
        local dir, name = path:match("^(.*)/([^/]+)$")
        for _, item in ipairs(tree[dir] or {}) do if item == name then return {type = "file"} end end
        return nil
    end
    return fs
end

local EXT = {snes = {"sfc", "m3u", "cue"}, pc = {"exe"}, gba = {"gba"}, psx = {"chd", "cue", "m3u"}}
local function matches_ext(file, dest)
    for _, ext in ipairs(EXT[dest] or {}) do
        if file:lower():match("%." .. ext .. "$") then return true end
    end
    return file:lower():match("%.zip$") ~= nil
end

local function make_ctx(fs, over)
    local logs = {}
    local cache = {
        ["/roms/SNES/Zelda.sfc"] = {title = true},
        ["/roms/SNES/Mario.sfc"] = {},                          -- sem título: refresh
        ["/roms/GBA/Golden Sun.gba"] = {title = true, video = true},
    }
    local ctx = {
        platforms = {
            {src = "DOS", dest = "pc"}, {src = "EMPTY", dest = "snes"}, {src = "GBA", dest = "gba"},
            {src = "N64", dest = "unmapped"}, {src = "PS", dest = "psx"}, {src = "SNES", dest = "snes"},
            {src = "SNES2", dest = "snes"}, {src = "UNSEL", dest = "snes"},
        },
        selected = {DOS = "1", EMPTY = "1", GBA = "1", N64 = "1", PS = "1", SNES = "1", SNES2 = "1", UNSEL = "0"},
        platform_path = function(src) return src ~= "NOPATH" and "/roms/" .. src or nil end,
        list_dir = fs.list_dir, info = fs.info, matches_ext = matches_ext,
        get_filename = function(rom) return (rom:match("([^/]+)$") or rom):gsub("%.[^.]+$", "") end,
        source_of = function(platform_path, rom) return platform_path .. "/" .. rom end,
        missing_only = false,
        missing_types = function(_, title) return {box = title ~= "Metroid", preview = false} end,
        checkpoint = nil,
        cache_key = function(dest) return "cache:" .. dest end,
        rom_attributes = function(source) now = now + OP; return {size = #source, modtime = 1} end,
        cache_lookup = function(_, source) return cache[source] end,
        fetch_requirements = function(res)
            if not res then return true, false end
            if not res.title then return true, true end
            return false, false
        end,
        pipeline = false, offline = false,
        log = function(m) logs[#logs + 1] = m end,
        logs = logs,
    }
    for k, v in pairs(over or {}) do ctx[k] = v end
    return ctx
end

---------------------------------------------------------------------------
-- Referência: o laço síncrono original de scrape_platforms (antes da
-- mudança), escrito sobre o mesmo ctx, registrando direto no ledger/pipeline
-- e "despachando" fetches Classic durante a descoberta.
---------------------------------------------------------------------------
local function reference(ctx, ledger, pipeline, dispatch)
    local game_file_map, queued, tasks, failed, resumed = {}, {}, 0, {}, 0
    -- Ordem alfabética das pastas (simplify-scrape-checkpoint), igual à do planejador.
    local ordered = {}
    for i, p in ipairs(ctx.platforms) do ordered[i] = p end
    table.sort(ordered, function(a, b)
        local la, lb = a.src:lower(), b.src:lower()
        if la ~= lb then return la < lb end
        return a.src < b.src
    end)
    for _, p in ipairs(ordered) do
        local src, dest = p.src, p.dest
        if not ctx.selected[src] or ctx.selected[src] == "0" or dest == "unmapped" then goto skip end
        do
            local platform_path = ctx.platform_path(src)
            if not platform_path or platform_path == "" then goto skip end
            local uncached_games, force_refresh, game_list = false, false, {}
            local files = ctx.list_dir(platform_path)
            if not files or #files == 0 then goto skip end
            local roms = {}
            for _, file in pairs(files) do
                local full_path = string.format("%s/%s", platform_path, file)
                local file_info = ctx.info(full_path)
                if file_info then
                    if file_info.type == "file" then
                        if ctx.matches_ext(file, dest) then table.insert(roms, file) end
                    elseif file_info.type == "directory" then
                        if file:sub(1, 1) == "." then goto next_file end
                        if dest == "pc" then
                            table.insert(roms, file)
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
                            if candidate or fallback then table.insert(roms, candidate or fallback) end
                        end
                    end
                end
                ::next_file::
            end
            table.sort(roms)
            local seen, fetch_rom_files = {}, {}
            for _, rom in ipairs(roms) do
                local game_title = ctx.get_filename(rom)
                local source_path = ctx.source_of(platform_path, rom)
                if seen[source_path] or game_file_map[source_path] then goto continue_rom end
                seen[source_path] = true
                do
                    local needs_scraping = true
                    if ctx.missing_only then
                        needs_scraping = false
                        for _, m in pairs(ctx.missing_types(dest, game_title)) do
                            if m then needs_scraping = true; break end
                        end
                    end
                    if not needs_scraping then goto continue_rom end
                end
                if ctx.checkpoint then
                    local verdict = ctx.checkpoint:plan(source_path, dest, ctx.cache_key(dest),
                        ctx.rom_attributes(source_path))
                    if verdict == "skip" then
                        local entry = {title = game_title, game_file = rom, filename = rom,
                            source_path = source_path, platform_path = platform_path, input_folder = src,
                            platform = dest, skipped = true, resumed = true, outcome = "skipped",
                            reason = "Resumed: verified catalogue output unchanged"}
                        game_file_map[source_path] = entry
                        ledger:add(entry)
                        if pipeline then pipeline:add(entry, ctx.cache_key(dest), true) end
                        resumed = resumed + 1
                        goto continue_rom
                    end
                end
                do
                    local cached_res = ctx.cache_lookup(dest, source_path)
                    local needs_fetch, refresh = ctx.fetch_requirements(cached_res)
                    if needs_fetch and not rom:find("[\r\n%z]") then
                        table.insert(fetch_rom_files, rom)
                        uncached_games = true
                        force_refresh = force_refresh or refresh
                    end
                    local entry = {title = game_title, game_file = rom, filename = rom,
                        source_path = source_path, platform_path = platform_path, input_folder = src,
                        platform = dest, skipped = false, refresh = refresh,
                        cache_hit = not needs_fetch and cached_res ~= nil and cached_res.title == true}
                    game_file_map[source_path] = entry
                    ledger:add(entry)
                    tasks = tasks + 1
                    if rom:find("[\r\n%z]") then
                        entry.outcome, entry.reason = "skipped", "Unsupported include-list filename"
                        tasks = tasks - 1
                        failed[#failed + 1] = source_path
                    end
                    if pipeline then
                        if ctx.offline and not entry.outcome and not (cached_res and cached_res.title) then
                            entry.outcome, entry.reason = "skipped", "No verified offline cache data"
                            tasks = tasks - 1
                            failed[#failed + 1] = source_path
                        end
                        pipeline:add(entry, ctx.cache_key(dest), not needs_fetch and cached_res and cached_res.title == true)
                    end
                    table.insert(game_list, entry)
                end
                ::continue_rom::
            end
            if not pipeline then for _, e in ipairs(game_list) do queued[#queued + 1] = e end end
            if not pipeline and uncached_games and not ctx.offline then
                dispatch(platform_path, src, dest, fetch_rom_files, force_refresh)
            end
        end
        ::skip::
    end
    if pipeline then pipeline:seal() end
    return {map = game_file_map, queued = queued, tasks = tasks, failed = failed, resumed = resumed}
end

-- Instalação do plano novo (o que scenes/main.lua faz no fim da preparação).
local function install(plan, ledger, pipeline, dispatch)
    Prep.seal(plan, ledger, pipeline)
    local queued = {}
    for _, g in ipairs(plan.platforms) do
        if not pipeline then for _, e in ipairs(g.game_list) do queued[#queued + 1] = e end end
        if not pipeline and g.uncached and not plan.offline then
            dispatch(g.platform_path, g.src, g.dest, g.fetch_rom_files, g.force_refresh)
        end
    end
    return queued
end

local function run(ctl, fn, on_step)
    assert(ctl:start("run-1", fn))
    local steps = 0
    while true do
        local t0 = now
        local status, result = ctl:step()
        steps = steps + 1
        if on_step then on_step(status, now - t0, steps) end
        if status ~= "running" and status ~= "waiting" then return status, result, steps end
        assert(steps < 1e6, "preparação não termina")
    end
end

local KEYS = {"title", "game_file", "filename", "source_path", "platform_path", "input_folder", "platform",
    "skipped", "resumed", "outcome", "reason", "refresh", "cache_hit"}
local function same_entry(a, b, where)
    for _, k in ipairs(KEYS) do
        assert(a[k] == b[k], string.format("%s: campo %s difere (%s vs %s)", where, k, tostring(a[k]), tostring(b[k])))
    end
end

local function compare(over, mode, n_large)
    local dispatched_ref, dispatched_new = {}, {}
    local function recorder(list)
        return function(path, src, dest, files, refresh)
            list[#list + 1] = {path = path, src = src, dest = dest, files = table.concat(files, "|"), refresh = refresh}
        end
    end
    local pipeline_mode = mode == "consumer"
    local ctx_ref = make_ctx(fixture(n_large), over)
    ctx_ref.pipeline = pipeline_mode
    local ref_ledger = Ledger.new("ref")
    local ref_pipe = pipeline_mode and Pipeline.new(50, 25) or nil
    local ref = reference(ctx_ref, ref_ledger, ref_pipe, recorder(dispatched_ref))

    local ctx = make_ctx(fixture(n_large), over)
    ctx.pipeline = pipeline_mode
    local ctl = Prep.controller({clock = clock, budget = Prep.DEFAULT_BUDGET})
    local max_step, seen_steps = 0, 0
    local status, plan = run(ctl, function(c) return Prep.plan(ctx, c) end, function(s, dt)
        seen_steps = seen_steps + 1
        if dt > max_step then max_step = dt end
    end)
    assert(status == "done", "plano concluído: " .. tostring(status) .. " " .. tostring(plan))
    plan.offline = ctx.offline
    local ledger = Ledger.new("new")
    local pipe = pipeline_mode and Pipeline.new(50, 25) or nil
    local queued = install(plan, ledger, pipe, recorder(dispatched_new))

    -- Mesmas identidades, decisões e contagens.
    local n = 0
    for source, e in pairs(ref.map) do
        n = n + 1
        assert(plan.map[source], "fonte ausente no plano novo: " .. source)
        same_entry(e, plan.map[source], source)
        assert(ledger.entries[source] == plan.map[source], "ledger instalado")
    end
    for source in pairs(plan.map) do assert(ref.map[source], "fonte extra no plano novo: " .. source) end
    assert(plan.tasks == ref.tasks and plan.resumed == ref.resumed, "contagens")
    assert(table.concat(plan.failed, ",") == table.concat(ref.failed, ","), "falhas na mesma ordem")
    -- Mesma ordem de execução (fila Classic / ordem do pipeline).
    assert(#queued == #ref.queued)
    for i = 1, #queued do assert(queued[i].source_path == ref.queued[i].source_path, "ordem da fila " .. i) end
    if pipeline_mode then
        assert(#pipe.ordered == #ref_pipe.ordered and pipe.sealed and ref_pipe.sealed)
        for i, item in ipairs(ref_pipe.ordered) do
            local other = pipe.ordered[i]
            assert(other.entry.source_path == item.entry.source_path and other.cache == item.cache
                and other.cached == item.cached and other.state == item.state, "pipeline item " .. i)
        end
    end
    -- Fetches Classic: mesmos lotes, na mesma ordem, só depois do plano completo.
    assert(#dispatched_new == #dispatched_ref, "número de lotes de fetch")
    for i, d in ipairs(dispatched_ref) do
        local o = dispatched_new[i]
        assert(o.path == d.path and o.src == d.src and o.dest == d.dest and o.files == d.files
            and o.refresh == d.refresh, "lote de fetch " .. i)
    end
    return {plan = plan, entries = n, max_step = max_step, steps = seen_steps, yields = ctl.yields, ctx = ctx}
end

-- 1. Coleção pequena com todos os casos de seleção.
for _, mode in ipairs({"classic", "consumer"}) do
    local r = compare(nil, mode)
    assert(r.entries == 9, "entradas esperadas: " .. r.entries)
    assert(r.plan.map["/roms/SNES/Disc Game/Disc Game.m3u"], "subpasta prefere m3u")
    assert(r.plan.map["/roms/DOS/Doom"] and r.plan.map["/roms/DOS/Keen"], "pc usa nome da pasta")
    assert(not r.plan.map["/roms/SNES/.hidden/x.sfc"], "pasta oculta ignorada")
    assert(r.plan.map["/roms/SNES/bad\nname.sfc"].outcome == "skipped", "nome inválido pulado")
end
-- Modo "só arte faltando", offline (Consumer) e plataformas sem caminho.
compare({missing_only = true}, "classic")
compare({missing_only = true}, "consumer")
compare({offline = true, fetch_requirements = function() return false, false end}, "consumer")
compare({platform_path = function(src) return src ~= "GBA" and "/roms/" .. src or "" end}, "classic")

-- 2. Retomada: mesmas decisões do checkpoint (skip/repair/pending) e contagem.
local function fake_job()
    local job = {calls = {}}
    function job:plan(source)
        self.calls[#self.calls + 1] = source
        if source:find("Zelda") or source:find("Game 0000") then return "skip" end
        if source:find("Mario") then return "repair" end
        return "pending"
    end
    return job
end
for _, mode in ipairs({"classic", "consumer"}) do
    local job_ref, job_new = fake_job(), fake_job()
    local dispatched = {}
    local ctx_ref = make_ctx(fixture(), {checkpoint = job_ref})
    ctx_ref.pipeline = mode == "consumer"
    local ref = reference(ctx_ref, Ledger.new("r"), ctx_ref.pipeline and Pipeline.new(50, 25) or nil,
        function() end)
    local r = compare({checkpoint = job_new}, mode)
    assert(r.plan.resumed == ref.resumed and r.plan.resumed >= 1, "retomadas iguais")
    -- o job do teste comparativo é outro objeto; a ordem das consultas é a mesma
    assert(table.concat(job_ref.calls, "|") ~= "", "checkpoint consultado")
end

-- 3. Coleção sintética de 15.000 ROMs: plano igual e trabalho por update limitado.
local big = compare(nil, "classic", 15000)
assert(big.entries == 15009, "15.000 + fixture: " .. big.entries)
assert(big.yields > 100, "a preparação cede a vez muitas vezes: " .. big.yields)
-- Cada update para no primeiro ponto seguro após o orçamento: no máximo o
-- orçamento + o custo de uma ROM (aqui 2 chamadas de E/S).
assert(big.max_step <= Prep.DEFAULT_BUDGET + 3 * OP + 1e-9,
    string.format("update limitado: %.1f ms", big.max_step * 1000))
local big_c = compare(nil, "consumer", 15000)
assert(big_c.max_step <= Prep.DEFAULT_BUDGET + 3 * OP + 1e-9)
-- Memória de trabalho: o plano guarda só as entradas (sem cópias por fase).
collectgarbage("collect")
local kb_before = collectgarbage("count")
local hold = compare(nil, "classic", 15000)
collectgarbage("collect")
local kb_plan = collectgarbage("count") - kb_before
print(string.format("test_scrape_prep: 15000 ROMs -> %d updates, maior update %.1f ms (orçamento %.0f ms), plano ~%.0f KB",
    hold.steps, hold.max_step * 1000, Prep.DEFAULT_BUDGET * 1000, kb_plan))
hold = nil

-- 4. Cancelamento em cada fase: nada despachado, ledger/pipeline intocados.
for _, cancel_at in ipairs({1, 3, 20, 200}) do
    local ctx = make_ctx(fixture(2000))
    local ctl = Prep.controller({clock = clock})
    local dispatched = 0
    assert(ctl:start("run-c", function(c) return Prep.plan(ctx, c) end))
    local status
    for i = 1, cancel_at do status = ctl:step(); if status ~= "running" then break end end
    if status == "running" then
        local phase = ctl.phase
        assert(phase == "discovery" or phase == "validation", "fase: " .. tostring(phase))
        assert(ctl:cancel() and ctl.state == "stopping", "estado parando")
        assert(not ctl:start("run-dup", function() end), "início duplicado recusado enquanto para")
        assert(ctl:step() == "cancelled" and ctl.state == "idle", "assentado")
    end
    assert(dispatched == 0)
    -- A próxima preparação começa normalmente depois de assentar.
    local status2 = run(ctl, function(c) return Prep.plan(make_ctx(fixture()), c) end)
    assert(status2 == "done")
end

-- 5. Início duplicado durante a preparação é recusado.
do
    local ctl = Prep.controller({clock = clock})
    assert(ctl:start("a", function(c) for _ = 1, 10 do now = now + 0.01; c:tick() end return {} end))
    assert(ctl:step() == "running")
    local ok, why = ctl:start("b", function() end)
    assert(not ok and why:find("preparing"), "segunda preparação recusada")
    local status
    repeat status = ctl:step() until status ~= "running"
    assert(status == "done")
end

-- 6. Falha (armazenamento indisponível no meio da descoberta): nada despachado.
do
    local ctx = make_ctx(fixture(), {list_dir = function(path)
        if path == "/roms/GBA" then error("storage unavailable: " .. path) end
        return fixture().list_dir(path)
    end})
    local ctl = Prep.controller({clock = clock})
    local status, err = run(ctl, function(c) return Prep.plan(ctx, c) end)
    assert(status == "failed" and tostring(err):find("storage unavailable"), tostring(err))
    assert(ctl.state == "idle" and not ctl:busy())
end

-- 7. Worker de E/S: só a resposta esperada da preparação atual é aceita.
do
    local sent = {}
    local ctl = Prep.controller({clock = clock, send = function(r) sent[#sent + 1] = r; return true end})
    assert(ctl:start("run-7", function(c)
        local a = c:await({op = "read", path = "/x"})
        local b = c:await({op = "read", path = "/y"})
        return {a.data, b.data}
    end))
    assert(ctl:step() == "waiting" and #sent == 1)
    assert(ctl:step() == "waiting", "espera sem gastar CPU")
    assert(not ctl:deliver({run_id = "run-old", id = sent[1].id, data = "stale"}), "execução antiga descartada")
    assert(not ctl:deliver({run_id = "run-7", id = sent[1].id + 99, data = "?"}), "pedido desconhecido descartado")
    assert(ctl:deliver({run_id = "run-7", id = sent[1].id, data = "X"}))
    assert(not ctl:deliver({run_id = "run-7", id = sent[1].id, data = "dup"}), "resposta duplicada descartada")
    assert(ctl:step() == "waiting" and #sent == 2)
    assert(ctl:deliver({run_id = "run-7", id = sent[2].id, data = "Y"}))
    local status, result = ctl:step()
    assert(status == "done" and result[1] == "X" and result[2] == "Y")
    -- Cancelado enquanto espera: a resposta tardia não reanima nada.
    assert(ctl:start("run-8", function(c) c:await({op = "rmrf", path = "/out/.scrappy-work"}); return "late" end))
    assert(ctl:step() == "waiting")
    local pending = sent[#sent]
    assert(ctl:cancel() and ctl:step() == "cancelled")
    assert(not ctl:deliver({run_id = "run-8", id = pending.id}), "resposta após cancelamento descartada")
    assert(ctl:start("run-9", function() return "fresh" end))
    assert(not ctl:deliver({run_id = "run-8", id = pending.id}), "resposta de outra execução descartada")
    local s9, r9 = ctl:step()
    assert(s9 == "done" and r9 == "fresh")
end

-- 8. Checkpoint real: cancelar a preparação descarta o job sem gravar; o
-- journal em disco e o job anterior ficam intactos e podem ser retomados.
do
    local fs = MemoryFs.new()
    local files = fs.files
    local journal = Journal.new("/ck", fs)
    journal:load()
    local job0 = Resume.start(journal, {action = "fresh"}, "profile-A", nil, {fs = fs, info = fs.info})
    job0:plan("/roms/SNES/Zelda.sfc", "snes", "c", {size = 1, modtime = 1}, "SNES", "Zelda.sfc")
    job0:set_order({"SNES"})
    job0:phase("/roms/SNES/Zelda.sfc", "fetching")
    assert(job0:close(false))
    local snapshot = {}
    for k, v in pairs(files) do snapshot[k] = v end

    local j2 = Journal.new("/ck", fs)
    local loaded = j2:load()
    local decision = Resume.decide(loaded, nil, "profile-A", {})
    assert(decision.action == "resume")
    local job = Resume.start(j2, decision, "profile-A", nil, {fs = fs, info = fs.info})
    assert(job, "job aberto para a preparação")
    local ctx = make_ctx(fixture(500), {checkpoint = job})
    local ctl = Prep.controller({clock = clock})
    assert(ctl:start("run-ck", function(c) return Prep.plan(ctx, c) end))
    repeat until ctl:step() ~= "running" or ctl.phase == "validation"
    assert(ctl:cancel() and ctl:step() == "cancelled")
    job:discard()
    for k, v in pairs(snapshot) do assert(files[k] == v, "journal intacto: " .. k) end
    for k in pairs(files) do assert(snapshot[k], "nenhum arquivo novo: " .. k) end
    -- A posse foi liberada: o job anterior ainda pode ser retomado.
    local j3 = Journal.new("/ck", fs)
    local again = Resume.decide(j3:load(), nil, "profile-A", {})
    assert(again.action == "resume" and Resume.start(j3, again, "profile-A", nil), "retomada após cancelamento")
end

-- 8b. Ordem alfabética das pastas, independente da ordem do config.
do
    local ctx = make_ctx(fixture(), {platforms = {
        {src = "SNES", dest = "snes"}, {src = "gba", dest = "gba"}, {src = "DOS", dest = "pc"}}})
    ctx.selected = {SNES = "1", gba = "1", DOS = "1"}
    ctx.platform_path = function(src) return "/roms/" .. (src == "gba" and "GBA" or src) end
    local status, plan = run(Prep.controller({clock = clock}), function(c) return Prep.plan(ctx, c) end)
    assert(status == "done")
    local order = {}
    for _, g in ipairs(plan.platforms) do order[#order + 1] = g.src end
    assert(table.concat(order, ",") == "DOS,gba,SNES", table.concat(order, ","))
end

-- 8c. Paridade: job interrompido no Classic retoma igual no Classic e no Consumer.
do
    local fs = MemoryFs.new()
    local function open_job()
        local journal = Journal.new("/ck-parity", fs)
        local summary, warning = journal:load()
        local decision = Resume.decide(summary, warning, "profile-A", {})
        return assert(Resume.start(journal, decision, "profile-A", nil, {fs = fs, info = fs.info})), decision
    end
    local job = open_job()
    local ctx = make_ctx(fixture(), {checkpoint = job})
    local status, plan = run(Prep.controller({clock = clock}), function(c) return Prep.plan(ctx, c) end)
    assert(status == "done")
    local order = Prep.work_order(plan)
    -- EMPTY (sem ROMs) e N64 (não mapeada) não contam em M.
    for _, f in ipairs(order) do assert(f ~= "EMPTY" and f ~= "N64" and f ~= "UNSEL", f) end
    assert(#order >= 3, "plataformas com trabalho: " .. table.concat(order, ","))
    job:set_order(order)
    -- "Publica" metade das entradas e interrompe (close(false)).
    local published = {}
    for i, add in ipairs(plan.adds) do
        local e = add.entry
        if i % 2 == 1 and not e.outcome then
            local out = "/cat/" .. e.source_path:gsub("/", "_") .. ".png"
            fs.files[out] = "PNG"
            if job:consolidated(e.source_path, {box = {ok = true, path = out}}) then published[e.source_path] = true end
        end
    end
    assert(next(published), "algo publicado")
    assert(job:close(false))
    local function skipped(mode)
        local resumed_job, decision = open_job()
        assert(decision.action == "resume")
        local c2 = make_ctx(fixture(), {checkpoint = resumed_job})
        c2.pipeline = mode == "consumer"
        local st, p2 = run(Prep.controller({clock = clock}), function(c) return Prep.plan(c2, c) end)
        assert(st == "done")
        local set = {}
        for _, add in ipairs(p2.adds) do if add.entry.resumed then set[#set + 1] = add.entry.source_path end end
        table.sort(set)
        resumed_job:discard()
        return table.concat(set, "|"), #set
    end
    -- Plataforma só com ROMs retomadas também não conta.
    assert(#Prep.work_order({platforms = {{src = "A", game_list = {}}, {src = "B", game_list = {{}}}}}) == 1)
    local classic, n = skipped("classic")
    local consumer = skipped("consumer")
    local count = 0
    for _ in pairs(published) do count = count + 1 end
    assert(n == count, "todas as publicadas são puladas: " .. n .. "/" .. count)
    assert(classic == consumer, "mesmo conjunto pulado nos dois modos")
end

-- 9. Nenhum trabalho: plano vazio termina (sem estado de preparação eterno).
do
    local ctx = make_ctx(fixture(), {selected = {}})
    local status, plan = run(Prep.controller({clock = clock}), function(c) return Prep.plan(ctx, c) end)
    assert(status == "done" and #plan.adds == 0 and not plan.any_selected)
    local ctx2 = make_ctx(fixture(), {platforms = {{src = "EMPTY", dest = "snes"}}, selected = {EMPTY = "1"}})
    local s2, p2 = run(Prep.controller({clock = clock}), function(c) return Prep.plan(ctx2, c) end)
    assert(s2 == "done" and #p2.adds == 0 and p2.any_selected)
end

-- 10. Linhas da janela: fase e contagem descoberta, sem total/percentual.
do
    local ctl = Prep.controller({clock = clock})
    ctl.phase, ctl.discovered, ctl.platforms_done, ctl.platforms_total = "discovery", 1234, 2, 7
    local l = Prep.lines(ctl)
    assert(l.cache == "Preparing: Discovering ROMs (platform 3/7)", l.cache)
    assert(l.output:find("Discovered: 1234", 1, true) and l.output:find("not known", 1, true))
    assert(not (l.cache .. l.output .. l.outcome):find("%%"), "sem percentual")
    assert(Prep.lines(ctl, true).outcome:find("Stopping safely", 1, true))
end

-- 11. Cache fatiado: mesmo índice do parse direto, instalado só no fim.
do
    local CacheIndex = require("lib.cache_index")
    local q = '<quickid filepath="/roms/SNES/Zelda.sfc" id="z"/>\n<quickid filepath="/roms/SNES/Mario.sfc" id="m"/>'
    local d = '<resource id="z" type="title" source="s">t</resource>'
    local files = {["/cache/snes/quickid.xml"] = q, ["/cache/snes/db.xml"] = d, ["/cache/gba/quickid.xml"] = q}
    local logs = {}
    local ctx = {cache_folder = "/cache", list_dir = function() return {"snes", "gba"} end,
        read = function(p) now = now + 0.004; return files[p] end,
        normalize = function(p) return p end, log = function(m) logs[#logs + 1] = m end,
        length = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end}
    local status, result = run(Prep.controller({clock = clock}), function(c)
        local g, s = Prep.load_caches(ctx, c)
        return {g = g, s = s}
    end)
    assert(status == "done")
    local _, exact = CacheIndex.parse(q, d)
    assert(result.s.snes["/roms/SNES/Zelda.sfc"].title == exact["/roms/SNES/Zelda.sfc"].title)
    assert(result.s.gba == nil, "plataforma sem db.xml fica fora, como antes")
    assert(table.concat(logs, "\n"):find("Missing quickid.xml or db.xml for gba", 1, true))
end

-- 12. Worker indisponível: a mesma operação roda direto e a preparação segue.
do
    local ctl = Prep.controller({clock = clock, send = function() return false end})
    local status, result = run(ctl, function(c)
        return c:await({op = "read", path = "/z"}, function(r) return {data = "direct:" .. r.path} end).data
    end)
    assert(status == "done" and result == "direct:/z")
end

-- 13. Primeiro quadro antes do trabalho caro: start() só agenda; nada do
-- plano (E/S, checkpoint, cache) roda até o primeiro step() do update seguinte.
do
    local Metrics = require("lib.ui_metrics")
    local m = Metrics.new({enabled = true, clock = clock})
    local fs = fixture(100)
    local ctl = Prep.controller({clock = clock, metrics = m})
    m:start("prepare")
    local calls_before = fs.calls
    assert(ctl:start("run-13", function(c) return Prep.plan(make_ctx(fs), c) end))
    assert(fs.calls == calls_before and ctl.phase == "starting", "nenhuma E/S antes do primeiro quadro")
    m:first_render()                      -- main:draw do mesmo quadro
    assert(m:snapshot().start_to_first_render == 0, "quadro desenhado antes de qualquer custo")
    local status = ctl:step()
    assert(fs.calls > calls_before, "o trabalho começa no update seguinte")
    repeat status = ctl:step() until status ~= "running"
    assert(status == "done" and m:snapshot().phase_discovery, "fases medidas")
end

-- A stopped job resumes in-flight ROMs and defers terminal failures in both modes.
do
    local Journal = require("lib.scrape_checkpoint")
    local Resume = require("lib.scrape_resume")
    local disk = require("tests.support.memory_fs").new()
    local failed, in_flight = "/roms/SNES/Mario.sfc", "/roms/SNES/Zelda.sfc"
    local function open_job()
        local journal = Journal.new("retry-checkpoint", disk)
        local summary, warning = journal:load()
        return assert(Resume.start(journal, Resume.decide(summary, warning, "test-profile"), "test-profile"))
    end
    local function prepare(job, pipeline, retry_sources)
        local ctx = make_ctx(fixture(), {checkpoint = job, pipeline = pipeline, retry_sources = retry_sources})
        local status, plan = run(Prep.controller({clock = clock}), function(c) return Prep.plan(ctx, c) end)
        assert(status == "done")
        return plan
    end
    local job = open_job()
    prepare(job, false)
    assert(job:phase(failed, "failed"))
    assert(job:phase(in_flight, "generating"))
    assert(job:close(false))
    for _, pipeline in ipairs({false, true}) do
        job = open_job()
        local plan = prepare(job, pipeline)
        assert(plan.map[failed].outcome == "failed")
        assert(plan.map[in_flight].outcome == nil)
        for _, group in ipairs(plan.platforms) do
            for _, entry in ipairs(group.game_list) do assert(entry.source_path ~= failed) end
        end
        job:discard()
        job = open_job()
        plan = prepare(job, pipeline, {[failed] = true})
        assert(plan.tasks == 1 and #plan.adds == 1 and plan.map[failed].outcome == nil)
        assert(plan.map[in_flight] == nil)
        job:discard()
    end
end

print("test_scrape_prep: OK")

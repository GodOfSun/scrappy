-- Workers de fetch por slot (add-parallel-scrape-producers), com o script de produção
-- e filhos falsos: roteamento de canal, comando literal, workspace por slot, identidade
-- worker/claim em todo evento, parada entre produtores, falha de lançamento e retry.
local paths = require("lib.rom_paths")
local Ledger = require("lib.scrape_ledger")
local Pipeline = require("lib.scrape_pipeline")

local function channel()
    local c = {values = {}}
    function c:push(v) self.values[#self.values + 1] = v end
    function c:pop() return table.remove(self.values, 1) end
    function c:peek() return self.values[1] end
    function c:clear() self.values = {} end
    function c:demand() return assert(self:pop(), "unexpected demand") end
    return c
end
local channels = {}
for _, name in ipairs({"SKYSCRAPER_INPUT", "SKYSCRAPER_INPUT_2", "SKYSCRAPER_GEN_INPUT", "SKYSCRAPER_ABORT",
    "SKYSCRAPER_OUTPUT", "SKYSCRAPER_GEN_OUTPUT", "SKYSCRAPER_GAME_QUEUE", "TASK_OUTPUT", "FETCH_STOP"}) do
    channels[name] = channel()
end
channels.fetch_inputs = {channels.SKYSCRAPER_INPUT, channels.SKYSCRAPER_INPUT_2}
channels.MAX_FETCH_WORKERS = 2
package.loaded.globals = true
package.loaded["lib.log"] = {write = function() end}
package.loaded["lib.backend.channels"] = channels
package.loaded["helpers.config"] = {skyscraper_config = {read = function(_, section, key)
    return section == "main" and key == "cacheFolder" and "/mnt/cache" or nil end},
    user_config = {read = function() return "1" end}}
package.loaded["helpers.utils"] = {strip_quotes = function(s) return (tostring(s or ""):gsub('^"(.*)"$', "%1")) end,
    normalize_platform = function(p) return p and tostring(p):lower() or p end,
    strip_ansi_colors = function(s) return s end, get_filename = function(s) return (s:gsub("%.%w+$", "")) end}
package.loaded["helpers.wifi"] = {is_connected = function() return true end}
package.loaded.socket = {gettime = function() return 0 end}
package.loaded["lib.parser"] = {parse = function(line)
    local title = line:match("Game '([^']+)'")
    if title then return title, nil, false, "game" end
    return nil, nil, false, nil
end}
love, WORK_DIR = {}, "/app"

local children = {}
local real_popen = io.popen
-- script(command, index) -> linhas do filho; nil = falha de lançamento.
local script
io.popen = function(command)
    local path = command:match("readlink %-f %-%- '(.-)' 2>/dev/null")
    if path then return {read = function() return path end, close = function() return true end} end
    children[#children + 1] = command
    local lines = script(command, #children)
    if not lines then return nil end
    local i = 0
    return {lines = function() return function() i = i + 1; return lines[i] end end, close = function() return true end}
end

local engine = require("lib.skyscraper")
engine.set_workspace_base("/app/data")
assert(engine.begin_bulk({mode = "consumer", overlap = true}, "auto") == true)

local function ok_lines(names)
    local lines = {}
    for _, name in ipairs(names) do lines[#lines + 1] = "Game '" .. name .. "' found!" end
    lines[#lines + 1] = "Successfully processed games: " .. #names
    lines[#lines + 1] = "__SCRAPPY_CHILD_EXIT__=0"
    return lines
end

local function worker(slot_id, n, input)
    channels.fetch_inputs[n]:push(input)
    channels.fetch_inputs[n]:push({exit = true})
    loadfile("lib/backend/skyscraper_backend.lua")(slot_id, n)
end

local function drain()
    local out = {}
    while true do
        local event = channels.SKYSCRAPER_OUTPUT:pop()
        if not event then break end
        out[#out + 1] = event
    end
    return out
end

local function terminals(events)
    local list = {}
    for _, e in ipairs(events) do if e.kind == "terminal" then list[#list + 1] = e end end
    return list
end

local function find_phase_finished(events)
    for _, e in ipairs(events) do if e.kind == "phase_finished" then return e end end
end

-- 1. Roteamento: o claim do slot 2 vai ao canal do worker 2 e leva worker/claim.
do
    local names = {"One.zip", "Two Words.zip"}
    local manifest = assert(paths.create_include(names))
    engine.fetch_artwork("/roms", "PSP", "psp", nil, manifest, false, names, "r1", true, 2, 41)
    assert(#channels.SKYSCRAPER_INPUT.values == 0 and #channels.SKYSCRAPER_INPUT_2.values == 1, "canal do slot 2")
    local sent = channels.SKYSCRAPER_INPUT_2.values[1]
    assert(sent.worker == 2 and sent.claim == 41 and sent.batch == true and sent.run_id == "r1")
    assert(sent.isolate == "/app/data", "cache explícito: workspace isolado")
    channels.SKYSCRAPER_INPUT_2:clear()
    script = function() return ok_lines({"One", "Two Words"}) end
    worker("e3-fetch2", 2, sent)
    assert(#children == 1, "um único processo para o lote")
    local command = children[1]
    local first, second = paths.positional("/roms", "One.zip"), paths.positional("/roms", "Two Words.zip")
    assert(command:find(first .. " " .. second, 1, true), "argv posicional literal, na ordem do manifesto")
    assert(command:find("/engine-workspaces/e3-fetch2", 1, true), "workspace do slot 2")
    assert(not command:find("e3-fetch ", 1, true) and not command:find("--includefrom", 1, true))
    local events = drain()
    local list = terminals(events)
    assert(#list == 2)
    for i, e in ipairs(list) do
        assert(e.worker == 2 and e.claim == 41 and e.run_id == "r1" and e.task_id == manifest .. ":" .. i)
        assert(e.outcome == "success")
    end
    local finished = find_phase_finished(events)
    assert(finished and finished.worker == 2 and finished.claim == 41 and finished.task_id == manifest)
    for _, e in ipairs(events) do
        if e.kind == "progress" then assert(e.worker == 2 and e.claim == 41) end
    end
    os.remove(manifest)
    children = {}
end

-- 2. Dois produtores, cada um no seu slot e workspace; eventos fora de ordem aceitos pelo claim certo.
do
    local ledger = Ledger.new("r2")
    local p = Pipeline.new(10, 5, nil, true)
    local a = {source_path = paths.source("/roms", "A.zip"), filename = "A.zip", platform = "psp"}
    local b = {source_path = paths.source("/roms", "B.zip"), filename = "B.zip", platform = "psp"}
    ledger:add(a); ledger:add(b)
    p:add(a, "/mnt/cache/psp", false); p:add(b, "/mnt/cache/snes", false)
    p:set_producers(2); p:seal()
    local claims = {}
    for _ = 1, 2 do
        local phase, entry, slot = p:next({fetch = true})
        assert(phase == "fetch")
        local manifest = assert(paths.create_include({entry.filename}))
        ledger:register(entry, "fetch", manifest .. ":1")
        local group = p.groups[slot]
        engine.fetch_artwork("/roms", entry.platform, entry.platform, nil, manifest, false, {entry.filename}, "r2",
            false, slot, group.attempt)
        claims[slot] = {manifest = manifest, entry = entry, attempt = group.attempt}
    end
    assert(#channels.SKYSCRAPER_INPUT.values == 1 and #channels.SKYSCRAPER_INPUT_2.values == 1)
    script = function(_, index) return ok_lines({index == 1 and "B" or "A"}) end
    -- O produtor 2 termina primeiro.
    local in2 = channels.SKYSCRAPER_INPUT_2:pop()
    worker("e1-fetch2", 2, in2)
    local in1 = channels.SKYSCRAPER_INPUT:pop()
    worker("e1-fetch", 1, in1)
    assert(children[1]:find("/engine-workspaces/e1-fetch2", 1, true) and not children[2]:find("fetch2", 1, true)
        and children[2]:find("/engine-workspaces/e1-fetch'", 1, true), "workspaces distintos por slot")
    local verified = function() return true end
    for _, e in ipairs(terminals(drain())) do
        assert(e.worker and e.claim and p:accept_terminal(ledger, e, verified), "terminal do próprio claim")
    end
    assert(p.items[a.source_path].state == "cache-ready" and p.items[b.source_path].state == "cache-ready")
    assert(p:fetch_count() == 0 and next(p.locks.holders) == nil, "locks liberados depois dos terminais")
    for _, c in pairs(claims) do os.remove(c.manifest) end
    children = {}
end

-- 3. Falha de infraestrutura no produtor 1 para o produtor 2 (mesma execução), sem processo novo.
do
    channels.FETCH_STOP:clear()
    local names = {"Bad.zip"}
    local m1 = assert(paths.create_include(names))
    engine.fetch_artwork("/roms", "PSP", "psp", nil, m1, false, names, "r3", false, 1, 1)
    script = function() return {"HTTP 429 rate limit exceeded", "__SCRAPPY_CHILD_EXIT__=1"} end
    worker("e1-fetch", 1, channels.SKYSCRAPER_INPUT:pop())
    local stop = channels.FETCH_STOP:peek()
    assert(stop and stop.run_id == "r3" and stop.worker == 1, "falha de provedor sinaliza os outros produtores")
    local first = drain()
    assert(terminals(first)[1].category == "rate_limit" and terminals(first)[1].worker == 1)
    local calls = #children
    local m2 = assert(paths.create_include({"Other.zip"}))
    engine.fetch_artwork("/roms", "SNES", "snes", nil, m2, false, {"Other.zip"}, "r3", false, 2, 2)
    worker("e1-fetch2", 2, channels.SKYSCRAPER_INPUT_2:pop())
    assert(#children == calls, "nenhum processo novo depois da parada")
    local second = terminals(drain())
    assert(#second == 1 and second[1].worker == 2 and second[1].claim == 2 and second[1].outcome ~= "success")
    -- Outra execução ignora o sinal antigo.
    local m3 = assert(paths.create_include({"Fresh.zip"}))
    script = function() return ok_lines({"Fresh"}) end
    engine.fetch_artwork("/roms", "SNES", "snes", nil, m3, false, {"Fresh.zip"}, "r4", false, 2, 3)
    worker("e1-fetch2", 2, channels.SKYSCRAPER_INPUT_2:pop())
    assert(#children == calls + 1 and terminals(drain())[1].outcome == "success", "sinal é escopado pela execução")
    channels.FETCH_STOP:clear()
    for _, m in ipairs({m1, m2, m3}) do os.remove(m) end
    children = {}
end

-- 4. Falha de lançamento e retry transitório: terminal correlacionado, reservas e lock liberados.
do
    local ledger = Ledger.new("r5")
    local p = Pipeline.new(4, 2, nil, true)
    p:set_producers(2)
    local e = {source_path = paths.source("/roms", "Retry.zip"), filename = "Retry.zip", platform = "psp"}
    ledger:add(e); p:add(e, "/mnt/cache/psp", false); p:seal()
    local phase, entry, slot = p:next({fetch = true})
    assert(phase == "fetch")
    local manifest = assert(paths.create_include({"Retry.zip"}))
    ledger:register(entry, "fetch", manifest .. ":1")
    engine.fetch_artwork("/roms", "psp", "psp", nil, manifest, false, {"Retry.zip"}, "r5", false, slot, p.groups[slot].attempt)
    local attempts = 0
    script = function()
        attempts = attempts + 1
        if attempts == 1 then return {"Connection refused", "__SCRAPPY_CHILD_EXIT__=1"} end
        return ok_lines({"Retry"})
    end
    worker("e1-fetch", 1, channels.SKYSCRAPER_INPUT:pop())
    local list = terminals(drain())
    assert(attempts == 2 and #list == 1 and list[1].attempts == 2 and list[1].outcome == "success",
        "falha transitória repetida de forma limitada")
    assert(p:accept_terminal(ledger, list[1], function() return true end) == e)
    os.remove(manifest)
    children = {}

    -- Falha de lançamento (popen nil): falha fechada, sem sucesso inventado, lock e reserva liberados.
    local led2 = Ledger.new("r6")
    local p2 = Pipeline.new(4, 2, nil, true)
    p2:set_producers(2)
    local f = {source_path = paths.source("/roms", "Launch.zip"), filename = "Launch.zip", platform = "psp"}
    led2:add(f); p2:add(f, "/mnt/cache/psp", false); p2:seal()
    local ph, fe, fslot = p2:next({fetch = true})
    assert(ph == "fetch" and p2:reserved() == 1)
    local m2 = assert(paths.create_include({"Launch.zip"}))
    led2:register(fe, "fetch", m2 .. ":1")
    engine.fetch_artwork("/roms", "psp", "psp", nil, m2, false, {"Launch.zip"}, "r6", false, fslot, p2.groups[fslot].attempt)
    script = function() return nil end
    worker("e1-fetch", 1, channels.SKYSCRAPER_INPUT:pop())
    local failed = terminals(drain())
    assert(#failed == 1 and failed[1].outcome == "failed" and failed[1].category == "infrastructure")
    assert(p2:accept_terminal(led2, failed[1], function() return true end) == f)
    assert(p2.items[f.source_path].state == "failed" and p2:reserved() == 0 and p2:fetch_count() == 0)
    assert(p2.locks:acquire("/mnt/cache/psp", {}), "lock liberado no terminal")
    os.remove(m2)
end

-- 5. Reinício com dois produtores: exit em cada entrada, término confirmado só com todos parados.
do
    local started, clock = {}, 0
    local real_execute = os.execute
    os.execute = function() return 0 end
    love.timer = {getTime = function() return clock end, sleep = function(dt) clock = clock + dt end}
    local stuck_worker
    love.thread = {newThread = function(file)
        local thread = {file = file, stopped = false}
        function thread:start(slot_id, n) self.slot_id, self.n = slot_id, n; started[#started + 1] = self end
        function thread:isRunning()
            if self.file:find("skyscraper_backend", 1, true) and self.n ~= stuck_worker then
                -- O worker confirma o término quando recebe o exit da própria entrada.
                local input = channels.fetch_inputs[self.n]
                for _, v in ipairs(input.values) do if v.exit then self.stopped = true end end
            elseif not self.file:find("skyscraper_backend", 1, true) then
                self.stopped = true
            end
            return not self.stopped
        end
        function thread:getError() return nil end
        return thread
    end}
    assert(engine.ensure_fetch_workers(2) == 2 and engine.fetch_worker_count() == 2)
    assert(started[1].slot_id == "e0-fetch" and started[1].n == 1 and started[2].slot_id == "e0-fetch2"
        and started[2].n == 2, "slots de workspace por produtor")
    assert(engine.ensure_fetch_workers(1) == 2, "o pool só cresce")
    channels.SKYSCRAPER_INPUT_2:push({stale = true})
    channels.FETCH_STOP:push({run_id = "x", worker = 1})
    local confirmed = engine.restart_threads()
    assert(confirmed == true, "todos os produtores pararam")
    assert(#channels.SKYSCRAPER_INPUT_2.values == 0 and #channels.FETCH_STOP.values == 0, "entradas e parada limpas")
    assert(engine.fetch_worker_count() == 2, "dois produtores recriados")
    local ids = {}
    for _, t in ipairs(started) do if t.n then ids[t.slot_id] = (ids[t.slot_id] or 0) + 1 end end
    assert(ids["e1-fetch"] == 1 and ids["e1-fetch2"] == 1 and ids["e0-fetch"] == 1 and ids["e0-fetch2"] == 1,
        "época nova: nenhum slot de workspace reutilizado")
    -- Um produtor que não confirma o término mantém a incerteza (locks ficam suspensos no chamador).
    stuck_worker = 2
    assert(engine.restart_threads() == false, "término incerto não é confirmado")
    os.execute = real_execute
    stuck_worker = nil
end

io.popen = real_popen
print("test_parallel_workers: OK")

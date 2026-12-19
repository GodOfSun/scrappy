local Pipeline = require("lib.scrape_pipeline")

local function entry(id) return {source_path = id} end
local p = Pipeline.new(2, 25)
for i = 1, 5 do p:add(entry(tostring(i)), "shared", false) end
p:seal()
local phase, e = p:next()
assert(phase == "fetch" and e.source_path == "1")
assert(not p:next(), "No overlapping engine access")
assert(not p:complete("fetch", "wrong", "success", true))
assert(p:complete("fetch", "1", "success", true))
phase, e = p:next()
assert(phase == "fetch" and e.source_path == "2")
assert(p:complete(phase, e.source_path, "success", true))
assert(#p.ready == 2)
phase, e = p:next()
assert(phase == "generate" and e.source_path == "1", "Capacity forces early drain")
assert(not p:next())
assert(p:complete(phase, e.source_path, "success"))
assert(p.items["1"].state == "generated")
assert(not p:complete(phase, e.source_path, "success"))
phase, e = p:next()
assert(phase == "generate" and e.source_path == "2")
assert(p:complete(phase, e.source_path, "success"))
while not p:finished() do
    phase, e = p:next()
    assert(phase and #p.ready <= p.capacity)
    assert(p:complete(phase, e.source_path, "success", true))
end
for _, item in ipairs(p.ordered) do assert(item.state == "generated") end

local q = Pipeline.new(10, 2)
q:add(entry("a"), "cache1", false)
q:add(entry("b"), "cache1", false)
q:add(entry("c"), "cache2", false)
q:seal()
for _, id in ipairs({"a", "b"}) do
    phase, e = q:next(); assert(phase == "fetch" and e.source_path == id)
    assert(q:complete(phase, id, "success", true))
end
phase, e = q:next(); assert(phase == "generate" and e.source_path == "a")
q:cancel()
assert(q:finished() and not q:next())
for _, item in ipairs(q.ordered) do assert(item.state == "cancelled") end

local r = Pipeline.new(2, 2)
r:add(entry("offline"), "cache", true)
r:add(entry("unverified"), "cache", false)
r:seal()
phase, e = r:next(); assert(phase == "generate" and e.source_path == "offline")
r:complete(phase, e.source_path, "success")
phase, e = r:next(); assert(phase == "fetch" and e.source_path == "unverified")
assert(not r:next(), "Stdout must not release active fetch")
r:complete(phase, e.source_path, "success", false)
assert(r:finished() and r.items.unverified.state == "failed")

local Ledger = require("lib.scrape_ledger")
local ledger = Ledger.new("run")
local actual = entry("/roms/actual.zip")
ledger:add(actual)
local routed = Pipeline.new(1, 1)
routed:add(actual, "cache", false); routed:seal()
assert(routed:next() == "fetch")
ledger:register(actual, "fetch", "fetch1")
local ev = {kind="progress", run_id="run", task_id="fetch1", phase="fetch",
    source_path=actual.source_path, outcome="success"}
local verifies = 0
local function verify() verifies = verifies + 1; return true end
assert(not routed:accept_terminal(ledger, ev, verify) and verifies == 0 and not routed:next())
ev.kind = "terminal"; ev.run_id = "stale"
assert(not routed:accept_terminal(ledger, ev, verify) and verifies == 0)
ev.run_id = "run"
assert(routed:accept_terminal(ledger, ev, verify) == actual and verifies == 1)
assert(not routed:accept_terminal(ledger, ev, verify) and verifies == 1)
assert(routed:next() == "generate")
ledger:register(actual, "generate", "gen1")
ev.phase, ev.task_id = "generate", "gen1"
assert(routed:accept_terminal(ledger, ev, verify) == actual and verifies == 1)
assert(routed:finished() and routed.items[actual.source_path].state == "generated")
local failed_ledger = Ledger.new("failed-run")
local failed_entry = entry("/roms/no-cache.zip")
failed_ledger:add(failed_entry)
local failed = Pipeline.new(1, 1)
failed:add(failed_entry, "cache", false); failed:seal(); assert(failed:next() == "fetch")
failed_ledger:register(failed_entry, "fetch", "no-cache")
local false_success = {kind="terminal", run_id="failed-run", task_id="no-cache", phase="fetch",
    source_path=failed_entry.source_path, outcome="success", success=true}
assert(failed:accept_terminal(failed_ledger, false_success, function() return false end))
assert(failed:finished() and failed_ledger:summary().failed == 1 and not failed:next())
-- Posse do cache em volta do processo: adquirida antes do lançamento, liberada
-- só no evento terminal (após o fechamento do filho) e retida no cancelamento.
local CacheLock = require("lib.cache_lock")
local locks = CacheLock.new()
local outsider = {}
local guarded = Pipeline.new(2, 1, locks)
guarded:add(entry("g1"), "/cache/psp", false)
guarded:add(entry("g2"), "/cache/psp", false)
guarded:seal()
assert(locks:acquire("/cache/psp", outsider))
assert(not guarded:next(), "fetch deve esperar outro detentor do mesmo cache")
assert(locks:release("/cache/psp", outsider))
phase, e = guarded:next(); assert(phase == "fetch" and e.source_path == "g1")
assert(not locks:acquire("/cache/psp", outsider), "fetch ativo deve deter o cache")
assert(guarded:complete(phase, e.source_path, "success", true))
assert(locks:acquire("/cache/psp", outsider), "término do fetch deve liberar o cache")
assert(not guarded:next(), "geração deve esperar outro detentor do mesmo cache")
assert(locks:release("/cache/psp", outsider))
phase, e = guarded:next(); assert(phase == "generate" and e.source_path == "g1")
assert(not locks:acquire("/cache/psp", outsider), "geração ativa deve deter o cache")
guarded:cancel()
local after = Pipeline.new(1, 1, locks)
after:add(entry("g3"), "/cache/psp", false); after:seal()
assert(not after:next(), "cancelamento deve reter o cache até o término confirmado")
locks:settle(false)
assert(not after:next(), "término incerto deve manter o cache fora de uso")
locks:settle(true)
assert(after:next() == "fetch", "término confirmado deve liberar o cache")

-- Sobreposição habilitada: um produtor e um consumidor, somente em caches distintos.
local function step(p, want_phase, want_id, message)
    local got_phase, got = p:next()
    assert(got_phase == want_phase and (not want_id or got.source_path == want_id),
        message .. " (obtido: " .. tostring(got_phase) .. " " .. tostring(got and got.source_path) .. ")")
end
local serial = Pipeline.new(4, 2, CacheLock.new())
serial:add(entry("sn"), "/cache/neogeo", true); serial:add(entry("sp"), "/cache/psp", false); serial:seal()
step(serial, "generate", "sn", "modo serial gera o item em cache")
step(serial, nil, nil, "modo serial (padrão) não sobrepõe nem em caches distintos")

local olocks = CacheLock.new()
local o = Pipeline.new(4, 3, olocks, true)
for _, id in ipairs({"n1", "n2", "n3"}) do o:add(entry(id), "/cache/neogeo", true) end
o:add(entry("p1"), "/cache/psp", false); o:add(entry("p2"), "/cache/psp", false); o:seal()
step(o, "generate", "n1", "consumidor inicia o lote NEOGEO")
step(o, "fetch", "p1", "produtor PSP sobrepõe a geração NEOGEO")
step(o, nil, nil, "no máximo um produtor e um consumidor, mesmo após stdout do produtor")
assert(not olocks:acquire("/cache/neogeo", outsider) and not olocks:acquire("/cache/psp", outsider),
    "cada processo ativo detém o próprio cache")
assert(not o:complete("generate", "p1", "success"), "término deve corresponder à fase do item")
assert(o:complete("fetch", "p1", "success", true))
step(o, "fetch", "p2", "produtor não é bloqueado por lote longo em outro cache")
assert(o:complete("generate", "n1", "success"))
step(o, "generate", "n2", "consumidor continua o lote enquanto o produtor trabalha")
assert(o:complete("fetch", "p2", "success", true) and o:producer_finished())
assert(o:complete("generate", "n2", "success"))
step(o, "generate", "n3", "lote em andamento termina antes de outro cache")
assert(o:complete("generate", "n3", "success"))
step(o, "generate", "p1", "lote PSP liberado ao fim do produtor")
step(o, nil, nil, "um único consumidor")
assert(o:complete("generate", "p1", "success")); step(o, "generate", "p2", "restante do lote PSP")
assert(o:complete("generate", "p2", "success") and o:finished())
for _, item in ipairs(o.ordered) do assert(item.state == "generated") end
assert(olocks:acquire("/cache/psp", outsider) and olocks:acquire("/cache/neogeo", {}), "nenhuma posse vazada")

-- Mesmo cache com sobreposição habilitada: lotes alternam sem acesso simultâneo.
local same = Pipeline.new(4, 2, CacheLock.new(), true)
for _, id in ipairs({"c1", "c2", "c3"}) do same:add(entry(id), "/cache/psp", true) end
same:add(entry("f1"), "/cache/psp", false); same:seal()
step(same, "generate", "c1", "lote em cache inicia")
step(same, nil, nil, "fetch no mesmo cache espera o lote")
assert(same:complete("generate", "c1", "success"))
step(same, "generate", "c2", "lote continua antes do fetch no mesmo cache")
assert(same:complete("generate", "c2", "success"))
step(same, "fetch", "f1", "fim do lote cede a vez ao produtor do mesmo cache")
step(same, nil, nil, "próximo lote espera o fetch no mesmo cache")
assert(same:complete("fetch", "f1", "success", true))
step(same, "generate", "c3", "consumidor retoma após o fetch")
assert(same:complete("generate", "c3", "success"))
step(same, "generate", "f1", "item buscado é gerado")
assert(same:complete("generate", "f1", "success") and same:finished())

-- Cancelamento com dois processos ativos mantém ambas as posses até o término confirmado.
local clocks = CacheLock.new()
local co = Pipeline.new(4, 2, clocks, true)
co:add(entry("cn"), "/cache/neogeo", true); co:add(entry("cp"), "/cache/psp", false); co:seal()
phase, e = co:next({fetch = true})
assert(phase == "fetch" and e.source_path == "cp", "chamador ainda ocupado com a geração libera só o fetch")
step(co, "generate", "cn", "geração ativa junto ao fetch")
co:cancel()
assert(co:finished() and not co:next())
assert(not clocks:acquire("/cache/neogeo", outsider) and not clocks:acquire("/cache/psp", outsider),
    "cancelamento retém os dois caches")
clocks:settle(true)
assert(clocks:acquire("/cache/psp", outsider), "término confirmado libera os caches")
print("Pipeline scheduler tests passed")

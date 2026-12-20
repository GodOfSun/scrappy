local FetchBatch = require("lib.fetch_batch")
local Pipeline = require("lib.scrape_pipeline")
local Ledger = require("lib.scrape_ledger")
local Outcomes = require("lib.scrape_outcome")
local Settings = require("lib.scrape_settings")

-- Tamanho: padrão 1, limites 1-25, inválido volta ao padrão com aviso.
assert(FetchBatch.validate_size(nil) == 1 and FetchBatch.validate_size("") == 1)
assert(FetchBatch.validate_size("1") == 1 and FetchBatch.validate_size("25") == 25 and FetchBatch.validate_size(" 10 ") == 10)
for _, bad in ipairs({"0", "26", "-3", "2.5", "abc", "nan"}) do
    local size, why = FetchBatch.validate_size(bad)
    assert(size == 1 and why, "invalid size must fall back: " .. bad)
end

-- Provedores: lista explícita, nenhum por padrão, nada herdado entre provedores.
local set = FetchBatch.parse_providers("ScreenScraper, igdb ;bad")
assert(set.screenscraper and set.igdb and not set.thegamesdb and set.bad == nil and set[";bad"] == nil)
assert(next(FetchBatch.parse_providers(nil)) == nil)
local function reader(values) return function(key) return values[key] end end
local cfg, warnings = FetchBatch.load(reader({pipelineFetchBatchSize = "10", pipelineFetchBatchProviders = "igdb"}))
assert(cfg.size == 10 and #warnings == 0)
assert(FetchBatch.enabled(cfg, "igdb") and not FetchBatch.enabled(cfg, "screenscraper") and not FetchBatch.enabled(cfg, nil))
cfg = FetchBatch.load(reader({pipelineFetchBatchSize = "1", pipelineFetchBatchProviders = "igdb"}))
assert(not FetchBatch.enabled(cfg, "igdb"), "size 1 disables batching")
cfg, warnings = FetchBatch.load(reader({pipelineFetchBatchSize = "99"}))
assert(cfg.size == 1 and #warnings == 1 and next(cfg.providers) == nil)
-- Integrado às configurações do modo.
local s = Settings.load(reader({scrapePipelineMode = "consumer", pipelineFetchBatchSize = "5", pipelineFetchBatchProviders = "screenscraper"}))
assert(s.fetch_batch.size == 5 and s.fetch_batch.providers.screenscraper and s.batch == 25, "independent of publication batch")
assert(Settings.load(reader({})).fetch_batch.size == 1)

-- Nomes: só os provadamente literais e seguros entram no lote.
for _, ok in ipairs({"Plain Game.zip", "Adjacent  Spaces.zip", "O'Brien's Quest.zip", "A\xc3\xa7\xc3\xa3o.zip", "-Dash.zip",
    "Game - Part 2.zip"}) do assert(FetchBatch.name_safe(ok), ok) end
for _, bad in ipairs({"", " lead.zip", "trail.zip ", "line\nbreak.zip", "tab\t.zip", "nul\0.zip", "bell\7.zip"}) do
    assert(not FetchBatch.name_safe(bad), bad)
end

-- Posicionais literais, na ordem, com o mesmo escape do caminho individual.
assert(FetchBatch.positionals("/roms", {"a b.zip", "O'Brien.zip", "-x.zip"})
    == "'a b.zip' 'O'\\''Brien.zip' '/roms/-x.zip'")

-- Eventos por ROM depois da saída do filho.
local function requests(n)
    local list = {}
    for i = 1, n do list[i] = {run_id = "r", task_id = "inc:" .. i, source_path = "/roms/" .. i, filename = i .. ".zip",
        platform = "p", provider = "x"} end
    return list
end
local events, stop = FetchBatch.events(requests(3), {outcome = "success", attempts = 1})
assert(#events == 3 and not stop)
for i, e in ipairs(events) do
    assert(e.outcome == "success" and e.task_id == "inc:" .. i and e.source_path == "/roms/" .. i and e.batch == 3)
end
events, stop = FetchBatch.events(requests(2), {outcome = "failed", category = "rom", error = "x"})
assert(not stop and events[1].outcome == "failed" and events[1].category == "batch" and events[2].category == "batch",
    "partial/ROM failures are reconciled by the cache, never claimed")
events, stop = FetchBatch.events(requests(2), {outcome = "failed", category = "rate_limit", error = "limit"})
assert(stop and events[1].category == "rate_limit" and events[2].category == "rate_limit", "no per-ROM split for infrastructure")
for _, category in ipairs({"infrastructure", "transient"}) do
    events, stop = FetchBatch.events(requests(3), {outcome = "failed", category = category, error = "x"})
    assert(stop and #events == 3 and events[1].category == category and events[3].category == category,
        category .. " failures stop the run for every member; no automatic split or retry")
end
events, stop = FetchBatch.events(requests(2), {outcome = "cancelled", category = "cancelled"})
assert(stop and events[1].outcome == "cancelled")

-- scrape_outcome: um lote só é sucesso se todas as ROMs pedidas foram processadas.
local function run(members, processed, exit_code, skipped)
    local result = Outcomes.new("fetch")
    result.members, result.positive, result.processed, result.exit_code, result.skipped = members, true, processed, exit_code, skipped
    return Outcomes.finish(result, true, false)
end
assert(run(3, 3, 0) == "success")
assert(run(3, 2, 0) == "failed", "fewer processed than requested is not success")
assert(run(nil, 1, 0) == "success" and run(nil, 2, 0) == "failed", "single request unchanged")
assert(run(3, 3, 1) == "failed")
assert(run(3, 2, 0, true) == "skipped")
do -- filho sem status de saída: nunca sucesso
    local result = Outcomes.new("fetch")
    result.members, result.positive, result.processed = 3, true, 3
    local outcome, category = Outcomes.finish(result, false, false)
    assert(outcome == "failed" and category == "infrastructure")
end

-- Pipeline: grupos homogêneos, reserva por membro, posse do cache até o último membro.
local function entry(id) return {source_path = "/roms/" .. id, filename = id, platform = "p", refresh = false} end
local function eligible(e, first) return e.platform == first.platform and e.refresh == first.refresh and not e.filename:find("^x") end
local function build(capacity, size, names, cache_of)
    local p = Pipeline.new(capacity, 25)
    for _, name in ipairs(names) do p:add(entry(name), cache_of and cache_of(name) or "c", false) end
    p:seal()
    p:set_fetch_batch(size, eligible)
    return p
end
local function ids(p)
    local out = {}
    for _, item in ipairs(p.group.items) do out[#out + 1] = item.entry.filename end
    return table.concat(out, ",")
end

local p = build(10, 3, {"a", "b", "c", "d", "e"})
local phase, e = p:next()
assert(phase == "fetch" and e.filename == "a" and ids(p) == "a,b,c" and p:reserved() == 3)
assert(not p:next(), "one engine process: no second fetch while the group runs")
assert(p.items["/roms/d"].state == "pending" and p.items["/roms/b"].state == "fetching")

local ledger = Ledger.new("run")
for _, item in ipairs(p.ordered) do ledger:add(item.entry) end
local group = {}
for i, item in ipairs(p.group.items) do group[i] = ledger:register(item.entry, "fetch", "inc:" .. i) end
local function terminal(i, outcome, category)
    local item = p.group.items[i]
    return {kind = "terminal", run_id = "run", task_id = "inc:" .. i, source_path = item.entry.source_path,
        phase = "fetch", outcome = outcome, category = category, success = outcome == "success"}
end
local verified = {}
local function verify(entry) return verified[entry.source_path] == true end

-- Evento de outro membro nunca fecha este (identidade exata por tarefa).
local wrong = terminal(2, "success"); wrong.source_path = "/roms/a"
assert(not p:accept_terminal(ledger, wrong, verify), "source/task mismatch is rejected")
verified["/roms/a"] = true
assert(p:accept_terminal(ledger, terminal(1, "success"), verify))
assert(p.items["/roms/a"].state == "cache-ready" and p.running.fetch, "cache stays owned while members are pending")
assert(not p:accept_terminal(ledger, terminal(1, "success"), verify), "duplicate terminal event is ignored")
assert(p.locks.holders.c == p.items["/roms/a"], "lock retained (owner = first member) until the last member is resolved")
-- Membro com sucesso reivindicado mas sem cache persistido: rebaixado.
local lie = terminal(2, "success")
assert(p:accept_terminal(ledger, lie, verify) and lie.outcome == "failed" and p.items["/roms/b"].state == "failed")
-- Lote parcial: cache verificado vira pronto sem afirmar download; o resto volta ao individual uma vez.
verified["/roms/c"] = true
local partial = terminal(3, "failed", "batch")
local entry3 = p:accept_terminal(ledger, partial, verify)
assert(entry3 and partial.outcome == "success" and partial.cache_only and p.items["/roms/c"].state == "cache-ready")
assert(not p.running.fetch and not p.group, "group closed after the last member")
assert(p.locks.holders.c == nil, "cache released only after the last member")

-- Saída limpa com uma ROM sem resultado (ex.: não encontrada): as verificadas valem como download do lote,
-- a sem evidência volta ao individual (uma vez).
local u = build(10, 3, {"a", "b", "c"})
u:next()
local uledger = Ledger.new("run")
for _, item in ipairs(u.ordered) do uledger:add(item.entry) end
for i, item in ipairs(u.group.items) do uledger:register(item.entry, "fetch", "u:" .. i) end
local uverified = {["/roms/a"] = true, ["/roms/c"] = true}
local function uev(i)
    local item = u.group.items[i]
    return {kind = "terminal", run_id = "run", task_id = "u:" .. i, source_path = item.entry.source_path, phase = "fetch",
        outcome = "failed", category = "batch", success = false, exit_clean = true}
end
local ue1 = uev(1)
u:accept_terminal(uledger, ue1, function(en) return uverified[en.source_path] == true end)
assert(ue1.outcome == "success" and not ue1.cache_only, "clean exit + verified cache = fetched by this batch")
local _, uaction = u:accept_terminal(uledger, uev(2), function(en) return uverified[en.source_path] == true end)
assert(uaction == "repaired")
-- A mesma coisa com exit_clean vem de FetchBatch.events (status 0 e sem erro).
events = FetchBatch.events(requests(2), {outcome = "skipped", category = "rom", error = "ROM not found or skipped", exit_code = 0})
assert(events[1].exit_clean == true and events[1].category == "batch")
events = FetchBatch.events(requests(2), {outcome = "failed", category = "rom", exit_code = 1, error = "x"})
assert(events[1].exit_clean == nil, "nonzero exit never counts as a clean fetch")
events = FetchBatch.events(requests(2), {outcome = "failed", category = "infrastructure", error = "x", exit_code = 0})
assert(events[1].exit_clean == nil, "infrastructure is never a clean fetch")

-- Capacidade: cada membro reserva uma vaga; o grupo encolhe e nada passa do limite.
local q = build(2, 5, {"a", "b", "c", "d"})
phase, e = q:next()
assert(phase == "fetch" and ids(q) == "a,b" and q:reserved() == 2, "group shrinks to ready capacity")
local qledger = Ledger.new("run")
for _, item in ipairs(q.ordered) do qledger:add(item.entry) end
for i, item in ipairs(q.group.items) do qledger:register(item.entry, "fetch", "q:" .. i) end
local ok_all = function() return true end
for i, item in ipairs(q.group.items) do
    assert(q:accept_terminal(qledger, {kind = "terminal", run_id = "run", task_id = "q:" .. i,
        source_path = item.entry.source_path, phase = "fetch", outcome = "success", success = true}, ok_all))
end
assert(#q.ready == 2 and not q.group)
phase = q:next()
assert(phase == "generate", "full ready queue drains before another fetch group")

-- Nomes/refresh/cache incompatíveis não se misturam; o resto fica pendente.
local m = build(10, 5, {"a", "b", "xunsafe", "c", "d"}, function(name) return name == "d" and "other" or "c" end)
phase = m:next()
assert(phase == "fetch" and ids(m) == "a,b", "stops at the first same-cache ineligible name (contiguous)")
local r = Pipeline.new(10, 25)
local ra, rb = entry("a"), entry("b"); rb.refresh = true
r:add(ra, "c", false); r:add(rb, "c", false); r:seal(); r:set_fetch_batch(5, eligible)
r:next(); assert(ids(r) == "a", "incompatible refresh is never grouped")

-- Tamanho 1 (padrão) e sem predicado: caminho individual inalterado.
local d = Pipeline.new(10, 25)
for _, name in ipairs({"a", "b"}) do d:add(entry(name), "c", false) end
d:seal()
d:next(); assert(ids(d) == "a" and d:reserved() == 1)
local d2 = Pipeline.new(10, 25)
for _, name in ipairs({"a", "b"}) do d2:add(entry(name), "c", false) end
d2:seal(); d2:set_fetch_batch(5, nil)
d2:next(); assert(ids(d2) == "a", "no eligibility predicate = individual")

-- Reparo limitado: ROM sem cache verificado volta UMA vez ao individual e não vira sucesso inventado.
local w = build(10, 3, {"a", "b"})
w:next()
local wledger = Ledger.new("run")
for _, item in ipairs(w.ordered) do wledger:add(item.entry) end
for i, item in ipairs(w.group.items) do wledger:register(item.entry, "fetch", "w:" .. i) end
local function wev(i, outcome, category)
    return {kind = "terminal", run_id = "run", task_id = "w:" .. i, source_path = w.group.items[i].entry.source_path,
        phase = "fetch", outcome = outcome, category = category, success = outcome == "success"}
end
local none = function() return false end
local got, action = w:accept_terminal(wledger, wev(1, "failed", "batch"), none)
assert(got and action == "repaired" and w.items["/roms/a"].state == "pending" and w.items["/roms/a"].individual)
assert(not w:accept_terminal(wledger, wev(1, "failed", "batch"), none), "stale/duplicate event after repair is ignored")
got, action = w:accept_terminal(wledger, wev(2, "failed", "batch"), none)
assert(action == "repaired" and not w.group and not w.running.fetch)
phase, e = w:next()
assert(phase == "fetch" and e.filename == "a" and ids(w) == "a", "repair runs individually, one ROM at a time")
wledger:register(e, "fetch", "w:r1")
local again = {kind = "terminal", run_id = "run", task_id = "w:r1", source_path = "/roms/a", phase = "fetch", outcome = "failed",
    category = "batch", success = false}
got, action = w:accept_terminal(wledger, again, none)
assert(got and not action and again.category == "rom" and w.items["/roms/a"].state == "failed", "second failure is final")

-- Cancelamento com o grupo ativo: nada fica elegível nem reservado; a posse do cache fica com quem cancela.
local c = build(10, 3, {"a", "b", "c"})
c:next()
local held = c.locks.holders.c
c:cancel("cancelled")
assert(not c.group and c:reserved() == 0 and c.locks.holders.c == held, "cache stays owned until confirmed exit")
for _, item in ipairs(c.ordered) do assert(item.state == "cancelled") end

-- Predicado real do produto: plataforma, pasta física, refresh, provedor habilitado e nome seguro.
local settings = FetchBatch.load(reader({pipelineFetchBatchSize = "5", pipelineFetchBatchProviders = "screenscraper"}))
local providers = {p = "screenscraper", q = "igdb"}
local compatible = FetchBatch.compatible(settings, function(platform) return providers[platform] end)
local function rom(over)
    local base = {filename = "a.zip", platform = "p", platform_path = "/roms/P", input_folder = "P", refresh = false}
    for k, v in pairs(over or {}) do base[k] = v end
    return base
end
assert(compatible(rom({filename = "b.zip"}), rom()), "same provider/source/refresh batches")
assert(not compatible(rom({platform_path = "/other/P"}), rom()), "different physical source directory")
assert(not compatible(rom({input_folder = "Q"}), rom()), "different input folder")
assert(not compatible(rom({refresh = true}), rom()), "different refresh")
assert(not compatible(rom({filename = " b.zip"}), rom()), "unsafe name stays individual")
assert(not compatible(rom({platform = "q"}), rom({platform = "q"})), "provider not enabled (igdb) stays individual")
assert(not compatible(rom(), rom({platform = "q"})), "mixed platform")
-- Trabalho já em cache (offline) nunca entra num grupo de rede.
local o = Pipeline.new(10, 25)
o:add(entry("cached"), "c", true); o:add(entry("n1"), "c", false); o:add(entry("n2"), "c", false); o:seal()
o:set_fetch_batch(5, function() return true end)
local ph, first = o:next()
assert(ph == "generate" and first.filename == "cached", "verified cached work is admitted without the network")
o:complete(ph, first.source_path, "success")
ph = o:next()
assert(ph == "fetch" and ids(o) == "n1,n2")

print("test_fetch_batch: OK")

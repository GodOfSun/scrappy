-- Estresse determinístico do pool de produtores: 15.000 itens lógicos, sem rede,
-- intercalações pseudoaleatórias (semente fixa), capacidades variadas, manifests
-- únicos e em grupo, falhas de membro e de filho. Em cada transição afirma os limites;
-- no fim, nenhum identificador perdido ou contado duas vezes.
local Pipeline = require("lib.scrape_pipeline")
local CacheLock = require("lib.cache_lock")
local Ledger = require("lib.scrape_ledger")

local TOTAL = 15000

local function rng(seed)
    local s = seed
    return function(n)
        s = (s * 1103515245 + 12345) % 2147483648
        return (math.floor(s / 65536) % n) + 1
    end
end

local function run(seed, capacity, fetch_size, producers, target, routed)
    local rand = rng(seed)
    local locks = CacheLock.new()
    local p = Pipeline.new(capacity, target, locks, true)
    p:set_producers(producers, routed and {provider_caps = {}, provider = function(e) return e.provider end})
    p:set_fetch_batch(fetch_size, function(e) return not e.filename:find("^x") end)
    local ledger = Ledger.new("stress")
    -- Plataformas em blocos contíguos (ordem do plano), tamanhos variados e alguns itens já em cache.
    local caches, index = {}, 0
    while index < TOTAL do
        local size = math.min(TOTAL - index, 200 + rand(1800))
        local provider = #caches % 2 == 0 and "screenscraper" or "thegamesdb"
        caches[#caches + 1] = {key = "/cache/p" .. (#caches + 1), from = index + 1, to = index + size,
            provider = routed and provider or nil}
        index = index + size
    end
    local verified = {}
    local entries = {}
    for _, c in ipairs(caches) do
        for i = c.from, c.to do
            -- Nomes variados (o LuaJIT do aparelho degrada com nomes que só diferem no fim).
            local id = string.format("%s%05d-%d", rand(10) == 1 and "x" or "g", rand(99999), i)
            local e = {source_path = "/roms/" .. id, filename = id, platform = c.key, platform_path = "/roms",
                input_folder = "/roms", provider = c.provider}
            ledger:add(e)
            local cached = rand(10) == 1
            p:add(e, c.key, cached)
            entries[#entries + 1] = e
            if cached then verified[e.source_path] = true end
        end
    end
    p:seal()
    assert(#entries == TOTAL)

    local claims, generating, publishing = {}, nil, 0
    local publish_limit = capacity + 2
    local seq, transitions, peak_active, peak_ready, peak_reserved = 0, 0, 0, 0, 0
    local repaired, failed_children, group_claims, single_claims = 0, 0, 0, 0
    local resolved = {}
    local function verify(e) return verified[e.source_path] == true end

    local function check_light()
        transitions = transitions + 1
        local reserved = p:reserved()
        assert(#p.ready + reserved <= capacity, "ready + reservadas excede a capacidade")
        local active = p:fetch_count()
        assert(active <= producers, "mais claims que produtores")
        local holders, n = locks.holders, 0
        for _ in pairs(holders) do n = n + 1 end
        assert(n == active + (generating and 1 or 0), "posses não batem com claims + geração")
        local provider_claims = {}
        for _, g in pairs(p.groups) do
            assert(holders[g.owner.cache] == g.owner, "claim sem o lock do cache")
            if routed then
                assert(not provider_claims[g.provider], "limite de um fetch por provedor excedido")
                provider_claims[g.provider] = true
                for _, item in ipairs(g.items) do assert(item.entry.provider == g.provider) end
            end
        end
        if generating then assert(holders[generating.item.cache] == generating.item) end
        assert(publishing <= publish_limit, "um publicador: fila acima do limite")
        peak_active = math.max(peak_active, active)
        peak_ready = math.max(peak_ready, #p.ready)
        peak_reserved = math.max(peak_reserved, reserved)
    end
    local function check_full()
        local states, fetching = {}, 0
        for _, item in ipairs(p.ordered) do
            states[item.state] = (states[item.state] or 0) + 1
            if item.state == "fetching" then
                fetching = fetching + 1
                assert(item.group and p.groups[item.group.slot] == item.group, "membro fora de claim ativo")
            end
        end
        local members = 0
        for _, g in pairs(p.groups) do members = members + g.open end
        assert(members == fetching and members == p:reserved(), "reservas != membros pendentes")
        assert((states["cache-ready"] or 0) == #p.ready, string.format("fila de prontos inconsistente: estado=%s fila=%d",
            tostring(states["cache-ready"]), #p.ready))
        local total = 0
        for _, n in pairs(states) do total = total + n end
        assert(total == TOTAL, "itens perdidos ou duplicados")
    end

    local function resolve(entry, outcome)
        assert(not resolved[entry.source_path], "ROM resolvida duas vezes: " .. entry.source_path)
        resolved[entry.source_path] = outcome
    end

    local function launch_fetch()
        local phase, _, slot = p:next({fetch = true})
        if phase ~= "fetch" then return false end
        local group = p.groups[slot]
        seq = seq + 1
        local claim = {group = group, slot = slot, open = {}}
        for i, item in ipairs(group.items) do
            local id = "f" .. seq .. ":" .. i
            ledger:register(item.entry, "fetch", id)
            claim.open[#claim.open + 1] = {entry = item.entry, id = id}
            -- Fetch bem-sucedido grava no cache persistido; as demais saídas são sorteadas no término.
        end
        if #group.items > 1 then group_claims = group_claims + 1 else single_claims = single_claims + 1 end
        claims[#claims + 1] = claim
        return true
    end

    local function finish_member(claim, k)
        local m = table.remove(claim.open, k)
        local roll = rand(100)
        local ev = {kind = "terminal", run_id = "stress", task_id = m.id, source_path = m.entry.source_path,
            phase = "fetch", worker = claim.slot, claim = claim.group.attempt, provider = claim.group.provider}
        if roll <= 70 then
            ev.outcome, ev.success = "success", true
            verified[m.entry.source_path] = true
        elseif roll <= 76 then
            ev.outcome, ev.success = "success", true      -- sucesso sem cache persistido
        elseif roll <= 84 then
            ev.outcome, ev.success, ev.category = "failed", false, "rom"
        elseif roll <= 92 then
            ev.outcome, ev.success, ev.category = "failed", false, "batch"
            verified[m.entry.source_path] = rand(2) == 1    -- cache às vezes presente, às vezes não
            ev.exit_clean = rand(2) == 1
        else
            ev.outcome, ev.success, ev.category = "failed", false, "rom"
            failed_children = failed_children + 1
        end
        local entry, action = p:accept_terminal(ledger, ev, verify)
        assert(entry == m.entry, "terminal correlacionado rejeitado")
        if action == "repaired" then
            repaired = repaired + 1
        elseif ev.outcome ~= "success" or not verified[m.entry.source_path] then
            if m.entry.outcome then resolve(m.entry, m.entry.outcome) end
        end
        if #claim.open == 0 then
            for i, c in ipairs(claims) do if c == claim then table.remove(claims, i); break end end
        end
    end

    local function step_generation()
        if generating then
            local item = generating
            local ev = {kind = "terminal", run_id = "stress", task_id = item.task_id,
                source_path = item.entry.source_path, phase = "generate",
                outcome = rand(20) == 1 and "failed" or "success"}
            ev.success = ev.outcome == "success"
            ev.category = ev.success and nil or "rom"
            assert(p:accept_terminal(ledger, ev, verify) == item.entry)
            resolve(item.entry, ev.outcome)
            if ev.success then publishing = publishing + 1 end
            generating = nil
            return true
        end
        if publishing >= publish_limit - 1 then return false end   -- contrapressão do publicador
        local phase, e = p:next({generate = true})
        if phase ~= "generate" then return false end
        seq = seq + 1
        local task = "g" .. seq
        ledger:register(e, "generate", task)
        generating = {entry = e, item = p.running.generate, task_id = task}
        return true
    end

    local start, guard = os.clock(), 0
    while not p:finished() do
        guard = guard + 1
        assert(guard < TOTAL * 40, "sem progresso (impasse?) seed=" .. seed .. " cap=" .. capacity)
        local pick = rand(10)
        local progressed = false
        if pick <= 3 then
            progressed = launch_fetch()
        elseif pick <= 7 and #claims > 0 then
            local claim = claims[rand(#claims)]
            finish_member(claim, rand(#claim.open))
            progressed = true
        elseif pick <= 9 then
            progressed = step_generation()
        elseif publishing > 0 then
            publishing = publishing - 1     -- o publicador confirma uma cópia
            progressed = true
        end
        if not progressed then
            -- Nunca fica parado: tenta qualquer ação disponível, na ordem.
            progressed = (#claims > 0 and (function()
                local claim = claims[rand(#claims)]
                finish_member(claim, rand(#claim.open))
                return true
            end)()) or step_generation() or launch_fetch() or (publishing > 0 and (function()
                publishing = publishing - 1
                return true
            end)())
        end
        check_light()
        if transitions % 997 == 0 then check_full() end
    end
    check_full()
    -- Contabilidade final: cada identidade resolvida exatamente uma vez.
    local counts = ledger:summary()
    assert(counts.total == TOTAL and counts.pending == 0, "ROMs sem resultado")
    assert(counts.success + counts.failed + counts.skipped + counts.cancelled == TOTAL)
    local n_resolved = 0
    for _, e in ipairs(entries) do
        assert(e.outcome, "ROM sem resultado: " .. e.source_path)
        if resolved[e.source_path] then n_resolved = n_resolved + 1 end
    end
    for _, item in ipairs(p.ordered) do assert(item.done and not item.group) end
    assert(next(locks.holders) == nil and p:fetch_count() == 0 and p:reserved() == 0 and #p.ready == 0,
        "posses ou reservas vazadas")
    assert(peak_active <= producers)
    return {seed = seed, capacity = capacity, fetch = fetch_size, producers = producers, seconds = os.clock() - start,
        transitions = transitions, peak_active = peak_active, peak_ready = peak_ready, peak_reserved = peak_reserved,
        group_claims = group_claims, single_claims = single_claims, repaired = repaired, success = counts.success,
        failed = counts.failed, kb = collectgarbage("count")}
end

local configs = {
    {seed = 1, capacity = 50, fetch = 1, producers = 2, target = 25},
    {seed = 2, capacity = 50, fetch = 8, producers = 2, target = 10},
    {seed = 3, capacity = 5, fetch = 4, producers = 2, target = 3},
    {seed = 4, capacity = 1, fetch = 3, producers = 2, target = 1},
    {seed = 5, capacity = 50, fetch = 6, producers = 1, target = 25},
    {seed = 6, capacity = 50, fetch = 5, producers = 2, target = 25, routed = true},
}
collectgarbage("collect")
local base_kb = collectgarbage("count")
for _, c in ipairs(configs) do
    local r = run(c.seed, c.capacity, c.fetch, c.producers, c.target, c.routed)
    print(string.format("stress seed=%d cap=%d fetch=%d producers=%d: %d itens, %d transições, %.1f s, " ..
        "pico claims=%d prontos=%d reservas=%d, lotes=%d únicos=%d reparos=%d, ok=%d falhas=%d, heap %.0f KB",
        r.seed, r.capacity, r.fetch, r.producers, TOTAL, r.transitions, r.seconds, r.peak_active, r.peak_ready,
        r.peak_reserved, r.group_claims, r.single_claims, r.repaired, r.success, r.failed, r.kb))
end
collectgarbage("collect")
print(string.format("stress heap após as execuções: %.0f KB (antes: %.0f KB)", collectgarbage("count"), base_kb))
print("test_parallel_stress: OK")

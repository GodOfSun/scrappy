-- Pool de produtores (add-parallel-scrape-producers): admissão, exclusão de cache,
-- reservas por ROM, correlação de claims e cancelamento, sem rede nem motor.
local Pipeline = require("lib.scrape_pipeline")
local CacheLock = require("lib.cache_lock")
local Ledger = require("lib.scrape_ledger")

local outsider = {}

local function entry(id)
    return {source_path = "/roms/" .. id, filename = id, platform = "p", platform_path = "/roms",
        input_folder = "/roms"}
end

-- Harness mínimo: ledger + eventos terminais como o escalonador real os produz.
local function harness(capacity, target, producers, opts)
    local locks = CacheLock.new()
    local p = Pipeline.new(capacity, target, locks, true)
    p:set_producers(producers or 2, opts)
    local ledger = Ledger.new("run")
    local h = {p = p, ledger = ledger, locks = locks, seq = 0}
    function h.add(id, cache, cached)
        local e = entry(id)
        ledger:add(e)
        p:add(e, cache, cached)
        return e
    end
    -- Lança um fetch e registra os membros como main.lua (task_id por membro).
    function h.fetch(allow)
        local phase, _, slot = p:next(allow or {fetch = true})
        if phase ~= "fetch" then return nil end
        local group = p.groups[slot]
        h.seq = h.seq + 1
        local claim = {group = group, slot = slot, tasks = {}}
        for i, item in ipairs(group.items) do
            local id = "inc" .. h.seq .. ":" .. i
            ledger:register(item.entry, "fetch", id)
            claim.tasks[item.entry.source_path] = id
        end
        return claim
    end
    function h.event(claim, entry_, outcome, extra)
        local ev = {kind = "terminal", run_id = "run", task_id = claim.tasks[entry_.source_path],
            source_path = entry_.source_path, phase = "fetch", outcome = outcome,
            success = outcome == "success", worker = claim.slot, claim = claim.group.attempt}
        for k, v in pairs(extra or {}) do ev[k] = v end
        return ev
    end
    function h.finish(claim, entry_, outcome, verified)
        return p:accept_terminal(ledger, h.event(claim, entry_, outcome or "success"),
            function() return verified ~= false end)
    end
    function h.generate()
        local phase, e = p:next({generate = true})
        if phase ~= "generate" then return nil end
        h.seq = h.seq + 1
        ledger:register(e, "generate", "gen" .. h.seq)
        return e, "gen" .. h.seq
    end
    function h.done_generate(e, id)
        local ev = {kind = "terminal", run_id = "run", task_id = id, source_path = e.source_path,
            phase = "generate", outcome = "success", success = true}
        return p:accept_terminal(ledger, ev, function() return true end)
    end
    return h
end

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function bounded(h)
    assert(#h.p.ready + h.p:reserved() <= h.p.capacity, "ready + reservadas excede a capacidade")
    assert(h.p:fetch_count() <= h.p.producers, "mais claims que produtores")
end

-- 1. Caches distintos: dois produtores sobrepõem em ordem do plano; um terceiro espera.
do
    local h = harness(10, 5, 2)
    h.add("a1", "/cache/A"); h.add("a2", "/cache/A")
    h.add("b1", "/cache/B"); h.add("b2", "/cache/B")
    h.add("c1", "/cache/C")
    h.p:seal()
    local c1 = assert(h.fetch(), "primeiro produtor")
    local c2 = assert(h.fetch(), "segundo produtor sobrepõe em outro cache")
    assert(c1.slot == 1 and c2.slot == 2 and c1.group.owner.entry.filename == "a1"
        and c2.group.owner.entry.filename == "b1", "admissão determinística em ordem do plano")
    assert(not h.fetch(), "no máximo dois produtores")
    assert(h.p:fetch_count() == 2 and count(h.locks.holders) == 2 and h.p:reserved() == 2)
    assert(h.p.group == c1.group and h.p.running.fetch == c1.group.owner, "visão primária = slot 1")
    assert(#h.p:active_fetches() == 2)
    -- Terminal fora de ordem: o segundo termina primeiro e só a sua ROM fica pronta.
    assert(h.finish(c2, c2.group.owner.entry) and h.p.items["/roms/b1"].state == "cache-ready")
    assert(h.p.items["/roms/a1"].state == "fetching" and h.p:fetch_count() == 1, "claim 1 segue ativo")
    assert(not h.locks:acquire("/cache/A", outsider), "cache A segue com o produtor 1")
    assert(h.locks:acquire("/cache/B", outsider) and h.locks:release("/cache/B", outsider))
    -- O slot 2 voltou: o próximo candidato elegível em ordem é a2? (cache A ocupado) -> pula para b2.
    local c3 = assert(h.fetch(), "slot livre admite o próximo elegível")
    assert(c3.slot == 2 and c3.group.owner.entry.filename == "b2", "cache A ocupado é pulado")
    assert(h.finish(c1, c1.group.owner.entry) and h.finish(c3, c3.group.owner.entry))
    bounded(h)
    local c4 = assert(h.fetch()); assert(c4.group.owner.entry.filename == "a2" and c4.slot == 1)
    local c5 = assert(h.fetch()); assert(c5.group.owner.entry.filename == "c1")
    assert(h.finish(c4, c4.group.owner.entry) and h.finish(c5, c5.group.owner.entry))
    assert(h.p:producer_finished() and count(h.locks.holders) == 0, "nenhuma posse vazada")
end

-- 2. Carga de um único cache continua serial mesmo com dois produtores.
do
    local h = harness(10, 5, 2)
    for i = 1, 4 do h.add("s" .. i, "/cache/S") end
    h.p:seal()
    local c = assert(h.fetch())
    assert(not h.fetch(), "mesmo cache: segundo produtor não entra")
    assert(h.finish(c, c.group.owner.entry))
    local d = assert(h.fetch()); assert(d.group.owner.entry.filename == "s2")
    assert(not h.fetch())
end

-- 3. Alias de cache (symlink) e chave global.
do
    local real = function(path) return (path:gsub("^/mnt/alias", "/mnt/real")) end
    local k1 = CacheLock.resolve({platform = "psp", cache = "/mnt/alias/psp", realpath = real})
    local k2 = CacheLock.resolve({platform = "psp", cache = "/mnt/real/psp", realpath = real})
    local k3 = CacheLock.resolve({platform = "snes", cache = "/mnt/real/snes", realpath = real})
    assert(k1 == k2 and k1 ~= k3, "alias resolve para a mesma chave física")
    local h = harness(10, 5, 2)
    h.add("x1", k1); h.add("x2", k2); h.add("y1", k3)
    h.p:seal()
    local c = assert(h.fetch()); assert(c.group.owner.entry.filename == "x1")
    local d = assert(h.fetch()); assert(d.group.owner.entry.filename == "y1", "alias de x1 é pulado")
    -- Chave global: conflita com tudo, nos dois sentidos.
    local g = harness(10, 5, 2)
    g.add("g1", CacheLock.GLOBAL); g.add("n1", "/cache/N")
    g.p:seal()
    local gc = assert(g.fetch()); assert(gc.group.owner.entry.filename == "g1")
    assert(not g.fetch(), "chave global ativa serializa tudo")
    assert(g.finish(gc, gc.group.owner.entry))
    local g2 = harness(10, 5, 2)
    g2.add("n1", "/cache/N"); g2.add("g1", CacheLock.GLOBAL)
    g2.p:seal()
    local nc = assert(g2.fetch())
    assert(not g2.fetch(), "chave global espera os caches ativos")
    assert(g2.finish(nc, nc.group.owner.entry))
    assert(g2.fetch().group.owner.entry.filename == "g1")
end

-- 4. Candidato mais antigo bloqueado: o seguinte avança e o bloqueado volta primeiro.
do
    local h = harness(10, 5, 2)
    h.add("a1", "/cache/A"); h.add("a2", "/cache/A"); h.add("b1", "/cache/B"); h.add("b2", "/cache/B")
    h.p:seal()
    assert(h.locks:acquire("/cache/A", outsider))
    local c = assert(h.fetch(), "cache A bloqueado por outro dono; B avança")
    assert(c.group.owner.entry.filename == "b1" and c.slot == 1)
    assert(not h.fetch(), "b2 não entra (b1 detém B) e a1/a2 seguem bloqueados")
    assert(h.locks:release("/cache/A", outsider))
    local d = assert(h.fetch()); assert(d.group.owner.entry.filename == "a1", "A volta a ser o primeiro elegível")
    assert(h.finish(c, c.group.owner.entry) and h.finish(d, d.group.owner.entry))
    local e = assert(h.fetch()); assert(e.group.owner.entry.filename == "a2", "ordem do plano preservada")
    -- Produtor único mantém a espera na cabeça da fila (comportamento anterior).
    local s = harness(10, 5, 1)
    s.add("a1", "/cache/A"); s.add("b1", "/cache/B"); s.p:seal()
    assert(s.locks:acquire("/cache/A", outsider))
    assert(not s.fetch(), "1 produtor: cabeça bloqueada mantém a espera")
end

-- 4b. Varredura limitada: milhares de pendentes de um cache ocupado não bloqueiam nem custam sem limite.
do
    local h = harness(10, 5, 2)
    local old = Pipeline.SCAN_LIMIT
    Pipeline.SCAN_LIMIT = 50
    for i = 1, 60 do h.add(string.format("a%03d", i), "/cache/A") end
    h.add("b1", "/cache/B")
    h.p:seal()
    assert(h.locks:acquire("/cache/A", outsider))
    assert(not h.fetch(), "além do limite de varredura nada é admitido nesta chamada (sem erro)")
    Pipeline.SCAN_LIMIT = 100
    assert(h.fetch().group.owner.entry.filename == "b1")
    Pipeline.SCAN_LIMIT = old
end

-- 5. Autorização de provedor: o segundo produtor exige todos os fetches ativos autorizados.
do
    local function authorized(e) return e.filename:sub(1, 1) ~= "u" end
    local h = harness(10, 5, 2, {authorized = authorized})
    h.add("u1", "/cache/U"); h.add("a1", "/cache/A"); h.add("a2", "/cache/B")
    h.p:seal()
    local c = assert(h.fetch()); assert(c.group.owner.entry.filename == "u1")
    assert(not h.fetch(), "primeiro fetch não autorizado: nenhum outro em paralelo")
    assert(h.finish(c, c.group.owner.entry))
    local d = assert(h.fetch()); assert(d.group.owner.entry.filename == "a1")
    assert(h.fetch().group.owner.entry.filename == "a2", "dois autorizados sobrepõem")
    local h2 = harness(10, 5, 2, {authorized = authorized})
    h2.add("a1", "/cache/A"); h2.add("u1", "/cache/U"); h2.p:seal()
    assert(h2.fetch())
    assert(not h2.fetch(), "candidato não autorizado não corre em paralelo")
end

-- 6. Sem overlap ou com contagem 1, só um engine por vez.
do
    local serial = Pipeline.new(10, 5, CacheLock.new(), false)
    serial:set_producers(2)
    assert(serial.producers == 1, "sem overlap o pool é 1")
    local one = harness(10, 5, 1)
    one.add("a1", "/cache/A"); one.add("b1", "/cache/B"); one.p:seal()
    assert(one.fetch() and not one.fetch(), "1 produtor com overlap: um fetch por vez")
    assert(not pcall(Pipeline.set_producers, one.p, 3), "limite de dois")
end

-- 7. Reservas por ROM entre manifests (lote 3 e capacidade 4).
do
    local h = harness(4, 4, 2)
    local function eligible() return true end
    h.p:set_fetch_batch(3, eligible)
    for i = 1, 5 do h.add("a" .. i, "/cache/A") end
    for i = 1, 5 do h.add("b" .. i, "/cache/B") end
    h.p:seal()
    local c1 = assert(h.fetch())
    assert(#c1.group.items == 3 and h.p:reserved() == 3)
    local c2 = assert(h.fetch())
    assert(#c2.group.items == 1 and h.p:reserved() == 4, "o segundo lote encolhe à vaga restante")
    assert(c2.group.owner.entry.filename == "b1")
    assert(not h.fetch(), "ready + reservadas cheio: admissão espera")
    bounded(h)
    -- Sem duplicidade de claim: cada ROM pertence a um único grupo.
    local seen = {}
    for _, g in ipairs(h.p:active_fetches()) do
        for _, item in ipairs(g.items) do assert(not seen[item], "ROM em dois claims"); seen[item] = true end
    end
    -- Sucesso fora de ordem, falha e cache ausente em um único lote.
    local a1, a2, a3 = c1.group.items[1].entry, c1.group.items[2].entry, c1.group.items[3].entry
    assert(h.finish(c1, a3) and h.p.items[a3.source_path].state == "cache-ready")
    bounded(h)
    assert(h.p:fetch_count() == 2, "o claim só fecha com o último membro")
    assert(not h.locks:acquire("/cache/A", outsider))
    assert(h.finish(c1, a1, "failed") and h.p.items[a1.source_path].state == "failed")
    bounded(h)
    assert(not h.locks:acquire("/cache/A", outsider), "um membro pendente mantém o cache")
    assert(h.finish(c1, a2, "success", false) and h.p.items[a2.source_path].state == "failed",
        "sucesso sem cache verificado vira falha")
    assert(h.p:fetch_count() == 1 and h.locks:acquire("/cache/A", outsider) and h.locks:release("/cache/A", outsider))
    assert(h.finish(c2, c2.group.owner.entry))
    bounded(h)
    assert(#h.p.ready == 2 and h.p:reserved() == 0)
    -- Capacidade ainda cheia de prontos? 2 prontos: dois restantes cabem.
    local c3 = assert(h.fetch()); assert(#c3.group.items == 2, "lote encolhe ao orçamento restante")
    bounded(h)
end

-- 7b. Falha parcial (category batch) reconcilia por membro e devolve uma vez ao caminho individual.
do
    local h = harness(6, 6, 2)
    h.p:set_fetch_batch(3, function() return true end)
    h.add("a1", "/cache/A"); h.add("a2", "/cache/A"); h.add("b1", "/cache/B")
    h.p:seal()
    local c = assert(h.fetch()); assert(#c.group.items == 3 or #c.group.items == 2)
    local first, second = c.group.items[1].entry, c.group.items[2].entry
    local present = {[first.source_path] = true}
    local function verify(e) return present[e.source_path] == true end
    local ev = h.event(c, first, "failed", {category = "batch", exit_clean = true})
    assert(h.p:accept_terminal(h.ledger, ev, verify) == first, "membro com cache persistido conta")
    ev = h.event(c, second, "failed", {category = "batch"})
    local entry_, action = h.p:accept_terminal(h.ledger, ev, verify)
    assert(entry_ == second and action == "repaired" and h.p.items[second.source_path].state == "pending")
    assert(h.p.items[second.source_path].individual)
    assert(h.p:reserved() == 0 or #c.group.items == 3)
    bounded(h)
    if #c.group.items == 3 then
        assert(h.finish(c, c.group.items[3].entry))
    end
    assert(h.p:fetch_count() == 0, "claim fechado depois do último membro, lock liberado")
    -- O membro devolvido recebe novo claim individual (nunca em lote de novo).
    local again = assert(h.fetch())
    assert(again.group.owner.entry == second and #again.group.items == 1, "reparo individual, claim novo")
end

-- 8. Correlação: stale, duplicado, outro worker/claim ou sem identidade (multi) não mudam nada.
do
    local h = harness(10, 5, 2)
    h.add("a1", "/cache/A"); h.add("b1", "/cache/B"); h.p:seal()
    local c1 = assert(h.fetch()); local c2 = assert(h.fetch())
    local a, b = c1.group.owner.entry, c2.group.owner.entry
    local function verify() return true end
    local before = h.p:reserved()
    assert(not h.p:accept_terminal(h.ledger, h.event(c1, a, "success", {worker = 2}), verify), "worker de outro slot")
    assert(not h.p:accept_terminal(h.ledger, h.event(c1, a, "success", {claim = 99}), verify), "tentativa de outro claim")
    local anon = h.event(c1, a, "success"); anon.worker, anon.claim = nil, nil
    assert(not h.p:accept_terminal(h.ledger, anon, verify), "com vários produtores a identidade é obrigatória")
    local cross = h.event(c1, a, "success"); cross.task_id = c2.tasks[b.source_path]
    assert(not h.p:accept_terminal(h.ledger, cross, verify), "task de outro claim com a ROM errada")
    assert(h.p:reserved() == before and h.p:fetch_count() == 2 and not h.locks:acquire("/cache/A", outsider)
        and not h.locks:acquire("/cache/B", outsider), "nada mudou")
    local stale = h.event(c2, b, "success"); stale.run_id = "old"
    assert(not h.p:accept_terminal(h.ledger, stale, verify), "execução antiga")
    assert(h.p:accept_terminal(h.ledger, h.event(c2, b, "success"), verify) == b)
    assert(not h.p:accept_terminal(h.ledger, h.event(c2, b, "success"), verify), "duplicado")
    assert(h.p.items[a.source_path].state == "fetching", "o outro claim segue intacto")
    assert(h.finish(c1, a))
    assert(h.p:fetch_count() == 0 and #h.p.ready == 2)
end

-- 9. Cancelamento com dois fetches + geração: todas as posses retidas até o término confirmado.
do
    local h = harness(10, 1, 2)
    h.add("n1", "/cache/N", true); h.add("a1", "/cache/A"); h.add("b1", "/cache/B")
    h.p:seal()
    local gen = assert(h.generate(), "geração do item em cache")
    local c1 = assert(h.fetch()); local c2 = assert(h.fetch())
    assert(count(h.locks.holders) == 3)
    h.p:cancel()
    assert(h.p:finished() and not h.p:next() and h.p:fetch_count() == 0 and h.p:reserved() == 0)
    assert(count(h.locks.holders) == 3, "cancelamento retém os três caches")
    assert(not h.p:accept_terminal(h.ledger, h.event(c1, c1.group.owner.entry, "success"), function() return true end),
        "terminal tardio depois do cancelamento é ignorado")
    h.locks:settle(false)
    for _, key in ipairs({"/cache/N", "/cache/A", "/cache/B"}) do assert(not h.locks:acquire(key, outsider)) end
    local again = Pipeline.new(4, 1, h.locks, true); again:set_producers(2)
    again:add(entry("z"), "/cache/A", false); again:seal()
    assert(not again:next(), "término incerto: nenhum reuso")
    h.locks:settle(true)
    assert(again:next() == "fetch", "confirmado: cache reutilizável")
    assert(gen and c2)
end

-- 9b. Cancelamento com a fila cheia: nada novo é admitido, tudo termina como cancelado e nada vaza.
do
    local h = harness(2, 2, 2)
    h.add("n1", "/cache/N", true); h.add("n2", "/cache/N", true); h.add("a1", "/cache/A"); h.add("b1", "/cache/B")
    h.p:seal()
    local gen = assert(h.generate(), "geração admite os itens em cache (fila cheia)")
    assert(#h.p.ready == 1, "um item em geração, um pronto")
    local c = assert(h.fetch(), "a vaga restante vira a reserva do fetch")
    assert(#h.p.ready + h.p:reserved() == 2, "fila cheia")
    assert(not h.fetch(), "fila cheia: o segundo produtor espera")
    h.p:cancel("pending")
    for _, item in ipairs(h.p.ordered) do assert(item.done and item.state ~= "fetching") end
    assert(h.p:finished() and #h.p.ready == 0 and h.p:reserved() == 0)
    h.locks:settle(false)
    assert(not h.locks:acquire("/cache/A", outsider) and not h.locks:acquire("/cache/N", outsider),
        "sem confirmação nada é reutilizado")
    h.locks:settle(true)
    assert(h.locks:acquire("/cache/A", outsider) and h.locks:acquire("/cache/N", {}))
    assert(gen)
end

-- 10. Capacidade mínima sem impasse: 1 vaga, dois produtores, tudo termina.
do
    local h = harness(1, 1, 2)
    for i = 1, 6 do h.add("t" .. i, "/cache/" .. (i % 2 == 0 and "A" or "B")) end
    h.p:seal()
    local guard = 0
    while not h.p:finished() do
        guard = guard + 1
        assert(guard < 200, "impasse com capacidade 1")
        local c = h.fetch()
        if c then
            assert(h.p:fetch_count() == 1, "capacidade 1: uma reserva só")
            h.finish(c, c.group.owner.entry)
        else
            local e, id = h.generate()
            assert(e, "sem fetch possível, a geração libera a fila")
            h.done_generate(e, id)
        end
        bounded(h)
    end
    for _, item in ipairs(h.p.ordered) do assert(item.state == "generated") end
end

-- 11. Só os slots ociosos do chamador são usados.
do
    local h = harness(10, 5, 2)
    h.add("a1", "/cache/A"); h.add("b1", "/cache/B"); h.p:seal()
    local c = assert(h.fetch({fetch = {[2] = true}}))
    assert(c.slot == 2, "slot 1 ocupado no worker: usa o slot 2")
    local d = assert(h.fetch({fetch = {[1] = true, [2] = true}}))
    assert(d.slot == 1)
    assert(not h.fetch({fetch = false}))
end

print("test_parallel_producers: OK")

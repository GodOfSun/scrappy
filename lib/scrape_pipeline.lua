-- Producer/consumer coordinator. Only the coordinator admits engine work.
--
-- Topologia: N produtores (fetch, 1..2; padrão 1), um consumidor (geração) e um
-- publicador (fora daqui). Cada produtor é um "slot" que detém no máximo uma
-- reivindicação (claim) imutável: um grupo homogêneo de ROMs do mesmo cache, com
-- um único dono do lock físico até o término confirmado do filho e a
-- reconciliação de todos os membros. A fila de prontos reserva uma vaga por ROM
-- pendente de cada claim, então ready + reservadas <= capacidade sempre.
local Pipeline = {}
Pipeline.__index = Pipeline
local outcomes = require("lib.scrape_outcome")
local CacheLock = require("lib.cache_lock")

-- Candidatos pendentes examinados por admissão (varredura determinística e
-- limitada): impede que milhares de ROMs de um cache ocupado atrasem os demais.
Pipeline.SCAN_LIMIT = 1024

local function positive_integer(value, default)
    value = tonumber(value) or default
    assert(value >= 1 and value < math.huge and value == math.floor(value), "Invalid pipeline limit")
    return value
end

-- cache identifies the actual platform cache (lib.cache_lock key). locks is
-- shared with every other Scrappy engine launch and outlives this run.
-- overlap allows fetch and generation at once, only on distinct caches;
-- without it the scheduler stays serial (one engine process at a time).
function Pipeline.new(capacity, target, locks, overlap)
    return setmetatable({capacity = positive_integer(capacity, 50),
        target = positive_integer(target, 25), items = {}, ordered = {}, ready = {},
        running = {}, batch = nil, sealed = false, stopped = false, overlap = overlap == true,
        yield_cache = nil, locks = locks or CacheLock.new(), fetch_size = 1, group = nil,
        producers = 1, groups = {}, claims = 0}, Pipeline)
end

-- Pool de produtores. count só vale com overlap (senão o escalonador é serial).
-- opts.authorized(entry) -> bool: o provedor da ROM está autorizado a ter dois
-- fetches simultâneos (ausente = autorizado; o plano de configuração já filtra).
-- opts.provider(entry) fornece a rota efetiva. Quando provider_caps está
-- presente, limita os claims por rota; provedores sem limite explícito usam 1.
function Pipeline:set_producers(count, opts)
    count = positive_integer(count, 1)
    assert(count <= 2, "Producer pool is limited to two")
    self.producers = self.overlap and count or 1
    self.authorized = opts and opts.authorized
    self.provider_of = opts and opts.provider
    self.provider_caps = opts and opts.provider_caps
    self.suspended_providers = {}
end

-- Fetch em lote (opt-in). size > 1 permite um processo do motor para vários
-- itens pendentes do mesmo cache; eligible(entry, first_entry) decide, por ROM,
-- se pode acompanhar o primeiro (nome seguro, mesmo provedor/refresh).
function Pipeline:set_fetch_batch(size, eligible)
    self.fetch_size = positive_integer(size, 1)
    self.fetch_eligible = eligible
end

-- Vagas da fila de prontos já reservadas pelos membros dos fetches em andamento.
function Pipeline:reserved()
    local total = 0
    for _, group in pairs(self.groups) do total = total + group.open end
    return total
end

-- Visão do slot de menor número (compatibilidade com o produtor único): o
-- grupo e o item dono do fetch mais antigo. Com dois produtores, use groups.
local function sync_primary(self)
    local first
    for slot = 1, self.producers do
        if self.groups[slot] then first = self.groups[slot]; break end
    end
    self.group, self.running.fetch = first, first and first.owner or nil
end

-- Reivindicações ativas, em ordem de slot (UI e diagnóstico).
function Pipeline:active_fetches()
    local list = {}
    for slot = 1, self.producers do
        if self.groups[slot] then list[#list + 1] = self.groups[slot] end
    end
    return list
end

function Pipeline:fetch_count()
    local n = 0
    for _ in pairs(self.groups) do n = n + 1 end
    return n
end

local function busy(self)
    return self.running.generate ~= nil or next(self.groups) ~= nil
end

function Pipeline:add(entry, cache, cached)
    assert(not self.sealed and not self.items[entry.source_path], "Duplicate or late pipeline entry")
    local item = {entry = entry, cache = assert(cache), cached = cached == true, state = "pending"}
    self.items[entry.source_path] = item
    self.ordered[#self.ordered + 1] = item
    if entry.outcome then item.state, item.done = entry.outcome, true end
    return item
end

function Pipeline:seal() self.sealed = true end

local function provider_blocked(self, item)
    return self.provider_caps and self.suspended_providers[self.provider_of(item.entry)] ~= nil
end

function Pipeline:suspend_provider(provider, reason)
    if not self.provider_caps or not provider or self.suspended_providers[provider] then return false end
    self.suspended_providers[provider] = reason
    return true
end

function Pipeline:provider_stop_reason()
    if not self.suspended_providers or next(self.suspended_providers) == nil or busy(self)
        or #self.ready > 0 or not self:producer_finished() then return nil end
    local reasons = {}
    for provider, reason in pairs(self.suspended_providers) do reasons[#reasons + 1] = provider .. ": " .. reason end
    table.sort(reasons)
    return "Fetch paused. Resume after resolving " .. table.concat(reasons, "; ")
end

function Pipeline:provider_status()
    if not self.provider_caps then return nil end
    local active = {}
    for _, group in pairs(self.groups) do
        active[group.provider] = (active[group.provider] or 0) + 1
    end
    for provider in pairs(self.suspended_providers) do active[provider] = active[provider] or 0 end
    local labels = {}
    for provider, count in pairs(active) do
        local status = self.suspended_providers[provider] and "paused" or "active"
        labels[#labels + 1] = string.format("%s %d/%d %s", provider, count, self.provider_caps[provider] or 1, status)
    end
    table.sort(labels)
    return #labels > 0 and table.concat(labels, " | ") or nil
end

function Pipeline:producer_finished()
    if not self.sealed then return false end
    for _, item in ipairs(self.ordered) do
        if not item.done and (item.state == "fetching"
            or (item.state == "pending" and (item.cached or not provider_blocked(self, item)))) then return false end
    end
    return true
end

function Pipeline:finished()
    if not self.sealed or busy(self) then return false end
    for _, item in ipairs(self.ordered) do if not item.done then return false end end
    return true
end

function Pipeline:enqueue(item)
    assert(#self.ready < self.capacity, "Pipeline capacity exceeded")
    item.state = "cache-ready"
    self.ready[#self.ready + 1] = item
end

local function pending_fetch(self, cache)
    for _, item in ipairs(self.ordered) do
        if item.state == "pending" and not item.done and not item.cached and item.cache == cache
            and not provider_blocked(self, item) then return true end
    end
    return false
end

function Pipeline:select_batch()
    local counts = {}
    for _, item in ipairs(self.ready) do counts[item.cache] = (counts[item.cache] or 0) + 1 end
    local selected
    for _, item in ipairs(self.ready) do
        local eligible = counts[item.cache] >= self.target or #self.ready == self.capacity
            or self:producer_finished() or item.cached
        -- Same-cache fairness: after a batch, the producer gets its turn on
        -- that cache before another batch on it is started.
        if eligible and self.overlap and item.cache == self.yield_cache and #self.ready < self.capacity
            and pending_fetch(self, item.cache) then eligible = false end
        if eligible then selected = item.cache; break end
    end
    if not selected then return end
    self.batch = {}
    for _, item in ipairs(self.ready) do
        if item.cache == selected and #self.batch < self.target then self.batch[#self.batch + 1] = item end
    end
end

function Pipeline:next_generation()
    if not self.batch or #self.batch == 0 then
        self.batch = nil
        self:select_batch()
    end
    if not self.batch then return nil end
    -- Ownership is taken before launch; a busy cache waits for its holder.
    if not self.locks:acquire(self.batch[1].cache, self.batch[1]) then return nil end
    local item = table.remove(self.batch, 1)
    for i, ready in ipairs(self.ready) do
        if ready == item then table.remove(self.ready, i); break end
    end
    item.state = "generating"
    self.running.generate = item
    return item
end

-- Um segundo fetch simultâneo só entra se o candidato e todo fetch ativo
-- estiverem autorizados a rodar em paralelo (cota do serviço: decisão do usuário).
local function concurrent_ok(self, item, provider)
    if self.provider_caps then
        local active = 0
        for _, group in pairs(self.groups) do
            if group.provider == provider then active = active + 1 end
        end
        return active < (self.provider_caps[provider] or 1)
    end
    if not self.authorized then return true end
    if not self.authorized(item.entry) then return false end
    for _, group in pairs(self.groups) do
        if not self.authorized(group.owner.entry) then return false end
    end
    return true
end

-- Escolhe o primeiro candidato elegível na ordem do plano. Com um produtor, o
-- primeiro pendente bloqueado (lock ou lote selecionado do mesmo cache) mantém a
-- espera de sempre. Com vários, um cache ocupado é pulado: o candidato mais
-- antigo e elegível entra, e o bloqueado volta a ser o primeiro quando liberar.
function Pipeline:next_fetch(slot)
    slot = slot or 1
    local reserved = self:reserved()
    if #self.ready + reserved >= self.capacity then return nil end
    local multi = self.producers > 1
    local examined = 0
    for _, item in ipairs(self.ordered) do
        if item.state == "pending" and not item.done and not provider_blocked(self, item) then
            local blocked = false
            -- A selected batch keeps its cache; the producer waits for it to drain.
            if self.batch and self.batch[1] and self.batch[1].cache == item.cache then blocked = true end
            local provider = self.provider_of and self.provider_of(item.entry) or nil
            if not blocked and multi and next(self.groups) and not concurrent_ok(self, item, provider) then blocked = true end
            if not self.provider_caps or not blocked then
                examined = examined + 1
                if multi and examined > Pipeline.SCAN_LIMIT then return nil end
            end
            if not blocked and not self.locks:acquire(item.cache, item) then blocked = true end
            if blocked and not multi then return nil end
            if not blocked then
                if item.cache == self.yield_cache then self.yield_cache = nil end
                self.claims = self.claims + 1
                local group = {owner = item, items = {item}, open = 1, slot = slot, attempt = self.claims,
                    provider = provider}
                item.state, item.group = "fetching", group
                if self.fetch_size > 1 and self.fetch_eligible and not item.individual
                    and self.fetch_eligible(item.entry, item.entry) then
                    -- Contíguo e determinístico: só itens pendentes do mesmo cache, na ordem do plano,
                    -- cada membro reservando a própria vaga da fila de prontos (de todos os claims).
                    local room = math.min(self.fetch_size, self.capacity - #self.ready - reserved)
                    for _, other in ipairs(self.ordered) do
                        if #group.items >= room then break end
                        if other ~= item and other.state == "pending" and not other.done and not other.cached
                            and other.cache == item.cache then
                            if other.individual or not self.fetch_eligible(other.entry, item.entry)
                                or (self.provider_of and self.provider_of(other.entry) ~= provider) then break end
                            other.state, other.group = "fetching", group
                            group.items[#group.items + 1] = other
                            group.open = group.open + 1
                        end
                    end
                end
                self.groups[slot] = group
                sync_primary(self)
                return item
            end
        end
    end
end

-- Primeiro slot livre (sem claim) que o chamador também pode usar agora.
-- allow: nil (qualquer), true (qualquer) ou tabela {[slot] = true}.
function Pipeline:free_slot(allow)
    for slot = 1, self.producers do
        if not self.groups[slot] and (allow == nil or allow == true or allow[slot]) then return slot end
    end
end

-- Returns at most one launch per call; call again for the other phase.
-- allow (optional) lists the phases the caller can launch now; allow.fetch pode
-- ser booleano ou o conjunto de slots de produtor ociosos. Devolve a fase, a ROM
-- (o primeiro membro, no fetch) e, no fetch, o slot do produtor.
function Pipeline:next(allow)
    if self.stopped or not self.sealed then return nil end
    if not self.overlap and busy(self) then return nil end
    -- Admit verified cached inputs without remote traffic, up to capacity.
    for _, item in ipairs(self.ordered) do
        if #self.ready + self:reserved() >= self.capacity then break end
        if item.state == "pending" and not item.done and item.cached then self:enqueue(item) end
    end
    if not self.running.generate and (not allow or allow.generate) then
        local item = self:next_generation()
        if item then return "generate", item.entry end
        -- Serial mode waits for a selected batch rather than fetching instead.
        if not self.overlap and self.batch then return nil end
    end
    local want = allow == nil and true or allow.fetch
    local slot = want and self:free_slot(want)
    if slot then
        local item = self:next_fetch(slot)
        if item then return "fetch", item.entry, slot end
    end
end

-- Membro ativo de uma fase pelo caminho de origem (nil se não estiver ativo).
function Pipeline:member(phase, source)
    local item = self.items[source]
    if phase == "fetch" then
        if item and item.state == "fetching" and item.group then return item end
        return nil
    end
    local gen = self.running.generate
    if gen and gen.entry.source_path == source and gen.state == "generating" then return gen end
end

-- Call ONLY for a correlated terminal event after process close. Fetch success
-- must also be backed by verified usable persisted cache data. repair devolve
-- a ROM de um lote ao caminho individual (uma única vez, sem sucesso inventado).
-- O cache só é liberado quando o último membro do grupo é resolvido; resultados
-- de um claim nunca mexem no lock, na reserva ou nos membros de outro.
function Pipeline:complete(phase, source, outcome, cache_verified, repair)
    local item = self:member(phase, source)
    if not item then return false end
    if phase == "generate" then
        self.running.generate = nil
        self.locks:release(item.cache, item)
        if not (self.batch and #self.batch > 0) then self.yield_cache = item.cache end
        item.state = outcome == "success" and "generated" or outcome
        item.done = true
        return true
    end
    local group = item.group
    item.group = nil
    group.open = group.open - 1
    if repair then
        assert(not item.repaired, "Fetch repair is bounded to one attempt")
        item.state, item.individual, item.repaired = "pending", true, true
    elseif outcome == "success" and cache_verified then
        self:enqueue(item)
    else
        item.state = outcome == "success" and "failed" or outcome
        item.done = true
    end
    if group.open == 0 then
        self.groups[group.slot] = nil
        sync_primary(self)
        self.locks:release(group.owner.cache, group.owner)
    end
    return true
end

-- Accept only terminal events matching both the active engine request and
-- the run ledger. Progress messages never trigger the persisted-cache check.
-- Com vários produtores o evento também precisa trazer o worker e a tentativa
-- (claim) do grupo que o originou; com um produtor, se trouxer, têm de bater.
function Pipeline:accept_terminal(ledger, event, verify_cache)
    local task = event.task_id and ledger.tasks[event.task_id]
    local item = task and self:member(task.phase, task.entry.source_path)
    if not item or task.entry ~= item.entry
        or not outcomes.matches(event, ledger.run_id, task, task.phase) then return nil end
    if task.phase == "fetch" then
        local group = item.group
        if self.producers > 1 and (event.worker == nil or event.claim == nil) then return nil end
        if (event.worker ~= nil and event.worker ~= group.slot)
            or (event.claim ~= nil and event.claim ~= group.attempt)
            or (self.provider_caps and event.provider ~= group.provider) then return nil end
    end
    local verified, repair = false, false
    if task.phase == "fetch" and event.outcome == "success" then
        verified = verify_cache(item.entry)
        if not verified then
            event.outcome, event.success, event.category = "failed", false, "rom"
            event.error = "Fetch finished without verified persisted cache data"
        end
    elseif task.phase == "fetch" and event.outcome == "failed" and event.category == "batch" then
        -- Lote com saída parcial: a evidência é o cache persistido deste caminho.
        if verify_cache(item.entry) then
            -- Pronto no cache. Só com a saída limpa do filho vale como download deste lote (a ROM não estava
            -- no cache ao planejar); com saída suja/incerta conta apenas como cache, sem afirmar download novo.
            verified = true
            event.outcome, event.success, event.category, event.error = "success", true, nil, nil
            event.cache_only = not event.exit_clean
        elseif not item.repaired then
            repair = true
        else
            event.category, event.error = "rom", "Batch fetch left no verified cache data for this ROM"
        end
    end
    if repair then
        task.outcome = "repaired"
        self:complete("fetch", task.entry.source_path, "pending", false, true)
        return task.entry, "repaired"
    end
    local entry = ledger:accept(event)
    if entry then self:complete(task.phase, entry.source_path, event.outcome, verified) end
    return entry
end

-- The active children may still be running: their caches stay owned until the
-- caller settles the shared locks with the confirmed termination result.
function Pipeline:cancel(outcome)
    self.stopped, self.sealed = true, true
    self.running, self.batch, self.ready, self.group, self.groups = {}, nil, {}, nil, {}
    for _, item in ipairs(self.ordered) do
        if not item.done then item.state, item.done, item.group = outcome or "cancelled", true, nil end
    end
end

return Pipeline

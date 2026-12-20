-- Producer/consumer coordinator. Only the coordinator admits engine work.
local Pipeline = {}
Pipeline.__index = Pipeline
local outcomes = require("lib.scrape_outcome")
local CacheLock = require("lib.cache_lock")

local function positive_integer(value, default)
    value = tonumber(value) or default
    assert(value >= 1 and value < math.huge and value == math.floor(value), "Invalid pipeline limit")
    return value
end

-- cache identifies the actual platform cache (lib.cache_lock key). locks is
-- shared with every other Scrappy engine launch and outlives this run.
-- overlap allows one fetch and one generation at once, only on distinct caches;
-- without it the scheduler stays serial (one engine process at a time).
function Pipeline.new(capacity, target, locks, overlap)
    return setmetatable({capacity = positive_integer(capacity, 50),
        target = positive_integer(target, 25), items = {}, ordered = {}, ready = {},
        running = {}, batch = nil, sealed = false, stopped = false, overlap = overlap == true,
        yield_cache = nil, locks = locks or CacheLock.new(), fetch_size = 1, group = nil}, Pipeline)
end

-- Fetch em lote (opt-in). size > 1 permite um processo do motor para vários
-- itens pendentes do mesmo cache; eligible(entry, first_entry) decide, por ROM,
-- se pode acompanhar o primeiro (nome seguro, mesmo provedor/refresh).
function Pipeline:set_fetch_batch(size, eligible)
    self.fetch_size = positive_integer(size, 1)
    self.fetch_eligible = eligible
end

-- Vagas da fila de prontos já reservadas pelos membros do fetch em andamento.
function Pipeline:reserved()
    return self.group and self.group.open or 0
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

function Pipeline:producer_finished()
    if not self.sealed then return false end
    for _, item in ipairs(self.ordered) do
        if not item.done and (item.state == "pending" or item.state == "fetching") then return false end
    end
    return true
end

function Pipeline:finished()
    if not self.sealed or next(self.running) then return false end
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
        if item.state == "pending" and not item.done and not item.cached and item.cache == cache then return true end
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

function Pipeline:next_fetch()
    if #self.ready >= self.capacity then return nil end
    for _, item in ipairs(self.ordered) do
        if item.state == "pending" and not item.done then
            -- A selected batch keeps its cache; the producer waits for it to drain.
            if self.batch and self.batch[1] and self.batch[1].cache == item.cache then return nil end
            if not self.locks:acquire(item.cache, item) then return nil end
            if item.cache == self.yield_cache then self.yield_cache = nil end
            item.state = "fetching"
            self.running.fetch = item
            local group = {owner = item, items = {item}, open = 1}
            self.group = group
            if self.fetch_size > 1 and self.fetch_eligible and not item.individual
                and self.fetch_eligible(item.entry, item.entry) then
                -- Contíguo e determinístico: só itens pendentes do mesmo cache, na ordem do plano,
                -- cada membro reservando a própria vaga da fila de prontos.
                local room = math.min(self.fetch_size, self.capacity - #self.ready)
                for _, other in ipairs(self.ordered) do
                    if #group.items >= room then break end
                    if other ~= item and other.state == "pending" and not other.done and not other.cached
                        and other.cache == item.cache then
                        if other.individual or not self.fetch_eligible(other.entry, item.entry) then break end
                        other.state = "fetching"
                        group.items[#group.items + 1] = other
                        group.open = group.open + 1
                    end
                end
            end
            return item
        end
    end
end

-- Returns at most one launch per call; call again for the other phase.
-- allow (optional) lists the phases the caller can launch now.
function Pipeline:next(allow)
    if self.stopped or not self.sealed then return nil end
    if not self.overlap and next(self.running) then return nil end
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
    if not self.running.fetch and (not allow or allow.fetch) then
        local item = self:next_fetch()
        if item then return "fetch", item.entry end
    end
end

-- Membro ativo de uma fase pelo caminho de origem (nil se não estiver ativo).
function Pipeline:member(phase, source)
    if phase == "fetch" then
        if not self.group then return nil end
        for _, item in ipairs(self.group.items) do
            if item.entry.source_path == source and item.state == "fetching" then return item end
        end
        return nil
    end
    local item = self.running.generate
    if item and item.entry.source_path == source and item.state == "generating" then return item end
end

-- Call ONLY for a correlated terminal event after process close. Fetch success
-- must also be backed by verified usable persisted cache data. repair devolve
-- a ROM de um lote ao caminho individual (uma única vez, sem sucesso inventado).
-- O cache só é liberado quando o último membro do grupo é resolvido.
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
    local group = self.group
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
        self.running.fetch, self.group = nil, nil
        self.locks:release(group.owner.cache, group.owner)
    end
    return true
end

-- Accept only terminal events matching both the active engine request and
-- the run ledger. Progress messages never trigger the persisted-cache check.
function Pipeline:accept_terminal(ledger, event, verify_cache)
    local task = event.task_id and ledger.tasks[event.task_id]
    local item = task and self:member(task.phase, task.entry.source_path)
    if not item or task.entry ~= item.entry
        or not outcomes.matches(event, ledger.run_id, task, task.phase) then return nil end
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

-- The active child may still be running: its cache stays owned until the
-- caller settles the shared locks with the confirmed termination result.
function Pipeline:cancel(outcome)
    self.stopped, self.sealed = true, true
    self.running, self.batch, self.ready, self.group = {}, nil, {}, nil
    for _, item in ipairs(self.ordered) do
        if not item.done then item.state, item.done = outcome or "cancelled", true end
    end
end

return Pipeline

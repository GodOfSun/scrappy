-- Serial producer/consumer coordinator. Only the coordinator admits engine work.
local Pipeline = {}
Pipeline.__index = Pipeline
local outcomes = require("lib.scrape_outcome")

local function positive_integer(value, default)
    value = tonumber(value) or default
    assert(value >= 1 and value < math.huge and value == math.floor(value), "Invalid pipeline limit")
    return value
end

function Pipeline.new(capacity, target)
    return setmetatable({capacity = positive_integer(capacity, 50),
        target = positive_integer(target, 25), items = {}, ordered = {}, ready = {},
        active = nil, batch = nil, sealed = false, stopped = false}, Pipeline)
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
    if not self.sealed or self.active then return false end
    for _, item in ipairs(self.ordered) do if not item.done then return false end end
    return true
end

function Pipeline:enqueue(item)
    assert(#self.ready < self.capacity, "Pipeline capacity exceeded")
    item.state = "cache-ready"
    self.ready[#self.ready + 1] = item
end

function Pipeline:next()
    if self.active or self.stopped or not self.sealed then return nil end
    -- Admit verified cached inputs without remote traffic, up to capacity.
    for _, item in ipairs(self.ordered) do
        if #self.ready == self.capacity then break end
        if item.state == "pending" and not item.done and item.cached then self:enqueue(item) end
    end
    if not self.batch or #self.batch == 0 then
        self.batch = nil
        local counts = {}
        for _, item in ipairs(self.ready) do counts[item.cache] = (counts[item.cache] or 0) + 1 end
        local selected
        for _, item in ipairs(self.ready) do
            if counts[item.cache] >= self.target or #self.ready == self.capacity
                or self:producer_finished() or item.cached then selected = item.cache; break end
        end
        if selected then
            self.batch = {}
            for _, item in ipairs(self.ready) do
                if item.cache == selected and #self.batch < self.target then
                    self.batch[#self.batch + 1] = item
                end
            end
        end
    end
    if self.batch and #self.batch > 0 then
        local item = table.remove(self.batch, 1)
        for i, ready in ipairs(self.ready) do
            if ready == item then table.remove(self.ready, i); break end
        end
        item.state = "generating"
        self.active = item
        return "generate", item.entry
    end
    if #self.ready < self.capacity then
        for _, item in ipairs(self.ordered) do
            if item.state == "pending" and not item.done then
                item.state = "fetching"
                self.active = item
                return "fetch", item.entry
            end
        end
    end
end

-- Call ONLY for a correlated terminal event after process close. Fetch success
-- must also be backed by verified usable persisted cache data.
function Pipeline:complete(phase, source, outcome, cache_verified)
    local item = self.active
    local expected = phase == "fetch" and "fetching" or phase == "generate" and "generating"
    if not item or item.entry.source_path ~= source or item.state ~= expected then return false end
    self.active = nil
    if phase == "fetch" and outcome == "success" and cache_verified then
        self:enqueue(item)
    else
        item.state = outcome == "success" and (phase == "generate" and "generated" or "failed") or outcome
        item.done = true
    end
    return true
end

-- Accept only terminal events matching both the active engine request and
-- the run ledger. Progress messages never trigger the persisted-cache check.
function Pipeline:accept_terminal(ledger, event, verify_cache)
    local task = event.task_id and ledger.tasks[event.task_id]
    local item = self.active
    if not item or not task or task.entry ~= item.entry
        or not outcomes.matches(event, ledger.run_id, task, task.phase)
        or (task.phase == "fetch" and item.state ~= "fetching")
        or (task.phase == "generate" and item.state ~= "generating") then return nil end
    local verified = false
    if task.phase == "fetch" and event.outcome == "success" then
        verified = verify_cache(item.entry)
        if not verified then
            event.outcome, event.success, event.category = "failed", false, "rom"
            event.error = "Fetch finished without verified persisted cache data"
        end
    end
    local entry = ledger:accept(event)
    if entry then self:complete(task.phase, entry.source_path, event.outcome, verified) end
    return entry
end

function Pipeline:cancel(outcome)
    self.stopped, self.sealed = true, true
    self.active, self.batch, self.ready = nil, nil, {}
    for _, item in ipairs(self.ordered) do
        if not item.done then item.state, item.done = outcome or "cancelled", true end
    end
end

return Pipeline

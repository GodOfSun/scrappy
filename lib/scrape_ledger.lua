local outcomes = require("lib.scrape_outcome")
local Ledger = {}
Ledger.__index = Ledger

function Ledger.new(run_id)
    return setmetatable({run_id = run_id, entries = {}, tasks = {}}, Ledger)
end

function Ledger:add(entry)
    assert(not self.entries[entry.source_path], "Duplicate ROM identity")
    self.entries[entry.source_path] = entry
end

function Ledger:register(entry, phase, task_id)
    assert(task_id and not self.tasks[task_id], "Duplicate task ID")
    assert(self.entries[entry.source_path] == entry and (phase == "fetch" or phase == "generate"),
        "Unknown ROM or phase")
    local task = {task_id = task_id, source_path = entry.source_path, phase = phase, entry = entry}
    self.tasks[task_id] = task
    return task
end

function Ledger:accept(event)
    if not ({success=true, failed=true, skipped=true, pending=true, cancelled=true})[event.outcome] then return nil end
    local task = event.task_id and self.tasks[event.task_id]
    if not task or not outcomes.matches(event, self.run_id, task, task.phase)
        or task.entry.outcome then return nil end
    task.outcome = event.outcome
    if task.phase == "generate" or event.outcome ~= "success" then
        task.entry.outcome = event.outcome
        task.entry.reason = event.error
    end
    return task.entry
end

function Ledger:stop(outcome, reason)
    for _, entry in pairs(self.entries) do
        if not entry.outcome then entry.outcome, entry.reason = outcome, reason end
    end
end

function Ledger:summary()
    local counts = {total = 0, success = 0, failed = 0, skipped = 0, pending = 0, cancelled = 0}
    local details = {}
    for source, entry in pairs(self.entries) do
        local outcome = entry.outcome or "pending"
        counts.total = counts.total + 1
        counts[outcome] = counts[outcome] + 1
        -- Resumed ROMs (verified output reused) are counted, not exceptions.
        if entry.outcome and outcome ~= "success" and not entry.resumed then
            details[#details + 1] = source .. " [" .. outcome .. "]" .. (entry.reason and ": " .. entry.reason or "")
        end
    end
    table.sort(details)
    return counts, details
end

-- The compact UI summary lists exceptions; the full log preserves every
-- source identity, including successful ROMs with identical display titles.
function Ledger:report()
    local rows = {}
    for source, entry in pairs(self.entries) do
        rows[#rows + 1] = source .. " [" .. (entry.outcome or "pending") .. "]"
            .. (entry.reason and ": " .. entry.reason or "")
    end
    table.sort(rows)
    return rows
end

return Ledger

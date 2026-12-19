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
print("Pipeline scheduler tests passed")

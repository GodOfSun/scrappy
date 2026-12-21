-- Exercise process-close semantics, classification, bounded retries and ledger correlation.
package.loaded["globals"] = true
SKYSCRAPER_ERRORS = {"ScreenScraper APIv2 returned invalid / empty Json.", "No such file or directory",
    "Server response status 429", "Cannot continue!", "No files to process in cache"}
local P = require("lib.parser")
local O = require("lib.scrape_outcome")
local L = require("lib.scrape_ledger")
local function result(lines, phase, closed)
    local r = O.new(phase or "generate")
    for _, line in ipairs(lines) do
        local title, err, skipped, kind = P.parse(line)
        O.observe(r, line, title, err, skipped, kind)
    end
    return O.finish(r, closed ~= false, false)
end
local found = "Game 'Same Title' found! :)"
local summary = "Successfully processed games: 1"
local ok = "__SCRAPPY_CHILD_EXIT__=0"
assert(result({found, summary, ok}) == "success")
assert(result({found, "Description: the forbidden city denies access to visitors", summary, ok}) == "success")
assert(result({found, "The player reaches a rate limit in the story", summary, ok}) == "success")
assert(result({found, summary, "__SCRAPPY_CHILD_EXIT__=1"}) == "failed")
assert(result({found, ok}) == "failed")
assert(result({"Processing 'Same Title'", summary, ok}) == "failed")
assert(result({found, summary}) == "failed")
assert(result({found, summary, ok}, "generate", false) == "failed")
assert(result({found, "Skipping game 'Same Title' since no match", summary, ok}) == "skipped")
assert(result({found, summary, "Skipped games: 1", ok}) == "skipped")
assert(result({found, summary, ok}, "fetch") == "success")
assert(O.classify("Skyscraper: cannot access file: missing.zip") == "rom")
assert(O.classify("Server response status 429") == "rate_limit")
assert(O.classify("Network disconnected") == "transient")
assert(O.classify("ScreenScraper APIv2 returned invalid / empty Json.") == "transient")
assert(O.classify("Input/output error") == "infrastructure")
assert(O.classify("No space left on device") == "infrastructure")
local _, category = result({"Server response status 429", "Cannot continue!", "__SCRAPPY_CHILD_EXIT__=1"})
assert(category == "rate_limit")
for _, line in ipairs({"HTTP 401 unauthorized: access_token=fixture-secret", "HTTP 403 Forbidden",
    "Invalid credentials: fixture-secret", "Missing credentials", "Server response status 401"}) do
    local outcome, cat, err = result({line, "Cannot continue!", "__SCRAPPY_CHILD_EXIT__=1"}, "fetch")
    assert(outcome == "failed" and cat == "infrastructure" and err:find("authentication", 1, true))
    assert(not err:find("fixture-secret", 1, true))
end
local _, limited, limit_error = result({"HTTP 403 Forbidden: rate limit exceeded", "HTTP 401 unauthorized", "__SCRAPPY_CHILD_EXIT__=1"}, "fetch")
assert(limited == "rate_limit" and limit_error == "Provider rate limit reached")
local _, bare_limit = result({"HTTP 429 Too Many Requests", "__SCRAPPY_CHILD_EXIT__=1"}, "fetch")
assert(bare_limit == "rate_limit")
local _, unknown_category = result({"Unrecognized provider error", "__SCRAPPY_CHILD_EXIT__=1"}, "fetch")
assert(unknown_category == "infrastructure")
local attempts, delays = 0, {}
local retry = O.retry(function()
    attempts = attempts + 1
    return {outcome = "failed", category = "transient"}
end, function(seconds) delays[#delays + 1] = seconds end, function() return false end)
assert(attempts == 3 and retry.attempts == 3 and delays[1] == 2 and delays[2] == 4 and #delays == 2)
for _, kind in ipairs({"rom", "rate_limit", "infrastructure"}) do
    local r = O.retry(function() return {outcome="failed", category=kind} end,
        function() error("unexpected backoff") end, function() return false end)
    assert(r.attempts == 1)
end
-- A terminal outcome must be computed only after closing the child stream.
local req = {command = "mock-child"}
-- POSIX quoting is tested separately by actual worker execution on device.
local old = io.popen
local closed = false
io.popen = function()
    local i = 0
    return {lines = function() return function()
        assert(not closed)
        i = i + 1
        return ({found, summary, ok})[i]
    end end, close = function() closed = true; return true end}
end
local observed = O.execute(req, "generate", P, function(s) return s end,
    function() assert(not closed) end, function() return false end)
assert(closed and observed.outcome == "success")
io.popen = old
if package.config:sub(1, 1) == "/" then
    local quote = require("lib.rom_paths").quote
    local function shell_result(code)
        local script = "printf '%s\\n' " .. quote(found) .. " " .. quote(summary) .. "; exit " .. code
        return O.execute({command="sh -c " .. quote(script)}, "generate", P,
            function(s) return s end, function() end, function() return false end)
    end
    assert(shell_result(0).outcome == "success")
    local premature = shell_result(1)
    assert(premature.outcome == "failed" and premature.error:find("status 1", 1, true))
end
nativefs = {getInfo = function() return nil end}
assert(O.execute({command="unused",rom_path="/missing-card"}, "generate", P,
    function(s) return s end, function() end, function() return false end).category == "infrastructure")
nativefs = nil
local ledger = L.new("run-1")
local a = {source_path = "/card/A/Same Title.zip", filename = "Same Title.zip"}
local b = {source_path = "/card/B/Same Title.zip", filename = "Same Title.zip"}
local c = {source_path = "/card/C/Missing.zip", filename = "Missing.zip"}
for _, entry in ipairs({a,b,c}) do ledger:add(entry) end
ledger:register(a, "fetch", "f1")
ledger:register(b, "generate", "g2")
ledger:register(c, "generate", "g3")
assert(not pcall(function() ledger:register(c,"generate","g2") end))
local function event(id, source, phase, outcome, run)
    return {kind="terminal", run_id=run or "run-1", task_id=id, source_path=source, phase=phase, outcome=outcome}
end
assert(not ledger:accept(event("g2", a.source_path, "generate", "success")))
assert(not ledger:accept(event("g2", b.source_path, "generate", "success", "old-run")))
assert(not ledger:accept(event("unknown", b.source_path, "generate", "success")))
assert(not ledger:accept(event("g2", b.source_path, "fetch", "success")))
assert(ledger:accept(event("f1", a.source_path, "fetch", "success")) == a and not a.outcome)
assert(not ledger:accept(event("f1", a.source_path, "fetch", "success")))
assert(ledger:accept(event("g3", c.source_path, "generate", "failed")) == c)
assert(ledger:accept(event("g2", b.source_path, "generate", "success")) == b)
ledger:register(a, "generate", "g1")
assert(ledger:accept(event("g1", a.source_path, "generate", "success")) == a)
local counts = ledger:summary()
assert(counts.total == 3 and counts.success == 2 and counts.failed == 1 and counts.pending == 0)
local rows = ledger:report()
assert(#rows == 3 and rows[1] == a.source_path .. " [success]" and rows[2] == b.source_path .. " [success]"
    and rows[3] == c.source_path .. " [failed]")
ledger:stop("cancelled", "User stop")
assert(ledger:summary().success == 2)
print("Fault isolation and correlation tests passed")

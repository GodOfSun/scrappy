-- Run the production worker scripts against deterministic child processes.
-- The RG35XX still needs a separate real-engine comparison.
local paths = require("lib.rom_paths")
local Ledger = require("lib.scrape_ledger")
local Pipeline = require("lib.scrape_pipeline")
local function channel()
    local c = {values = {}}
    function c:push(v) self.values[#self.values + 1] = v end
    function c:pop() return table.remove(self.values, 1) end
    function c:demand() return assert(self:pop(), "unexpected demand") end
    return c
end
local channels = {}
for _, name in ipairs({"SKYSCRAPER_INPUT", "SKYSCRAPER_INPUT_2", "SKYSCRAPER_GEN_INPUT", "SKYSCRAPER_ABORT",
    "SKYSCRAPER_OUTPUT", "SKYSCRAPER_GEN_OUTPUT", "SKYSCRAPER_GAME_QUEUE", "TASK_OUTPUT", "FETCH_STOP"}) do
    channels[name] = channel()
end
channels.fetch_inputs = {channels.SKYSCRAPER_INPUT, channels.SKYSCRAPER_INPUT_2}
channels.MAX_FETCH_WORKERS = 2
package.loaded.globals = true
package.loaded["lib.log"] = {write = function() end}
package.loaded["lib.backend.channels"] = channels
package.loaded["helpers.config"] = {skyscraper_config = {read = function() return "false" end},
    user_config = {read = function() return "1" end}}
package.loaded["helpers.utils"] = {strip_quotes = function(s) return s end, strip_ansi_colors = function(s) return s end,
    get_filename = function(s) return (s:gsub("%.%w+$", "")) end}
package.loaded["helpers.wifi"] = {is_connected = function() return true end}
package.loaded.socket = {gettime = function() return 0 end}
package.loaded["lib.parser"] = {parse = function(line) return line:match("Game '([^']+)'"), nil, false, "game" end}
love, WORK_DIR = {}, "/test"
local engine = require("lib.skyscraper")
local real_popen = io.popen
local function run(mode, selected, platform, expected)
    engine.module = selected
    local ledger = Ledger.new(mode)
    local pipeline = mode == "pipeline" and Pipeline.new(2, 2) or nil
    local entries = {}
    local cached, trace, open = {}, {}, false
    local phase, current
    for _, name in ipairs({"A  [x].zip", "B's.zip", "Missing.zip", "C.zip", "Cached.zip"}) do
        local e = {filename = name, source_path = paths.source("/roms", name)}
        entries[#entries + 1] = e; ledger:add(e)
        if name == "Cached.zip" then cached[e.source_path] = true end
        if pipeline then pipeline:add(e, platform, cached[e.source_path]) end
    end
    if pipeline then pipeline:seal() end
    io.popen = function(command)
        assert(command:find(" -p " .. platform .. " ", 1, true), command)
        assert(command:find(paths.positional("/roms", current.filename), 1, true), command)
        assert(not command:find("--includefrom", 1, true), command)
        if phase == "fetch" then
            assert(command:find(" -s " .. expected .. " ", 1, true), command)
        else
            assert(not command:find(" -s ", 1, true), command)
        end
        assert(not open, "Overlapping child processes")
        open = true
        local missing = current.filename == "Missing.zip"
        local i = 0
        trace[#trace + 1] = phase .. ":" .. current.filename
        return {lines = function() return function()
            i = i + 1
            if pipeline then assert(not pipeline:next(), "Producer/consumer overlap before EOF") end
            if missing then return ({"Successfully processed games: 0", "Skipped games: 1", "__SCRAPPY_CHILD_EXIT__=0"})[i] end
            return ({"Game '" .. current.filename .. "' found!", "Successfully processed games: 1", "__SCRAPPY_CHILD_EXIT__=0"})[i]
        end end, close = function()
            assert(open); open = false
            if phase == "fetch" and not missing then cached[current.source_path] = true end
            return true
        end}
    end
    local function dispatch(p, e)
        phase, current = p, e
        local manifest = assert(paths.create_include({e.filename}))
        local task_id = p == "fetch" and manifest .. ":1" or manifest
        ledger:register(e, p, task_id)
        if p == "fetch" then
            engine.fetch_artwork("/roms", platform, platform, nil, manifest, false, {e.filename}, mode)
            channels.SKYSCRAPER_INPUT:push({exit = true})
            dofile("lib/backend/skyscraper_backend.lua")
        else
            assert(cached[e.source_path], "Generation without cache")
            engine.update_artwork_chunk("/roms", manifest, platform, platform, "template", manifest, e.filename, mode)
            channels.SKYSCRAPER_GEN_INPUT:push({exit = true})
            dofile("lib/backend/skyscraper_generate_backend.lua")
            assert(channels.SKYSCRAPER_GEN_OUTPUT:pop().task_id == manifest)
        end
        local terminals, finished = 0, false
        while true do
            local event = channels.SKYSCRAPER_OUTPUT:pop()
            if not event then break end
            if event.kind == "terminal" then
                assert(event.source_path == e.source_path)
                if p == "fetch" then assert(event.provider == expected) end
                assert(not open, "Terminal event before process close")
                terminals = terminals + 1
                if pipeline then
                    assert(pipeline:accept_terminal(ledger, event, function(entry) return cached[entry.source_path] end))
                else assert(ledger:accept(event)) end
            elseif pipeline and event.kind == "progress" then
                assert(not pipeline:accept_terminal(ledger, event, function() error("progress verified") end))
            elseif event.kind == "phase_finished" then finished = true end
        end
        assert(terminals == 1 and (p ~= "fetch" or finished))
        os.remove(manifest)
    end
    if pipeline then
        while not pipeline:finished() do
            local p, e = pipeline:next(); assert(p and e); dispatch(p, e)
        end
        for _, item in ipairs(pipeline.ordered) do
            assert(item.done and item.state ~= "consolidated")
        end
    else
        for _, e in ipairs(entries) do if not cached[e.source_path] then dispatch("fetch", e) end end
        for _, e in ipairs(entries) do if not e.outcome then dispatch("generate", e) end end
    end
    local summary = ledger:summary()
    assert(summary.total == 5 and summary.success == 4 and summary.skipped == 1 and summary.pending == 0)
    return table.concat(ledger:report(), "\n"), trace
end
local provider_profiles = {}
for _, selected in ipairs({"screenscraper", "igdb", "thegamesdb"}) do
engine.module = selected
local profile = engine.provider_profile()
assert(profile == engine.provider_profile() and not provider_profiles[profile])
provider_profiles[profile] = true
for _, platform in ipairs({"psp", "ports"}) do
local expected = platform == "ports" and selected ~= "igdb" and "thegamesdb" or selected
local classic, classic_trace = run("classic", selected, platform, expected)
local incremental, pipeline_trace = run("pipeline", selected, platform, expected)
io.popen = real_popen
assert(classic == incremental, "Classic and Pipeline terminal accounting differs")
assert(classic_trace[1]:match("^fetch:"))
local first_gen, last_fetch
for i, operation in ipairs(pipeline_trace) do
    if operation:match("^generate:") and not first_gen then first_gen = i end
    if operation:match("^fetch:") then last_fetch = i end
end
assert(first_gen < last_fetch, "Pipeline did not generate incrementally")
assert(#classic_trace == #pipeline_trace, "Missing or repeated engine requests")
end
end

-- Authentication and quota errors must stop subsequent requests for the run,
-- emit one correlated terminal per source, and never expose the fixture secret.
for _, line in ipairs({"HTTP 401 Unauthorized access_token=fixture-secret", "HTTP 403 Forbidden rate limit exceeded password=fixture-secret"}) do
    local names = {"First.zip", "Second.zip"}
    local manifest = assert(paths.create_include(names))
    engine.fetch_artwork("/roms", "PSP", "psp", nil, manifest, false, names, "provider-stop")
    local calls = 0
    io.popen = function()
        calls = calls + 1
        local i = 0
        return {lines = function() return function() i=i+1; return ({line, "__SCRAPPY_CHILD_EXIT__=1"})[i] end end,
            close = function() return true end}
    end
    channels.SKYSCRAPER_INPUT:push({exit = true})
    dofile("lib/backend/skyscraper_backend.lua")
    local terminal = {}
    for _, event in ipairs(channels.SKYSCRAPER_OUTPUT.values) do
        assert(not tostring(event.error):find("fixture-secret", 1, true))
        assert(not tostring(event.log):find("fixture-secret", 1, true))
        if event.kind == "terminal" then terminal[#terminal+1] = event end
    end
    assert(calls==1 and #terminal==2 and terminal[1].outcome=="failed" and terminal[2].outcome=="pending")
    for i,event in ipairs(terminal) do assert(event.source_path==paths.source("/roms",names[i])) end
    channels.SKYSCRAPER_OUTPUT.values = {}
end
io.popen = real_popen
print("Classic/Pipeline worker comparison passed")

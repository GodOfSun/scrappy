-- Run from the repository root with LuaJIT (no LÖVE or Skyscraper required).
local paths = require("lib.rom_paths")
local fixtures = require("tests.fixtures.rom_paths")
local function channel()
    local c = {values = {}}
    function c:push(v) table.insert(self.values, v) end
    function c:pop() return table.remove(self.values, 1) end
    function c:demand() return assert(self:pop(), "unexpected demand") end
    return c
end
local channels = {}
for _, name in ipairs({"SKYSCRAPER_INPUT", "SKYSCRAPER_GEN_INPUT", "SKYSCRAPER_ABORT", "SKYSCRAPER_OUTPUT",
    "SKYSCRAPER_GEN_OUTPUT", "SKYSCRAPER_GAME_QUEUE", "TASK_OUTPUT", "FETCH_STOP"}) do channels[name] = channel() end
channels.fetch_inputs = {channels.SKYSCRAPER_INPUT}
package.loaded["globals"] = true
package.loaded["lib.log"] = {write = function() end}
package.loaded["lib.backend.channels"] = channels
package.loaded["helpers.config"] = {skyscraper_config = {read = function() return "false" end}, user_config = {read = function() return "1" end}}
package.loaded["helpers.utils"] = {strip_quotes = function(s) return s end, strip_ansi_colors = function(s) return s end,
    get_filename = function(s) return (s:gsub("%.%w+$", "")) end}
package.loaded["helpers.wifi"] = {is_connected = function() return true end}
package.loaded["socket"] = {gettime = function() return 0 end}
package.loaded["lib.pprint"] = function() end
package.loaded["lib.parser"] = {parse = function() return "Same Title", nil, false, "game" end}
love = {}
WORK_DIR = "/test"
local engine = require("lib.skyscraper")
local names = {}
for index, item in ipairs(fixtures.duplicate_title) do
    local name = assert(paths.create_include({item.filename}))
    names[index] = name
    engine.update_artwork_chunk(item.directory, name, "PSP", "psp", "Cover 2D", name, item.filename)
end
for index, payload in ipairs(channels.SKYSCRAPER_GEN_INPUT.values) do
    local item = fixtures.duplicate_title[index]
    assert(payload.source_path == paths.source(item.directory, item.filename))
    assert(payload.task_id == names[index])
    assert(not payload.command:find("--includefrom", 1, true))
    assert(payload.command:sub(-#paths.positional(item.directory, item.filename)) == paths.positional(item.directory, item.filename))
end
channels.SKYSCRAPER_GEN_INPUT:push({exit = true})
local real_popen = io.popen
-- The generic-for iterator needs the values, not ipairs numeric keys.
local commands = {}
io.popen = function(command)
    table.insert(commands, command)
    local i = 0
    return {lines = function() return function() i=i+1; return ({"Game 'Same Title' found!", "Successfully processed games: 1", "__SCRAPPY_CHILD_EXIT__=0"})[i] end end,
        close = function() return true end}
end
dofile("lib/backend/skyscraper_generate_backend.lua")
local found, finished = {}, {}
for _, event in ipairs(channels.SKYSCRAPER_OUTPUT.values) do
    if event.title then assert(not found[event.source_path]); found[event.source_path] = event end
end
for _, event in ipairs(channels.SKYSCRAPER_GEN_OUTPUT.values) do finished[event.task_id] = event end
for index, item in ipairs(fixtures.duplicate_title) do
    local source = paths.source(item.directory, item.filename)
    assert(found[source] and found[source].task_id == names[index] and found[source].success)
    assert(finished[names[index]].source_path == source)
    os.remove(names[index])
end
-- Fetch a batch whose filenames are preserved verbatim despite identical parsed titles.
local batch = {fixtures.literal[1], fixtures.literal[4], fixtures.literal[6]}
local include = assert(paths.create_include(batch))
assert(not engine.fetch_artwork("/mnt/sdcard/ROMS/PSP", "PSP", "psp", nil, include, false, batch, nil, nil, 2, nil, "igdb"))
assert(#channels.SKYSCRAPER_INPUT.values == 0, "missing slot must not dispatch to another worker")
assert(engine.fetch_artwork("/mnt/sdcard/ROMS/PSP", "PSP", "psp", nil, include, false, batch, nil, nil, nil, nil, "igdb"))
local routed = channels.SKYSCRAPER_INPUT.values[1]
assert(routed.provider == "igdb" and routed.command:find(" -s igdb ", 1, true))
assert(routed.command:find(" -t 1", 1, true))
local single = {fixtures.literal[1]}
local single_include = assert(paths.create_include(single))
engine.fetch_artwork("/mnt/sdcard/ROMS/PSP", "PSP", "psp", nil, single_include, false, single)
commands = {}
channels.SKYSCRAPER_INPUT:push({exit = true})
dofile("lib/backend/skyscraper_backend.lua")
assert(#channels.SKYSCRAPER_GAME_QUEUE.values == #batch + #single)
local all = {batch[1], batch[2], batch[3], single[1]}
for i, event in ipairs(channels.SKYSCRAPER_GAME_QUEUE.values) do
    assert(event.source_path == paths.source("/mnt/sdcard/ROMS/PSP", all[i]))
    assert(event.filename == all[i])
    assert(not commands[i]:find("--includefrom", 1, true))
    assert(commands[i]:find(paths.positional("/mnt/sdcard/ROMS/PSP", all[i]) .. " 2>&1", 1, true))
end
assert(not io.open(include, "rb") and not io.open(single_include, "rb"), "fetch manifests not removed")
-- Test that actual path rejection is reported against the exact requested name.
channels.SKYSCRAPER_GAME_QUEUE.values = {}
channels.SKYSCRAPER_OUTPUT.values = {}
local bad_file = fixtures.literal[1]
local bad_manifest = assert(paths.create_include({bad_file}))
engine.fetch_artwork("/mnt/sdcard/ROMS/PSP", "PSP", "psp", nil, bad_manifest, false, {bad_file})
channels.SKYSCRAPER_INPUT:push({exit = true})
io.popen = function()
    local sent = false
    return {lines = function() return function()
        if not sent then sent = true; return "Skyscraper: cannot access file: normalized filename" end
    end end, close = function() return true end}
end
dofile("lib/backend/skyscraper_backend.lua")
assert(channels.SKYSCRAPER_GAME_QUEUE.values[1].skipped)
local rejected = false
for _, event in ipairs(channels.SKYSCRAPER_OUTPUT.values) do
    if event.error and event.error:find(paths.source("/mnt/sdcard/ROMS/PSP", bad_file), 1, true) then rejected = true end
end
assert(rejected, "specific original source path must appear in the failure")
channels.SKYSCRAPER_OUTPUT.values = {}
local generation_manifest = assert(paths.create_include({bad_file}))
engine.update_artwork_chunk("/mnt/sdcard/ROMS/PSP", generation_manifest, "PSP", "psp", "Cover 2D", generation_manifest, bad_file)
local request = channels.SKYSCRAPER_GEN_INPUT.values[1]
assert(not request.command:find("--includefrom", 1, true))
assert(request.command:find(paths.positional("/mnt/sdcard/ROMS/PSP", bad_file), 1, true))
channels.SKYSCRAPER_GEN_INPUT:push({exit = true})
dofile("lib/backend/skyscraper_generate_backend.lua")
local generation_rejected = false
for _, event in ipairs(channels.SKYSCRAPER_OUTPUT.values) do
    if event.error and event.source_path == paths.source("/mnt/sdcard/ROMS/PSP", bad_file) then
        assert(not event.success)
        assert(event.error:find(event.source_path, 1, true))
        generation_rejected = true
    end
end
assert(generation_rejected, "generation must report the original source path")
os.remove(generation_manifest)
-- Classic sends typed terminal events to one ordered channel. A rejected ROM
-- does not interrupt the following ROM, and a found line is not a result.
channels.SKYSCRAPER_OUTPUT.values = {}
channels.SKYSCRAPER_GAME_QUEUE.values = {}
local mixed = {"A.zip", "Missing.zip", "B.zip"}
local mixed_manifest = assert(paths.create_include(mixed))
engine.fetch_artwork("/mnt/sdcard/ROMS/PSP", "PSP", "psp", nil, mixed_manifest, false, mixed, "run-mixed")
channels.SKYSCRAPER_INPUT:push({exit = true})
local calls, closures = 0, 0
io.popen = function(command)
    calls = calls + 1
    local output = command:find("Missing.zip", 1, true)
        and {"Skyscraper: cannot access file: Missing.zip", "__SCRAPPY_CHILD_EXIT__=1"}
        or {"Game 'Same Title' found!", "Successfully processed games: 1", "__SCRAPPY_CHILD_EXIT__=0"}
    local i = 0
    return {lines = function() return function()
        local count = 0
        for _, event in ipairs(channels.SKYSCRAPER_OUTPUT.values) do
            if event.kind == "terminal" then count = count + 1 end
        end
        assert(count == closures, "terminal event before child close")
        i = i + 1; return output[i]
    end end, close = function() closures = closures + 1; return true end}
end
dofile("lib/backend/skyscraper_backend.lua")
local terminals = {}
for _, event in ipairs(channels.SKYSCRAPER_OUTPUT.values) do
    if event.kind == "terminal" then terminals[#terminals+1] = event end
end
assert(calls == 3 and closures == 3 and #terminals == 3)
for i, event in ipairs(terminals) do
    assert(event.run_id == "run-mixed" and event.task_id == mixed_manifest .. ":" .. i)
    assert(event.source_path == paths.source("/mnt/sdcard/ROMS/PSP", mixed[i]))
    assert(event.outcome == (i == 2 and "failed" or "success"))
end
assert(#channels.SKYSCRAPER_GAME_QUEUE.values == 0, "Classic terminals must stay on ordered output channel")
io.popen = real_popen

-- Diretório de trabalho isolado: lista Pegasus em -g e mídias em -o próprios.
channels.SKYSCRAPER_GEN_INPUT.values = {}
local work_dir = "/out/.scrappy-work/run-1/inc-abc"
engine.update_artwork_chunk("/roms/PSP", "inc", "PSP", "psp", "Cover 2D", "inc", "Game.iso", "run-1", work_dir)
local isolated = channels.SKYSCRAPER_GEN_INPUT.values[1]
assert(isolated.work_dir == work_dir)
assert(isolated.command:find(" -g " .. paths.quote(work_dir), 1, true), isolated.command)
assert(isolated.command:find(" -o " .. paths.quote(work_dir .. "/media"), 1, true), isolated.command)
engine.update_artwork_chunk("/roms/PSP", "inc2", "PSP", "psp", "Cover 2D", "inc2", "Game.iso", "run-1")
local shared = channels.SKYSCRAPER_GEN_INPUT.values[2]
assert(not shared.command:find(" -g ", 1, true) and not shared.command:find(" -o ", 1, true))
print("ROM worker identity tests passed")

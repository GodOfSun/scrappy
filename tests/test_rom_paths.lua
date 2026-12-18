local paths = require("lib.rom_paths")
local fixtures = require("tests.fixtures.rom_paths")
local seen = {}
for _, item in ipairs(fixtures.duplicate_title) do
    local id = paths.source(item.directory, item.filename)
    assert(not seen[id], "duplicate source identity")
    seen[id] = true
end
assert(paths.source("/mnt//sdcard/ROMS/PSP/", "A  game.iso") == "/mnt/sdcard/ROMS/PSP/A  game.iso")
assert(paths.source("/mnt/sdcard", "A.iso") ~= paths.source("/mnt/sdcard", "a.iso"))
local includes = {}
for _, group in ipairs(fixtures.collision_groups) do
    local name = assert(paths.create_include(fixtures.literal))
    assert(not includes[name], "include file collision for " .. group)
    includes[name] = true
    local f = assert(io.open(name, "rb"))
    assert(f:read("*a") == table.concat(fixtures.literal, "\n") .. "\n", "literal include changed")
    f:close()
end
for name in pairs(includes) do os.remove(name) end
assert(paths.quote("L' aventure.iso") == "'L'\\'' aventure.iso'")
assert(not paths.create_include({"a\nb.iso"}), "newline must not create another include record")
assert(paths.positional("/mnt/sdcard", "A  game.iso") == "'A  game.iso'")
assert(paths.positional("/mnt/sdcard", "-game.iso") == "'/mnt/sdcard/-game.iso'")
assert(paths.is_path_rejection("Skyscraper: cannot access file: File 'God of War Chains of Olympus.iso'"))
assert(not paths.is_path_rejection("Game 'God of War' not found"), "metadata lookup is not path rejection")
assert(paths.describe_rejection("/mnt/sdcard/A  game.iso", "cannot access file"):find("A  game.iso", 1, true))
print("ROM path tests passed")

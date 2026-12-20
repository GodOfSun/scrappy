-- Deterministic cache and regional-cover fixtures; no credentials or network.
local selected = "screenscraper"
local config = {
    user_config = {read = function() return selected end},
    skyscraper_config = {read = function(_, section, key)
        if key == "cacheFolder" then return "/cache" end
        if key == "regionPrios" then return '"eu, us"' end
        if section == "igdb" and key == "userCreds" then return '"fixture-id:fixture-secret"' end
    end}
}
package.loaded["lib.log"] = {write = function() end}
package.loaded["lib.metadata"] = {}
package.loaded["helpers.config"] = config
package.loaded["helpers.muos"] = {}
package.loaded["lib.pprint"] = function() end
package.loaded["helpers.utils"] = {
    strip_quotes = function(s) return (s:gsub('"', '')) end,
    normalize_platform = function(s) return s:lower() end,
    split = function(s) local r = {}; for line in s:gmatch("[^\n]+") do r[#r+1] = line end; return r end,
    table_length = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end
}
WORK_DIR = "/fixture"
local covers = "/cache/psp/covers/igdb"
local files = {
    ["/cache/psp/quickid.xml"] = '<quickid filepath="/roms/A  game.iso" id="one"/>\n' ..
        '<quickid filepath="/other/A  game.iso" id="two"/>',
    ["/cache/psp/db.xml"] = '<resource id="one" type="title" source="screenscraper"/>\n' ..
        '<resource id="one" type="cover" source="igdb"/>\n' ..
        '<resource id="one" type="video" source="thegamesdb"/>\n' ..
        '<resource id="two" type="cover" source="igdb"/>'
}
nativefs = {
    read = function(p) return files[p] end,
    getInfo = function(p)
        if p == covers then return {type="directory"} end
        if p == covers .. "/old.png" then return {type="file", modtime=1} end
        if p == covers .. "/new.png" then return {type="file", modtime=2} end
        if p == WORK_DIR .. "/scripts/igdb_region_cover.py" then return {type="file"} end
    end,
    getDirectoryItems = function() return {"new.png", "old.png"} end
}
local artwork = require("helpers.artwork")
local entries = assert(artwork.process_cached_by_platform("psp", "/cache"))
local hit = assert(entries["/roms/A  game.iso"])
assert(hit.title and hit.cover and hit.video and not hit.manual)
assert(not entries["/other/A  game.iso"].title and not entries["/roms/A game.iso"])
for _, provider in ipairs({"screenscraper", "thegamesdb", "igdb"}) do
    selected = provider
    assert(not artwork.get_fetch_requirements(hit, true, false, false))
    local fetch, refresh = artwork.get_fetch_requirements(hit, true, true, false)
    assert(fetch and refresh, "missing optional media should be eligible for a bounded fetch")
    assert(artwork.get_fetch_requirements(nil, false, false, false))
    assert(not artwork.get_fetch_requirements(hit, true, true, true))
    assert(not artwork.get_fetch_requirements(nil, true, true, true))
end
local commands = {}
local original_execute = os.execute
os.execute = function(cmd) commands[#commands+1] = cmd; return 0 end
for _, provider in ipairs({"screenscraper", "thegamesdb", "igdb"}) do
    selected = provider
    assert(artwork.override_igdb_cover_in_cache("psp", "Fixture") == (provider == "igdb"))
end
os.execute = original_execute
assert(#commands == 1)
assert(commands[1]:find('--region-prios "eu,us"', 1, true))
assert(commands[1]:find('--output "' .. covers .. '/new.png"', 1, true))
print("Provider cache and regional cover fixtures passed")

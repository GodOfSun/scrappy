local Routes = require("lib.provider_routes")
local Pipeline = require("lib.scrape_pipeline")
local CacheLock = require("lib.cache_lock")
local Outcome = require("lib.scrape_outcome")
local FetchBatch = require("lib.fetch_batch")

local folders = {NES = "nes", Arcade = "arcade", Ports = "ports"}
local selected = {NES = "1", Arcade = "1", Ports = "0"}
local function default(platform) return platform == "ports" and "thegamesdb" or "screenscraper" end
local function plan(config, credentials, authorize)
    return Routes.plan(config, folders, selected, default, function(p) return p == "ports" end,
        credentials or function() return true end, authorize or function() return false end)
end

assert(plan({}) == nil)
local config = {pipelineProviderRoutes = {Arcade = "IGDB"}}
local routes = assert(plan(config))
config.pipelineProviderRoutes.Arcade = "thegamesdb"
assert(routes.routes.Arcade == "igdb" and routes.routes.NES == "screenscraper" and routes.routes.Ports == "thegamesdb")
assert(Routes.profile("base", routes) ~= Routes.profile("base", assert(plan(config))))
local same = assert(plan({pipelineProviderRoutes = {NES = "screenscraper"}}))
assert(Routes.profile("base", same) == "base")
assert(Routes.profile("base", assert(plan({pipelineProviderRoutes = {Arcade = "igdb"},
    pipelineProviderCaps = {igdb = "2"}}, nil, function() return true end))) == Routes.profile("base", routes))
for _, invalid in ipairs({{pipelineProviderRoutes = {Unknown = "igdb"}}, {pipelineProviderRoutes = {NES = "other"}},
    {pipelineProviderRoutes = {Ports = "igdb"}}, {pipelineProviderCaps = {igdb = "0"}},
    {pipelineProviderCaps = {igdb = "2"}}}) do
    local result, err = plan(invalid)
    assert(not result and err)
end
assert(not plan(config, function(provider) return provider ~= "thegamesdb" end))
local unsupported = Routes.plan({pipelineProviderRoutes = {NES = "igdb"}}, folders, selected,
    default, function() return false end, function() return true end, function() return false end,
    false, function() return false end)
assert(not unsupported)

local locks = CacheLock.new()
local p = Pipeline.new(5, 5, locks, true)
p:set_producers(2, {provider = function(e) return e.provider end, provider_caps = {}})
p:set_fetch_batch(2, function() return true end)
local function add(source, provider, cache, cached)
    p:add({source_path = source, provider = provider}, cache, cached)
end
add("ss-one", "screenscraper", "cache-a")
add("ss-two", "screenscraper", "cache-b")
add("alias-igdb", "igdb", "cache-a")
add("igdb-one", "igdb", "cache-c")
add("igdb-two", "igdb", "cache-c")
add("offline", "screenscraper", "cache-local", true)
p:seal()

local function fetch(expected)
    local phase, entry, slot = p:next({fetch = true})
    assert(phase == "fetch" and entry.source_path == expected)
    return p.groups[slot]
end
local first = fetch("ss-one")
assert(#first.items == 1, "mixed provider cache aliases cannot share a manifest")
local second = fetch("igdb-one")
assert(#second.items == 2 and p:reserved() == 3 and p:fetch_count() == 2)
assert(not p:next({fetch = true}))
assert(p:provider_status():find("igdb 1/1 active", 1, true))
assert(p:suspend_provider("screenscraper", "Provider rate limit reached"))
assert(p:complete("fetch", "ss-one", "pending"))
assert(not p:next({fetch = true}), "alias is eligible only after the IGDB slot is free")
assert(p:complete("fetch", "igdb-one", "success", true))
assert(not p:next({fetch = true}), "slot stays reserved through the last result")
assert(p:complete("fetch", "igdb-two", "success", true))
fetch("alias-igdb")
assert(p:complete("fetch", "alias-igdb", "success", true))
assert(p:producer_finished() and not p:provider_stop_reason(), "drain verified cache before stopping")
local generated = 0
while true do
    local phase, entry = p:next({generate = true})
    if not phase then break end
    assert(phase == "generate" and p:complete("generate", entry.source_path, "success"))
    generated = generated + 1
end
assert(generated == 4 and p:reserved() == 0 and p:provider_stop_reason())
assert(not p:finished(), "throttled pending ROMs cannot complete the run")
local events, stop = FetchBatch.events({{provider = "screenscraper"}, {provider = "screenscraper"}},
    {outcome = "pending", category = "provider_suspended", error = "Provider rate limit reached"})
assert(not stop and #events == 2)
for _, event in ipairs(events) do
    assert(event.outcome == "pending" and event.category == "provider_suspended" and event.provider == "screenscraper")
end

for message, scoped in pairs({["HTTP 401 Unauthorized"] = true, ["Server response status 429"] = true,
    ["HTTP 403 Forbidden"] = false, ["Network disconnected"] = false, ["No space left on device"] = false}) do
    local result = Outcome.new("fetch")
    Outcome.observe(result, message, nil, message)
    assert((result.provider_rejection == true) == scoped, message)
end
print("Provider routing, admission and suspension tests passed")

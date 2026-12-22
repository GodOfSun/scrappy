local M = {}

local known = {screenscraper = true, thegamesdb = true, igdb = true}

local function name(value)
    return type(value) == "string" and value:lower():match("^%s*(.-)%s*$") or nil
end

-- Freeze effective routes by source folder, retaining the legacy fingerprint
-- when the configured assignments have no effect on the plan.
function M.plan(config, platforms, selected, default, is_ports, has_credentials, authorized, offline, supports)
    local assignments = config.pipelineProviderRoutes or {}
    local configured_caps = config.pipelineProviderCaps or {}
    if next(assignments) == nil and next(configured_caps) == nil then return nil end

    local plan = {routes = {}, caps = {}, changes = {}}
    for folder, value in pairs(assignments) do
        if not platforms[folder] or platforms[folder] == "unmapped" then
            return nil, "Unknown or unmapped ROM folder in [pipelineProviderRoutes]"
        end
        local provider = name(value)
        if not known[provider] then return nil, "Unknown provider in [pipelineProviderRoutes]" end
        if is_ports(platforms[folder]) then return nil, "Ports uses the existing provider route" end
        if supports and not supports(platforms[folder]) then
            return nil, "The assigned platform is not recognized by Skyscraper"
        end
    end
    for provider, value in pairs(configured_caps) do
        local cap = tonumber(value)
        if not known[provider] or (cap ~= 1 and cap ~= 2) then
            return nil, "[pipelineProviderCaps] accepts known providers with limits of 1 or 2"
        end
        if cap == 2 and not authorized(provider) then
            return nil, "Two fetches for " .. provider .. " require authorization in pipelineProducerProviders"
        end
        plan.caps[provider] = cap
    end
    for folder, platform in pairs(platforms) do
        local original = default(platform)
        local provider = name(assignments[folder]) or original
        plan.routes[folder] = provider
        if platform ~= "unmapped" and selected[folder] and selected[folder] ~= "0" then
            if not known[provider] then return nil, "The selected default scraper is not a valid provider" end
            if not offline and not has_credentials(provider) then
                return nil, "Configure credentials for " .. provider .. " before using provider scheduling"
            end
        end
        if provider ~= original then plan.changes[#plan.changes + 1] = {folder = folder, provider = provider} end
    end
    table.sort(plan.changes, function(a, b) return a.folder < b.folder end)
    return plan
end

function M.profile(legacy, plan)
    if not plan or #plan.changes == 0 then return legacy end
    local parts = {legacy, "explicit provider routes"}
    for _, route in ipairs(plan.changes) do
        parts[#parts + 1] = #route.folder .. ":" .. route.folder .. "=" .. route.provider
    end
    return table.concat(parts, "\n")
end

return M

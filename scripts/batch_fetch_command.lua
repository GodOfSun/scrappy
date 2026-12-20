-- Auxiliar da sonda de fetch em lote (executado pelo LuaJIT do aparelho): roda o
-- CÓDIGO DO PRODUTO (lib.fetch_batch + lib.scrape_outcome) contra o motor real.
-- Variáveis: PROBE_ENGINE_BASE (comando sem os posicionais), PROBE_ROM_DIR, PROBE_NAMES (um por linha).
package.path = "./?.lua;./?/init.lua;" .. package.path
package.loaded["globals"] = true
-- Subconjunto das falhas conhecidas de globals.lua (o resto não é exercido aqui).
_G.SKYSCRAPER_ERRORS = {"requested either on command line or with", "Cannot continue!", "Server response status 429",
    "maxrequestsperday", "maxrequestspermin", "maxthreadsreached", "API closed", "No files to process in cache",
    "Skyscraper came to an untimely end."}
local outcomes = require("lib.scrape_outcome")
local parser = require("lib.parser")
local FetchBatch = require("lib.fetch_batch")

local dir = assert(os.getenv("PROBE_ROM_DIR"), "PROBE_ROM_DIR")
local names = {}
for name in (assert(os.getenv("PROBE_NAMES"), "PROBE_NAMES") .. "\n"):gmatch("(.-)\n") do
    if name ~= "" then names[#names + 1] = name end
end
local requests = {}
for i, name in ipairs(names) do
    requests[i] = {run_id = "r", task_id = "inc:" .. i, source_path = dir .. "/" .. name, filename = name,
        platform = "megadrive", provider = "import"}
end
local request = {run_id = "r", rom_path = dir, members = #names,
    command = assert(os.getenv("PROBE_ENGINE_BASE")) .. " " .. FetchBatch.positionals(dir, names)}
local function now()
    local pipe = io.popen("date +%s.%N")
    local value = pipe and tonumber(pipe:read("*l"))
    if pipe then pipe:close() end
    return value or 0
end
local lines, limits, processed, started, first = 0, 0, nil, now(), nil
local result = outcomes.execute(request, "fetch", parser, function(line) return line end,
    function(line)
        lines = lines + 1
        if not first then first = now() end
        if line:find("Fetching limits", 1, true) then limits = limits + 1 end
        processed = line:match("Successfully processed games:%s*(%d+)") or processed
    end, function() return false end)
local finished = now()
local events, stop = FetchBatch.events(requests, result)
io.write("RESULT:", tostring(result.outcome), ":", tostring(result.category), ":", tostring(result.error), "\n")
io.write("STOP:", tostring(stop), " PROGRESS_LINES:", lines, "\n")
io.write("METRICS:elapsed=", string.format("%.2f", finished - started), " first_progress=",
    first and string.format("%.2f", first - started) or "none", " limits_queries=", limits,
    " processed=", tostring(processed), " members=", #names, "\n")
for _, event in ipairs(events) do
    io.write("EVENT:", event.task_id, ":", event.outcome, ":", tostring(event.category), ":", event.source_path, "\n")
end

require("globals")
local parser = require("lib.parser")
local paths = require("lib.rom_paths")
local outcomes = require("lib.scrape_outcome")
local log = require("lib.log")
local channels = require("lib.backend.channels")
local utils = require("helpers.utils")
local wifi = require("helpers.wifi")
local socket = require("socket")
local user_config = require("helpers.config").user_config

-- Identidade do slot (argumento da thread) e área privada do motor, se pedida.
local slot = ...
local Workspace = require("lib.engine_workspace")
local blocked_run
local function emit(event) channels.SKYSCRAPER_OUTPUT:push(event) end
local function execute(request)
    local cancelled = false
    local function is_cancelled()
        local abort = channels.SKYSCRAPER_ABORT
        local signal = abort.peek and abort:peek() or abort:pop()
        if signal and (signal == true or signal.abort) then cancelled = true end
        return cancelled
    end
    local result = outcomes.retry(function()
        if user_config:read("main", "offlineMode") ~= "1" and not wifi.is_connected() then
            return {outcome = "failed", category = "transient", error = "Network disconnected"}
        end
        return outcomes.execute(request, "fetch", parser, utils.strip_ansi_colors, function(line)
            log.write("[fetch] " .. line, "skyscraper")
            local parsed, err = parser.parse(line)
            if parsed or err or line:find("#%d+/%d+") then
                local display = line
                if request.total_games and request.total_games > 1 then
                    display = display:gsub("#1/1", string.format("#%d/%d", request.index, request.total_games))
                end
                emit({kind = "progress", run_id = request.run_id, task_id = request.task_id,
                    source_path = request.source_path, phase = "fetch", log = "[fetch] " .. display})
            end
            if request.op == "update" or request.op == "import" then
                channels.TASK_OUTPUT:push({output = line})
            end
        end, is_cancelled)
    end, function(seconds)
        for i = 1, seconds * 4 do
            if is_cancelled() then break end
            if socket.sleep then socket.sleep(0.25) end
        end
    end, is_cancelled)
    return result
end

while true do
    local input = channels.SKYSCRAPER_INPUT:demand()
    if input.exit then break end
    if input.version then
        local output = io.popen("nice -n 19 " .. input.command .. " 2>&1")
        if output then
            log.write("Skyscraper version: " .. output:read("*a"))
            output:close()
        end
    else
        emit({kind = "progress", run_id = input.run_id, phase = "fetch",
            log = "[fetch] Starting platform " .. tostring(input.platform), platform_started = input.platform})
        local files = input.filenames or {input.game}
        local stop
        for index, filename in ipairs(files) do
            local request = {}
            for k, v in pairs(input) do request[k] = v end
            if input.isolate and slot then request.workspace = Workspace.slot_dir(input.isolate, slot) end
            request.filename = filename
            request.index, request.total_games = index, #files
            request.task_id = input.filenames and (input.include_file .. ":" .. index) or input.task_id
            request.source_path = input.rom_path and filename ~= "none" and paths.source(input.rom_path, filename) or nil
            if input.filenames then
                request.command = input.command .. " " .. paths.positional(input.rom_path, filename)
            end
            local result
            if stop or (input.run_id and blocked_run == input.run_id) then
                result = {outcome = "pending", category = "pending", error = "Run stopped before this ROM"}
            else
                result = execute(request)
            end
            local event = outcomes.event(request, "fetch", result.outcome, result.category, result.error, result.title)
            event.attempts = result.attempts
            if input.run_id then
                emit(event)
            else
                -- Single scrape and tools use their legacy channels, but only
                -- after the same process-exit validation.
                event.game = event.title
                event.skipped = not event.success
                channels.SKYSCRAPER_GAME_QUEUE:push(event)
                if event.error and event.outcome ~= "skipped" then
                    emit({error = event.error, source_path = event.source_path})
                end
            end
            if result.category == "infrastructure" or result.category == "rate_limit"
                or result.category == "transient" or result.outcome == "cancelled" then
                stop = true
                blocked_run = input.run_id
            end
        end
        if input.include_file then os.remove(input.include_file) end
        emit({kind = "phase_finished", phase = "fetch", run_id = input.run_id,
            task_id = input.include_file, include_file = input.include_file,
            log = "[fetch] Platform " .. tostring(input.platform) .. " completed"})
    end
end

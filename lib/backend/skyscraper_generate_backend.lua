require("globals")
local parser = require("lib.parser")
local outcomes = require("lib.scrape_outcome")
local log = require("lib.log")
local channels = require("lib.backend.channels")
local utils = require("helpers.utils")
local socket = require("socket")

-- Identidade do slot (argumento da thread) e área privada do motor, se pedida.
local slot = ...
local Workspace = require("lib.engine_workspace")

while true do
    local request = channels.SKYSCRAPER_GEN_INPUT:demand()
    if request.exit then break end
    if request.isolate and slot then request.workspace = Workspace.slot_dir(request.isolate, slot) end
    local cancelled = false
    local function is_cancelled()
        local abort = channels.SKYSCRAPER_ABORT
        local signal = abort.peek and abort:peek() or abort:pop()
        if signal and (signal == true or signal.abort) then cancelled = true end
        return cancelled
    end
    local result = outcomes.retry(function()
        return outcomes.execute(request, "generate", parser, utils.strip_ansi_colors, function(line)
            log.write("[gen] " .. line, "skyscraper")
            local parsed, err = parser.parse(line)
            if parsed or err or line:find("#%d+/%d+") then
                channels.SKYSCRAPER_OUTPUT:push({kind = "progress", phase = "generate",
                    run_id = request.run_id, task_id = request.task_id, source_path = request.source_path,
                    log = "[gen] " .. line})
            end
        end, is_cancelled)
    end, function(seconds)
        for i = 1, seconds * 4 do
            if is_cancelled() then break end
            if socket.sleep then socket.sleep(0.25) end
        end
    end, is_cancelled)
    local event = outcomes.event(request, "generate", result.outcome, result.category, result.error, result.title)
    event.original_filename = request.filename or request.game
    event.attempts = result.attempts
    -- Preserve Skyscraper's reported output basename for catalogue copying.
    -- This display/output label is never used for terminal task correlation.
    if not event.success and request.filename then event.title = utils.get_filename(request.filename) end
    if request.game == "fake-rom" then event.title = "fake-rom" end
    channels.SKYSCRAPER_OUTPUT:push(event)
    channels.SKYSCRAPER_GEN_OUTPUT:push({finished = true, run_id = request.run_id, game = request.game,
        platform = request.platform, task_id = request.task_id, source_path = request.source_path})
    channels.SKYSCRAPER_OUTPUT:push({log = string.format('[gen] Finished "%s"', request.game)})
    if request.game == "fake-rom" and event.success then
        local df = io.open("/tmp/scrappy_preview_done.txt", "w")
        if df then df:write("done"); df:close() end
    end
end

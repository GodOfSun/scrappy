require("globals")
local socket = require("socket")
local parser = require("lib.parser")
local rom_paths = require("lib.rom_paths")
local log = require("lib.log")
local channels = require("lib.backend.channels")
local utils = require("helpers.utils")
local pprint = require("lib.pprint")

-- local input_data = ...
-- local running  = true

while true do
    ::continue::
    -- Demand a table with command, platform, type, and game from SKYSCRAPER_INPUT
    local input_data = channels.SKYSCRAPER_GEN_INPUT:demand()

    -- Check for exit signal to terminate thread gracefully
    if input_data.exit then
        log.write("[gen] Exit signal received, terminating thread")
        break
    end

    print("\nSkyscraper received input data:")
    pprint(input_data)
    print("\n")

    -- Extract the command, platform, type, and game
    local command = input_data.command
    local current_platform = input_data.platform
    local game = utils.get_filename(input_data.game)
    local original_game = input_data.game -- Keep original for rename tracking
    local input_folder = input_data.input_folder
    local function finish()
        channels.SKYSCRAPER_GEN_OUTPUT:push({finished = true, game = original_game,
            platform = current_platform, task_id = input_data.task_id, source_path = input_data.source_path})
    end
    local function publish(title, success, err)
        channels.SKYSCRAPER_OUTPUT:push({title = title, platform = current_platform,
            success = success, error = err, original_filename = input_data.filename or original_game,
            source_path = input_data.source_path, task_id = input_data.task_id, input_folder = input_folder})
    end

    channels.SKYSCRAPER_OUTPUT:push({
        log = string.format("[gen] Queued \"%s\"", game)
    })

    local stderr_to_stdout = " 2>&1"
    local output = io.popen("nice -n 19 " .. command .. stderr_to_stdout)

    log.write(string.format("Running generate command: %s", command))
    log.write(string.format("Platform: %s | Game: %s\n", current_platform or "none", game or "none"))

    print(string.format("Running generate command: %s", command))
    -- print(string.format("Platform: %s | Game: %s\n", current_platform or "none", game or "none"))

    if not output then
        log.write("Failed to run Skyscraper")
        channels.SKYSCRAPER_OUTPUT:push({
            error = "Failed to run Skyscraper"
        })
        finish()
        goto continue
    end

    -- if game and current_platform then
    --   channels.SKYSCRAPER_OUTPUT:push({ data = { title = game, platform = current_platform }, error = nil })
    -- end

    local parsed = false
    local sent_title = false
    local result_title, result_skipped
    local had_error = false
    local aborted = false
    local last_output_time = socket.gettime()

    for line in output:lines() do
        local current_time = socket.gettime()

        -- Abort check
        local abort_sig = channels.SKYSCRAPER_ABORT:pop()
        if abort_sig and (abort_sig == true or abort_sig.abort) then
            aborted = true
            log.write(string.format("[gen] Abort signal received for %s, killing process", game))
            channels.SKYSCRAPER_OUTPUT:push({
                log = string.format("[gen] Aborted \"%s\"", game)
            })
            if output then
                output:close()
            end
            -- Kill any Skyscraper processes
            os.execute("killall -9 Skyscraper Skyscraper.aarch64 2>/dev/null")
            finish()
            goto continue
        end

        -- Update last output time since we got a line
        last_output_time = current_time
        line = utils.strip_ansi_colors(line)
        if game == "fake-rom" then
            log.write("[gen:preview] " .. line, "skyscraper")
        else
            log.write(line, "skyscraper")
        end
        local res, error, skipped, rtype = parser.parse(line)
        if input_data.source_path and rom_paths.is_path_rejection(line) then
            error = rom_paths.describe_rejection(input_data.source_path, line)
            res, skipped, rtype = nil, true, nil
        end
        if res ~= nil or error then
            parsed = true
        end
        if res ~= nil and rtype == "game" then
            result_title, result_skipped = res, skipped
            if not input_data.source_path then publish(res, not skipped) end
            sent_title = true
        end

        if error ~= nil and error ~= "" then
            log.write("ERROR: " .. error, "skyscraper")
            publish(game, false, error)
            had_error = true
            if output then
                output:close()
            end
            finish()
            goto continue
        end
    end
    if output then
        output:close()
    end

    -- One result per invocation, so a processing line cannot complete the task twice.
    if sent_title then
        if input_data.source_path then publish(result_title, not result_skipped and not had_error and not aborted) end
    else
        if not parsed then log.write(string.format("Failed to parse Skyscraper output for %s", game)) end
        publish(game, false, aborted and "Operation aborted" or nil)
    end

    -- channels.SKYSCRAPER_OUTPUT:push({ command_finished = true })

    channels.SKYSCRAPER_OUTPUT:push({
        log = string.format("[gen] Finished \"%s\"", game)
    })

    -- Signal Template Maker that preview is done
    if game == "fake-rom" then
        local df = io.open("/tmp/scrappy_preview_done.txt", "w")
        if df then
            df:write("done")
            df:close()
        end
    end

    finish()
end

function love.threaderror(thread, errorstr)
    print(errorstr)
    channels.SKYSCRAPER_OUTPUT:push({
        error = errorstr
    })
    log.write(errorstr)
end

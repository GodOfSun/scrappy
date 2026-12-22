require("globals")
local parser = require("lib.parser")
local paths = require("lib.rom_paths")
local outcomes = require("lib.scrape_outcome")
local FetchBatch = require("lib.fetch_batch")
local log = require("lib.log")
local channels = require("lib.backend.channels")
local utils = require("helpers.utils")
local wifi = require("helpers.wifi")
local socket = require("socket")
local user_config = require("helpers.config").user_config

-- Identidade do slot de workspace e número do produtor (argumentos da thread).
-- O produtor 1 usa o canal histórico; o 2 (opt-in) tem entrada própria.
local slot, worker = ...
worker = worker or 1
local input_channel = channels.fetch_inputs[worker] or channels.SKYSCRAPER_INPUT
local Workspace = require("lib.engine_workspace")
local blocked_run
-- Todo evento de uma reivindicação leva o worker e a tentativa (claim) que o escalonador
-- atribuiu; ele só aceita o terminal que bate com o grupo ativo daquele slot.
local current_claim
local function emit(event)
    if current_claim and event.run_id and event.run_id == current_claim.run_id then
        event.worker, event.claim = worker, current_claim.claim
    end
    channels.SKYSCRAPER_OUTPUT:push(event)
end
-- Falha que para a execução: avisa os outros produtores (sinal persistente, escopado pela execução).
local function stop_siblings(run_id, reason)
    if run_id then channels.FETCH_STOP:push({run_id = run_id, worker = worker, reason = reason}) end
end
local function execute(request)
    local cancelled = false
    local function is_cancelled()
        local abort = channels.SKYSCRAPER_ABORT
        local signal = abort.peek and abort:peek() or abort:pop()
        if signal and (signal == true or signal.abort) then cancelled = true end
        -- Parada de outro produtor nesta execução (não consome o sinal).
        local stop = request.run_id and channels.FETCH_STOP.peek and channels.FETCH_STOP:peek()
        if stop and stop.run_id == request.run_id and stop.worker ~= worker then cancelled = true end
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
    if request.provider_scheduling and result.provider_rejection then
        result.outcome, result.category = "pending", "provider_suspended"
    end
    return result
end

-- Fetch em lote: UM processo com todos os nomes como posicionais literais. Os
-- eventos terminais por ROM só saem depois do término do filho; a
-- reconciliação exata (cache persistido por caminho) fica com o escalonador.
local function execute_batch(input, files)
    local requests = {}
    for index, filename in ipairs(files) do
        local request = {}
        for k, v in pairs(input) do request[k] = v end
        request.filename, request.index, request.total_games = filename, index, #files
        request.task_id = input.include_file .. ":" .. index
        request.source_path = paths.source(input.rom_path, filename)
        requests[index] = request
    end
    local run = {}
    for k, v in pairs(input) do run[k] = v end
    if input.isolate and slot then run.workspace = Workspace.slot_dir(input.isolate, slot) end
    run.command = input.command .. " " .. FetchBatch.positionals(input.rom_path, files)
    run.members, run.source_path, run.filename, run.task_id = #files, nil, nil, input.include_file
    log.write(string.format("[fetch] Fetch batch started: %d ROMs (%s)", #files, tostring(input.platform)), "skyscraper")
    emit({kind = "progress", run_id = input.run_id, phase = "fetch",
        log = string.format("[fetch] Fetch batch started: %d ROMs", #files)})
    local result
    if input.run_id and blocked_run == input.run_id then
        result = {outcome = "pending", category = "pending", error = "Run stopped before this ROM"}
    else
        result = execute(run)
    end
    local events, stop = FetchBatch.events(requests, result)
    for _, event in ipairs(events) do
        event.fetch_attempted = result.exit_code ~= nil and result.exit_code < 126
        emit(event)
    end
    if stop then blocked_run = input.run_id; stop_siblings(input.run_id, result.category) end
    log.write(string.format("[fetch] Fetch batch finished: %d ROMs (%s, %s)", #files, tostring(input.platform),
        tostring(result.outcome)), "skyscraper")
    emit({kind = "phase_finished", phase = "fetch", run_id = input.run_id,
        task_id = input.include_file, include_file = input.include_file,
        log = string.format("[fetch] Fetch batch finished: %d ROMs", #files)})
end

while true do
    local input = input_channel:demand()
    if input.exit then break end
    current_claim = input.run_id and input.claim and {run_id = input.run_id, claim = input.claim} or nil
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
        if input.batch and input.filenames and input.run_id and #files > 1 then
            execute_batch(input, files)
            if input.include_file then os.remove(input.include_file) end
            goto next_input
        end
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
            event.fetch_attempted = result.exit_code ~= nil and result.exit_code < 126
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
                stop_siblings(input.run_id, result.category)
            end
        end
        if input.include_file then os.remove(input.include_file) end
        emit({kind = "phase_finished", phase = "fetch", run_id = input.run_id,
            task_id = input.include_file, include_file = input.include_file,
            log = "[fetch] Platform " .. tostring(input.platform) .. " completed"})
    end
    ::next_input::
end

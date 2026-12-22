local paths = require("lib.rom_paths")
local Workspace = require("lib.engine_workspace")
local M = {}
local marker = "__SCRAPPY_CHILD_EXIT__="

-- Lua 5.1/LuaJIT popen:close may not expose the child's exit status.
-- The shell prints the status after the child returns; EOF and close are
-- still required before interpreting that status.
-- workspace (opcional): diretório privado do slot (lib.engine_workspace); o
-- motor roda com HOME/XDG privados e o diretório só é removido depois que o
-- filho terminou.
function M.command(command, workspace)
    local finish = "printf '\\n" .. marker .. "%s\\n' \"$rc\"; exit \"$rc\""
    if workspace then
        assert(type(workspace) == "string" and workspace:find("/" .. Workspace.DIR_NAME .. "/", 1, true),
            "Invalid engine workspace")
        return Workspace.command(command, workspace, finish)
    end
    return "nice -n 19 " .. command .. " 2>&1; rc=$?; " .. finish
end

local function provider_auth(message)
    local s = message:lower()
    for _, pattern in ipairs({"unauthorized", "unauthorised", "forbidden", "authentication failed",
        "authorization failed", "invalid credentials", "missing credentials", "invalid api key",
        "invalid client", "invalid token", "access denied"}) do
        if s:find(pattern, 1, true) then return true end
    end
    return s:match("status%s*[:=]?%s*40[13]%f[%D]") or s:match("http%s+40[13]%f[%D]")
end

local function sensitive_line(message)
    local s = message:lower()
    for _, pattern in ipairs({"usercreds", "client_secret", "client-secret", "client secret", "access_token",
        "access token", "authorization:", "bearer ", "api_key", "apikey", "api key", "password"}) do
        if s:find(pattern, 1, true) then return true end
    end
end

local function rate_limited(s)
    return s:match("status%s*[:=]?%s*429%f[%D]") or s:match("http%s+429%f[%D]")
        or s:find("maxrequests", 1, true) or s:find("maxthreadsreached", 1, true)
        or s:find("rate limit", 1, true) or s:find("api closed", 1, true)
end

-- A bare 403/Forbidden can be an intermediary or service-wide failure.
-- Only explicit provider evidence authorizes other providers to continue.
local function provider_rejection(s, category)
    local diagnostic = s:match("^%s*(.-)%s*$")
    if category == "rate_limit" then
        return diagnostic:match("^http%s+429%f[%D]") ~= nil
            or diagnostic:match("^server response status%s*[:=]?%s*429%f[%D]") ~= nil
            or diagnostic:match("^maxrequests%w*%f[%W]") ~= nil
            or diagnostic:match("^maxthreadsreached%f[%W]") ~= nil
    end
    return diagnostic:match("^http%s+401%f[%D]") ~= nil
        or diagnostic:match("^server response status%s*[:=]?%s*401%f[%D]") ~= nil
        or diagnostic:match("^invalid credentials%f[%W]") ~= nil
        or diagnostic:match("^authentication failed%f[%W]") ~= nil
end

function M.classify(message)
    local s = (message or ""):lower()
    if rate_limited(s) then return "rate_limit" end
    if s:find("input/output error", 1, true) or s:find("read-only file system", 1, true)
        or s:find("no space left", 1, true) or s:find("permission denied", 1, true)
        or s:find("couldn't create cache", 1, true) or s:find("exec format", 1, true)
        or s:find("couldn't read artwork", 1, true) or s:find("qt.qpa.plugin", 1, true)
        or s:find("storage unavailable", 1, true) then return "infrastructure" end
    if provider_auth(s) then return "infrastructure" end
    if s:find("network", 1, true) or s:find("invalid / empty json", 1, true)
        or s:find("invalid/empty json", 1, true) or s:find("timed out", 1, true)
        or s:find("connection", 1, true) or s:find("server response status 5", 1, true) then return "transient" end
    if paths.is_path_rejection(s) or s:find("unsupported", 1, true)
        or s:find("no entries to scrape", 1, true) or s:find("no files to process", 1, true)
        or s:find("not found", 1, true) or s:find("match too low", 1, true) then return "rom" end
    return "infrastructure"
end

function M.new(phase)
    return {phase = phase, positive = false, skipped = false}
end

function M.observe(result, line, title, err, skipped, kind)
    local code = line:match("^" .. marker .. "(%d+)$")
    if code then result.exit_code = tonumber(code); return true end
    if line == Workspace.FAIL_MARKER then
        -- Isolamento indisponível: falha fechada, o motor não foi executado.
        result.error, result.category = "Engine workspace isolation unavailable", "infrastructure"
        return true
    end
    if not err and kind ~= "game" then
        local lower = line:lower()
        -- Generation reads cached game descriptions, which can contain words
        -- such as "forbidden" or "access denied" without a provider error.
        if result.phase == "fetch" and (provider_auth(lower) or rate_limited(lower)) then err = line end
        for _, pattern in ipairs({"input/output error", "read-only file system", "no space left",
            "permission denied", "connection timed out", "connection refused", "network disconnected",
            "server response status", "rate limit exceeded", "no entries to scrape"}) do
            if lower:find(pattern, 1, true) then err = line; break end
        end
    end
    if err then
        local category = M.classify(err)
        local auth = provider_auth(err) and category ~= "rate_limit"
        if category == "transient" or (category == "infrastructure" and not auth
            and not err:find("Cannot continue!", 1, true)) then result.shared_failure = err end
        if not result.error or category == "rate_limit"
            or (result.category ~= "rate_limit" and not result.provider_auth and
                (auth or (category == "infrastructure" and not err:find("Cannot continue!", 1, true)))) then
            local safe = category == "rate_limit" and "Provider rate limit reached" or
                (auth and "Provider authentication or authorization failed; check configured credentials") or
                (sensitive_line(err) and "Provider error (credential details redacted)") or err
            result.error, result.category, result.provider_auth = safe, category, auth
            result.provider_rejection = (auth or category == "rate_limit")
                and provider_rejection(err:lower(), category) or nil
        end
    end
    if kind == "game" and title then
        result.title = title
        if skipped then result.skipped = true end
        if line:find("found!", 1, true)
            or line:find(" completed", 1, true) and line:find("Game '", 1, true)
            or line:find("Generated artwork for", 1, true)
            or line:find("Saved artwork for", 1, true) then result.positive = true end
    end
    local count = line:match("Successfully processed games:%s*(%d+)")
    if count then result.processed = tonumber(count) end
    local skipped_count = line:match("Skipped games:%s*(%d+)")
    if skipped_count and tonumber(skipped_count) > 0 then result.skipped = true end
    return false
end

function M.finish(result, closed, cancelled)
    if cancelled then return "cancelled", "cancelled", "Operation cancelled" end
    if result.error then return "failed", result.category, result.error end
    if not closed or result.exit_code == nil then return "failed", "infrastructure", "Child exit status unavailable" end
    if result.exit_code ~= 0 then
        local category = result.skipped and result.exit_code < 126 and "rom" or "infrastructure"
        return "failed", category, "Child exited with status " .. result.exit_code
    end
    if result.skipped then return "skipped", "rom", "ROM not found or skipped" end
    -- Lote (result.members = ROMs pedidas): todas precisam ter sido processadas.
    local expected = result.members or 1
    if not result.positive or not result.processed
        or (result.aggregate and result.processed < 1)
        or (not result.aggregate and result.processed ~= expected) then
        return "failed", "rom", "No verified result for requested work"
    end
    return "success"
end

function M.event(request, phase, outcome, category, error, title)
    return {kind = "terminal", run_id = request.run_id, task_id = request.task_id,
        source_path = request.source_path, filename = request.filename,
        phase = phase, outcome = outcome, category = category, error = error,
        title = title or request.filename or request.game, platform = request.platform,
        input_folder = request.input_folder, provider = request.provider, success = outcome == "success"}
end

function M.matches(event, run_id, task, phase)
    return event.kind == "terminal" and task ~= nil and event.run_id == run_id
        and event.task_id == task.task_id and event.source_path == task.source_path
        and event.phase == phase and not task.outcome
end

-- Executions are already split into literal single-ROM commands by Classic.
-- Retry only transient failures, never a missing ROM or a throttled provider.
M.max_attempts = 3
function M.retry(run, sleep, cancelled)
    local result
    for attempt = 1, M.max_attempts do
        if cancelled() then return {outcome = "cancelled", category = "cancelled", error = "Operation cancelled"} end
        result = run(attempt)
        result.attempts = attempt
        if result.category ~= "transient" or attempt == M.max_attempts then return result end
        sleep(2 ^ attempt)
    end
    return result
end

function M.execute(request, phase, parser, strip, progress, cancelled)
    local result = M.new(phase)
    -- Untracked Tools imports can process several ROMs, without producing
    -- a per-ROM Classic success event. Tracked requests are always singular.
    result.aggregate = not request.run_id and not request.source_path and request.game == "none"
    result.members = request.members
    if cancelled() then return {outcome="cancelled", category="cancelled", error="Operation cancelled"} end
    local root = request.rom_path
    if root and nativefs and not nativefs.getInfo(root) then
        return {outcome = "failed", category = "infrastructure", error = "ROM storage unavailable: " .. root}
    end
    local output = io.popen(M.command(request.command, request.workspace))
    if not output then return {outcome = "failed", category = "infrastructure", error = "Failed to run Skyscraper"} end
    local aborted = false
    for raw in output:lines() do
        local line = strip(raw)
        if cancelled() then aborted = true end
        local title, err, skipped, kind = parser.parse(line)
        if request.source_path and paths.is_path_rejection(line) then
            err = paths.describe_rejection(request.source_path, line)
        end
        if not M.observe(result, line, title, err, skipped, kind) then
            if provider_auth(line) or sensitive_line(line) then progress("[provider detail redacted]")
            else progress(line) end
        end
    end
    local ok, closed = pcall(output.close, output)
    local outcome, category, error = M.finish(result, ok and (closed or (result.exit_code and result.exit_code ~= 0)),
        aborted or cancelled())
    -- A vanished source card is not an individual missing-file failure.
    if root and nativefs and not nativefs.getInfo(root) and outcome ~= "cancelled" then
        outcome, category, error = "failed", "infrastructure", "ROM storage unavailable: " .. root
    end
    return {outcome = outcome, category = category, error = error, title = result.title,
        provider_rejection = request.provider_scheduling and ok and result.exit_code ~= nil
            and outcome == "failed" and error == result.error and not result.shared_failure and result.provider_rejection,
        exit_code = result.exit_code, processed = result.processed}
end

return M

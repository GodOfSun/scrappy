-- Driver do smoke de release (tests/release_smoke.py). Só existe na cópia isolada:
-- o executor acrescenta um require ao main.lua dela. lib/, scenes/ e helpers/ ficam
-- iguais ao repositório; as ações passam pelos caminhos reais do Start, A e B.
local action = os.getenv("SCRAPPY_SMOKE_ACTION") or "boot"
local out = assert(io.open(assert(os.getenv("SCRAPPY_SMOKE_OUT")), "w"))
local function emit(key, value)
    out:write(key, "=", tostring(value), "\n")
    out:flush()
end

local scenes = require("lib.scenes")
local splash = require("lib.splash")
local clock = love.timer.getTime
local boot, phase, mark, pressed = clock(), "boot", nil, nil

local function upvalue(fn, wanted)
    for i = 1, 250 do
        local name, value = debug.getupvalue(fn, i)
        if not name then return nil end
        if name == wanted then return value end
    end
end

local function quit(result)
    emit("result", result)
    phase = "quit"
    love.event.quit()
end

local function done_rows(state)
    local n, total = 0, 0
    if state.checkpoint then
        for _, p in ipairs(state.checkpoint:summary().platforms) do n, total = n + p.done, total + p.total end
    end
    return n, total
end

local function report_settings()
    local config = require("helpers.config").user_config
    local settings, warnings = require("lib.scrape_settings").load(function(k) return config:read("main", k) end)
    emit("mode", settings.mode)
    emit("producers", settings.producers.count)
    emit("overlap", settings.overlap)
    emit("warnings", #warnings)
end

local function step()
    local main = scenes.states.main
    if not main or phase == "quit" then return end
    local state = upvalue(main.update, "state")
    local prep = upvalue(main.update, "prep_ctl")
    local now = clock()
    if phase == "boot" then
        local ready = splash.finished and upvalue(main.update, "initial_preview_triggered")
        if not ready or (state.loading and now - boot < 25) then return end
        report_settings()
        if action == "boot" then return quit("booted") end
        phase, mark = "started", now
        upvalue(main.load, "request_scrape")()
        local prompt = upvalue(main.keypressed, "recovery_prompt")
        emit("prompt", prompt and prompt.kind or "none")
        if prompt then
            emit("prompt_rows", prompt.rows or 0)
            if action == "prompt_cancel" then
                scenes:keypressed("escape")
                emit("prompt_closed", upvalue(main.keypressed, "recovery_prompt") == nil)
                return quit("prompt cancelled")
            end
            scenes:keypressed("return")
        elseif action == "prompt_cancel" then
            return quit("missing prompt")
        end
        return
    end
    if phase == "started" and (state.scraping or state.run_status) then phase = "running" end
    if phase == "started" and not prep:busy() and now - mark > 20 then return quit("did not start") end
    if phase ~= "running" then return end
    if action == "cancel" and state.scraping and not state.stopping and (not pressed or now - pressed > 1) then
        local done, total = done_rows(state)
        if done >= 1 and done < total then
            pressed = now
            emit("cancel_at", done .. "/" .. total)
            scenes:keypressed("escape")
        end
    end
    if state.run_status and not state.scraping and not state.stopping and not prep:busy() then
        if not state.smoke_finished then
            state.smoke_finished = now
            emit("run_status", state.run_status)
            emit("run_seconds", string.format("%.1f", now - mark))
            emit("termination_unconfirmed", state.termination_unconfirmed)
        elseif now - state.smoke_finished > 1.5 then
            quit("finished")
        end
    end
end

local update = love.update
love.update = function(dt)
    update(dt)
    local ok, err = xpcall(step, debug.traceback)
    if not ok then
        emit("driver_error", (tostring(err):gsub("\n", " | ")))
        quit("driver error")
    end
end

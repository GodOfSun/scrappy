-- Evento de estado do dashboard (/tmp/scrappy_dashboard.json).
--
-- Versão 2 é aditiva: todos os campos da versão 1 continuam com o mesmo
-- significado (clientes antigos seguem funcionando) e os novos campos trazem
-- os contadores por fase e o estado de recuperação. Só os campos listados
-- aqui são serializados, então configuração e credenciais nunca vazam.
local M = {}

M.SCHEMA = 2

local COUNT_KEYS = {"total", "cache_ready", "downloaded", "cache_hits", "generated", "consolidated",
    "resumed", "completed", "failed", "skipped", "cancelled", "pending", "publishing", "fetch_batch",
    "producers_active", "producers"}
M.COUNT_KEYS = COUNT_KEYS

local STATUSES = {idle = true, preparing = true, running = true, stopping = true, finished = true, cancelled = true, stopped = true}
local MODES = {classic = true, consumer = true}

local function escape(s)
    s = tostring(s or "")
    s = s:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n'):gsub('\r', '\\r'):gsub('\t', '\\t')
    -- Demais caracteres de controle quebrariam o JSON.
    s = s:gsub('[%z\1-\31]', function(ch) return string.format("\\u%04x", ch:byte()) end)
    return s
end
M.escape = escape

local function str(v) return '"' .. escape(v) .. '"' end

local function int(v)
    local n = tonumber(v) or 0
    if n ~= n or n == math.huge or n == -math.huge then n = 0 end
    return string.format("%d", math.floor(n))
end

local function list(items)
    local out = {}
    for _, item in ipairs(items or {}) do out[#out + 1] = str(item) end
    return "[" .. table.concat(out, ",") .. "]"
end

-- data: campos v1 (scraping, phase, platform, game, source, fetch_progress, eta,
-- elapsed, gen_done, gen_total, pending_platforms, theme, accent, shutdown,
-- finished, failed, logs) + v2 (status, mode, counts, recovery).
function M.encode(data)
    local p = {}
    p[#p + 1] = '"scraping":' .. (data.scraping and "true" or "false")
    p[#p + 1] = '"phase":' .. str(data.phase)
    p[#p + 1] = '"platform":' .. str(data.platform or "N/A")
    p[#p + 1] = '"game":' .. str(data.game or "N/A")
    p[#p + 1] = '"source":' .. str(data.source or "N/A")
    p[#p + 1] = '"fetch_progress":' .. str(data.fetch_progress)
    if data.provider_status then p[#p + 1] = '"provider_status":' .. str(data.provider_status) end
    p[#p + 1] = '"eta":' .. str(data.eta)
    p[#p + 1] = '"elapsed":' .. str(data.elapsed)
    p[#p + 1] = '"gen_done":' .. int(data.gen_done)
    p[#p + 1] = '"gen_total":' .. int(data.gen_total)
    p[#p + 1] = '"pending_platforms":' .. int(data.pending_platforms)
    -- Posição "plataforma N de M" (0/0 = desconhecida).
    p[#p + 1] = '"platform_index":' .. int(data.platform_index)
    p[#p + 1] = '"platform_count":' .. int(data.platform_count)
    p[#p + 1] = '"theme":' .. str(data.theme)
    p[#p + 1] = '"accent":' .. str(data.accent)
    if data.shutdown then p[#p + 1] = '"shutdown":true' end
    if data.finished then p[#p + 1] = '"finished":true' end
    p[#p + 1] = '"failed":' .. list(data.failed)
    p[#p + 1] = '"logs":' .. list(data.logs)

    -- v2
    p[#p + 1] = '"schema":' .. M.SCHEMA
    p[#p + 1] = '"status":' .. str(STATUSES[data.status] and data.status or (data.scraping and "running" or "idle"))
    p[#p + 1] = '"mode":' .. str(MODES[data.mode] and data.mode or "classic")
    if data.counts then
        local c = {}
        for _, key in ipairs(COUNT_KEYS) do c[#c + 1] = '"' .. key .. '":' .. int(data.counts[key]) end
        p[#p + 1] = '"counts":{' .. table.concat(c, ",") .. '}'
    end
    if data.recovery then
        p[#p + 1] = '"recovery":{"action":' .. str(data.recovery.action or "fresh")
            .. ',"resumed":' .. int(data.recovery.resumed) .. '}'
    end
    return '{' .. table.concat(p, ",") .. '}'
end

return M

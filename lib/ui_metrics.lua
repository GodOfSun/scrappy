-- Medições opcionais de responsividade (preparação e execução do scraping).
--
-- Desligado por padrão: cada chamada vira um no-op barato. Liga com
-- `timingDiagnostics = 1` em [main] do config.ini ou SCRAPPY_TIMING=1 no
-- ambiente. Registra, por execução:
--   start_to_first_render  pedido de início -> primeiro quadro desenhado
--   phase_<nome>           duração de cada fase da preparação
--   max_gap / gaps_over    maior intervalo entre updates e quantos passaram do limite
--   cancel_response        pedido de cancelamento -> estado seguro
--   maint_<nome>           pior duração de cada operação de manutenção na execução
--   peak_kb                pico do heap Lua observado (collectgarbage("count"))
-- O relógio é injetável para testes determinísticos.
local M = {}
M.__index = M

M.GAP_LIMIT = 0.100 -- alvo de engenharia: nenhuma lacuna repetida acima de 100 ms

local function noop() end
local function pack(...) return {n = select("#", ...), ...} end
local unpack = unpack or table.unpack

function M.enabled_from(read_config, getenv)
    local v = read_config and read_config("timingDiagnostics")
    if v == "1" or v == "true" then return true end
    local e = getenv and getenv("SCRAPPY_TIMING")
    return e == "1" or e == "true"
end

-- Limites superiores (s) do histograma de intervalos entre updates; o p95 é
-- o limite do balde que alcança 95% (o último balde usa o maior intervalo).
M.GAP_EDGES = {0.016, 0.033, 0.05, 0.1, 0.2, 0.5, 1, 2, 5, 10}

-- opts: enabled, clock (s), memory (KB), write (linha de log), gap_limit
function M.new(opts)
    opts = opts or {}
    local self = setmetatable({enabled = opts.enabled == true, clock = opts.clock or os.clock,
        memory = opts.memory or function() return collectgarbage("count") end,
        write = opts.write or noop, gap_limit = opts.gap_limit or M.GAP_LIMIT}, M)
    self:reset()
    return self
end

function M:reset(label)
    self.label = label
    self.values = {}
    self.order = {}
    self.started_at, self.phase_name, self.phase_at = nil, nil, nil
    self.last_tick, self.max_gap, self.gaps_over = nil, 0, 0
    self.gap_count, self.gap_sum, self.gap_buckets = 0, 0, {}
    self.cancel_at = nil
    self.peak_kb = 0
end

local function put(self, key, value)
    if self.values[key] == nil then self.order[#self.order + 1] = key end
    self.values[key] = value
end

function M:sample_memory()
    if not self.enabled then return end
    local kb = self.memory()
    if kb and kb > self.peak_kb then self.peak_kb = kb end
end

function M:start(label)
    if not self.enabled then return end
    self:reset(label)
    self.started_at = self.clock()
    self.last_tick = self.started_at
    self:sample_memory()
end

function M:first_render()
    if not self.enabled or not self.started_at or self.values.start_to_first_render then return end
    put(self, "start_to_first_render", self.clock() - self.started_at)
end

-- Fecha a fase anterior e abre a próxima (nil só fecha).
function M:phase(name)
    if not self.enabled or not self.started_at then return end
    local now = self.clock()
    if self.phase_name then
        local key = "phase_" .. self.phase_name
        put(self, key, (self.values[key] or 0) + (now - self.phase_at))
    end
    self.phase_name, self.phase_at = name, now
    self:sample_memory()
end

-- Uma vez por update: mede o intervalo desde o update anterior.
function M:tick()
    if not self.enabled or not self.started_at then return end
    local now = self.clock()
    if self.last_tick then
        local gap = now - self.last_tick
        if gap > self.max_gap then self.max_gap = gap end
        if gap > self.gap_limit then self.gaps_over = self.gaps_over + 1 end
        self.gap_count, self.gap_sum = self.gap_count + 1, self.gap_sum + gap
        local bucket = #M.GAP_EDGES + 1
        for i, edge in ipairs(M.GAP_EDGES) do
            if gap <= edge then bucket = i; break end
        end
        self.gap_buckets[bucket] = (self.gap_buckets[bucket] or 0) + 1
    end
    self.last_tick = now
end

-- Média e p95 (limite do balde) dos intervalos entre updates desde start.
function M:gap_stats()
    if self.gap_count == 0 then return 0, 0 end
    local target, seen = math.ceil(self.gap_count * 0.95), 0
    local p95 = self.max_gap
    for i = 1, #M.GAP_EDGES + 1 do
        seen = seen + (self.gap_buckets[i] or 0)
        if seen >= target then p95 = M.GAP_EDGES[i] and math.min(M.GAP_EDGES[i], self.max_gap) or self.max_gap; break end
    end
    return self.gap_sum / self.gap_count, p95
end

function M:cancel_requested()
    if not self.enabled or not self.started_at or self.cancel_at then return end
    self.cancel_at = self.clock()
end

function M:cancel_settled()
    if not self.enabled or not self.cancel_at or self.values.cancel_response then return end
    put(self, "cancel_response", self.clock() - self.cancel_at)
end

-- Executa fn medindo sua duração; guarda o pior caso por nome.
function M:measure(name, fn, ...)
    if not self.enabled then return fn(...) end
    local t0 = self.clock()
    local r = pack(fn(...))
    self:record(name, self.clock() - t0)
    return unpack(r, 1, r.n)
end

-- Guarda o pior caso de uma duração medida em outro lugar (ex.: no worker).
function M:record(name, elapsed)
    if not self.enabled or not self.started_at or type(elapsed) ~= "number" then return end
    local key = "maint_" .. name
    if (self.values[key] or -1) < elapsed then put(self, key, elapsed) end
end

function M:snapshot()
    local out = {}
    for _, key in ipairs(self.order) do out[key] = self.values[key] end
    out.max_gap, out.gaps_over, out.peak_kb = self.max_gap, self.gaps_over, self.peak_kb
    out.mean_gap, out.p95_gap = self:gap_stats()
    return out
end

-- Linha de log estável e fácil de filtrar (grep "Timing:").
function M:report(reason)
    if not self.enabled or not self.started_at then return nil end
    -- Fecha o intervalo em aberto: trabalho feito no mesmo update que chama report
    -- (sem nenhum tick depois de start) também é uma lacuna sem desenhar.
    self:tick()
    self:phase(nil)
    local parts = {}
    for _, key in ipairs(self.order) do
        parts[#parts + 1] = string.format("%s=%.0fms", key, self.values[key] * 1000)
    end
    parts[#parts + 1] = string.format("max_gap=%.0fms", self.max_gap * 1000)
    parts[#parts + 1] = string.format("gaps_over_%dms=%d", self.gap_limit * 1000, self.gaps_over)
    local mean_gap, p95_gap = self:gap_stats()
    parts[#parts + 1] = string.format("mean_gap=%.1fms", mean_gap * 1000)
    parts[#parts + 1] = string.format("p95_gap=%.0fms", p95_gap * 1000)
    parts[#parts + 1] = string.format("peak_kb=%.0f", self.peak_kb)
    local line = string.format("Timing: %s%s %s", self.label or "run", reason and (" [" .. reason .. "]") or "",
        table.concat(parts, " "))
    self.write(line)
    return line
end

return M

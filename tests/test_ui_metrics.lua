-- Instrumentação opcional com relógio determinístico.
local Metrics = require("lib.ui_metrics")

local now = 0
local function clock() return now end
local lines = {}
local mem = 100

-- Desligado: nada é medido nem escrito, e measure ainda devolve o resultado.
local off = Metrics.new({clock = clock, write = function(l) lines[#lines + 1] = l end})
off:start("x"); off:first_render(); off:phase("cache"); off:tick()
assert(off:report() == nil and #lines == 0, "desligado não registra")
local a, b = off:measure("op", function(x, y) return x + y, "ok" end, 2, 3)
assert(a == 5 and b == "ok", "measure repassa retornos mesmo desligado")

assert(Metrics.enabled_from(function(k) return k == "timingDiagnostics" and "1" or nil end))
assert(not Metrics.enabled_from(function() return "0" end, function() return nil end))
assert(Metrics.enabled_from(function() return nil end, function(k) return k == "SCRAPPY_TIMING" and "1" or nil end))

local m = Metrics.new({enabled = true, clock = clock, memory = function() return mem end,
    write = function(l) lines[#lines + 1] = l end})
m:start("prep classic")
now = 0.030; m:tick(); m:first_render()
m:phase("cache")
now = 0.050; m:tick()
now = 0.250; m:tick()       -- lacuna de 200 ms (acima do limite de 100 ms)
mem = 900
m:phase("discovery")
now = 0.300; m:tick()
m:cancel_requested()
now = 0.340; m:cancel_settled()
m:first_render()             -- só a primeira conta
local r1, r2 = m:measure("checkpoint_flush", function() now = now + 0.015; return true, "x" end)
assert(r1 == true and r2 == "x")
m:measure("checkpoint_flush", function() now = now + 0.005 end) -- o pior caso fica

local s = m:snapshot()
local function near(x, y) return math.abs(x - y) < 1e-9 end
assert(near(s.start_to_first_render, 0.030), "primeiro quadro")
assert(near(s.phase_cache, 0.220), "duração da fase cache")
assert(near(s.max_gap, 0.200) and s.gaps_over == 1, "maior lacuna e contagem acima do limite")
assert(near(s.cancel_response, 0.040), "resposta ao cancelamento")
assert(near(s.maint_checkpoint_flush, 0.015), "pior manutenção")
assert(s.peak_kb == 900, "pico de memória")
-- Média e p95 dos 4 intervalos (30, 20, 200 e 50 ms); o p95 cai no balde de 200 ms.
assert(near(s.mean_gap, 0.075) and near(s.p95_gap, 0.200), "média e p95 dos intervalos")

local line = m:report("cancelled")
assert(line and line:find("^Timing: prep classic %[cancelled%]"), line)
assert(line:find("start_to_first_render=30ms", 1, true) and line:find("max_gap=200ms", 1, true), line)
assert(line:find("phase_discovery=", 1, true) and line:find("gaps_over_100ms=1", 1, true), line)
assert(#lines == 1)

-- Fases repetidas somam (a preparação alterna descoberta/validação por plataforma).
now = 0
m:start("again")
m:phase("discovery"); now = 0.010
m:phase("validation"); now = 0.030
m:phase("discovery"); now = 0.035
m:phase(nil)
s = m:snapshot()
assert(near(s.phase_discovery, 0.015) and near(s.phase_validation, 0.020))

print("test_ui_metrics: OK")

-- Trabalho síncrono entre start e report, sem nenhum tick: a lacuna aparece no relatório.
lines = {}
now = 10
m:start("run consumer")
now = 18.6                   -- 8,6 s presos no mesmo update
line = m:report("finished")
assert(line:find("max_gap=8600ms", 1, true) and line:find("gaps_over_100ms=1", 1, true), line)

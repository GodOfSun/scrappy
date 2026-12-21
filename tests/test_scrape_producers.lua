local S = require("lib.scrape_settings")
local P = require("lib.scrape_producers")

local function reader(values)
    return function(key) return values[key] end
end

-- Config antiga (chaves ausentes): padrão 1, sem aviso, Classic intacto.
local old, warnings = S.load(reader({concurrentGeneration = "5"}))
assert(old.producers.count == 1 and #warnings == 0 and old.mode == "classic" and old.concurrency == 5)

-- Validação: ausente, vazio, fracionário, fora da faixa e não numérico.
assert(P.validate(nil) == 1 and P.validate("") == 1)
for _, good in ipairs({"1", "2"}) do assert(P.validate(good) == tonumber(good) and not select(2, P.validate(good))) end
for _, bad in ipairs({"0", "3", "-1", "1.5", "abc", "inf", "nan", "1e9"}) do
    local value, why = P.validate(bad)
    assert(value == 1 and why, "contagem inválida aceita: " .. bad)
    local cfg, w = S.load(reader({scrapePipelineMode = "consumer", pipelineProducers = bad}))
    assert(cfg.producers.count == 1 and #w == 1, "load deve restaurar o padrão: " .. bad)
end

-- Classic não muda quando o valor existe.
local classic = S.load(reader({pipelineProducers = "2", concurrentGeneration = "4"}))
assert(classic.mode == "classic" and classic.concurrency == 4 and classic.classic_concurrency == 4)

-- Plano efetivo: só com todos os pré-requisitos.
local base = {scrapePipelineMode = "consumer", pipelineProducers = "2", pipelineOverlap = "1",
    pipelineProducerProviders = "TheGamesDB, igdb"}
local env = {isolated = true, mem_available_mb = 4000}
local function plan(values, e)
    local merged = {}
    for k, v in pairs(base) do merged[k] = v end
    for k, v in pairs(values or {}) do merged[k] = v == false and nil or v end
    return P.plan(S.load(reader(merged)), e or env)
end
local ok = plan()
assert(ok.producers == 2 and #ok.notes == 0 and ok.fetch_size == 1)
assert(plan({pipelineProducers = false}).producers == 1, "ausente = 1")
assert(plan({pipelineProducers = "1"}).producers == 1)
local off = plan({pipelineOverlap = false}); assert(off.producers == 1 and #off.notes == 1, "overlap desligado = serial")
local classic_plan = plan({scrapePipelineMode = "classic"}); assert(classic_plan.producers == 1)
local noiso = plan(nil, {isolated = false, mem_available_mb = 4000}); assert(noiso.producers == 1 and #noiso.notes == 1)
local noprov = plan({pipelineProducerProviders = false}); assert(noprov.producers == 1 and #noprov.notes == 1)
assert(plan({pipelineProducers = "9"}).producers == 1, "valor inválido cai no padrão")
-- Pré-requisitos ausentes: nunca habilita em silêncio.
assert(P.plan({mode = "consumer", overlap = true}, env).producers == 1)

-- Autorização do provedor (sem diferenciar maiúsculas; nada herdado entre provedores).
local cfg = S.load(reader(base))
assert(P.authorized(cfg.producers, "thegamesdb") and P.authorized(cfg.producers, "IGDB"))
assert(not P.authorized(cfg.producers, "screenscraper") and not P.authorized(cfg.producers, nil))

-- Lote com dois produtores: reduzido a 1 salvo opt-in explícito + memória medida.
local batched = {pipelineFetchBatchSize = "10", pipelineFetchBatchProviders = "thegamesdb"}
local function with(extra, e)
    local v = {}
    for k, x in pairs(batched) do v[k] = x end
    for k, x in pairs(extra or {}) do v[k] = x end
    return plan(v, e)
end
local denied = with(); assert(denied.producers == 2 and denied.fetch_size == 1 and #denied.notes == 1)
local allowed = with({pipelineProducerBatches = "1"}); assert(allowed.fetch_size == 10 and #allowed.notes == 0)
local unknown = with({pipelineProducerBatches = "1"}, {isolated = true})
assert(unknown.producers == 2 and unknown.fetch_size == 1 and #unknown.notes == 1, "memória desconhecida reduz o lote")
local low = with({pipelineProducerBatches = "1"}, {isolated = true, mem_available_mb = 500})
assert(low.fetch_size == 1 and low.producers == 2, "pouca memória reduz o lote sem ligar mais concorrência")
-- Um produtor: lote inalterado.
assert(with({pipelineProducers = "1"}).fetch_size == 10)

-- MemAvailable de /proc/meminfo.
assert(P.mem_available_mb(function() return "MemTotal: 1000 kB\nMemAvailable:  524288 kB\n" end) == 512)
assert(P.mem_available_mb(function() return nil end) == nil and P.mem_available_mb(function() return "x" end) == nil)

-- Controle da tela de configurações: cada opção grava um valor válido; trocar de modo preserva a contagem.
for i = 1, #S.PRODUCER_OPTIONS do
    local v = S.producers_value(i)
    assert(v >= P.MIN and v <= P.MAX and S.producers_index(v) == i)
end
assert(S.producers_index(nil) == 1 and S.producers_index(9) == #S.PRODUCER_OPTIONS and S.producers_index(0) == 1)
local toggled = S.load(reader({scrapePipelineMode = S.mode_value(1), pipelineProducers = tostring(S.producers_value(2))}))
assert(toggled.mode == "classic" and toggled.producers.count == 2, "a contagem sobrevive à troca de modo")
assert(P.plan(toggled, env).producers == 1, "Classic nunca usa o pool")
local back_to_consumer = S.load(reader({scrapePipelineMode = S.mode_value(2), pipelineProducers = "2", pipelineOverlap = "1",
    pipelineProducerProviders = "igdb"}))
assert(P.plan(back_to_consumer, env).producers == 2)

print("test_scrape_producers: OK")

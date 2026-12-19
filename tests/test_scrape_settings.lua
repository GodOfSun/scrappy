local S = require("lib.scrape_settings")

local function reader(values)
    return function(key) return values[key] end
end

-- Instalação existente: chaves novas ausentes -> Classic, controles preservados.
local old, warnings = S.load(reader({concurrentGeneration = "5", parseCache = "1"}))
assert(old.mode == "classic", "config antiga deve ficar em Classic")
assert(old.concurrency == 5 and old.classic_concurrency == 5, "concorrência Classic preservada")
assert(old.batch == 25 and old.resume == true, "padrões seguros: lote 25, retomada ativa")
assert(#warnings == 0, "config antiga não gera aviso")

-- Consumer sem override: lote 25, um produtor + um consumidor.
local consumer = S.load(reader({scrapePipelineMode = "consumer", concurrentGeneration = "8"}))
assert(consumer.mode == "consumer" and consumer.batch == 25, "Consumer usa lote 25")
assert(consumer.concurrency == 1, "Consumer nunca reinterpreta concurrentGeneration")
assert(consumer.classic_concurrency == 8, "valor Classic preservado para a volta")
assert(consumer.overlap == false, "sobreposição continua opt-in")

-- Nome interno anterior continua aceito.
assert(S.load(reader({scrapePipelineMode = "pipeline"})).mode == "consumer")
-- Alternar modos: valores gravados sempre válidos.
assert(S.mode_value(1) == "classic" and S.mode_value(2) == "consumer")
assert(S.mode_index("consumer") == 2 and S.mode_index("classic") == 1)
assert(S.load(reader({scrapePipelineMode = S.mode_value(2)})).mode == "consumer")
assert(S.load(reader({scrapePipelineMode = S.mode_value(1)})).mode == "classic")

-- Modo desconhecido: Classic com aviso.
local unknown, w2 = S.load(reader({scrapePipelineMode = "turbo"}))
assert(unknown.mode == "classic" and #w2 == 1, "modo desconhecido volta a Classic")

-- Lote inválido: rejeitado e restaurado ao padrão, nunca usado.
for _, bad in ipairs({"0", "-3", "51", "2.5", "abc", "inf", "nan", "1e9"}) do
    local value, why = S.validate_batch(bad)
    assert(value == 25 and why, "lote inválido aceito: " .. bad)
    local cfg, w = S.load(reader({scrapePipelineMode = "consumer", pipelineBatchTarget = bad}))
    assert(cfg.batch == 25 and #w == 1, "load deve restaurar lote válido: " .. bad)
end
for _, good in ipairs({"1", "10", "25", "50"}) do
    local value, why = S.validate_batch(good)
    assert(value == tonumber(good) and not why, "lote válido rejeitado: " .. good)
end

-- Fila nunca menor que o lote.
assert(S.load(reader({pipelineBatchTarget = "40", pipelineQueueCapacity = "10"})).queue >= 40)

-- Controles da tela: cada opção é um lote válido; índice do valor atual.
for i = 1, #S.BATCH_OPTIONS do
    local v = S.batch_value(i)
    assert(v >= S.BATCH_MIN and v <= S.BATCH_MAX)
    assert(S.batch_index(v) == i)
end
assert(S.BATCH_OPTIONS[S.batch_index(25)] == "25")

-- Retomada desativável.
assert(S.load(reader({resumeJobs = "0"})).resume == false)

-- Concorrência Classic limitada a 1..8.
assert(S.load(reader({concurrentGeneration = "99"})).concurrency == 8)
assert(S.load(reader({concurrentGeneration = "0"})).concurrency == 1)

print("test_scrape_settings: OK")

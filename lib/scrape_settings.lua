-- Configurações do modo de scraping (Classic/Consumer), lidas de [main].
--
-- Compatibilidade: chaves ausentes significam Classic com os controles
-- existentes preservados. Consumer é opt-in e sempre roda com um produtor e
-- um consumidor; concurrentGeneration só vale para Classic e nunca é
-- reinterpretado como limite do Consumer.
local FetchBatch = require("lib.fetch_batch")
local Producers = require("lib.scrape_producers")
local M = {}

M.MODES = {"classic", "consumer"}
M.MODE_LABELS = {classic = "Classic", consumer = "Consumer (experimental)"}
M.BATCH_DEFAULT = 25
-- Limites do lote no RG35XX: o lote nunca passa da fila do produtor
-- (pipelineQueueCapacity, padrão 50); valores maiores só atrasam a publicação.
M.BATCH_MIN, M.BATCH_MAX = 1, 50
M.BATCH_OPTIONS = {"5", "10", "15", "20", "25", "30", "40", "50"}
M.QUEUE_DEFAULT = 50
M.CONCURRENCY_DEFAULT, M.CONCURRENCY_MAX = 3, 8

-- scrapePipelineMode=pipeline é o nome interno anterior do Consumer.
local MODE_ALIASES = {classic = "classic", consumer = "consumer", pipeline = "consumer"}

local function integer(value)
    local n = tonumber(value)
    if n and n == n and n ~= math.huge and n ~= -math.huge and n == math.floor(n) then return n end
    return nil
end

-- Valida um tamanho de lote. Devolve o valor válido e, se o informado era
-- inválido, o motivo (o chamador restaura o padrão, nunca inicia com ele).
function M.validate_batch(value)
    if value == nil or value == "" then return M.BATCH_DEFAULT end
    local n = integer(value)
    if not n then return M.BATCH_DEFAULT, "batch size must be a whole number" end
    if n < M.BATCH_MIN or n > M.BATCH_MAX then
        return M.BATCH_DEFAULT, string.format("batch size must be between %d and %d", M.BATCH_MIN, M.BATCH_MAX)
    end
    return n
end

function M.normalize_mode(value)
    return MODE_ALIASES[tostring(value or ""):lower()] or "classic"
end

-- read(key) -> string|nil (ex.: function(k) return user_config:read("main", k) end).
-- Devolve as configurações efetivas e a lista de avisos para o log/UI.
function M.load(read)
    local warnings = {}
    local raw_mode = read("scrapePipelineMode")
    local mode = M.normalize_mode(raw_mode)
    if raw_mode and raw_mode ~= "" and not MODE_ALIASES[tostring(raw_mode):lower()] then
        warnings[#warnings + 1] = "unknown scrape mode '" .. tostring(raw_mode) .. "'; using Classic"
    end
    local batch, why = M.validate_batch(read("pipelineBatchTarget"))
    if why then warnings[#warnings + 1] = why .. "; using " .. M.BATCH_DEFAULT end
    local queue = integer(read("pipelineQueueCapacity"))
    if not queue or queue < batch then queue = math.max(M.QUEUE_DEFAULT, batch) end
    local concurrency = integer(read("concurrentGeneration")) or M.CONCURRENCY_DEFAULT
    concurrency = math.max(1, math.min(M.CONCURRENCY_MAX, concurrency))
    -- Fetch em lote: independente do lote de publicação; padrão 1 (individual).
    local fetch_batch, fetch_warnings = FetchBatch.load(read)
    for _, warning in ipairs(fetch_warnings) do warnings[#warnings + 1] = warning end
    -- Pool de produtores: padrão 1; o plano efetivo sai de lib.scrape_producers.plan.
    local producers, producer_warnings = Producers.load(read)
    for _, warning in ipairs(producer_warnings) do warnings[#warnings + 1] = warning end
    return {
        fetch_batch = fetch_batch,
        producers = producers,
        mode = mode,
        batch = batch,
        queue = queue,
        resume = read("resumeJobs") ~= "0",
        overlap = read("pipelineOverlap") == "1",
        -- Classic: workers de geração configurados. Consumer: 1 produtor + 1 consumidor.
        concurrency = mode == "classic" and concurrency or 1,
        classic_concurrency = concurrency,
    }, warnings
end

-- Índices dos controles da tela de configurações.
function M.mode_index(mode)
    return mode == "consumer" and 2 or 1
end

function M.batch_index(batch)
    local best, best_diff = 1, math.huge
    for i, option in ipairs(M.BATCH_OPTIONS) do
        local diff = math.abs(tonumber(option) - batch)
        if diff < best_diff then best, best_diff = i, diff end
    end
    return best
end

-- Valores a gravar ao trocar um controle (sempre válidos).
function M.mode_value(index) return index == 2 and "consumer" or "classic" end

-- Contagem de produtores (1..2): sempre um valor válido gravado.
M.PRODUCER_OPTIONS = {"1", "2"}
function M.producers_index(count) return math.max(1, math.min(#M.PRODUCER_OPTIONS, tonumber(count) or 1)) end
function M.producers_value(index) return (Producers.validate(M.PRODUCER_OPTIONS[index])) end

function M.batch_value(index)
    return (M.validate_batch(M.BATCH_OPTIONS[index]))
end

return M

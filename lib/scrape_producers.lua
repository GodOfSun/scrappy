-- Pool de produtores (fetch) do Consumer: configuração e plano efetivo.
--
-- Padrão 1 (serial, como antes). 2 é opt-in e só vale quando TODOS os
-- pré-requisitos estão presentes; qualquer dúvida mantém 1, com o motivo
-- registrado para o log/UI. Nunca há mais de um gerador nem um publicador
-- extra, e o Classic não é afetado.
--
--   pipelineProducers          1..2 (padrão 1)
--   pipelineOverlap            precisa estar ligado (já existente)
--   engineWorkspaces           o isolamento do HOME do motor precisa estar ativo
--   pipelineProducerProviders  provedores AUTORIZADOS a ter dois fetches ao mesmo
--                              tempo (cota/limite do serviço: decisão do usuário)
--   pipelineProducerBatches    1 permite lote > 1 com dois produtores, se houver
--                              memória livre medida; padrão 0 (lote efetivo = 1)
local FetchBatch = require("lib.fetch_batch")
local M = {}

M.DEFAULT, M.MIN, M.MAX = 1, 1, 2
-- RSS de pico observado no motor com lote 10-25 foi 231-253 MB (tests/batched_fetch_trace.md);
-- uma só amostra não prova um orçamento seguro, então exigimos folga larga por produtor
-- mais uma reserva para o app, o publicador e o sistema.
M.BATCH_ENGINE_MB, M.BATCH_RESERVE_MB = 260, 256

local function integer(value)
    local n = tonumber(value)
    if n and n == n and n ~= math.huge and n ~= -math.huge and n == math.floor(n) then return n end
end

-- Devolve o valor válido e, se o informado era inválido, o motivo.
function M.validate(value)
    if value == nil or value == "" then return M.DEFAULT end
    local n = integer(value)
    if not n then return M.DEFAULT, "producer count must be a whole number" end
    if n < M.MIN or n > M.MAX then
        return M.DEFAULT, string.format("producer count must be between %d and %d", M.MIN, M.MAX)
    end
    return n
end

-- read(key) -> string|nil, como em lib.scrape_settings.
function M.load(read)
    local count, why = M.validate(read("pipelineProducers"))
    local warnings = {}
    if why then warnings[1] = why .. "; using " .. M.DEFAULT end
    return {count = count, providers = FetchBatch.parse_providers(read("pipelineProducerProviders")),
        batches = read("pipelineProducerBatches") == "1"}, warnings
end

function M.authorized(settings, provider)
    return settings ~= nil and provider ~= nil and settings.providers[tostring(provider):lower()] == true
end

-- MemAvailable (MB) de /proc/meminfo; nil quando não puder ser lido (desconhecido).
function M.mem_available_mb(read_file)
    local text = read_file and read_file("/proc/meminfo")
    local kb = type(text) == "string" and text:match("MemAvailable:%s*(%d+)%s*kB")
    return kb and math.floor(tonumber(kb) / 1024) or nil
end

-- Plano efetivo de uma execução. settings: lib.scrape_settings.load; env:
-- {isolated = bool, mem_available_mb = n|nil}. Devolve
-- {producers, fetch_size, notes} (notes: motivos visíveis no log/UI).
function M.plan(settings, env)
    env = env or {}
    local producers = settings.producers or {count = M.DEFAULT, providers = {}, batches = false}
    local fetch = settings.fetch_batch and settings.fetch_batch.size or 1
    local notes = {}
    local plan = {producers = 1, fetch_size = fetch, notes = notes}
    if producers.count <= 1 then return plan end
    local function serial(reason)
        notes[#notes + 1] = "Producers: 1 (" .. reason .. ")"
        return plan
    end
    if settings.mode ~= "consumer" then return serial("Classic mode uses its own scheduling") end
    if not settings.overlap then return serial("pipelineOverlap is off") end
    if not env.isolated then return serial("engine workspace isolation is unavailable") end
    if not env.provider_scheduling and next(producers.providers) == nil then
        return serial("no provider authorized in pipelineProducerProviders")
    end
    plan.producers = producers.count
    -- Lote com vários produtores: só com opt-in explícito e memória livre medida.
    if fetch > 1 then
        local need = plan.producers * M.BATCH_ENGINE_MB + M.BATCH_RESERVE_MB
        local why
        if not producers.batches then
            why = "batching with several producers needs pipelineProducerBatches=1"
        elseif not env.mem_available_mb then
            why = "available memory could not be measured"
        elseif env.mem_available_mb < need then
            why = string.format("%d MB available, %d MB needed", env.mem_available_mb, need)
        end
        if why then
            plan.fetch_size = 1
            notes[#notes + 1] = "Fetch batch reduced to 1 (" .. why .. ")"
        end
    end
    return plan
end

return M

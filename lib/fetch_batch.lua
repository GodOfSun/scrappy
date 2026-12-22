-- Fetch em lote do Consumer: um único processo do motor para várias ROMs.
--
-- Opt-in e conservador: tamanho 1 (padrão) mantém o caminho individual
-- provado. Só entram em lote nomes cuja forma posicional literal foi
-- demonstrada (tests/batched_fetch_trace.md) e provedores explicitamente
-- habilitados em pipelineFetchBatchProviders; nada é inferido de um
-- provedor para outro.
local paths = require("lib.rom_paths")
local outcomes = require("lib.scrape_outcome")
local M = {}

M.DEFAULT, M.MIN, M.MAX = 1, 1, 25

local function integer(value)
    local n = tonumber(value)
    if n and n == n and n ~= math.huge and n ~= -math.huge and n == math.floor(n) then return n end
end

-- Devolve o tamanho válido e, se o informado era inválido, o motivo.
function M.validate_size(value)
    if value == nil or value == "" then return M.DEFAULT end
    local n = integer(value)
    if not n then return M.DEFAULT, "fetch batch size must be a whole number" end
    if n < M.MIN or n > M.MAX then
        return M.DEFAULT, string.format("fetch batch size must be between %d and %d", M.MIN, M.MAX)
    end
    return n
end

-- "screenscraper, igdb" -> {screenscraper = true, igdb = true}. Nomes inválidos são ignorados.
function M.parse_providers(value)
    local set = {}
    for name in tostring(value or ""):gmatch("[^,%s]+") do
        name = name:lower()
        if name:match("^[%w_]+$") then set[name] = true end
    end
    return set
end

-- read(key) -> string|nil, como em lib.scrape_settings.
function M.load(read)
    local size, why = M.validate_size(read("pipelineFetchBatchSize"))
    local warnings = {}
    if why then warnings[1] = why .. "; using " .. M.DEFAULT end
    return {size = size, providers = M.parse_providers(read("pipelineFetchBatchProviders"))}, warnings
end

-- Nomes que o lote não consegue representar de forma literal e segura ficam no
-- caminho individual: vazios, controles, quebras de linha e espaços nas pontas.
function M.name_safe(filename)
    if type(filename) ~= "string" or filename == "" then return false end
    if filename:find("[%z\1-\31\127]") then return false end
    if filename:match("^%s") or filename:match("%s$") then return false end
    return true
end

function M.enabled(settings, provider)
    return settings ~= nil and settings.size > 1 and provider ~= nil and settings.providers[tostring(provider):lower()] == true
end

-- Predicado de companhia para Pipeline:set_fetch_batch: a ROM só acompanha a primeira se
-- compartilhar plataforma, pasta de origem física, refresh e provedor habilitado, e se o nome for seguro.
-- provider_of(platform) -> provedor efetivo do fetch daquela plataforma.
function M.compatible(settings, provider_of)
    return function(entry, first)
        return M.name_safe(entry.filename)
            and entry.platform_path == first.platform_path and entry.input_folder == first.input_folder
            and entry.platform == first.platform and (entry.refresh or false) == (first.refresh or false)
            and M.enabled(settings, provider_of(entry.platform, entry))
    end
end

-- Argumentos posicionais literais (um por ROM), na ordem do manifesto.
function M.positionals(directory, filenames)
    local parts = {}
    for i, filename in ipairs(filenames) do parts[i] = paths.positional(directory, filename) end
    return table.concat(parts, " ")
end

-- Eventos terminais por ROM depois que o filho terminou. O progresso nunca é
-- prova: falha de infraestrutura/cancelamento vale para todos; qualquer outra
-- falha parcial vira category "batch" e é reconciliada pelo cache persistido
-- (cada ROM individualmente), nunca por posição ou título.
function M.events(requests, result)
    local events = {}
    local stop = result.category == "infrastructure" or result.category == "rate_limit"
        or result.category == "transient" or result.outcome == "cancelled"
    for _, request in ipairs(requests) do
        local outcome, category = result.outcome, result.category
        if outcome ~= "success" and not stop and category ~= "provider_suspended" then
            outcome, category = "failed", "batch"
        end
        local event = outcomes.event(request, "fetch", outcome, category, result.error)
        event.attempts, event.batch = result.attempts, #requests
        -- Saída limpa do filho (status 0, sem erro): o cache verificado depois dela, de uma ROM que não
        -- estava no cache ao planejar, é evidência do fetch deste processo (não só de cache antigo).
        -- (category "rom" com status 0 é só "alguma ROM sem resultado", ex.: não encontrada no provedor.)
        event.exit_clean = result.exit_code == 0 and (result.category == nil or result.category == "rom") or nil
        events[#events + 1] = event
    end
    return events, stop
end

return M

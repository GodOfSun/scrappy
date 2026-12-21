local channels = {
    LOG_INPUT = love.thread.getChannel("log"),
    SKYSCRAPER_INPUT = love.thread.getChannel("skyscraper_input"),
    SKYSCRAPER_OUTPUT = love.thread.getChannel("skyscraper_output"),
    SKYSCRAPER_GEN_INPUT = love.thread.getChannel("skyscraper_generate_input"),
    SKYSCRAPER_GAME_QUEUE = love.thread.getChannel("skyscraper_midleware"),
    SKYSCRAPER_GEN_OUTPUT = love.thread.getChannel("skyscraper_generate_output"),
    TASK_OUTPUT = love.thread.getChannel("task_output"),
    SKYSCRAPER_ABORT = love.thread.getChannel("skyscraper_abort"),
    -- Worker de E/S da preparação (lib/backend/prep_backend.lua)
    PREP_REQUEST = love.thread.getChannel("prep_request"),
    PREP_RESULT = love.thread.getChannel("prep_result"),
    -- Publicador único de artes no catálogo (lib/backend/publication_backend.lua)
    PUBLICATION_REQUEST = love.thread.getChannel("publication_request"),
    PUBLICATION_RESULT = love.thread.getChannel("publication_result"),
    PUBLICATION_ABORT = love.thread.getChannel("publication_abort"),
    -- Segundo produtor (opt-in): entrada própria, para o escalonador escolher o slot.
    SKYSCRAPER_INPUT_2 = love.thread.getChannel("skyscraper_input_2"),
    -- Parada entre produtores (falha de provedor/infraestrutura). Persistente (peek) e
    -- escopada pela execução; limpa em restart_threads. Não substitui o término confirmado.
    FETCH_STOP = love.thread.getChannel("skyscraper_fetch_stop")
}

-- Entrada de cada slot de produtor, por número (1 = canal histórico).
channels.fetch_inputs = {channels.SKYSCRAPER_INPUT, channels.SKYSCRAPER_INPUT_2}
channels.MAX_FETCH_WORKERS = #channels.fetch_inputs

return channels

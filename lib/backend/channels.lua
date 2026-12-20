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
    PUBLICATION_ABORT = love.thread.getChannel("publication_abort")
}

return channels

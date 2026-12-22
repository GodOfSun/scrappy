-- Normalize internal or umbrella platform keys to peas/Skyscraper keys
local function normalize_platform(platform)
    if not platform then
        return platform
    end
    -- Map internal distinctions to real Skyscraper platform IDs
    local map = {
        ["pcengine_"] = "pcengine", -- SuperGrafx shares Skyscraper platform with PC Engine
        ["coleco_"] = "coleco" -- Umbrella SVI - ColecoVision - SG1000 uses coleco in Skyscraper
    }
    local normalized = map[platform] or platform
    return (type(normalized) == "string") and normalized:lower() or normalized
end

-- Escape special shell characters in filenames
-- Escape shell characters for filenames
local function escape_shell_arg(arg)
    if not arg then
        return arg
    end
    -- Escape backslash, quote, dollar, and backtick
    -- Retain literal characters inside quotes
    local escaped = arg:gsub('\\', '\\\\') -- Backslash first
    escaped = escaped:gsub('"', '\\"') -- Double quotes
    escaped = escaped:gsub('%$', '\\$') -- Dollar signs
    escaped = escaped:gsub('`', '\\`') -- Backticks
    escaped = escaped:gsub('\n', '\\n') -- Newlines
    return escaped
end

require("globals")
local rom_paths = require("lib.rom_paths")
local cache_lock = require("lib.cache_lock")
local Workspace = require("lib.engine_workspace")

local json = require("lib.json")
local log = require("lib.log")
local channels = require("lib.backend.channels")
local utils = require("helpers.utils")
local skyscraper_config = require("helpers.config").skyscraper_config

local skyscraper = {
    base_command = "./Skyscraper",
    module = "screenscraper",
    config_path = "",
    peas_json = {}
}

local fetch_threads = {}  -- Produtores (fetch): 1 por padrão, 2 se o pool for habilitado
local fetch_thread_count = 1
local gen_threads = {}  -- Pool of generation threads for true parallel artwork generation
local gen_thread_count = 1  -- Will be updated from config
-- Cada geração de threads recebe slots de workspace novos: um slot nunca é
-- reutilizado enquanto o processo anterior ainda puder estar ativo.
local thread_epoch = 0
local workspace_base = nil  -- <WORK_DIR>/data (raiz de engine-workspaces)

-- O escalonador escolhe o slot do produtor (command.worker); o padrão é o 1.
local function push_cache_command(command)
    local input = channels.fetch_inputs[command.worker or 1]
    if not input and command.worker == nil then input = channels.SKYSCRAPER_INPUT end
    if not input then return false end
    input:push(command)
    return true
end

local function push_gen_command(command)
    if channels.SKYSCRAPER_GEN_INPUT then
        channels.SKYSCRAPER_GEN_INPUT:push(command)
    end
end

-- Slot de workspace do produtor n: o 1 mantém o nome histórico (e-N-fetch).
local function fetch_slot_id(n)
    return Workspace.slot_id(thread_epoch, "fetch", n > 1 and n or nil)
end

local function start_fetch_thread(n)
    local thread = love.thread.newThread("lib/backend/skyscraper_backend.lua")
    fetch_threads[n] = thread
    -- Argumentos: identidade do slot de workspace (usada só com isolamento) e número do produtor.
    thread:start(fetch_slot_id(n), n)
end

local function create_threads()
    log.write(string.format("Creating Skyscraper threads (%d fetch, %d generation workers)",
        fetch_thread_count, gen_thread_count))
    thread_epoch = thread_epoch + 1
    fetch_threads = {}
    gen_threads = {}
    for i = 1, gen_thread_count do
        gen_threads[i] = love.thread.newThread("lib/backend/skyscraper_generate_backend.lua")
    end
    for n = 1, fetch_thread_count do start_fetch_thread(n) end
    for i = 1, #gen_threads do
        gen_threads[i]:start(Workspace.slot_id(thread_epoch, "gen", i))
    end
    log.write(string.format("Skyscraper threads started (%d fetch, %d generation workers)",
        #fetch_threads, #gen_threads))
end

-- Garante n produtores vivos (só cresce; um produtor ocioso não consome processos do motor).
function skyscraper.ensure_fetch_workers(n)
    n = math.max(1, math.min(channels.MAX_FETCH_WORKERS, tonumber(n) or 1))
    fetch_thread_count = math.max(fetch_thread_count, n)
    for i = #fetch_threads + 1, fetch_thread_count do start_fetch_thread(i) end
    return #fetch_threads
end

function skyscraper.fetch_worker_count() return #fetch_threads end

local function clear_fetch_channels()
    for _, input in ipairs(channels.fetch_inputs) do input:clear() end
    channels.FETCH_STOP:clear()
end

function skyscraper.restart_threads()
    log.write("Restarting Skyscraper threads")

    -- A persistent abort signal is visible to every worker before the kill.
    -- (Não é o único mecanismo: o kill abaixo e o exit de cada thread também valem.)
    channels.SKYSCRAPER_ABORT:push(true)
    -- CRITICAL: Kill any running Skyscraper processes (todos os produtores e geradores)
    -- Forces io.popen to return for blocked threads
    os.execute("killall -9 Skyscraper Skyscraper.aarch64 2>/dev/null")

    -- Clear all channels to remove any pending work
    clear_fetch_channels()
    channels.SKYSCRAPER_GEN_INPUT:clear()
    channels.SKYSCRAPER_GAME_QUEUE:clear()
    channels.SKYSCRAPER_OUTPUT:clear()
    channels.SKYSCRAPER_GEN_OUTPUT:clear()

    -- Send exit signals to ALL fetch threads (cada um na própria entrada) and ALL gen threads
    for n = 1, #fetch_threads do
        channels.fetch_inputs[n]:push({ exit = true })
    end
    for i = 1, #gen_threads do
        channels.SKYSCRAPER_GEN_INPUT:push({
            exit = true
        })
    end

    -- Wait for threads to terminate. A stopped worker has returned from its
    -- popen close, so its Skyscraper child has exited and been reaped.
    -- Returns whether that termination was confirmed for every worker.
    local all_stopped = false
    local timeout = 3.0
    local start_time = love.timer.getTime()
    while love.timer.getTime() - start_time < timeout do
        all_stopped = true
        for n = 1, #fetch_threads do
            if fetch_threads[n] and fetch_threads[n]:isRunning() then
                all_stopped = false
                channels.fetch_inputs[n]:push({ exit = true })
            end
        end
        for i = 1, #gen_threads do
            if gen_threads[i] and gen_threads[i]:isRunning() then
                all_stopped = false
                channels.SKYSCRAPER_GEN_INPUT:push({ exit = true })
            end
        end

        if all_stopped then
            log.write("All threads terminated successfully")
            break
        end

        love.timer.sleep(0.1)
    end

    -- Check for errors
    for n = 1, #fetch_threads do
        local err = fetch_threads[n] and fetch_threads[n]:getError()
        if err then
            log.write(string.format("Fetch thread %d error: %s", n, err))
        end
    end
    for i = 1, #gen_threads do
        if gen_threads[i] then
            local err = gen_threads[i]:getError()
            if err then
                log.write(string.format("Gen thread %d error: %s", i, err))
            end
        end
    end

    -- Clear all channels
    channels.SKYSCRAPER_ABORT:clear()
    clear_fetch_channels()
    channels.SKYSCRAPER_GEN_INPUT:clear()
    channels.SKYSCRAPER_GAME_QUEUE:clear()
    channels.SKYSCRAPER_OUTPUT:clear()
    channels.SKYSCRAPER_GEN_OUTPUT:clear()

    -- Término confirmado de todos os filhos: os workspaces privados podem sair.
    -- Sem confirmação eles ficam (o processo pode ainda estar ativo).
    if all_stopped and workspace_base then Workspace.remove_all(workspace_base) end

    -- Create and start new threads
    create_threads()
    log.write("Skyscraper threads restarted successfully")
    return all_stopped
end

-- Returns the preferred module for a given platform
-- Ports always use TheGamesDB, other platforms respect Advanced Tools selection
function skyscraper.is_ports(platform)
    return platform ~= nil and (normalize_platform(platform) == "ports"
        or tostring(platform):lower():find("ports", 1, true) ~= nil)
end

local function get_default_module_for(platform)
    if not platform then return "screenscraper" end
    -- Ports: use IGDB if explicitly selected, otherwise fall back to TheGamesDB
    -- ScreenScraper lacks port and PC game coverage
    if skyscraper.is_ports(platform) then
        if skyscraper.module == "igdb" then
            return "igdb"
        end
        return "thegamesdb"
    end

    -- Use user's Advanced Tools selection if set
    if skyscraper.module and skyscraper.module ~= "" then
        return skyscraper.module
    end

    -- Fall back to peas.json scraper list
    local entry = skyscraper.peas_json[normalize_platform(platform)]
    local scrapers = entry and entry.scrapers
    if scrapers and #scrapers > 0 then
        -- Prefer ScreenScraper when available for broader coverage
        for _, s in ipairs(scrapers) do
            if s == "screenscraper" then
                return "screenscraper"
            end
        end
        -- Fallback to the first declared scraper for the platform
        return scrapers[1]
    end
    -- Global default fallback
    return "screenscraper"
end

-- Stable, non-secret routing identity for checkpoint compatibility.
function skyscraper.provider_profile()
    local routes = {"selected=" .. tostring(skyscraper.module or ""),
        "default=" .. get_default_module_for("psp"), "ports=" .. get_default_module_for("ports")}
    for platform in pairs(skyscraper.peas_json) do
        routes[#routes + 1] = platform .. "=" .. get_default_module_for(platform)
    end
    table.sort(routes)
    return table.concat(routes, ";")
end

function skyscraper.init(config_path, binary)
    log.write("Initializing Skyscraper")
    workspace_base = WORK_DIR .. "/data"
    -- Sobras de uma execução interrompida (nenhum filho nosso está ativo ainda).
    Workspace.remove_all(workspace_base)
    skyscraper.config_path = WORK_DIR .. "/" .. config_path
    skyscraper.base_command = "env QT_QPA_PLATFORM=offscreen NO_COLOR=1 ./" .. binary

    -- Load saved scraper module from config
    local configs = require("helpers.config")
    local user_config = configs.user_config
    if user_config then
        local saved_module = user_config:read("main", "scraperModule")
        if saved_module and saved_module ~= "" then
            skyscraper.module = saved_module
            log.write("Loaded scraper module preference: " .. saved_module)
        end

        -- Read concurrency setting to determine how many generation threads to spawn
        local concurrent_cfg = user_config:read("main", "concurrentGeneration")
        local concurrent = tonumber(concurrent_cfg or "") or 3
        if concurrent < 1 then concurrent = 1 end
        if concurrent > 8 then concurrent = 8 end
        gen_thread_count = concurrent
    end

    -- Spawns generation worker threads
    create_threads()

    -- Load peas.json file
    local peas_file = nativefs.read(string.format("%s/static/.skyscraper/peas.json", WORK_DIR))
    if peas_file then
        local ok, decoded = pcall(json.decode, peas_file)
        if ok then
            skyscraper.peas_json = decoded
        else
            log.write("Failed to decode peas.json file: " .. tostring(decoded))
        end
    else
        log.write("Unable to load peas.json file")
    end

    push_cache_command({
        command = string.format("%s -v", skyscraper.base_command),
        version = true
    })

    -- Check if fake-rom artwork is missing and initialize if necessary
    local sample_check = WORK_DIR .. "/sample/media/covers/fake-rom.png"
    local info = nativefs.getInfo(sample_check)
    if not info then
        local saved_preset = "Streets of Rage"
        if user_config then
            local p = user_config:read("main", "samplePreset")
            if p and p ~= "" then
                saved_preset = p
            end
        end
        log.write("Fake-rom artwork missing, initializing with preset: " .. saved_preset)
        if skyscraper.apply_sample_preset(saved_preset) then
            local artwork_xml = "box2d"
            if skyscraper_config then
                local saved = skyscraper_config:read("main", "artworkXml")
                if saved and saved ~= "" then
                    local utils = require("helpers.utils")
                    artwork_xml = utils.strip_quotes(saved)
                end
            end
            skyscraper.update_sample(artwork_xml)
        end
    end

end

function skyscraper.get_gen_thread_count()
    return gen_thread_count
end

-- Shutdown function to clean up backend processes on app exit
function skyscraper.shutdown()
    log.write("Shutting down Skyscraper backend")

    -- Send abort signal to each generation thread
    for i = 1, #gen_threads do
        channels.SKYSCRAPER_ABORT:push({ abort = true })
    end

    -- Kill any running Skyscraper processes
    os.execute("killall -9 Skyscraper.aarch64 2>/dev/null")
    os.execute("killall -9 Skyscraper 2>/dev/null")

    -- Clear all channels to unblock threads
    clear_fetch_channels()
    channels.SKYSCRAPER_GEN_INPUT:clear()
    channels.SKYSCRAPER_GAME_QUEUE:clear()
    channels.SKYSCRAPER_OUTPUT:clear()
    channels.SKYSCRAPER_GEN_OUTPUT:clear()
end

function skyscraper.filename_matches_extension(filename, platform)
    local pea_key = normalize_platform(platform)
    local formats = skyscraper.peas_json[pea_key] and skyscraper.peas_json[pea_key].formats
    if not formats then
        log.write("Unable to determine file formats for platform " .. (pea_key or tostring(platform)))
        return true
    end

    -- .zip and .7z are added by default
    -- https://gemba.github.io/skyscraper/PLATFORMS/#sample-usecase-adding-platform-satellaview
    local match_patterns = {'%.*%.zip$', '%.*%.7z$'}
    -- Heuristic: accept common DOSBox Pure/SVN formats when platform is 'pc'
    if pea_key == 'pc' then
        local extra_pc = {'%.*%.exe$', '%.*%.com$', '%.*%.bat$', '%.*%.dosz$', '%.*%.iso$', '%.*%.img$', '%.*%.cue$',
                          '%.*%.m3u$'}
        for _, p in ipairs(extra_pc) do
            table.insert(match_patterns, p)
        end
    end
    -- Convert patterns to Lua-compatible patterns
    for _, pattern in ipairs(formats) do
        local lua_pattern = pattern:gsub("%*", ".*"):gsub("%.", "%%.")
        -- Add '$' to ensure the pattern matches the end of the string
        lua_pattern = lua_pattern .. "$"
        table.insert(match_patterns, lua_pattern)
    end

    -- Check if a file matches any of the patterns
    local lower_filename = filename:lower()
    for _, pattern in ipairs(match_patterns) do
        if lower_filename:match(pattern:lower()) then
            return true
        end
    end

    return false
end

local function generate_command(config)
    if config.fetch == nil then
        config.fetch = false
    end
    if config.use_config == nil then
        config.use_config = true
    end
    if config.module == nil then
        config.module = skyscraper.module
    end

    local command = ""
    if config.platform then
        command = string.format('%s -p %s', command, normalize_platform(config.platform))
    end
    if config.fetch then
        command = string.format('%s -s %s', command, config.module)
        command = string.format('%s --verbosity 1 --stderr', command)
        if config.single_thread then command = command .. " -t 1" end
    end
    if config.use_config then
        command = string.format('%s -c %s', command, rom_paths.quote(skyscraper.config_path))
    else
        command = string.format('%s -c /dev/null', command)
    end
    if config.cache then
        command = string.format('%s -d %s', command, rom_paths.quote(config.cache))
    end
    if config.input then
        command = string.format('%s -i %s', command, rom_paths.quote(config.input))
    end
    if config.include_from then
        command = string.format('%s --includefrom %s', command, rom_paths.quote(config.include_from))
    end
    if config.artwork then
        command = string.format('%s -a %s', command, rom_paths.quote(config.artwork))
    end
    if config.flags and next(config.flags) then
        command = string.format('%s --flags %s', command, table.concat(config.flags, ","))
    end
    -- Custom query for refine search
    if config.query and config.query ~= "" then
        local query_str = escape_shell_arg(config.query)
        command = string.format('%s --query "%s"', command, query_str)
        if config.min_match == nil then
            config.min_match = 0
        end
    end
    if config.min_match ~= nil then
        command = string.format('%s -m %d', command, config.min_match)
    end
    -- Add startat flag for resuming
    if config.start_at then
        command = string.format('%s --startat %s', command, rom_paths.quote(config.start_at))
    end
    -- Force regeneration of media even if it already exists
    if config.refresh then
        command = string.format('%s --refresh', command)
    end
    if config.gamelist then
        command = string.format('%s -g %s', command, rom_paths.quote(config.gamelist))
    end
    if config.output then
        command = string.format('%s -o %s', command, rom_paths.quote(config.output))
    end

    -- Use 'pegasus' frontend for simpler gamelist generation
    command = string.format('%s -f pegasus', command)

    -- Performance optimization: If running multiple parallel workers, 
    -- Force single threaded workers to avoid core contention
    -- Networking can still use multiple threads during fetch
    if not config.fetch and gen_thread_count > 1 then
        command = string.format('%s -t 1', command)
    end

    -- Pass the ROM filename as a single positional argument at the end
    if config.rom then
        command = string.format('%s %s', command, rom_paths.positional(config.input, config.rom))
    end

    -- Log the command for debugging
    log.write(string.format("Generated command: %s", command))
    return command
end

-- Actual platform cache of the config-based scrape invocations built by
-- fetch_artwork and update_artwork_chunk (-p <platform> -c <config>, no -d).
function skyscraper.cache_key(platform)
    return cache_lock.resolve({platform = platform, use_config = true, config = skyscraper_config})
end

-- Isolamento do HOME/XDG do motor por slot (lib.engine_workspace). Decidido por
-- execução em begin_bulk; execuções avulsas (ferramentas, prévia) são
-- barradas durante uma execução em lote e usam o HOME estático.
local bulk = {active = false, isolate = false, explicit = {}}

function skyscraper.begin_bulk(settings, user_setting)
    local concurrent
    if settings and settings.mode == "consumer" then
        concurrent = settings.overlap == true
    else
        concurrent = gen_thread_count > 1
    end
    bulk.active, bulk.explicit = true, {}
    bulk.isolate = workspace_base ~= nil and Workspace.wanted(user_setting, concurrent)
    log.write(string.format("Engine bulk run: workspace isolation %s", bulk.isolate and "on" or "off"))
    return bulk.isolate
end

function skyscraper.end_bulk()
    bulk.active, bulk.isolate = false, false
end

-- Raiz absoluta dos workspaces privados (init usa <WORK_DIR>/data).
function skyscraper.set_workspace_base(path) workspace_base = path end

function skyscraper.bulk_active() return bulk.active end
function skyscraper.isolation_enabled() return bulk.isolate end

-- Só isola quando o cache real é explícito (chave não global): sem isso o
-- motor usaria um cache padrão dentro do HOME privado.
local function isolation_for(platform)
    if not bulk.isolate then return nil end
    local key = platform and normalize_platform(platform) or "none"
    if bulk.explicit[key] == nil then
        bulk.explicit[key] = skyscraper.cache_key(platform) ~= cache_lock.GLOBAL
        if not bulk.explicit[key] then
            log.write("Workspace isolation skipped for " .. key .. ": cache location is not explicit (serialized)")
        end
    end
    return bulk.explicit[key] and workspace_base or nil
end

function skyscraper.run(command, input_folder, platform, op, game, metadata)
    local payload = metadata or {}
    if bulk.active and not payload.run_id then
        -- Ferramentas e prévias não tocam o motor/cache durante a execução em lote.
        log.write("Engine request refused during a bulk run: " .. tostring(op or "generate"))
        return false
    end
    if payload.run_id then payload.isolate = isolation_for(platform) end
    payload.command = skyscraper.base_command .. command
    payload.platform = platform or "none"
    payload.op = op or "generate"
    payload.game = game or "none"
    payload.input_folder = input_folder
    if payload.op == "generate" then
        push_gen_command(payload)
    else
        return push_cache_command(payload)
    end
end

function skyscraper.change_artwork(artworkXml)
    skyscraper_config:insert("main", "artworkXml", '"' .. artworkXml .. '"')
    skyscraper_config:save()
end

function skyscraper.update_sample(artwork_path)
    local command = generate_command({
        use_config = false,
        platform = "megadrive",
        cache = WORK_DIR .. "/sample",
        input = WORK_DIR .. "/sample",
        artwork = artwork_path,
        flags = {"unattend"},
        refresh = true,
        output = WORK_DIR .. "/sample/media"
    })
    skyscraper.run(command, "N/A", "N/A", "generate", "fake-rom")
end

function skyscraper.custom_update_artwork(platform, cache, input, artwork)
    local command = generate_command({
        use_config = false,
        platform = platform,
        cache = cache,
        input = input,
        artwork = artwork,
        flags = {"unattend"}
    })
    skyscraper.run(command)
end

local function append_flag(flags, flag)
    for _, existing in ipairs(flags) do
        if existing == flag then
            return
        end
    end
    table.insert(flags, flag)
end

local function append_enabled_media_flags(flags)
    local manuals_cfg = skyscraper_config:read("main", "manuals") or "false"
    if utils.strip_quotes(manuals_cfg) == "true" then
        append_flag(flags, "manuals")
    end

    local videos_cfg = skyscraper_config:read("main", "videos") or "false"
    if utils.strip_quotes(videos_cfg) == "true" then
        append_flag(flags, "videos")
    end
end

-- Provedor efetivo do fetch desta plataforma (o mesmo que fetch_artwork usa).
function skyscraper.fetch_provider(platform)
    return get_default_module_for(platform)
end

function skyscraper.supports_fetch_platform(platform)
    return skyscraper.peas_json[normalize_platform(platform)] ~= nil
end

-- batch (opcional): o fetch roda um único processo com todos os `filenames`
-- como argumentos posicionais literais (tests/batched_fetch_trace.md).
-- worker/claim (opcionais): slot do produtor e tentativa atribuídos pelo escalonador;
-- voltam em todo evento do claim (tests/parallel_producers_trace.md).
function skyscraper.fetch_artwork(rom_path, input_folder, platform, start_at, include_from, refresh, filenames, run_id, batch, worker, claim, route)
    local flags = {"unattend"}
    if not refresh then
        table.insert(flags, "onlymissing")
    end
    append_enabled_media_flags(flags)

    local provider = route or get_default_module_for(platform)
    local command = generate_command({
        platform = platform,
        input = rom_path,
        fetch = true,
        module = provider,
        single_thread = route ~= nil,
        flags = flags,
        start_at = start_at,
        -- Known single-ROM tasks use literal positional arguments in the worker.
        -- Keep the include file only as the unique batch manifest and cleanup token.
        include_from = not filenames and include_from or nil,
        refresh = refresh
    })
    return skyscraper.run(command, input_folder, platform, "update", nil, {
        rom_path = rom_path, include_file = include_from, filenames = filenames, run_id = run_id,
        provider = provider, batch = batch == true or nil, worker = worker, claim = claim,
        provider_scheduling = route ~= nil
    })
end

function skyscraper.update_artwork(rom_path, rom, input_folder, platform, artwork)
    local artwork = WORK_DIR .. "/templates/" .. artwork .. ".xml"

    local update_command = generate_command({
        platform = platform,
        input = rom_path,
        artwork = artwork,
        rom = rom,
        refresh = true
    })
    skyscraper.run(update_command, input_folder, platform, "generate", rom, {
        source_path = rom_paths.source(rom_path, rom), filename = rom, rom_path = rom_path
    })
end

-- work_dir (opcional): diretório de trabalho exclusivo da tarefa. A lista
-- Pegasus vai para work_dir e as mídias para work_dir/media, então tarefas
-- concorrentes nunca compartilham metadados nem imagens geradas.
function skyscraper.update_artwork_chunk(rom_path, include_file, input_folder, platform, artwork, chunk_id, filename, run_id, work_dir)
    local artwork = WORK_DIR .. "/templates/" .. artwork .. ".xml"

    local update_command = generate_command({
        platform = platform,
        input = rom_path,
        artwork = artwork,
        -- Skyscraper 3.21.2 collapses adjacent spaces in --includefrom.
        -- The filename is known for production single-ROM chunks, so use argv instead.
        include_from = not filename and include_file or nil,
        rom = filename,
        refresh = true,
        gamelist = work_dir,
        output = work_dir and (work_dir .. "/media") or nil
    })
    skyscraper.run(update_command, input_folder, platform, "generate", filename or ("chunk-" .. chunk_id), {
        task_id = chunk_id, include_file = include_file, filename = filename, run_id = run_id, rom_path = rom_path,
        source_path = filename and rom_paths.source(rom_path, filename) or nil, work_dir = work_dir
    })
end

function skyscraper.fetch_single(rom_path, rom, input_folder, platform, flags, query)
    flags = flags or {"unattend"}
    append_enabled_media_flags(flags)

    local fetch_command = generate_command({
        platform = platform,
        input = rom_path,
        fetch = true,
        module = get_default_module_for(platform),
        rom = rom,
        flags = flags,
        query = query, -- Custom search query for refine search
        refresh = true  -- Force refresh to fetch newly enabled resource types
    })
    skyscraper.run(fetch_command, input_folder, platform, "fetch", rom, {rom_path = rom_path})
end

function skyscraper.custom_import(rom_path, platform)
    local command = generate_command({
        platform = platform,
        input = rom_path,
        module = "import",
        fetch = true
    })
    skyscraper.run(command, "N/A", platform, "import")
end

function skyscraper.get_sample_presets()
    local presets_dir = WORK_DIR .. "/sample/presets"
    return nativefs.getDirectoryItems(presets_dir) or {}
end

function skyscraper.apply_sample_preset(preset_name)
    local preset_dir = WORK_DIR .. "/sample/presets/" .. preset_name
    local types = {"cover", "marquee", "screenshot", "texture", "wheel"}
    
    for _, t in ipairs(types) do
        local src = preset_dir .. "/" .. t .. ".png"
        local dest_dir = WORK_DIR .. "/sample/" .. t .. "s/screenscraper"
        local dest = dest_dir .. "/fake-rom"
        
        -- Copy file if it exists
        local info = nativefs.getInfo(src)
        if info then
             local data = nativefs.read(src)
             if data then
                 -- Ensure destination directory exists
                 nativefs.createDirectory(WORK_DIR .. "/sample/" .. t .. "s")
                 nativefs.createDirectory(dest_dir)
                 nativefs.write(dest, data)
             end
        end
    end

    -- Update db.xml
    local db_path = WORK_DIR .. "/sample/db.xml"
    local db_content = nativefs.read(db_path)
    if db_content then
        -- Find the title resource line and replace its content
        local pattern = '(<resource [^>]*type="title"[^>]*>)(.-)(</resource>)'
        local new_content = db_content:gsub(pattern, function(a, b, c)
            return a .. preset_name .. c
        end)
        nativefs.write(db_path, new_content)
    end
    
    return true
end

function skyscraper.get_cache_platforms()
    local cache_dir = WORK_DIR .. "/data/cache"
    local items = nativefs.getDirectoryItems(cache_dir)
    local platforms = {}
    for _, item in ipairs(items or {}) do
        local info = nativefs.getInfo(cache_dir .. "/" .. item)
        if info and info.type == "directory" then
            table.insert(platforms, item)
        end
    end
    table.sort(platforms)
    return platforms
end

function skyscraper.parse_cache_db(platform)
    local db_path = WORK_DIR .. "/data/cache/" .. platform .. "/db.xml"
    if not nativefs.getInfo(db_path) then return {} end
    
    local f = nativefs.newFile(db_path)
    if not f:open("r") then return {} end
    local content = f:read()
    f:close()

    local titles = {}
    -- Matches <resource id="HASH" type="title" ... >TITLE</resource>
    for id, title in content:gmatch('<resource id="([^"]+)" type="title"[^>]*>([^<]+)</resource>') do
        titles[id] = title
    end
    return titles
end

function skyscraper.get_cache_roms(platform)
    local titles = skyscraper.parse_cache_db(platform)
    local roms = {}
    
    -- Check all source subfolders in covers/ to find which hashes exist
    local covers_base = WORK_DIR .. "/data/cache/" .. platform .. "/covers"
    local source_modules = nativefs.getDirectoryItems(covers_base)
    local existing_hashes = {}
    for _, module in ipairs(source_modules or {}) do
        local items = nativefs.getDirectoryItems(covers_base .. "/" .. module)
        for _, h in ipairs(items or {}) do
            existing_hashes[h] = true
        end
    end

    for id, title in pairs(titles) do
        if existing_hashes[id] then
            table.insert(roms, { title = title, hash = id })
        end
    end
    
    table.sort(roms, function(a, b) return a.title:lower() < b.title:lower() end)
    return roms
end

-- Internal helper to find media across various Skyscraper modules
local function find_media_in_cache(platform, type_name, hash)
    local type_to_folder = {
        cover = "covers",
        marquee = "marquees",
        screenshot = "screenshots",
        texture = "textures",
        wheel = "wheels"
    }
    local folder_name = type_to_folder[type_name]
    if not folder_name then return nil end
    
    local base_path = WORK_DIR .. "/data/cache/" .. platform .. "/" .. folder_name
    if not nativefs.getInfo(base_path) then return nil end
    
    -- Priority modules
    local modules = {"screenscraper", "thegamesdb", "igdb", "local", "raw", "import"}
    
    for _, mod in ipairs(modules) do
        local path = base_path .. "/" .. mod .. "/" .. hash
        if nativefs.getInfo(path) then
            return path
        end
    end
    
    -- Fallback: check any other subfolders
    local all_subs = nativefs.getDirectoryItems(base_path)
    for _, sub in ipairs(all_subs or {}) do
        -- Skip if we already checked it in priority
        local checked = false
        for _, p in ipairs(modules) do if p == sub then checked = true break end end
        
        if not checked then
            local path = base_path .. "/" .. sub .. "/" .. hash
            if nativefs.getInfo(path) then
                return path
            end
        end
    end
    
    return nil
end

function skyscraper.get_missing_media(platform, hash)
    local missing = {}
    local order = {"cover", "marquee", "screenshot", "texture", "wheel"}
    for _, type in ipairs(order) do
        if not find_media_in_cache(platform, type, hash) then
            table.insert(missing, type)
        end
    end
    return missing
end

function skyscraper.create_preset(platform, hash, preset_name)
    local preset_dir = WORK_DIR .. "/sample/presets/" .. preset_name
    if not nativefs.createDirectory(preset_dir) then
        -- Second attempt in case it already exists or simple creation fails
        local info = nativefs.getInfo(preset_dir)
        if not (info and info.type == "directory") then
            return false
        end
    end
    
    local types = {"cover", "marquee", "screenshot", "texture", "wheel"}
    
    for _, type in ipairs(types) do
        local src = find_media_in_cache(platform, type, hash)
        if src then
            local dest = preset_dir .. "/" .. type .. ".png"
            local data = nativefs.read(src)
            if data then
                nativefs.write(dest, data)
            end
        end
    end
    return true
end

function skyscraper.delete_preset(preset_name)
    -- Protect the default preset
    if preset_name == "Streets of Rage" then return false end
    
    local preset_dir = WORK_DIR .. "/sample/presets/" .. preset_name
    local info = nativefs.getInfo(preset_dir)
    if not info then return false end
    
    -- Recursive delete directory on device
    os.execute(string.format('rm -rf "%s"', preset_dir))
    return true
end

local function get_alias_map_paths()
    local paths = {}
    local seen = {}

    local static_path = WORK_DIR .. "/static/.skyscraper/aliasMap.csv"
    paths[#paths + 1] = static_path
    seen[static_path] = true

    local home = os.getenv("HOME")
    if home and home ~= "" then
        local home_path = home .. "/.skyscraper/aliasMap.csv"
        if not seen[home_path] then
            paths[#paths + 1] = home_path
            seen[home_path] = true
        end
    end

    return paths
end

function skyscraper.get_rom_base_name(rom)
    if not rom then return "" end
    local filename = rom:match("([^/\\]+)$") or rom
    return filename:match("(.+)%.[^.]+$") or filename
end

function skyscraper.set_alias(base_name, alias_name)
    if not base_name or base_name == "" or not alias_name or alias_name == "" then
        return
    end

    local clean_base = base_name:gsub('"', ''):gsub(';', '')
    local clean_alias = alias_name:gsub('"', ''):gsub(';', '')

    local paths = get_alias_map_paths()
    for _, target_path in ipairs(paths) do
        local parent_dir = target_path:match("(.+)/[^/]+$")
        if parent_dir then
            nativefs.createDirectory(parent_dir)
        end

        local lines = {}
        local found = false
        local content = nativefs.read(target_path)
        if content then
            for line in content:gmatch("([^\r\n]+)") do
                local trimmed = line:match("^%s*(.-)%s*$")
                if trimmed ~= "" and not trimmed:match("^#") then
                    local b = trimmed:match('^"([^"]+)";') or trimmed:match('^([^;]+);')
                    if b then
                        b = b:match('^%s*"?%s*(.-)%s*"?%s*$')
                    end
                    if b == clean_base then
                        lines[#lines + 1] = string.format('"%s";"%s"', clean_base, clean_alias)
                        found = true
                    else
                        lines[#lines + 1] = line
                    end
                else
                    lines[#lines + 1] = line
                end
            end
        end

        if not found then
            lines[#lines + 1] = string.format('"%s";"%s"', clean_base, clean_alias)
        end

        local new_content = table.concat(lines, "\n") .. "\n"
        nativefs.write(target_path, new_content)
    end
end

function skyscraper.remove_alias(base_name)
    if not base_name or base_name == "" then
        return
    end

    local clean_base = base_name:gsub('"', ''):gsub(';', '')
    local paths = get_alias_map_paths()
    for _, target_path in ipairs(paths) do
        local content = nativefs.read(target_path)
        if content then
            local lines = {}
            local changed = false
            for line in content:gmatch("([^\r\n]+)") do
                local trimmed = line:match("^%s*(.-)%s*$")
                if trimmed ~= "" and not trimmed:match("^#") then
                    local b = trimmed:match('^"([^"]+)";') or trimmed:match('^([^;]+);')
                    if b then
                        b = b:match('^%s*"?%s*(.-)%s*"?%s*$')
                    end
                    if b == clean_base then
                        changed = true
                    else
                        lines[#lines + 1] = line
                    end
                else
                    lines[#lines + 1] = line
                end
            end
            if changed then
                local new_content = #lines > 0 and (table.concat(lines, "\n") .. "\n") or ""
                nativefs.write(target_path, new_content)
            end
        end
    end
end

skyscraper.get_module_name = get_default_module_for


return skyscraper

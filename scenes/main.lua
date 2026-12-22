require("globals")
local pprint = require("lib.pprint")
local skyscraper = require("lib.skyscraper")
local rom_paths = require("lib.rom_paths")
local log = require("lib.log")
local scenes = require("lib.scenes")
local sound = require("lib.sound")
local loading = require("lib.loading")
local channels = require("lib.backend.channels")
local configs = require("helpers.config")
local utils = require("helpers.utils")
local artwork = require("helpers.artwork")
local muos = require("helpers.muos")
local wifi = require("helpers.wifi")
local splash = require("lib.splash")

local component = require "lib.gui.badr"
local button = require "lib.gui.button"
local label = require "lib.gui.label"
local select = require "lib.gui.select"
local listitem = require "lib.gui.listitem"
local popup = require "lib.gui.popup"
local output_log = require "lib.gui.output_log"
local scroll_container = require "lib.gui.scroll_container"
local progress = require "lib.gui.progress"
local icon = require "lib.gui.icon"
local icon_input = require "helpers.input"
local footer_factory = require "lib.gui.footer"


local menu, info_window, scraping_window, footer, start_generation_phase, selectionComponent

local user_config, skyscraper_config = configs.user_config, configs.skyscraper_config
local theme = configs.theme
local loader = loading.new("highlight", 1)

local w_width, w_height = love.window.getMode()
local quit_pending = false
local quit_timer = 0
local QUIT_DELAY = 0.15
local padding = 10 * _G.scale
local canvas = love.graphics.newCanvas(w_width, w_height)
local sample_media_root = "sample/media"
local default_cover_path = sample_media_root .. "/covers/fake-rom.png"
local cover_preview_path = default_cover_path
local output_priority = {"box", "preview", "splash"}
local cover_preview
local wifi_icon
local offline_icon
local wifi_connected = true
local offline_mode = false -- Offline mode setting to disable network checks
local wifi_check_timer = 0

local main = {}

local templates = {}
local current_template = 1
-- Debounce configuration for preview generation in seconds
local preview_debounce = 0.6
local scheduled_preview_at = nil
local scheduled_template_index = nil

local scrape_modes = {"Scrape All", "Scrape Only Missing Artwork"}
local current_scrape_mode = 1
local scrape_missing_only = false
local showing_core_reminder = false -- Tracks if the core assignment reminder popup is active
local reminder_fade = 0
local core_reminder_dismissed = false -- Tracking if it was dismissed during this session

-- Dashboard server state
local dashboard_server_running = false
local initial_preview_triggered = false
local dashboard_server_ip = nil
local dashboard_write_timer = 0
local dashboard_state_file = "/tmp/scrappy_dashboard.json"
local dashboard_fetch_progress = "0/0"
local dashboard_eta = "Calculating..."
local dashboard_elapsed = "00:00"
local dashboard_log_lines = {}
local dashboard_cached_ip = nil -- Cached before scraping starts to avoid blocking network probe

-- Load button icons for popup buttons
local button_a_icon, button_b_icon, button_x_icon
pcall(function() button_a_icon = love.graphics.newImage("assets/inputs/switch_button_a.png") end)
pcall(function() button_b_icon = love.graphics.newImage("assets/inputs/switch_button_b.png") end)
pcall(function() button_x_icon = love.graphics.newImage("assets/inputs/switch_button_x.png") end)

local function format_time(seconds)
    if not seconds or seconds < 0 or seconds == math.huge or seconds ~= seconds then
        return "Calculating..."
    end
    seconds = math.floor(seconds)
    local hours = math.floor(seconds / 3600)
    local mins = math.floor((seconds % 3600) / 60)
    local secs = seconds % 60
    return string.format("%02d:%02d:%02d", hours, mins, secs)
end

-- Draw core assignment reminder popup
local function draw_core_reminder_popup()
    if not showing_core_reminder then 
        reminder_fade = 0
        return 
    end

    reminder_fade = reminder_fade + (1 - reminder_fade) * 20 * love.timer.getDelta()
    if reminder_fade > 0.999 then reminder_fade = 1 end

    local sw, sh = love.graphics.getWidth(), love.graphics.getHeight()
    local font = love.graphics.getFont()
    local font_h = font:getHeight()

    love.graphics.push()
    love.graphics.origin()

    -- Dim background
    love.graphics.setColor(0, 0, 0, 0.8 * reminder_fade)
    love.graphics.rectangle("fill", 0, 0, sw, sh)

    local popup_scale = 0.85 + 0.15 * reminder_fade
    love.graphics.translate(sw / 2, sh / 2)
    love.graphics.scale(popup_scale, popup_scale)
    love.graphics.translate(-sw / 2, -sh / 2)

    -- Popup box
    -- Popup box
    local box_w = math.min(sw - (40 * _G.scale), 420 * _G.scale)
    
    -- Message
    local msg = "Make sure you have assigned cores\nto your ROM folders/subfolders\nin muOS before scraping."
    local _, lines = font:getWrap(msg, box_w - (30 * _G.scale))
    local text_h = #lines * font_h
    
    local title_h = font_h + (30 * _G.scale)
    local button_h = (45 * _G.scale)
    local box_h = text_h + title_h + button_h + (30 * _G.scale)
    
    local box_x = (sw - box_w) / 2
    local box_y = (sh - box_h) / 2

    -- Background
    love.graphics.setColor(0.18, 0.18, 0.18, 1)
    love.graphics.rectangle("fill", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    -- Border
    love.graphics.setColor(0.4, 0.4, 0.4, 1)
    love.graphics.rectangle("line", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    love.graphics.setColor(1, 1, 1, 1)

    -- Title
    love.graphics.printf("Reminder", box_x, box_y + (15 * _G.scale), box_w, "center")

    -- Draw message
    love.graphics.printf(msg, box_x + (15 * _G.scale), box_y + title_h, box_w - (30 * _G.scale), "center")

    -- Button icons
    local icon_size = 24 * _G.scale
    local btn_y = box_y + box_h - (45 * _G.scale)

    -- Calculate total width of both button groups with gap between them
    local gap = 30 * _G.scale
    local ok_text = "OK"
    local hide_text = "Don't show again"
    local ok_w = icon_size + (6 * _G.scale) + font:getWidth(ok_text)
    local hide_w = icon_size + (6 * _G.scale) + font:getWidth(hide_text)
    local total_w = ok_w + gap + hide_w
    local start_x = box_x + (box_w - total_w) / 2

    -- A = OK
    if button_a_icon then
        local iw, ih = button_a_icon:getDimensions()
        local sx, sy = icon_size / iw, icon_size / ih
        love.graphics.draw(button_a_icon, start_x, btn_y, 0, sx, sy)
    end
    love.graphics.print(ok_text, start_x + icon_size + (6 * _G.scale), btn_y + (icon_size - font_h) / 2)

    -- B = Don't show again
    local hide_x = start_x + ok_w + gap
    if button_b_icon then
        local iw, ih = button_b_icon:getDimensions()
        local sx, sy = icon_size / iw, icon_size / ih
        love.graphics.draw(button_b_icon, hide_x, btn_y, 0, sx, sy)
    end
    love.graphics.print(hide_text, hide_x + icon_size + 6, btn_y + (icon_size - font_h) / 2)

    love.graphics.pop()
end

-- Ensure sample media folders exist and remove stale fake-rom images
local function prepare_sample_media()
    cover_preview = nil -- Ensure LÖVE releases the file handle
    local base = WORK_DIR .. "/sample/media"
    local sub = {"covers", "screenshots", "wheels", "splashes", "previews"}
    for _, d in ipairs(sub) do
        local dir = string.format("%s/%s", base, d)
        if not nativefs.getInfo(dir) then
            nativefs.createDirectory(dir)
        end
        local f = string.format("%s/fake-rom.png", dir)
        if nativefs.getInfo(f) then
            nativefs.remove(f)
        end
    end
end

-- TODO: Refactor
local state = {
    error = "",
    loading = nil,
    scraping = false,
    fetch_phase = true, -- true = fetching, false = generating
    pending_platforms = 0, -- Number of platforms still fetching
    tasks = 0,
    failed_tasks = {},
    total = 0,
    tasks_in_progress = {}, -- Track multiple concurrent tasks
    max_concurrent_tasks = 3, -- Default, will be read from config
    task_timeout_secs = 120,
    task_meta = nil,
    log = {},
    sample_poll = nil,
    queued_games = {}, -- Games waiting for artwork generation
    selected_output = nil -- Currently displayed artwork type
}

--[[
  Map of games, used to look up game files and their source folders for each platform
  Format:
  {
    "platform": {
      "game title": {
        file = "game file",
        input_folder = "source folder path"
      }
    }
  }
--]]
local game_file_map = {}
local Ledger = require("lib.scrape_ledger")
local Pipeline = require("lib.scrape_pipeline")
local CacheLock = require("lib.cache_lock")
-- Ownership of actual platform caches by Scrappy-launched engine processes.
-- It outlives a run so a cancelled child keeps its cache until it has exited.
local cache_locks = CacheLock.new()
local run_sequence = 0

local ConsolidationBatch = require("lib.consolidation_batch")
local FetchBatch = require("lib.fetch_batch")
local PublicationControl = require("lib.publication_control")
local publication_job = require("lib.publication_job")
local consolidation_work = require("lib.consolidation_work")
local Journal = require("lib.scrape_checkpoint")
local Resume = require("lib.scrape_resume")
local ScrapeSettings = require("lib.scrape_settings")
local Producers = require("lib.scrape_producers")
local ProviderRoutes = require("lib.provider_routes")
local Progress = require("lib.scrape_progress")
local DashboardState = require("lib.dashboard_state")
local Prep = require("lib.scrape_prep")
local Metrics = require("lib.ui_metrics")

-- Medições opcionais (timingDiagnostics=1 ou SCRAPPY_TIMING=1); grep "Timing:".
local metrics = Metrics.new({clock = love.timer.getTime, write = function(line) log.write(line) end})
-- A opção é relida a cada execução (o config pode mudar em Settings).
local function metrics_begin(label)
    metrics.enabled = Metrics.enabled_from(function(key) return user_config:read("main", key) end, os.getenv)
    metrics:start(label)
end

-- Worker de E/S da preparação: leituras grandes, rm do diretório de trabalho
-- e probe de IP saem do update. Sem worker, a preparação executa direto.
local prep_worker = nil
local function prep_send(request)
    if not prep_worker then
        local ok, thread = pcall(love.thread.newThread, "lib/backend/prep_backend.lua")
        if not ok or not thread then
            log.write("Preparation worker unavailable: " .. tostring(thread))
            return false
        end
        prep_worker = thread
        prep_worker:start()
    end
    channels.PREP_REQUEST:push(request)
    return true
end

-- Dono único do ciclo de vida da preparação (idle/preparing/stopping).
local prep_ctl = Prep.controller({clock = love.timer.getTime, budget = Prep.DEFAULT_BUDGET,
    send = prep_send,
    metrics = metrics})
-- Job de checkpoint aberto pela preparação em curso (descartado se ela não
-- chegar ao fim).
local prep_job = nil
local prep_stop_frames = 0
-- Popup de recuperação pendente (Resume.prompt) antes de iniciar o scraping.
local recovery_prompt = nil
local recovery_fade = 0
-- Exceções listadas na tela pequena; a lista completa vai para o log.
local SUMMARY_DETAIL_LIMIT = 12

local function progress_counts()
    if not state.ledger then return nil end
    local c = Progress.counts(state.ledger.entries, state.consolidation and state.consolidation.results)
    c.publishing = state.consolidation and state.consolidation:queue_depth() or 0
    -- Maior lote de fetch ativo (ROMs num mesmo processo) e produtores ativos/efetivos.
    c.fetch_batch = 0
    if state.pipeline then
        for _, group in ipairs(state.pipeline:active_fetches()) do
            if group.open > 1 and group.open > c.fetch_batch then c.fetch_batch = group.open end
        end
        c.producers_active, c.producers = state.pipeline:fetch_count(), state.pipeline.producers
    end
    return c
end

-- Contadores por fase na janela de scraping (fonte: ledger + consolidação).
local function refresh_progress_ui()
    if not scraping_window or not state.ledger then return end
    local c = metrics:measure("progress_counts", progress_counts)
    local lines = Progress.lines(c, state.stopping and "stopping" or nil)
    local ui_cache, ui_output = scraping_window ^ "fetch_progress", scraping_window ^ "progress"
    local ui_outcome = scraping_window ^ "outcome"
    if ui_cache then ui_cache.text = lines.cache end
    if ui_output then ui_output.text = lines.output end
    if ui_outcome then ui_outcome.text = lines.outcome end
    local bar = scraping_window ^ "progress_bar"
    if bar then bar:setProgress(Progress.fraction(c)) end
end

-- kind: "finished" | "cancelled" | "stopped"
local function summary_text(kind)
    local _, details = state.ledger:summary()
    if state.consolidation then
        for _, row in ipairs(state.consolidation:failures()) do details[#details + 1] = row end
    end
    local text = Progress.summary(progress_counts(), kind)
    if state.termination_unconfirmed then
        text = text .. "\nEngine stop not confirmed: its cache stays locked until confirmed."
    end
    if #details > SUMMARY_DETAIL_LIMIT then
        local shown = {}
        for i = 1, SUMMARY_DETAIL_LIMIT do shown[i] = details[i] end
        shown[#shown + 1] = string.format("... %d more (see log)", #details - SUMMARY_DETAIL_LIMIT)
        details = shown
    end
    return text .. (#details > 0 and "\n" .. table.concat(details, "\n") or "")
end

local function log_run_summary(kind)
    if not state.ledger then return end
    log.write(Progress.summary(progress_counts(), kind or state.run_status))
    if state.consolidation then
        for _, row in ipairs(state.consolidation:failures()) do log.write(row) end
    end
    for _, row in ipairs(state.ledger:report()) do log.write(row) end
end


-- Display popup window
local function show_info_window(title, content)
    if info_window.visible then
        sound.play("nav_back")
    end
    info_window.visible = true
    info_window.fade = 0 -- Reset fade transition
    info_window.title = title or "Info"
    info_window.content = content ~= nil and tostring(content) or ""
end

local function get_required_output_types_for_current_template()
    if #templates == 0 or not templates[current_template] then
        return {
            box = true,
            preview = true,
            splash = true
        }
    end
    local curr_template_path = WORK_DIR .. "/templates/" .. templates[current_template] .. ".xml"
    local output_types = artwork.get_output_types(curr_template_path)
    if not output_types then
        return {
            box = true,
            preview = true,
            splash = true
        }
    end
    if not output_types.box and not output_types.preview and not output_types.splash then
        return {
            box = true,
            preview = false,
            splash = false
        }
    end
    return output_types
end

-- Opções de publicação de uma ROM gerada: lê apenas o diretório de trabalho
-- da própria tarefa (já encerrada).
local function publication_options(item)
    if not item.work_dir then return nil end
    return {media_path = consolidation_work.media_path(item.work_dir),
        metadata_files = consolidation_work.metadata_files(item.work_dir, item.platform,
            utils.normalize_platform(item.platform)),
        template_outputs = get_required_output_types_for_current_template()}
end

-- Publicador único (thread). Só o scheduler (esta cena) aceita resultados.
local publication_thread = nil
local function publication_alive()
    if not publication_thread then return true end
    if publication_thread:isRunning() then return true end
    return false, tostring(publication_thread:getError() or "publisher thread stopped")
end

local function publication_send(request)
    if not publication_thread then
        local ok, thread = pcall(love.thread.newThread, "lib/backend/publication_backend.lua")
        if not ok or not thread then
            log.write("Publication worker unavailable: " .. tostring(thread))
            return false
        end
        -- Pedidos e resultados de uma execução anterior não pertencem a esta thread.
        channels.PUBLICATION_REQUEST:clear()
        channels.PUBLICATION_RESULT:clear()
        channels.PUBLICATION_ABORT:clear()
        publication_thread = thread
        thread:start()
    end
    channels.PUBLICATION_REQUEST:push(request)
    return true
end

-- Remove o diretório de trabalho de uma ROM já consolidada fora da UI; sem
-- publicador, mantém a remoção direta de antes.
local function release_work_dir(root, path)
    if not consolidation_work.is_owned(root, path) then return end
    local control = state.publication
    if control and not control.dead and publication_alive()
        and publication_send({op = "cleanup", root = root, path = path, run_id = state.consolidation and state.consolidation.run_id}) then
        return
    end
    consolidation_work.remove(root, path)
end

-- Despacho de uma ROM gerada ao publicador. Resolve na UI só o que é leitura
-- pequena (caminhos, metadados, bytes de grid) e envia um descritor de dados.
local function publication_submit(item, meta)
    log.write(string.format("Copying artwork for %s: %s", item.platform, tostring(item.title)))
    local spec, failure = metrics:measure("publication_spec", artwork.publication_spec, item.platform, item.title,
        publication_options(item))
    if not spec then return "done", failure end
    local desc, why = publication_job.descriptor({run_id = meta.run_id, task_id = meta.task_id, attempt = meta.attempt,
        source_path = item.source_path, platform = item.platform}, spec)
    if not desc then return false, why end
    local control = state.publication
    if not (control and control.dead) and metrics:measure("publication_send", function()
        return publication_alive() and publication_send(desc)
    end) then return true end
    -- Sem publicador: publica aqui, como antes desta mudança.
    local result = publication_job.execute(spec)
    artwork.log_publication(item.platform, item.title, result)
    return "done", result
end

-- No fim da execução libera os diretórios das ROMs consolidadas; os das que
-- falharam ficam para nova tentativa (a próxima execução recomeça limpa).
local function release_consolidated_work()
    if not state.consolidation or not state.work_root then return end
    for _, result in pairs(state.consolidation.results) do
        if result.status == "consolidated" and result.item and result.item.work_dir then
            release_work_dir(state.work_root, result.item.work_dir)
            result.item.work_dir = nil
        end
    end
end

-- Checkpoint: grava transições verificadas (lote publicado, cache verificado);
-- o progresso não verificado é agrupado por intervalo.
local function checkpoint_flush(force)
    if not state.checkpoint then return end
    local ok, err = metrics:measure("checkpoint_flush", state.checkpoint.flush, state.checkpoint, force)
    if not ok then log.write("Checkpoint write failed: " .. tostring(err)) end
end

local function checkpoint_phase(source, phase)
    if state.checkpoint and source then state.checkpoint:phase(source, phase) end
end

-- finished = true só no fim normal; parada/cancelamento deixa o job retomável.
local function close_checkpoint(finished)
    if not state.checkpoint then return end
    local ok, err = metrics:measure("checkpoint_close", state.checkpoint.close, state.checkpoint, finished)
    if not ok then log.write("Checkpoint write failed: " .. tostring(err)) end
    state.checkpoint = nil
end

local function plan_provider_routes(settings, offline)
    if settings.mode ~= "consumer" then return nil end
    local config = user_config:get()
    return ProviderRoutes.plan(config, config.platforms or {}, config.platformsSelected or {},
        skyscraper.fetch_provider, skyscraper.is_ports,
        function(provider)
            local value = skyscraper_config:read(provider, "userCreds")
            if not value or not value:gsub('^"(.*)"$', "%1"):find("%S") then return false end
            return skyscraper_config:has_credentials(provider)
        end,
        function(provider) return Producers.authorized(settings.producers, provider) end,
        offline, skyscraper.supports_fetch_platform)
end

local function output_profile(routes)
    local _, catalogue_path = user_config:get_paths()
    local _, output_path = skyscraper_config:get_paths()
    return Resume.fingerprint({
        template = templates[current_template] or "",
        outputs = get_required_output_types_for_current_template(),
        videos = artwork.is_videos_enabled() and artwork.get_video_target() or false,
        manuals = artwork.is_manuals_enabled(),
        catalogue = catalogue_path or "", output = output_path or "",
        provider_routes = ProviderRoutes.profile(skyscraper.provider_profile(), routes)})
end

local checkpoint_fs = nil
local function checkpoint_journal()
    local dir = WORK_DIR .. "/data/checkpoints"
    if not nativefs.getInfo(dir) then nativefs.createDirectory(dir) end
    if not checkpoint_fs then
        checkpoint_fs = setmetatable({
            list = function(d) return nativefs.getDirectoryItems(d) or {} end,
            info = nativefs.getInfo,
            mkdir = nativefs.createDirectory,
        }, {__index = Journal.default_fs()})
    end
    return Journal.new(dir, checkpoint_fs)
end

-- Posição "plataforma N de M" (simplify-scrape-checkpoint): segue a pasta da
-- ROM com atividade mais recente; M conta só plataformas com trabalho.
local function position_label(name)
    if (state.platform_count or 0) > 0 and (state.platform_index or 0) > 0 then
        return string.format("%d of %d: %s", state.platform_index, state.platform_count, name or "N/A")
    end
    return name or "N/A"
end

local function note_platform(folder)
    local job = state.checkpoint
    if not job or not folder or not job:set_current(folder) then return end
    local index, count = job:position()
    state.platform_index, state.platform_count, state.platform_folder = index, count, folder
    log.write(string.format("Platform %d of %d: %s", index, count, folder))
end

local function read_scrape_settings()
    return ScrapeSettings.load(function(key) return user_config:read("main", key) end)
end

-- Somente leitura: a escolha que a próxima execução exige (nil = nenhuma).
local function peek_recovery()
    local journal = checkpoint_journal()
    local loaded, warning = journal:load()
    local settings = read_scrape_settings()
    local routes, err = plan_provider_routes(settings, user_config:read("main", "offlineMode") == "1")
    if err then return nil end
    return Resume.prompt(Resume.decide(loaded, warning, output_profile(routes), {resume = settings.resume}))
end

-- choice (do popup de recuperação): "resume" | "fresh" | "restart" | nil.
-- Só abre o job em memória (nada é gravado); quem chama o instala em
-- state.checkpoint quando o plano fica pronto ou o descarta (Job:discard).
local function open_checkpoint(choice, settings, routes)
    local journal = checkpoint_journal()
    local loaded, warning = journal:load()
    local profile = output_profile(routes)
    local decision = Resume.decide(loaded, warning, profile,
        {resume = not settings or settings.resume})
    if decision.reason then log.write("Checkpoint: " .. decision.reason) end
    if decision.action == "decision" then
        -- Nunca uma retomada sem qualificação: re-planeja do zero (nada é
        -- pulado; cache e catálogo preservados).
        choice = "restart"
        log.write("Checkpoint: previous job incompatible, choice: restart")
    elseif decision.action == "resume" then
        log.write("Checkpoint: compatible previous job, choice: " .. tostring(choice or "resume"))
    end
    local job, err = Resume.start(journal, decision, profile, choice)
    if not job then
        log.write("Checkpoint unavailable for this run: " .. tostring(err))
        return nil, err
    end
    log.write(string.format("Checkpoint job %s (%s)", job.data.job_id, job.action))
    return job
end

local function rom_attributes(source_path)
    local info = nativefs.getInfo(source_path)
    if not info or info.type ~= "file" or not info.size or not info.modtime then return nil end
    return {size = info.size, modtime = info.modtime}
end

-- Só o scheduler grava o checkpoint, e só depois do resultado verificado e
-- correlacionado do publicador.
local function acknowledge_publication(result)
    local item = result.item
    artwork.log_publication(item.platform, tostring(item.title), result)
    state.progress_dirty = true
    local job = state.checkpoint
    if not job then return end
    if result.status == "consolidated" then
        if not job:consolidated(item.source_path, result.outputs) then
            log.write("Checkpoint: consolidated output not readable back: " .. item.source_path)
        end
    else
        job:phase(item.source_path, "failed")
    end
end

local function new_consolidation(target, run_id)
    local batch = ConsolidationBatch.new(target, nil, {submit = publication_submit, run_id = run_id,
        on_result = acknowledge_publication})
    local control = PublicationControl.new({batch = batch,
        pop = function() return channels.PUBLICATION_RESULT:pop() end,
        signal_abort = function(id) channels.PUBLICATION_ABORT:push(id) end,
        alive = publication_alive})
    return batch, control
end

-- Descarrega lotes parciais de plataformas sem trabalho restante. Uma única
-- passada pelo ledger (antes: uma por plataforma com lote pendente, a cada
-- evento), parando assim que todas as candidatas se mostram ocupadas.
local function flush_idle_platforms_now()
    local consolidation = state.consolidation
    if not consolidation or not state.ledger then return end
    local idle, candidates = {}, 0
    for _, platform in ipairs(consolidation.order) do
        if not idle[platform] and consolidation:pending_count(platform) > 0 then
            idle[platform] = true
            candidates = candidates + 1
        end
    end
    if candidates > 0 then
        for _, entry in pairs(state.ledger.entries) do
            if not entry.outcome and idle[entry.platform] then
                idle[entry.platform] = nil
                candidates = candidates - 1
                if candidates == 0 then break end
            end
        end
        for _, platform in ipairs(consolidation.order) do
            if idle[platform] then idle[platform] = nil; consolidation:flush(platform) end
        end
    end
    checkpoint_flush()
end

local function flush_idle_platforms()
    return metrics:measure("flush_idle_platforms", flush_idle_platforms_now)
end

-- Fim normal ("finish") ou cancelamento ("halt"): drenagem sem bloqueio. O
-- lote parcial final é enviado no fim normal; no cancelamento, a cópia ativa
-- termina e os verificados são registrados (o que não começou continua
-- elegível). `after` roda quando o publicador confirmou tudo.
local function settle_publication(kind, after)
    local control = state.publication
    if not control then after(); return end
    local function done()
        checkpoint_flush()
        release_consolidated_work()
        after()
    end
    metrics:measure("settle_publication", function()
        if kind == "finish" then control:finish(done) else control:halt(done) end
    end)
    if control:busy() and scraping_window then
        scraping_window.title = kind == "finish" and "Publishing artwork..." or "Stopping safely..."
    end
end

local function publication_busy()
    return state.publication ~= nil and state.publication:busy()
end

-- Resultados do publicador (um passo curto por quadro).
local function pump_publication()
    local control = state.publication
    if not control then
        for _ = 1, 16 do if channels.PUBLICATION_RESULT:pop() == nil then break end end
        return
    end
    local settled = metrics:measure("publication_pump", control.pump, control)
    if settled > 0 then
        state.progress_dirty = true
        checkpoint_flush()
    end
end

local function resolve_preview_output(preferred_type)
    local outputs = get_required_output_types_for_current_template()
    if not outputs then
        return artwork.output_map["box"], "box"
    end
    if preferred_type and outputs[preferred_type] then
        return artwork.output_map[preferred_type], preferred_type
    end
    for _, key in ipairs(output_priority) do
        if outputs[key] then
            return artwork.output_map[key], key
        end
    end
    return artwork.output_map["box"], "box"
end

local function build_media_path(media_root, folder, game_title)
    return string.format("%s/%s/%s.png", media_root, folder, game_title)
end

local function has_missing_catalogue_artwork(dest_platform, game_title)
    if not dest_platform or not game_title or game_title == "" then
        return false
    end
    local _, catalogue_path = user_config:get_paths()
    if not catalogue_path or catalogue_path == "" then
        return true
    end
    local platform_str = muos.platforms[dest_platform] or dest_platform
    local base = string.format("%s/%s", catalogue_path, platform_str)
    local required = get_required_output_types_for_current_template()

    if required.box and not artwork.is_catalogue_media_present(base, "box", game_title, "png") then
        return true
    end
    if required.preview and not artwork.is_catalogue_media_present(base, "preview", game_title, "png") then
        return true
    end
    if required.splash and not artwork.is_catalogue_media_present(base, "splash", game_title, "png") then
        return true
    end

    if artwork.is_videos_enabled() then
        if not artwork.is_catalogue_media_present(base, artwork.get_video_target(), game_title, "mp4") then
            return true
        end
    end

    if artwork.is_manuals_enabled() then
        if not artwork.is_catalogue_media_present(base, "manual", game_title, "pdf") then
            return true
        end
    end

    return false
end

-- Internal: perform the actual preview generation now
local function generate_preview_now()
    state.loading = true
    if not templates[current_template] then
        state.loading = false
        return
    end
    local sample_artwork = WORK_DIR .. "/templates/" .. templates[current_template] .. ".xml"
    prepare_sample_media()
    skyscraper.change_artwork(sample_artwork)
    skyscraper.update_sample(sample_artwork)
    local folder, resolved = resolve_preview_output(state.selected_output)
    state.selected_output = resolved
    cover_preview_path = build_media_path(sample_media_root, folder, "fake-rom")
end

-- Cycles templates and schedules preview generation after a short pause
local function update_preview(direction)
    -- Cycle templates only
    local direction = direction or 1
    current_template = current_template + direction
    if current_template < 1 then
        current_template = #templates
    end
    if current_template > #templates then
        current_template = 1
    end
    -- Debounce: schedule generation after a delay; overwrite any previous schedule
    scheduled_preview_at = love.timer.getTime() + preview_debounce
    scheduled_template_index = current_template
end

-- required: tipos exigidos pelo template (opcional; a preparação lê uma vez).
local function get_missing_media_types(dest_platform, game_title, required)
    local result = {
        box = false,
        preview = false,
        splash = false
    }
    if not dest_platform or not game_title or game_title == "" then
        return result
    end
    local _, catalogue_path = user_config:get_paths()
    if not catalogue_path or catalogue_path == "" then
        return required or get_required_output_types_for_current_template()
    end
    local platform_str = muos.platforms[dest_platform] or dest_platform
    local base = string.format("%s/%s", catalogue_path, platform_str)
    required = required or get_required_output_types_for_current_template()

    if required.box and not artwork.is_catalogue_media_present(base, "box", game_title, "png") then
        result.box = true
    end
    if required.preview and not artwork.is_catalogue_media_present(base, "preview", game_title, "png") then
        result.preview = true
    end
    if required.splash and not artwork.is_catalogue_media_present(base, "splash", game_title, "png") then
        result.splash = true
    end

    if artwork.is_videos_enabled() then
        result.video = not artwork.is_catalogue_media_present(base, artwork.get_video_target(), game_title, "mp4")
    end

    if artwork.is_manuals_enabled() then
        result.manual = not artwork.is_catalogue_media_present(base, "manual", game_title, "pdf")
    end

    return result
end

-- Updates feedback for template outputs
local function update_output_types()
    if not templates[current_template] then return end
    local sample_artwork = WORK_DIR .. "/templates/" .. templates[current_template] .. ".xml"
    local keys = {"box", "preview", "splash"}
    local outputs = artwork.get_output_types(sample_artwork)
    for _, key in ipairs(keys) do
        local output_item = menu ^ ("output_" .. key)
        if output_item then
            local is_available = (outputs and outputs[key]) and true or false
            output_item.visible = true
            output_item.focusable = is_available
            output_item.disabled = not is_available
            output_item.dimmed = not is_available
            output_item.icon = nil
        end
    end
    local _, resolved = resolve_preview_output(state.selected_output)
    state.selected_output = resolved
    if selectionComponent then
        selectionComponent:recalculateSize()
    end
    local root = menu and menu:getRoot()
    if root and root.focusedElement and (not root.focusedElement.visible or not root.focusedElement.focusable) then
        local box_item = menu ^ "output_box"
        if box_item and box_item.visible and box_item.focusable then
            root:setFocus(box_item)
        end
    end
end

-- Resolved once per platform and run (resolution may spawn readlink).
local function cache_key_for(platform)
    state.cache_keys = state.cache_keys or {}
    local key = state.cache_keys[platform]
    if not key then
        key = skyscraper.cache_key(platform)
        state.cache_keys[platform] = key
    end
    return key
end

-- Definida mais abaixo (helpers do dashboard).
local write_dashboard_state

-- Janela durante a preparação: fase e contagem descoberta, nunca um total
-- final ou percentual ainda não verificados.
local function refresh_prep_ui()
    if not scraping_window then return end
    local lines = Prep.lines(prep_ctl, prep_ctl.state == "stopping")
    local ui_cache, ui_output = scraping_window ^ "fetch_progress", scraping_window ^ "progress"
    local ui_outcome = scraping_window ^ "outcome"
    if ui_cache then ui_cache.text = lines.cache end
    if ui_output then ui_output.text = lines.output end
    if ui_outcome then ui_outcome.text = lines.outcome end
    local bar = scraping_window ^ "progress_bar"
    if bar then bar:setProgress(0) end
    local ui_eta_label = scraping_window ^ "eta_label"
    if ui_eta_label and state.prep_started_at then
        ui_eta_label.text = string.format("Phase: Preparing  |  Elapsed: %s",
            format_time(love.timer.getTime() - state.prep_started_at))
    end
end

-- Corpo da preparação (roda dentro da corrotina do prep_ctl). Monta tudo em
-- objetos locais; nada chega ao ledger/pipeline instalados nem ao motor.
local function prepare_run(ctl, run)
    ctl:set_phase("checkpoint")
    prep_job = open_checkpoint(run.choice, run.settings, run.provider_plan)
    ctl:tick()

    -- Cache do Skyscraper: leitura no worker, parse fatiado, índice instalado
    -- só quando o plano fica pronto.
    local cache_game_ids, cache_source_ids
    if run.load_cache then
        local folder = skyscraper_config:read("main", "cacheFolder")
        cache_game_ids, cache_source_ids = Prep.load_caches({
            cache_folder = folder and utils.strip_quotes(folder) or nil,
            list_dir = nativefs.getDirectoryItems,
            read = function(path)
                local reply = ctl:await({op = "read", path = path},
                    function(r) return {data = nativefs.read(r.path)} end)
                if reply and reply.elapsed then metrics:record("worker_read", reply.elapsed) end
                return reply and reply.data
            end,
            normalize = utils.normalize_platform, log = log.write, length = utils.table_length}, ctl)
    end
    local source_ids = cache_source_ids or artwork.cached_source_ids

    -- Constantes da execução, lidas uma vez (antes: por ROM).
    local required = get_required_output_types_for_current_template()
    local videos_enabled, manuals_enabled = artwork.is_videos_enabled(), artwork.is_manuals_enabled()
    local plan = Prep.plan({
        platforms = run.platforms, selected = run.selected,
        platform_path = function(src) return user_config:get_platform_path(src) end,
        list_dir = nativefs.getDirectoryItems, info = nativefs.getInfo,
        matches_ext = skyscraper.filename_matches_extension,
        get_filename = utils.get_filename, source_of = rom_paths.source,
        missing_only = run.missing_only,
        missing_types = function(dest, title) return get_missing_media_types(dest, title, required) end,
        checkpoint = prep_job, cache_key = cache_key_for, rom_attributes = rom_attributes,
        cache_lookup = function(dest, source)
            -- A title or basename hit is not evidence that this physical ROM was cached.
            local platform_cache = source_ids[utils.normalize_platform(dest)]
            return platform_cache and platform_cache[source]
        end,
        fetch_requirements = function(cached_res)
            return artwork.get_fetch_requirements(cached_res, videos_enabled, manuals_enabled, run.offline)
        end,
        pipeline = run.pipeline_mode, offline = run.offline, log = log.write}, ctl)

    local ledger = Ledger.new(run.run_id)
    local pipeline = nil
    if run.pipeline_mode then
        -- Consumer: um produtor (fetch) e um consumidor (geração). Com
        -- pipelineOverlap=1 os dois rodam ao mesmo tempo em caches distintos;
        -- senão o pipeline fica serial. concurrentGeneration não se aplica.
        pipeline = Pipeline.new(run.settings.queue, run.settings.batch, cache_locks, run.settings.overlap)
    end
    Prep.seal(plan, ledger, pipeline, ctl)

    -- Sobras de execuções anteriores não estão consolidadas: a nova execução
    -- as gera de novo, então o diretório de trabalho começa limpo. Só agora,
    -- com o plano completo: cancelar antes disso não remove nada.
    if run.work_root then
        ctl:set_phase("workdir")
        local reply = ctl:await({op = "rmrf", path = run.work_root}, function(r)
            os.execute("rm -rf '" .. r.path:gsub("'", "'\\''") .. "'")
            return {ok = true}
        end)
        if reply and reply.elapsed then metrics:record("worker_rmrf", reply.elapsed) end
        if reply and reply.ok == false then
            log.write("Work folder not cleared: " .. tostring(reply.error))
        end
    end
    return {plan = plan, ledger = ledger, pipeline = pipeline, job = prep_job,
        caches = cache_source_ids and {cache_game_ids, cache_source_ids} or nil}
end

-- Plano pronto: instala o estado da execução e só então despacha trabalho,
-- na mesma ordem do laço síncrono anterior.
local function install_plan(run, result)
    local plan = result.plan
    prep_job = nil
    -- Durante a execução em lote só o escalonador usa o motor; HOME/XDG
    -- privados por slot quando processos podem se sobrepor (engineWorkspaces).
    skyscraper.begin_bulk(run.settings, user_config:read("main", "engineWorkspaces"))
    state.checkpoint = result.job
    state.platform_index, state.platform_count, state.platform_folder = 0, 0, nil
    if result.job then
        local order = Prep.work_order(plan)
        result.job:set_order(order)
        state.platform_count = #order
        if order[1] then note_platform(order[1]) end
    end
    state.resumed_count = plan.resumed
    state.recovery = result.job and {action = result.job.action, resumed = plan.resumed} or nil
    if result.caches then
        artwork.cached_game_ids, artwork.cached_source_ids = result.caches[1], result.caches[2]
    end
    -- Consolidação incremental: lotes por plataforma (pipelineBatchTarget,
    -- padrão 25) publicados com verificação; o resto sai no flush final.
    state.consolidation, state.publication = new_consolidation(run.settings.batch, state.run_id)
    state.work_dirs = {}
    state.work_root = run.work_root
    state.ledger = result.ledger
    state.pipeline = result.pipeline
    state.fetch_slots = {}
    if state.pipeline then
        -- Pool de produtores: só com todos os pré-requisitos (lib.scrape_producers); qualquer
        -- dúvida mantém um produtor e o lote reduzido, com o motivo no log.
        local route_plan = run.provider_plan
        local function provider_for(entry)
            if route_plan then return assert(route_plan.routes[entry.input_folder], "Missing planned provider") end
            return skyscraper.fetch_provider(entry.platform)
        end
        local plan_ = Producers.plan(run.settings, {isolated = skyscraper.isolation_enabled(),
            provider_scheduling = route_plan ~= nil,
            mem_available_mb = Producers.mem_available_mb(function(path)
                local file = io.open(path, "r")
                if not file then return nil end
                local text = file:read("*a")
                file:close()
                return text
            end)})
        for _, note in ipairs(plan_.notes) do log.write("Settings: " .. note) end
        local authorize = function(entry)
            return Producers.authorized(run.settings.producers, skyscraper.fetch_provider(entry.platform))
        end
        skyscraper.ensure_fetch_workers(plan_.producers)
        state.pipeline:set_producers(plan_.producers, {authorized = authorize,
            provider = provider_for, provider_caps = route_plan and route_plan.caps})
        -- Fetch em lote: opt-in; só ROMs do mesmo cache, diretório, plataforma, refresh e provedor habilitado.
        local fetch_settings = run.settings.fetch_batch
        local fetch_size = plan_.fetch_size
        state.pipeline:set_fetch_batch(fetch_size,
            FetchBatch.compatible(fetch_settings and {size = fetch_size, providers = fetch_settings.providers},
                function(_, entry) return provider_for(entry) end))
        log.write(string.format("Producers: %d (requested %d), fetch batch %d", state.pipeline.producers,
            run.settings.producers and run.settings.producers.count or 1, fetch_size))
    end
    game_file_map = plan.map
    state.tasks = plan.tasks
    state.failed_tasks = plan.failed
    state.queued_games = {}
    if scraping_window then scraping_window.title = "Scraping in progress" end

    for _, group in ipairs(plan.platforms) do
        -- Retain the original discovered source through both phases.
        if not state.pipeline then
            for _, entry in ipairs(group.game_list) do table.insert(state.queued_games, entry) end
        end
        if state.pipeline then
            -- Only the scheduler admits pipeline requests to the engine.
        elseif group.uncached and not run.offline then
            local platform_path = group.platform_path
            state.platform_context[platform_path] = {
                games = group.game_list, -- Sorted game titles matching execution order
                source = group.src,
                last_seen_game = nil,
                rom_path = platform_path
            }
            state.pending_platforms = state.pending_platforms + 1
            local fetch_file, err = rom_paths.create_include(group.fetch_rom_files)
            if fetch_file then
                state.include_files[fetch_file] = true
                state.fetch_batches[fetch_file] = true
                for index, filename in ipairs(group.fetch_rom_files) do
                    state.ledger:register(game_file_map[rom_paths.source(platform_path, filename)], "fetch", fetch_file .. ":" .. index)
                end
                skyscraper.fetch_artwork(platform_path, group.src, group.dest, nil, fetch_file, group.force_refresh,
                    group.fetch_rom_files, state.run_id)
            else
                channels.SKYSCRAPER_OUTPUT:push({error = tostring(err), loading = false, run_id = state.run_id})
            end
        else
            print("ALL GAMES ARE CACHED FOR " .. group.src)
        end
    end

    state.total = state.ledger:summary().total
    metrics:report("prepared")
    if state.total > 0 then
        metrics_begin("run " .. tostring(run.settings.mode))
        state.scraping = true
        state.fetch_phase = true
        state.phase_start_time = love.timer.getTime()
        -- NOTE: Do NOT clear queued_games here - it may have been populated above for cached platforms

        -- If no platforms need fetching, go straight to generation
        if not state.pipeline and state.pending_platforms == 0 then
            log.write("All games cached, starting generation phase")
            start_generation_phase()
        end

        -- A janela já está aberta desde a preparação; se a geração terminou
        -- de imediato (nada a fazer), start_generation_phase já a fechou.
        if scraping_window and state.scraping then
            refresh_progress_ui()
            scraping_window.visible = true
        end
    else
        if scraping_window then scraping_window.visible = false end
        if not plan.any_selected then
            show_info_window("No platforms to scrape", "Please select platforms for scraping in settings.")
        elseif run.missing_only then
            show_info_window("No missing artwork", "All selected platforms already have complete artwork!")
        else
            show_info_window("No platforms to scrape", "Please select platforms for scraping in settings.")
        end
        close_checkpoint(true)
    end
    checkpoint_flush(true)
    log.write(string.format("Generated %d Skyscraper tasks", state.total))
    if dashboard_server_running then write_dashboard_state() end
end

-- Main function to scrape selected platforms: validações baratas aqui; o
-- trabalho caro vai para a preparação incremental (prep_ctl), que mostra a
-- janela já no primeiro quadro.
local function scrape_platforms(recovery_choice, keep_metrics)
    if prep_ctl:busy() or state.scraping or state.stopping then
        log.write("Start ignored: a run is already preparing, running or stopping")
        return
    end
    sound.play("nav_confirm")
    log.write("Scraping artwork")
    if not keep_metrics then metrics_begin("prepare") end

    -- Configurações validadas: valor inválido nunca inicia uma execução; o
    -- valor válido é restaurado no config.ini.
    local settings, warnings = read_scrape_settings()
    if #warnings > 0 then
        for _, w in ipairs(warnings) do log.write("Settings: " .. w) end
        user_config:insert("main", "scrapePipelineMode", settings.mode)
        user_config:insert("main", "pipelineBatchTarget", tostring(settings.batch))
        if user_config:read("main", "pipelineProducers") ~= nil then
            user_config:insert("main", "pipelineProducers", tostring(settings.producers.count))
        end
        user_config:save()
    end
    log.write(string.format("Scrape mode: %s (batch %d, resume %s)", settings.mode, settings.batch,
        settings.resume and "on" or "off"))

    -- Check network connection before starting
    if not offline_mode and not wifi.is_connected() then
        log.write("Network not connected, aborting scrape")
        show_info_window("No Network Connection", "Please connect to a network and try again.")
        return
    end

    -- Offline mode only works with cached scrape all data
    if offline_mode and scrape_missing_only then
        show_info_window("Offline Mode Active", "Scraping missing artwork requires an internet connection. Use 'Scrape all' in offline mode.")
        return
    end

    -- Load platforms from config
    local platforms = user_config:get().platforms
    if not platforms then
        show_info_window("No platforms to scrape", "Make sure your ROM folders have muOS cores assigned to them.")
        return
    end
    -- Load selected platforms
    local selected_platforms = user_config:get().platformsSelected
    local provider_plan, route_error = plan_provider_routes(settings, offline_mode)
    if route_error then
        log.write("Provider settings: " .. route_error)
        show_info_window("Provider settings", route_error)
        return
    end
    if cache_locks:suspended() then
        -- A previous child was never confirmed stopped; confirm before reuse.
        cache_locks:settle(skyscraper.restart_threads())
        if cache_locks:suspended() then
            show_info_window("Scraping stopped", "A previous Skyscraper process could not be confirmed stopped.")
            return
        end
    end
    state.total = 0
    state.tasks = 0
    state.failed_tasks = {}
    state.queued_games = {}
    -- Return caches of finished leftovers; a child that never reported its
    -- exit keeps its cache.
    for _, task in ipairs(state.tasks_in_progress or {}) do
        if task.cache_key and task.worker_finished then cache_locks:release(task.cache_key, task) end
    end
    state.tasks_in_progress = {}
    state.completed_sources = {}
    close_checkpoint(false)
    run_sequence = run_sequence + 1
    state.run_id = tostring(run_sequence)
    -- O ledger/pipeline/consolidação desta execução só existem quando o plano
    -- fica pronto; até lá nada de execuções anteriores é exibido como atual.
    state.ledger = nil
    state.consolidation = nil
    state.publication = nil
    state.pipeline = nil
    state.fetch_slots = {}
    state.settings = settings
    state.stopping = false
    state.run_status = nil
    state.termination_unconfirmed = false
    state.recovery = nil
    state.resumed_count = 0
    state.progress_timer = 0
    state.cache_keys = {}
    state.fetch_batches = {}
    state.include_files = {}
    state.platform_context = {}
    state.pending_platforms = 0
    game_file_map = {}

    -- Cache IP address before starting scrape (probe no worker; antes travava o update).
    if not prep_send({op = "ip", id = 0, run_id = "ip"}) then dashboard_cached_ip = utils.get_ip_address() end

    local _, output_path = skyscraper_config:get_paths()
    output_path = output_path and utils.strip_quotes(output_path) or ""
    local ordered = {}
    for src, dest in utils.orderedPairs(platforms or {}) do ordered[#ordered + 1] = {src = src, dest = dest} end
    local run = {
        run_id = state.run_id, choice = recovery_choice, settings = settings,
        platforms = ordered, selected = selected_platforms or {},
        provider_plan = provider_plan,
        load_cache = settings.mode == "consumer" or user_config:read("main", "parseCache") == "1",
        pipeline_mode = settings.mode == "consumer",
        missing_only = scrape_missing_only, offline = offline_mode,
        work_root = output_path ~= "" and consolidation_work.root(output_path) or nil,
    }
    assert(prep_ctl:start(state.run_id, function(ctl) return prepare_run(ctl, run) end))
    state.prep_run = run
    state.prep_started_at = love.timer.getTime()
    metrics.label = "prepare " .. tostring(settings.mode)
    log.write("Preparing scrape (run " .. state.run_id .. ")")
    if scraping_window then
        scraping_window.title = "Preparing scrape..."
        local ui_platform, ui_game = scraping_window ^ "platform", scraping_window ^ "game"
        if ui_platform then ui_platform.text = "Preparing" end
        if ui_game then ui_game.text = "" end
        local scraping_log = scraping_window ^ "scraping_log"
        if scraping_log then scraping_log.text = "" end
        state.log = {}
        refresh_prep_ui()
        scraping_window.visible = true
        scraping_window.fade = 0 -- Reset fade transition
    end
    if dashboard_server_running then write_dashboard_state() end
end

-- Dashboard server helpers
function write_dashboard_state(extra)
    local data = extra or {}
    -- Only set from state if not already provided in 'extra'
    local preparing = prep_ctl:busy()
    if data.scraping == nil then data.scraping = state.scraping or preparing end
    if preparing and data.status == nil and not data.shutdown then
        local lines = Prep.lines(prep_ctl, prep_ctl.state == "stopping")
        data.status = prep_ctl.state == "stopping" and "stopping" or "preparing"
        data.phase = data.phase or "preparing"
        data.platform = data.platform or lines.cache
        data.game = data.game or lines.output
    end
    if data.phase == nil then data.phase = state.fetch_phase and "fetch" or "generate" end
    if data.gen_total == nil then data.gen_total = state.total or 0 end
    if data.gen_done == nil then data.gen_done = (state.total or 0) - (state.tasks or 0) end
    if data.failed == nil then data.failed = state.failed_tasks or {} end
    if data.logs == nil then data.logs = dashboard_log_lines end
    if data.fetch_progress == nil then data.fetch_progress = dashboard_fetch_progress end
    if data.eta == nil then data.eta = dashboard_eta end
    if data.elapsed == nil then data.elapsed = dashboard_elapsed end
    if data.pending_platforms == nil then data.pending_platforms = state.pending_platforms or 0 end
    if data.platform_index == nil and not preparing then
        data.platform_index, data.platform_count = state.platform_index or 0, state.platform_count or 0
    end

    -- Current game/platform from scraping window UI
    if scraping_window and not preparing then
        local ui_platform = scraping_window ^ "platform"
        local ui_game = scraping_window ^ "game"
        local ui_source = scraping_window ^ "scraper_source"
        if ui_platform then data.platform = ui_platform.text end
        if ui_game then data.game = ui_game.text end
        if ui_source then data.source = ui_source.text end
    end

    -- Theme and accent for live updates
    data.theme = theme:get_current_name() or "dark"
    local accent_color = configs.user_config:read("main", "customAccent") or "cbaa0f"
    local accent_mode = tostring(configs.user_config:read("main", "accentMode") or "muos"):lower()
    if accent_mode == "muos" then
        accent_color = theme:read("button", "BUTTON_FOCUS") or "cbaa0f"
    end
    data.accent = accent_color

    -- v2 (aditivo): contadores por fase e estado de recuperação do ledger.
    if data.status == nil then
        if data.finished then data.status = "finished"
        elseif state.stopping then data.status = "stopping"
        elseif state.scraping then data.status = "running"
        else data.status = state.run_status or "idle" end
    end
    if data.mode == nil then data.mode = state.settings and state.settings.mode or nil end
    if data.counts == nil then data.counts = progress_counts() end
    if data.provider_status == nil and state.pipeline then data.provider_status = state.pipeline:provider_status() end
    if data.recovery == nil then data.recovery = state.recovery end

    local json_str = DashboardState.encode(data)

    local f = io.open(dashboard_state_file, "w")
    if f then
        f:write(json_str)
        f:close()
    end
end

local function toggle_dashboard_server()
    if dashboard_server_running then
        -- Signal the server to shutdown gracefully via state file first
        write_dashboard_state({shutdown = true})
        
        -- Then force kill in a background thread to be sure
        local stop_thread = love.thread.newThread([[
            local count = 0
            while count < 4 do
                os.execute("pkill -9 -f scrape_dashboard.py")
                os.execute("sleep 0.5")
                count = count + 1
            end
        ]])
        stop_thread:start()
        
        dashboard_server_running = false
        dashboard_server_ip = nil
        os.remove(dashboard_state_file)
        dashboard_log_lines = {}
        dashboard_fetch_progress = "0/0"
        dashboard_eta = "Calculating..."
        dashboard_elapsed = "00:00"
        log.write("Dashboard server stopped")
        return
    end

    if offline_mode then
        log.write("Action blocked: Dashboard is unavailable in Offline Mode.")
        return
    end

    local ip = dashboard_cached_ip or utils.get_ip_address()
    if ip then
        -- Ensure any zombie servers are gone before starting
        os.execute("pkill -9 -f scrape_dashboard.py")
        
        -- Write initial state before launching
        write_dashboard_state()

        -- Build command
        local server_path = WORK_DIR .. "/scripts/scrape_dashboard.py"
        local logo_path = WORK_DIR .. "/assets/scrappy_logo.png"
        local theme_name = theme:get_current_name() or "dark"
        local accent_color = configs.user_config:read("main", "customAccent") or "cbaa0f"
        local accent_mode = tostring(configs.user_config:read("main", "accentMode") or "muos"):lower()
        if accent_mode == "muos" then
            accent_color = theme:read("button", "BUTTON_FOCUS") or "cbaa0f"
        end
        
        local cmd = string.format('python3 "%s" --theme %s --accent "%s" --logo "%s" > /dev/null 2>&1',
            server_path, theme_name, accent_color, logo_path)

        -- Launch in a LÖVE background thread
        local launch_thread = love.thread.newThread([[
            local cmd = love.thread.getChannel("dashboard_launch"):pop()
            if cmd then
                os.execute(cmd)
            end
        ]])
        love.thread.getChannel("dashboard_launch"):push(cmd)
        launch_thread:start()

        dashboard_server_running = true
        dashboard_server_ip = ip
        sound.play("nav_confirm")
        log.write("Dashboard server started at http://" .. ip .. ":8081")
    else
        log.write("No IP found! Check network connection.")
    end
end

-- Stops all scraping and clears queue
local complete_halt
local function halt_scraping(reason, title, fallback_text)
    -- Já está encerrando (esperando a cópia ativa terminar).
    if state.publication and state.publication:waiting_kind() == "halt" then return end
    -- Clear UI output channel
    channels.TASK_OUTPUT:clear()

    log.write("Halting scraping...")
    if state.pipeline then state.pipeline:cancel(reason and "pending" or "cancelled") end

    -- Restart threads to ensure clean state. Caches held by interrupted
    -- children are released only if their termination is confirmed.
    cache_locks:settle(skyscraper.restart_threads())
    state.termination_unconfirmed = cache_locks:suspended()
    for name in pairs(state.include_files or {}) do os.remove(name) end
    state.include_files = {}

    -- ROMs cuja geração já terminou continuam válidas: a cópia ativa do
    -- publicador termina e é registrada; o que não começou continua elegível.
    -- Tarefas interrompidas nunca entraram no lote. Nada novo começa até o
    -- publicador confirmar (sem bloquear a UI).
    state.stopping = true
    settle_publication("halt", function() complete_halt(reason, title, fallback_text) end)
end

complete_halt = function(reason, title, fallback_text)
    close_checkpoint(false)

    -- Execução parcial nunca é marcada como concluída.
    local kind = reason and "stopped" or "cancelled"
    state.run_status = kind
    state.stopping = false
    if scraping_window then scraping_window.title = "Scraping in progress" end
    state.scraping = false
    state.loading = false
    state.fetch_phase = true
    state.pending_platforms = 0
    state.queued_games = {}
    if state.ledger then
        state.ledger:stop(reason and "pending" or "cancelled", reason or "Cancelled by user")
        local counts, details = state.ledger:summary()
        state.failed_tasks = details
        state.total = counts.total
        log_run_summary(kind)
    end
    state.tasks = 0
    state.run_id = nil
    state.tasks_in_progress = {} -- Clear concurrent tasks
    state.platform_context = {} -- Clear platform context
    if scraping_window then
        scraping_window.visible = false
    end

    -- Write final state to dashboard
    if dashboard_server_running then
        write_dashboard_state()
    end
    metrics:report(kind)
    if not reason and state.ledger then show_info_window("Scraping cancelled", summary_text("cancelled")) end
    -- A janela só abre depois do ledger fechado (a parada pode esperar o publicador).
    if reason then
        show_info_window(title or "Scraping stopped", state.ledger and summary_text("stopped") or fallback_text)
    end
end

-- O publicador encerrou (confirmado): sem ele não há admissão nem conclusão
-- honesta; para a execução, mantendo o que já foi verificado.
local function check_publication_failure()
    local control = state.publication
    if control and control.dead and state.scraping and not control:busy() then
        log.write("Publisher stopped: " .. tostring(control.dead))
        halt_scraping("Publication stopped: " .. tostring(control.dead))
    end
end

-- Cancelamento cooperativo: mostra "parando" e só encerra os processos no
-- quadro seguinte, para a UI exibir o estado antes da espera pelo término.
local function request_stop()
    if not state.scraping or state.stopping then return end
    state.stopping = true
    state.stop_frames = 2
    log.write("Stop requested: stopping safely")
    if scraping_window then scraping_window.title = "Stopping safely..." end
    refresh_progress_ui()
    if dashboard_server_running then write_dashboard_state() end
end

-- Consolidates and transitions to generation phase, dividing work into chunks for thread workers
function start_generation_phase()
    state.fetch_phase = false
    state.phase_start_time = love.timer.getTime()
    print(string.format("==== STARTING GENERATION PHASE ===="))

    log.write(string.format("Transitioning to GENERATION PHASE with %d remaining ROMs", state.tasks))

    refresh_progress_ui()

    -- A generation request has exactly one source. Parallel workers remain;
    -- the single-ROM include prevents a display title from ambiguously identifying
    -- two members of the same batch. Its reserved filename is also the task ID.
    for _, entry in ipairs(state.queued_games) do
        if not entry.outcome then
        local include_file, err = rom_paths.create_include({entry.filename})
        if include_file then
            state.include_files[include_file] = true
            state.ledger:register(entry, "generate", include_file)
            checkpoint_phase(entry.source_path, "generating")
            channels.SKYSCRAPER_GAME_QUEUE:push({
                game = entry.filename, filename = entry.filename,
                source_path = entry.source_path, platform = entry.platform,
                input_folder = entry.input_folder, platform_path = entry.platform_path,
                include_file = include_file, task_id = include_file, run_id = state.run_id, skipped = false
            })
        else
            channels.SKYSCRAPER_OUTPUT:push({error = tostring(err), run_id = state.run_id})
        end
        end
    end

    -- Clear queued_games after processing
    state.queued_games = {}

    -- If sync resulted in 0 tasks, finish immediately
    if state.tasks == 0 then
        log.write("No tasks to process, finishing scrape")
        state.scraping = false
        if scraping_window then
            scraping_window.visible = false
        end
        state.log = {}
        if scraping_window then
            local scraping_log = scraping_window ^ "scraping_log"
            if scraping_log then
                scraping_log.text = ""
            end
        end

        close_checkpoint(true)
        state.run_status = "finished"
        metrics:report("finished")
        show_info_window("Finished scraping", summary_text("finished"))
        log_run_summary("finished")
    end
end


local function add_failed_task(game_name)
    if not game_name or game_name == "" or game_name == "fake-rom" then return end
    for _, name in ipairs(state.failed_tasks) do
        if name == game_name then
            return
        end
    end
    table.insert(state.failed_tasks, game_name)
end

local function verify_pipeline_cache(entry)
    -- Read the actual platform cache again after the worker closes its child.
    -- Never fall back to a stale in-memory or basename-only cache hit.
    -- Consulta pontual (antes: reindexava o cache inteiro da plataforma a
    -- cada ROM buscada, um travamento crescente com o tamanho do cache).
    local resources = metrics:measure("verify_cache", artwork.cached_resources_for,
        utils.normalize_platform(entry.platform), entry.source_path)
    return resources ~= nil and resources.title == true
end

local function complete_finish_pipeline()
    close_checkpoint(true)
    state.scraping = false
    if dashboard_server_running then write_dashboard_state({finished = true}) end
    scraping_window.visible = false
    state.log = {}
    local scraping_log = scraping_window ^ "scraping_log"
    if scraping_log then scraping_log.text = "" end
    state.run_status = "finished"
    metrics:report("finished")
    show_info_window("Finished scraping", summary_text("finished"))
    log_run_summary("finished")
end

local function finish_pipeline()
    -- Lote final parcial: o resumo e o fechamento do checkpoint esperam as
    -- confirmações correlacionadas do publicador.
    settle_publication("finish", complete_finish_pipeline)
end

local function pump_pipeline()
    local pipeline = state.pipeline
    if not pipeline or not state.scraping or state.loading or publication_busy() then return end
    -- Slots de produtor ociosos: sem claim no escalonador e sem phase_finished pendente do worker.
    local idle_slots, fetch_busy = {}, next(state.fetch_slots) ~= nil
    for slot = 1, pipeline.producers do
        if not state.fetch_slots[slot] then idle_slots[slot] = true end
    end
    local fetch_idle, generation_idle = next(idle_slots) ~= nil, #state.tasks_in_progress == 0
    local all_idle = not fetch_busy and generation_idle
    if not all_idle and not pipeline.overlap then return end
    local provider_stop = all_idle and pipeline:provider_stop_reason()
    if provider_stop then
        halt_scraping(provider_stop)
        return
    end
    if all_idle and pipeline:finished() then
        if state.tasks ~= 0 then
            halt_scraping("Pipeline task accounting mismatch")
            return
        end
        finish_pipeline()
        return
    end
    -- Admissão limitada pela publicação: gerado, enfileirado e em cópia contam
    -- juntos; bloqueada, os lotes parciais são descarregados (sem impasse).
    local admit = not state.consolidation or state.consolidation:admit()
    if not admit and not pipeline.overlap then return end
    -- Each phase waits for its own worker to report completion.
    local phase, entry, slot = pipeline:next({fetch = fetch_idle and idle_slots, generate = generation_idle and admit})
    if not phase then return end
    if phase == "generate" and state.consolidation then state.consolidation:reserve(entry.source_path) end
    state.fetch_phase = phase == "fetch"
    -- Fetch: o grupo ativo (1 ROM, ou várias em lote); geração: sempre uma.
    local members = {entry}
    local claim = phase == "fetch" and pipeline.groups[slot] or nil
    if claim then
        members = {}
        for _, item in ipairs(claim.items) do members[#members + 1] = item.entry end
    end
    local names = {}
    for i, member in ipairs(members) do names[i] = member.filename end
    local include_file, err = rom_paths.create_include(names)
    if not include_file then
        halt_scraping(tostring(err))
        return
    end
    state.include_files[include_file] = true
    note_platform(entry.input_folder)
    if phase == "fetch" then
        state.fetch_slots[slot] = include_file
        state.pending_platforms = 1
        for i, member in ipairs(members) do
            state.ledger:register(member, phase, include_file .. ":" .. i)
            checkpoint_phase(member.source_path, "fetching")
            -- Registra o claim em memória. No modo com rotas explícitas, o
            -- provedor só entra no diagnóstico após o retorno do motor.
            if pipeline.producers > 1 and state.checkpoint then
                state.checkpoint:claim(member.source_path, {worker = slot, attempt = claim.attempt,
                    provider = not pipeline.provider_caps and claim.provider or nil})
            end
        end
        if pipeline.provider_caps then
            log.write(string.format("Fetch provider %s (slot %d, %d ROMs)", claim.provider, slot, #names))
        end
        local dispatched, queued = pcall(skyscraper.fetch_artwork, entry.platform_path, entry.input_folder, entry.platform, nil,
            include_file, entry.refresh, names, state.run_id, #names > 1, slot, claim.attempt,
            pipeline.provider_caps and claim.provider)
        if not dispatched or queued ~= true then halt_scraping("Fetch dispatch failed") end
    else
        state.ledger:register(entry, phase, include_file)
        checkpoint_phase(entry.source_path, "generating")
        channels.SKYSCRAPER_GAME_QUEUE:push({game = entry.filename, filename = entry.filename,
            source_path = entry.source_path, platform = entry.platform, input_folder = entry.input_folder,
            platform_path = entry.platform_path, include_file = include_file, task_id = include_file,
            run_id = state.run_id, skipped = false})
    end
end

-- Takes the output from Skyscraper commands and updates state
local function update_state(t)
    if t.run_id and t.run_id ~= state.run_id then
        log.write("Ignoring stale event: " .. tostring(t.task_id))
        return
    end
    if t.kind == "terminal" and t.run_id then
        local entry, action
        if state.pipeline then
            entry, action = state.pipeline:accept_terminal(state.ledger, t, verify_pipeline_cache)
        else
            entry = state.ledger and state.ledger:accept(t)
        end
        if not entry then
            log.write("Ignoring unmatched/duplicate terminal event: " .. tostring(t.task_id))
            return
        end
        if t.phase == "fetch" and state.pipeline and state.pipeline.provider_caps then
            if state.checkpoint and t.fetch_attempted and not t.cache_only then
                state.checkpoint:claim(entry.source_path, {worker = t.worker, attempt = t.claim, provider = t.provider})
            end
            if t.category == "provider_suspended"
                and state.pipeline:suspend_provider(t.provider, t.error or "Provider rejected the fetch") then
                log.write("Provider paused: " .. t.provider .. " | " .. (t.error or "Provider rejected the fetch"))
            end
        end
        if action == "repaired" then
            -- ROM de um lote sem cache verificado: volta uma vez ao caminho individual.
            log.write("Batch fetch left no verified cache for " .. entry.source_path .. "; retrying individually")
            state.progress_dirty = true
            return
        end
        -- Contadores por fase: só eventos terminais correlacionados (no
        -- Consumer, o fetch já foi rebaixado se o cache não foi verificado).
        if t.outcome == "success" then
            if t.phase == "fetch" then
                -- cache_only: pronto no cache após um lote parcial, sem afirmar download novo.
                if t.cache_only then entry.cache_hit = true else entry.downloaded = true end
            else entry.generated = true end
        elseif t.phase == "generate" and state.consolidation then
            state.consolidation:release(entry.source_path)
        end
        state.progress_dirty = true
        note_platform(entry.input_folder)
        if state.checkpoint then
            if t.phase == "fetch" and t.outcome == "success" and state.pipeline then
                -- accept_terminal já rebaixou um fetch sem cache persistido verificado.
                state.checkpoint:cache_ready(entry.source_path)
            elseif t.outcome ~= "success" then
                state.checkpoint:phase(entry.source_path, t.outcome == "failed" and "failed" or "pending")
            end
        end
        -- Uma falha pode encerrar o trabalho de uma plataforma com lote parcial.
        flush_idle_platforms()
        if t.phase == "fetch" then
            if t.outcome ~= "success" then
                state.tasks = state.tasks - 1
                add_failed_task(t.source_path)
            end
        else
            state.completed_sources[t.source_path] = true
        end
        if t.category == "infrastructure" or t.category == "rate_limit" or t.category == "transient"
            or t.outcome == "cancelled" then
            halt_scraping(t.error or "Scrape stopped")
            return
        end
        if t.phase == "fetch" then return end
        if not t.success then t.title = utils.get_filename(entry.filename) end
    elseif t.error and t.error ~= "" then
        if state.scraping and not t.run_id then
            log.write("Ignoring uncorrelated error: " .. t.error)
            return
        end
        state.error = t.error
        halt_scraping(t.error, "Error", t.error)
        return
    end
    if state.scraping and state.pipeline and t.kind == "phase_finished" and t.phase == "fetch"
        and t.run_id == state.run_id then
        -- O slot só volta quando o worker dono do claim confirma o fim (identidade exata).
        for slot, include_file in pairs(state.fetch_slots) do
            if include_file == t.task_id and (t.worker == nil or t.worker == slot) then
                state.fetch_slots[slot] = nil
                state.include_files[t.include_file] = nil
                state.pending_platforms = next(state.fetch_slots) and 1 or 0
                break
            end
        end
    end
    if t.log then
        table.insert(state.log, t.log)
        if #state.log > 6 then
            table.remove(state.log, 1)
        end

        -- Track last 100 log lines for dashboard
        table.insert(dashboard_log_lines, t.log)
        if #dashboard_log_lines > 100 then
            table.remove(dashboard_log_lines, 1)
        end
        local log_str = ""
        for _, lstr in ipairs(state.log) do
            log_str = log_str .. lstr .. "\n"
        end
        local scraping_log = scraping_window ^ "scraping_log"
        if scraping_log then
            scraping_log.text = log_str
        end

        -- Detailed signal for preview generation
        if t.log:match("%[gen%] Finished \"fake%-rom\"") then
            state.reload_preview = true
            state.loading = false
        end

        -- Parse fetch progress from Skyscraper output
        if t.log then
            local current, total = t.log:match("#(%d+)/(%d+)")
            if current and total then
                -- Só alimenta o ETA; os contadores vêm do ledger, não do log.
                local ui_eta_label = scraping_window ^ "eta_label"
                if ui_eta_label and state.phase_start_time then
                    local elapsed = love.timer.getTime() - state.phase_start_time
                    local current_num = tonumber(current)
                    local total_num = tonumber(total)
                    local eta = math.huge
                    if current_num > 0 and elapsed > 0 then
                        local speed = current_num / elapsed
                        eta = (total_num - current_num) / speed
                    end
                    ui_eta_label.text = string.format("Phase: Fetching  |  Elapsed: %s  |  ETA: %s", format_time(elapsed), format_time(eta))
                    dashboard_eta = format_time(eta)
                    dashboard_elapsed = format_time(elapsed)
                end

                dashboard_fetch_progress = current .. "/" .. total
            end
        end        -- Check if a platform fetch just started
        if t.platform_started then
            local ui_platform = scraping_window ^ "platform"
            if ui_platform then
                ui_platform.text = position_label(muos.platforms[t.platform_started] or t.platform_started)
            end
            local ui_source = scraping_window ^ "scraper_source"
            if ui_source and state.fetch_phase then
                local module = skyscraper.get_module_name(t.platform_started)
                local module_map = {
                    screenscraper = "ScreenScraper",
                    thegamesdb = "TheGamesDB",
                    igdb = "IGDB",
                    import = "Import"
                }
                ui_source.text = string.format("Source: %s", module_map[module] or module or "N/A")
            end
        end

        -- Check if this is a fetch completion message
        if t.kind == "phase_finished" and t.phase == "fetch" and t.run_id == state.run_id
            and state.fetch_batches and state.fetch_batches[t.task_id] then
            state.fetch_batches[t.task_id] = nil
            if t.include_file and state.include_files then state.include_files[t.include_file] = nil end
            state.pending_platforms = math.max(0, state.pending_platforms - 1)
            print(string.format("Platform fetch completed. Pending: %d", state.pending_platforms))

            -- When all fetches complete, transition to generation phase
            if state.pending_platforms == 0 and state.fetch_phase then
                start_generation_phase()
            end
        end
    end
    if t.title then
        if t.title ~= "fake-rom" and (not t.run_id or t.kind ~= "terminal" or t.phase ~= "generate") then
            log.write("Ignoring uncorrelated generation result: " .. tostring(t.title))
            return
        end
        state.loading = false
        -- Menu UI elements
        local ui_platform, ui_game = scraping_window ^ "platform", scraping_window ^ "game"
        local ui_progress = scraping_window ^ "progress"
        local ui_fetch_progress = scraping_window ^ "fetch_progress"
        -- Update UI
        if ui_platform then
            ui_platform.text = position_label((t.platform and muos.platforms[t.platform]) or t.platform)
        end
        if ui_game then
            ui_game.text = t.title or "N/A"
        end

        local ui_source = scraping_window ^ "scraper_source"
        if ui_source then
            if state.fetch_phase then
                local module = t.platform and skyscraper.get_module_name(t.platform)
                local module_map = {
                    screenscraper = "ScreenScraper",
                    thegamesdb = "TheGamesDB",
                    igdb = "IGDB",
                    import = "Import"
                }
                ui_source.text = string.format("Source: %s", module_map[module] or module or "N/A")
            else
                ui_source.text = "Source: Local"
            end
        end
        if t.title ~= "fake-rom" then
            log.write(string.format("[%s] Finished Skyscraper task \"%s\"", t.success and "SUCCESS" or "FAILURE",
                t.title))

            -- Remove task from tasks list
            state.tasks = state.tasks - 1
            if t.success and t.platform then
                -- Reload preview using the user's selected output type
                local output_path = skyscraper_config:read("main", "gameListFolder")
                output_path = output_path and utils.strip_quotes(output_path) or "data/output"
                local normalized_platform = utils.normalize_platform(t.platform)
                local work_dir = state.work_dirs and state.work_dirs[t.task_id]
                local media_root = work_dir and consolidation_work.media_path(work_dir)
                    or string.format("%s/%s/media", output_path, normalized_platform)
                local folder, resolved = resolve_preview_output(state.selected_output)
                state.selected_output = resolved
                cover_preview_path = build_media_path(media_root, folder, t.title)
                state.reload_preview = true
                -- Consolidação em lote: a ROM gerada entra no lote da plataforma
                -- e é publicada (com verificação) quando o lote enche ou no flush.
                if state.consolidation then
                    state.consolidation:add({source_path = t.source_path, platform = t.platform,
                        title = t.title, catalogue_key = t.title, work_dir = work_dir})
                    flush_idle_platforms()
                else
                    artwork.copy_to_catalogue(t.platform, t.title)
                end
            elseif not t.success then
                add_failed_task(t.source_path or t.title)
            end

            state.progress_dirty = true

            local ui_eta_label = scraping_window ^ "eta_label"
            if ui_eta_label and state.phase_start_time then
                local elapsed = love.timer.getTime() - state.phase_start_time
                local done_tasks = state.total - state.tasks
                local eta = math.huge
                if done_tasks > 0 and elapsed > 0 then
                    local speed = done_tasks / elapsed
                    eta = state.tasks / speed
                end
                ui_eta_label.text = string.format("Phase: Generating  |  Elapsed: %s  |  ETA: %s", format_time(elapsed), format_time(eta))
                dashboard_eta = format_time(eta)
                dashboard_elapsed = format_time(elapsed)
            end

            -- Check if finished
            if state.scraping and state.tasks == 0 and not state.pipeline and not publication_busy() then
                -- Lote final parcial: publica o restante e espera as confirmações.
                settle_publication("finish", function()
                close_checkpoint(true)
                local grand_total = state.total
                log.write(string.format("Finished scraping %d games. %d failed or skipped", grand_total,
                    #state.failed_tasks))

                -- Clear state
                state.scraping = false

                -- Notify dashboard of completion
                if dashboard_server_running then
                    write_dashboard_state({ finished = true })
                end

                scraping_window.visible = false
                state.log = {}
                -- Clear log
                local scraping_log = scraping_window ^ "scraping_log"
                if scraping_log then
                    scraping_log.text = ""
                end
                -- Show success message
                state.run_status = "finished"
                metrics:report("finished")
                show_info_window("Finished scraping", summary_text("finished"))
                log_run_summary("finished")
                end)
            end
        end
    end
end

-- Triggered when artwork template changes
local function on_artwork_change(key)
    if key == "left" then
        update_preview(-1)
    elseif key == "right" then
        update_preview(1)
    end
    update_output_types()
end

local function on_scrape_mode_change(_, idx)
    current_scrape_mode = idx
    scrape_missing_only = current_scrape_mode == 2
end

-- "Start Scraping": com um job interrompido, pergunta antes (retomar é o padrão).
local function request_scrape()
    if prep_ctl:busy() or state.scraping or state.stopping then
        log.write("Start ignored: a run is already preparing, running or stopping")
        return
    end
    metrics_begin("prepare")
    local ok, prompt = pcall(metrics.measure, metrics, "recovery_check", peek_recovery)
    if not ok then
        log.write("Checkpoint: recovery check failed: " .. tostring(prompt))
        prompt = nil
    end
    if prompt then
        sound.play("nav_confirm")
        recovery_prompt = prompt
        recovery_fade = 0
        log.write("Checkpoint: interrupted job found (" .. prompt.kind .. "), asking user")
        metrics:report("recovery prompt")
        return
    end
    scrape_platforms(nil, true)
end

-- action: "a" (padrão), "x" (execução nova, só job compatível) ou "b" (cancelar)
local function answer_recovery(action)
    local prompt = recovery_prompt
    if not prompt then return false end
    local choice
    if action == "a" then
        choice = prompt.default
    elseif action == "x" and prompt.kind == "resume" then
        choice = "fresh"
    elseif action == "b" then
        choice = "cancel"
    else
        return true
    end
    recovery_prompt = nil
    log.write("Checkpoint: user chose " .. choice)
    if choice == "cancel" then
        sound.play("nav_back")
        return true
    end
    scrape_platforms(choice)
    return true
end

local function draw_recovery_popup()
    local prompt = recovery_prompt
    if not prompt then recovery_fade = 0; return end
    recovery_fade = recovery_fade + (1 - recovery_fade) * 20 * love.timer.getDelta()
    if recovery_fade > 0.999 then recovery_fade = 1 end

    local sw, sh = love.graphics.getWidth(), love.graphics.getHeight()
    local font = love.graphics.getFont()
    local font_h = font:getHeight()
    local s = _G.scale

    local title, msg, buttons
    if prompt.kind == "resume" then
        title = "Interrupted job found"
        local where = (prompt.platform_count or 0) > 0 and (prompt.platform_index or 0) > 0
            and string.format(" at platform %d of %d (%s)", prompt.platform_index, prompt.platform_count,
                tostring(prompt.platform_name)) or ""
        msg = string.format("A previous scrape stopped%s with %d ROMs completed.\n"
            .. "Resume skips ROMs whose published artwork is still present and unchanged in size.", where, prompt.rows or 0)
        buttons = {{button_a_icon, "Resume"}, {button_x_icon, "Start fresh"}, {button_b_icon, "Cancel"}}
    else
        title = "Previous job is incompatible"
        msg = "The interrupted job used different ROMs or output settings, so it cannot be resumed.\n"
            .. "Re-plan scrapes everything again; cache and catalogue are kept."
        buttons = {{button_a_icon, "Re-plan from scratch"}, {button_b_icon, "Cancel"}}
    end

    love.graphics.push()
    love.graphics.origin()
    love.graphics.setColor(0, 0, 0, 0.8 * recovery_fade)
    love.graphics.rectangle("fill", 0, 0, sw, sh)
    local popup_scale = 0.85 + 0.15 * recovery_fade
    love.graphics.translate(sw / 2, sh / 2)
    love.graphics.scale(popup_scale, popup_scale)
    love.graphics.translate(-sw / 2, -sh / 2)

    local box_w = math.min(sw - (40 * s), 560 * s)
    local _, lines = font:getWrap(msg, box_w - (30 * s))
    local title_h = font_h + (30 * s)
    local box_h = #lines * font_h + title_h + (45 * s) + (30 * s)
    local box_x, box_y = (sw - box_w) / 2, (sh - box_h) / 2

    love.graphics.setColor(0.18, 0.18, 0.18, 1)
    love.graphics.rectangle("fill", box_x, box_y, box_w, box_h, 8 * s, 8 * s)
    love.graphics.setColor(0.4, 0.4, 0.4, 1)
    love.graphics.rectangle("line", box_x, box_y, box_w, box_h, 8 * s, 8 * s)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.printf(title, box_x, box_y + (15 * s), box_w, "center")
    love.graphics.printf(msg, box_x + (15 * s), box_y + title_h, box_w - (30 * s), "center")

    local icon_size, gap, pad = 24 * s, 24 * s, 6 * s
    local total_w = -gap
    for _, b in ipairs(buttons) do total_w = total_w + icon_size + pad + font:getWidth(b[2]) + gap end
    local x = box_x + (box_w - total_w) / 2
    local btn_y = box_y + box_h - (45 * s)
    for _, b in ipairs(buttons) do
        local img = b[1]
        if img then
            local iw, ih = img:getDimensions()
            love.graphics.draw(img, x, btn_y, 0, icon_size / iw, icon_size / ih)
        end
        love.graphics.print(b[2], x + icon_size + pad, btn_y + (icon_size - font_h) / 2)
        x = x + icon_size + pad + font:getWidth(b[2]) + gap
    end
    love.graphics.pop()
end

-- Loads templates in the templates/ dir
local function get_templates()
    local items = nativefs.getDirectoryItems(WORK_DIR .. "/templates")
    if not items then
        return
    end

    current_template = 1
    -- Populate templates
    for i = 1, #items do
        local file = items[i]
        if file:sub(-4) == ".xml" then
            local template_name = file:sub(1, -5)
            local xml_path = WORK_DIR .. "/templates/" .. file
            if user_config:read("main", "filterTemplates") == "1" then
                local template_resolution = artwork.get_template_resolution(xml_path)
                -- 1. Include if the template resolution is not defined;
                if not template_resolution then
                    table.insert(templates, template_name)
                else
                    -- 2. Include if the template resolution matches the user resolution;
                    if template_resolution == _G.resolution then
                        table.insert(templates, template_name)
                    else
                        -- 3. Include if the template resolution is not matched to a device resolution
                        local match_any = false
                        for _, resolution in ipairs(_G.device_resolutions) do
                            if template_resolution == resolution then
                                match_any = true
                                break
                            end
                        end
                        if not match_any then
                            table.insert(templates, template_name)
                        end
                    end
                end
            else
                -- Include all templates
                table.insert(templates, template_name)
            end
        end
    end

    -- If filtering is enabled but no templates matched, fall back to including all templates
    if #templates == 0 and user_config:read("main", "filterTemplates") == "1" then
        log.write("No templates matched current resolution filter, falling back to all templates")
        for i = 1, #items do
            local file = items[i]
            if file:sub(-4) == ".xml" then
                table.insert(templates, file:sub(1, -5))
            end
        end
    end

    if #templates == 0 then
        log.write("WARNING: No templates found in templates directory!")
    end

    -- Get the previously selected template
    local artwork_path = skyscraper_config:read("main", "artworkXml")
    if not artwork_path or artwork_path == "\"\"" then
        artwork_path = string.format("\"%s/%s\"", WORK_DIR, "templates/box2d.xml")
        skyscraper_config:insert("main", "artworkXml", artwork_path)
        skyscraper_config:save()
    end

    artwork_path = artwork_path:gsub('"', '') -- Remove double quotes
    local artwork_name = artwork_path:match("([^/]+)%.xml$") -- Extract the filename without path and extension
    -- Find the index of artwork_name in templates
    for i = 1, #templates do
        if templates[i] == artwork_name then
            current_template = i
            break
        end
    end
end

-- Renders cover art to preview canvas
local function render_to_canvas()
    -- Attempt to load the image
    local img = utils.load_image(cover_preview_path)
    if not img then
        log.write("Failed to load cover preview image")
        return
    end
    cover_preview = img
    canvas:renderTo(function()
        love.graphics.clear(0, 0, 0, 0)
        love.graphics.setColor(1, 1, 1, 1)
        if cover_preview then
            local cover_w, cover_h = cover_preview:getDimensions()
            local canvas_w, canvas_h = canvas:getDimensions()
            -- Original positioning: push to right, center vertically
            love.graphics.draw(cover_preview, canvas_w - cover_w, canvas_h * 0.5 - cover_h * 0.5, 0)
        end
    end)
end

-- Triggered when an output item is focused
local function on_output_focus(output_type)
    local folder, resolved = resolve_preview_output(output_type)
    state.selected_output = resolved
    cover_preview_path = build_media_path(sample_media_root, folder, "fake-rom")
    state.reload_preview = true
end

function main:load()
    loader:load()
    if not wifi_icon then
        if nativefs.getInfo("assets/icons/wifi.png") then
            pcall(function() wifi_icon = love.graphics.newImage("assets/icons/wifi.png") end)
        end
    end
    if not offline_icon then
        if nativefs.getInfo("assets/icons/offline.png") then
            pcall(function() offline_icon = love.graphics.newImage("assets/icons/offline.png") end)
        end
    end
    -- Load offline mode setting from config
    local saved_offline = user_config:read("main", "offlineMode")
    offline_mode = (saved_offline == "1")

    wifi_connected = wifi.is_connected()
    wifi_check_timer = 0

    get_templates()
    local initial_folder, resolved = resolve_preview_output()
    state.selected_output = resolved
    cover_preview_path = build_media_path(sample_media_root, initial_folder, "fake-rom")
    render_to_canvas()

    -- Load concurrent generation setting from config
    local concurrent_cfg = user_config:read("main", "concurrentGeneration")
    local concurrent = tonumber(concurrent_cfg or "") or 3
    if concurrent < 1 then
        concurrent = 1
    end
    if concurrent > 8 then
        concurrent = 8
    end
    state.max_concurrent_tasks = concurrent
    log.write(string.format("Concurrent artwork generation tasks: %d", state.max_concurrent_tasks))

    menu = component:root{
        column = true,
        gap = 10 * _G.scale
    }
    info_window = popup {
        visible = false
    }
    scraping_window = popup {
        visible = false,
        title = "Scraping in progress"
    }

    -- Show core assignment reminder on first load
    if user_config:read("main", "hideCoreReminder") ~= "1" then
        showing_core_reminder = true
    end

    local canvasComponent = component {
        overlay = true,
        width = w_width * 0.5,
        height = w_height * 0.5,
        draw = function(self)
            local cw, ch = canvas:getDimensions()
            local scale = self.width / cw
            love.graphics.push()
            love.graphics.translate(self.x, self.y)
            love.graphics.scale(scale)
            -- Draw background using theme color
            local preview_bg = theme:read_color("button", "BUTTON_BACKGROUND", "#2d3436")
            love.graphics.setColor(preview_bg)
            love.graphics.rectangle("fill", 0, 0, cw, ch)
            love.graphics.setColor(1, 1, 1);
            -- Draw artwork canvas
            love.graphics.draw(canvas, 0, 0);
            if state.loading then
                love.graphics.setColor(0, 0, 0, 0.4);
                love.graphics.rectangle("fill", 0, 0, cw, ch)
                loader:draw(cw / 2, ch / 2, (0.5 * _G.scale) / scale)
                love.graphics.setColor(1, 1, 1);
            end
            love.graphics.setColor(theme:read_color("button", "BUTTON_FOCUS", "#cbaa0f"))
            love.graphics.setLineWidth(2)
            love.graphics.rectangle("line", 0, 0, cw, ch)
            love.graphics.setLineWidth(1)
            love.graphics.pop()
        end
    }

    local canvasComponent2 = component {
        overlay = true,
        width = w_width * 0.5 - 2 * padding,
        height = w_height * 0.5 - 2 * padding,
        draw = function(self)
            local cw, ch = canvas:getDimensions()
            local scale = self.width / cw
            love.graphics.push()
            love.graphics.translate(self.x, self.y)
            love.graphics.scale(scale)
            -- Draw background using theme color
            local preview_bg = theme:read_color("button", "BUTTON_BACKGROUND", "#2d3436")
            love.graphics.setColor(preview_bg)
            love.graphics.rectangle("fill", 0, 0, cw, ch)
            love.graphics.setColor(1, 1, 1);
            -- Draw artwork canvas
            love.graphics.draw(canvas, 0, 0);
            if state.loading then
                love.graphics.setColor(0, 0, 0, 0.4);
                love.graphics.rectangle("fill", 0, 0, cw, ch)
                loader:draw(cw / 2, ch / 2, (0.5 * _G.scale) / scale)
                love.graphics.setColor(1, 1, 1);
            end
            love.graphics.setColor(theme:read_color("button", "BUTTON_FOCUS", "#cbaa0f"))
            love.graphics.setLineWidth(2)
            love.graphics.rectangle("line", 0, 0, cw, ch)
            love.graphics.setLineWidth(1)
            love.graphics.pop()
        end
    }

    selectionComponent = component {
        column = true,
        gap = 10 * _G.scale
    } + select {
        width = w_width * 0.5 - 30,
        options = templates,
        startIndex = current_template,
        onChange = on_artwork_change,
        onFocus = function() on_output_focus("box") end
    } + select {
        width = w_width * 0.5 - 30,
        options = scrape_modes,
        startIndex = current_scrape_mode,
        onChange = on_scrape_mode_change,
        onFocus = function() on_output_focus("box") end
    } + button {
        text = "Start Scraping",
        width = w_width * 0.5 - 30,
        onClick = function() request_scrape() end,
        onFocus = function() on_output_focus("box") end
    } + label {
        text = "Available Outputs:"
    } + listitem {
        id = "output_box",
        text = "Boxart",
        onFocus = function()
            on_output_focus("box")
        end
    } + listitem {
        id = "output_preview",
        text = "Preview",
        onFocus = function()
            on_output_focus("preview")
        end
    } + listitem {
        id = "output_splash",
        text = "Splash",
        onFocus = function()
            on_output_focus("splash")
        end
    }

    local popup_max_width = love.graphics.getWidth() * 0.85
    local canvas_width = w_width * 0.5 - 20
    local info_width = popup_max_width - canvas_width - (10 * _G.scale) -- account for 10px row gap

    local infoComponent = component {
        column = true,
        gap = 10 * _G.scale,
        width = info_width
    } + label {
        id = "platform",
        text = "Platform: N/A",
        icon = "controller",
        max_width = info_width
    } + label {
        id = "game",
        text = "Game: N/A",
        icon = "cd",
        max_width = info_width
    } + label {
        id = "fetch_progress",
        text = "Cache-ready: 0/0 (0 downloaded, 0 cached)",
        icon = "downloading",
        max_width = info_width
    } + label {
        id = "progress",
        text = "Generated: 0 | Consolidated: 0",
        icon = "generating",
        max_width = info_width
    } + label {
        id = "outcome",
        text = "Done: 0/0 | Failed: 0 | Skipped: 0",
        icon = "square_check",
        max_width = info_width
    } + label {
        id = "scraper_source",
        text = "Source: N/A",
        icon = "source",
        max_width = info_width
    } + label {
        id = "eta_label",
        text = "Phase: Pending | Elapsed: 00:00 | ETA: Calculating...",
        icon = "timer",
        max_width = info_width
    } + progress { 
        id = "progress_bar", 
        width = info_width
    }

    local top_layout = component {
        row = true,
        gap = 10 * _G.scale
    } + (component {
        column = true,
        gap = 10 * _G.scale
    } + label {
        text = "Preview",
        icon = "image"
    } + canvasComponent) + (component {
        column = true,
        gap = 10 * _G.scale
    } + label {
        text = "Artwork",
        icon = "canvas"
    } + selectionComponent -- + infoComponent
    )

    menu = menu + top_layout + (component {
        row = true,
        gap = 10 * _G.scale
    } + button {
        text = "Scrape Single ROM",
        width = w_width * 0.5,
        icon = "mag_glass",
        onClick = function()
            sound.play("nav_confirm")
            scenes:push("single_scrape")
        end,
        onFocus = function() on_output_focus("box") end
    } + button {
        text = "Advanced Tools",
        width = w_width * 0.5 - (30 * _G.scale),
        icon = "wrench",
        onClick = function()
            scenes:push("tools")
        end,
        onFocus = function() on_output_focus("box") end
    })

    scraping_window = scraping_window + ( -- Column
    component {
        column = true,
        gap = 15 * _G.scale,
        width = w_width * 0.85
    } + ( -- Row: Preview + Info
    component {
        row = true,
        gap = 10 * _G.scale
    } + canvasComponent2 + infoComponent) + output_log {
        id = "scraping_log",
        width = w_width * 0.85,
        -- 80 (antes 100): espaço para a linha de resultado em 640x480.
        height = 80 * _G.scale
    } + component {
        id = "dashboard_hint",
        width = w_width * 0.85,
        height = 22 * _G.scale,
        visible = not offline_mode,
        onUpdate = function(self, dt)
            if offline_mode then
                self.visible = false
                self.height = 0
                return
            else
                self.visible = true
                self.height = 22 * _G.scale
            end
            self.icon_scale = self.icon_scale or 1
            local pressed = icon_input.isEventDown("x")
            if pressed then
                self.icon_scale = self.icon_scale + (0.6 - self.icon_scale) * 30 * dt
            else
                if self.icon_scale < 1 then
                    self.icon_scale = self.icon_scale + (1 - self.icon_scale) * 15 * dt
                    if self.icon_scale > 0.99 then self.icon_scale = 1 end
                end
            end
        end,
        draw = function(self)
            if not self.visible then return end
            love.graphics.push()
            local icon_size = 22 * _G.scale
            local gap = 6 * _G.scale
            -- Draw X button icon
            if button_x_icon then
                love.graphics.push()
                local center_x = self.x + icon_size / 2
                local center_y = self.y + icon_size / 2
                love.graphics.translate(center_x, center_y)
                love.graphics.scale(self.icon_scale or 1)
                love.graphics.translate(-center_x, -center_y)
                local btn = icon { name = "button_x", size = icon_size }
                btn.x, btn.y = self.x, self.y
                btn:draw()
                love.graphics.pop()
            end
            -- Draw text clamped to available width
            local txt
            if dashboard_server_running and dashboard_server_ip then
                txt = "Dashboard: http://" .. dashboard_server_ip .. ":8081 (Same network)"
            else
                if not wifi_connected then
                    txt = "Launch Live Dashboard (No Network Connection!)"
                else
                    txt = "Launch Live Dashboard"
                end
            end
            local text_x = self.x + icon_size + gap
            local available_w = (self.width or (w_width * 0.85)) - icon_size - gap
            local font = love.graphics.getFont()
            local text_y = self.y + (icon_size - font:getHeight()) / 2
            -- Truncate text if it overflows
            if font:getWidth(txt) > available_w then
                while #txt > 3 and font:getWidth(txt .. "…") > available_w do
                    txt = txt:sub(1, #txt - 1)
                end
                txt = txt .. "…"
            end
            love.graphics.print(txt, text_x, text_y)
            love.graphics.setColor(1, 1, 1)
            love.graphics.pop()
        end

    })
    menu:updatePosition(10, 10)

    menu:focusFirstElement()
    local current_scraper = user_config:read("main", "scraperModule") or "screenscraper"
    if not skyscraper_config:has_credentials(current_scraper) then
        local warn_text = current_scraper == "thegamesdb" and
            "TheGamesDB scraping is limited without an API key. Add it in Settings." or
            (current_scraper == "igdb" and
                "IGDB requires Client ID and Client Secret. Add them in Settings." or
                "Open Settings and add your ScreenScraper credentials.")
        menu = menu + label {
            id = "ss_warning",
            text = warn_text,
            icon = "warn",
            max_width = w_width * 0.95
        }
    end
    if not user_config:has_platforms() then
        menu = menu + label {
            text = "No platforms found; your paths might not have cores assigned",
            icon = "warn"
        }
    end

    update_output_types()
    -- Flag for initial preview generation after splash
    footer = footer_factory({
        hints = {
            b = "Quit",
            x = not offline_mode and "Live Dashboard" or nil,
            select = "Settings"
        }
    })
    footer:updatePosition(w_width * 0.5 - footer.width * 0.5, w_height - footer.height - (15 * _G.scale))
    footer:update(0)

    initial_preview_triggered = false
end

-- Reads games from fetch queue and pushes "ready" games into generate queue
local function process_game_queue()
    -- Drain all finished signals
    -- This fixes the issue where scraping gets stuck near the end with concurrent tasks
    while true do
        local finished_signal = channels.SKYSCRAPER_GEN_OUTPUT:pop()
        if not finished_signal then
            break
        end

        if finished_signal.finished then
            for i, task in ipairs(state.tasks_in_progress) do
                if finished_signal.run_id == state.run_id and finished_signal.task_id and task.task_id == finished_signal.task_id
                    and task.source_path == finished_signal.source_path then
                    task.worker_finished = true
                    break
                end
            end
        end
    end

    for i = #state.tasks_in_progress, 1, -1 do
        local task = state.tasks_in_progress[i]
        if task.worker_finished and state.completed_sources and state.completed_sources[task.source_path] then
            if task.include_file then
                os.remove(task.include_file)
                state.include_files[task.include_file] = nil
            end
            if task.cache_key then cache_locks:release(task.cache_key, task) end
            table.remove(state.tasks_in_progress, i)
        end
    end

    -- If we're at max capacity, wait before processing more
    if #state.tasks_in_progress >= state.max_concurrent_tasks then
        return
    end

    -- Drain all game events from Skyscraper
    -- This prevents race conditions where "fetch completed" arrives before all "game found" events are processed
    -- Pipeline fetches report through SKYSCRAPER_OUTPUT only; every pipeline
    -- ready event is a generation request, even while a fetch overlaps it.
    local fetching = state.fetch_phase and not state.pipeline
    while true do
        -- Check maximum concurrent worker capacity
        if not fetching and #state.tasks_in_progress >= state.max_concurrent_tasks then
            break
        end

        local ready = channels.SKYSCRAPER_GAME_QUEUE:pop()
        if not ready then break end
        if not state.scraping or fetching or ready.run_id ~= state.run_id
            or not ready.task_id or not state.ledger.tasks[ready.task_id]
            or state.ledger.tasks[ready.task_id].source_path ~= ready.source_path
            or state.ledger.tasks[ready.task_id].outcome then
            log.write("Ignoring unmatched ready event: " .. tostring(ready.task_id))
            goto next_ready
        end

        local game, platform, input_folder, skipped = ready.game, ready.platform, ready.input_folder, ready.skipped
        print("\nReceived a ready signal, queuing update_artwork for " .. game)
        -- Immediately reflect current platform/game in the UI
        local ui_platform, ui_game = scraping_window ^ "platform", scraping_window ^ "game"
        if ui_platform then
            ui_platform.text = muos.platforms[platform] or platform or "N/A"
        end
        if ui_game then
            ui_game.text = game or "N/A"
        end

        local ui_source = scraping_window ^ "scraper_source"
        if ui_source then
            if fetching then
                local module = skyscraper.get_module_name(platform)
                local module_map = {
                    screenscraper = "ScreenScraper",
                    thegamesdb = "TheGamesDB",
                    igdb = "IGDB",
                    import = "Import"
                }
                ui_source.text = string.format("Source: %s", module_map[module] or module or "N/A")
            else
                ui_source.text = "Source: Local"
            end
        end
        if fetching then
            if skipped then add_failed_task(ready.source_path or game) end
            log.write(string.format("Fetched: %s", ready.source_path or game))
        elseif ready.run_id == state.run_id and ready.task_id and ready.include_file and ready.source_path then
            local entry = game_file_map[ready.source_path]
            if entry then
                local catalogue_title = utils.get_filename_from_path(entry.filename)
                local collision = false
                for _, task in ipairs(state.tasks_in_progress) do
                    if utils.normalize_platform(task.platform) == utils.normalize_platform(platform)
                        and task.catalogue_title == catalogue_title then
                        collision = true
                        break
                    end
                end
                local task = {
                    catalogue_title = catalogue_title,
                    task_id = ready.task_id, source_path = ready.source_path,
                    game_file = ready.filename, title = entry.title,
                    platform = platform, input_folder = input_folder,
                    started_at = love.timer.getTime(), include_file = ready.include_file
                }
                -- Pipeline requests already own their cache. Classic generation
                -- workers must not share one cache; Classic fetch never overlaps
                -- generation and runs platforms one at a time in a single worker.
                if not collision and not state.pipeline then
                    task.cache_key = cache_key_for(platform)
                    if not cache_locks:acquire(task.cache_key, task) then collision = true end
                end
                if collision then
                    channels.SKYSCRAPER_GAME_QUEUE:push(ready)
                    break
                end
                table.insert(state.tasks_in_progress, task)
                note_platform(input_folder)
                -- Diretório exclusivo: metadados e mídias desta tarefa não
                -- colidem com outras ROMs de mesmo nome nem com outros workers.
                local work_dir = state.work_root
                    and consolidation_work.task_dir(state.work_root, state.run_id, ready.task_id) or nil
                if work_dir then
                    state.work_dirs[ready.task_id] = work_dir
                    nativefs.createDirectory(consolidation_work.media_path(work_dir))
                end
                task.work_dir = work_dir
                skyscraper.update_artwork_chunk(ready.platform_path, ready.include_file,
                    input_folder, platform, templates[current_template], ready.task_id, ready.filename, state.run_id,
                    work_dir)
            end
        end
        ::next_ready::
    end
end

-- Resultados do worker de E/S: só a resposta esperada da preparação atual é
-- aceita; o resto (execução cancelada, pedido antigo) é descartado.
local function drain_prep_results()
    for _ = 1, 8 do
        local msg = channels.PREP_RESULT:pop()
        if not msg then break end
        if msg.op == "ip" and msg.run_id == "ip" then
            if msg.data then dashboard_cached_ip = msg.data end
            metrics:record("worker_ip", msg.elapsed)
        elseif not prep_ctl:deliver(msg) then
            log.write(string.format("Ignoring stale preparation result (%s, run %s)",
                tostring(msg.op), tostring(msg.run_id)))
        end
    end
end

-- Cancelamento/falha antes do despacho: nada foi enviado ao motor; o job de
-- checkpoint é descartado sem gravar (journal e arte publicada intactos).
local function settle_preparation(kind, detail)
    if prep_job then prep_job:discard(); prep_job = nil end
    state.prep_run, state.prep_started_at = nil, nil
    state.run_id = nil
    state.run_status = kind == "failed" and "stopped" or "cancelled"
    if scraping_window then
        scraping_window.visible = false
        scraping_window.title = "Scraping in progress"
    end
    metrics:report(kind)
    if dashboard_server_running then write_dashboard_state() end
    if kind == "failed" then
        show_info_window("Preparation failed",
            "Scraping did not start: " .. tostring(detail) .. "\nExisting artwork and checkpoints were not changed.")
    else
        show_info_window("Scraping cancelled",
            "Cancelled while preparing. Nothing was sent to the scraper;\nexisting artwork and checkpoints were not changed.")
    end
end

local function cancel_preparation()
    if not prep_ctl:cancel() then return false end
    -- Mostra "Stopping safely..." por um quadro antes de assentar.
    prep_stop_frames = 2
    log.write("Stop requested during preparation: stopping safely")
    if scraping_window then scraping_window.title = "Stopping safely..." end
    refresh_prep_ui()
    if dashboard_server_running then write_dashboard_state() end
    return true
end

local prep_ui_timer = 0
local function step_preparation(dt)
    if prep_ctl.state == "stopping" then
        prep_stop_frames = prep_stop_frames - 1
        if prep_stop_frames > 0 then return end
    end
    local status, result = prep_ctl:step()
    if status == "running" or status == "waiting" then
        prep_ui_timer = prep_ui_timer + dt
        if prep_ui_timer >= 0.1 then
            prep_ui_timer = 0
            refresh_prep_ui()
        end
        return
    end
    prep_ui_timer = 0
    if status == "cancelled" then
        log.write("Preparation cancelled: no scraping work was dispatched")
        settle_preparation("cancelled")
    elseif status == "failed" then
        log.write("Preparation failed: " .. tostring(result))
        settle_preparation("failed", result)
    elseif status == "done" then
        local run = state.prep_run
        state.prep_run, state.prep_started_at = nil, nil
        log.write(string.format("Preparation finished in %d updates (%d yields, longest %.0f ms)",
            prep_ctl.steps, prep_ctl.yields, prep_ctl.max_step * 1000))
        local ok, err = pcall(install_plan, run, result)
        if not ok then
            log.write("Starting the prepared run failed: " .. tostring(err))
            if state.ledger then
                halt_scraping(tostring(err))
            else
                if result and result.job then result.job:discard() end
                settle_preparation("failed", err)
            end
        end
    end
end

function main:update(dt)
    metrics:tick()
    drain_prep_results()
    -- A guarda do motor só cai quando nada nosso pode estar ativo: execução
    -- encerrada e nenhum cache suspenso por término não confirmado.
    if skyscraper.bulk_active() and not state.scraping and not prep_ctl:busy() and not cache_locks:suspended() then
        skyscraper.end_bulk()
    end
    pump_publication()
    check_publication_failure()
    if prep_ctl:busy() then step_preparation(dt) end

    if quit_pending then
        quit_timer = quit_timer - dt
        if quit_timer <= 0 then
            love.event.quit()
        end
    end

    -- Periodically check wifi status
    wifi_check_timer = wifi_check_timer + dt
    if wifi_check_timer > 5 then
        wifi_check_timer = 0
        wifi_connected = wifi.is_connected()
    end

    -- Parada cooperativa: nada novo é admitido; depois de a tela mostrar
    -- "Stopping safely...", encerra os processos e reconcilia o checkpoint.
    if state.stopping and state.scraping then
        state.stop_frames = (state.stop_frames or 0) - 1
        if state.stop_frames <= 0 then halt_scraping() end
    else
        -- Process game queue FIRST to ensure all "found" games are registered
        -- before we process any "completed" signals in the output loop below.
        process_game_queue()

        -- Drain output messages from Skyscraper
        -- This prevents message pile-up while avoiding UI freeze if volume is high
        local processed_count = 0
        while processed_count < 50 do
            local t = channels.SKYSCRAPER_OUTPUT:pop()
            if not t then
                break
            end
            update_state(t)
            processed_count = processed_count + 1
        end
        pump_pipeline()
    end
    if state.scraping then
        checkpoint_flush()
        -- Contadores: no máximo 4x/s com evento novo (custo O(ROMs) no
        -- aparelho); consolidações em lote também mudam os contadores.
        state.progress_timer = (state.progress_timer or 0) + dt
        if (state.progress_dirty and state.progress_timer >= 0.25) or state.progress_timer >= 1 then
            state.progress_timer, state.progress_dirty = 0, false
            refresh_progress_ui()
        end
    end
    -- If a preview was scheduled and the user paused, generate it now
    if scheduled_preview_at and love.timer.getTime() >= scheduled_preview_at
        and not (state.pipeline and state.scraping) and not prep_ctl:busy() then
        -- Ensure we're still on the same template that was scheduled
        if scheduled_template_index == current_template then
            generate_preview_now()
        end
        scheduled_preview_at = nil
        scheduled_template_index = nil
    end
    menu:update(dt)
    if state.reload_preview then
        state.reload_preview = false
        render_to_canvas()
    end

    -- Watchdog: if a generate task hangs beyond timeout, mark it failed and unblock
    -- if state.task_in_progress and state.task_started_at then
    --   local elapsed = love.timer.getTime() - state.task_started_at
    --   if elapsed > (state.task_timeout_secs or 120) then
    --     local meta = state.task_meta or { title = utils.get_filename(state.task_in_progress), platform = "unknown" }
    --     log.write(string.format("Watchdog timeout after %ds for '%s' (%s)", math.floor(elapsed), meta.title or "N/A", meta.platform or "N/A"))
    --     -- Inform UI about failure
    --     channels.SKYSCRAPER_OUTPUT:push({
    --       title = meta.title,
    --       platform = meta.platform,
    --       success = false,
    --       error = "Operation timed out",
    --     })
    --     -- Unblock processing queue
    --     channels.SKYSCRAPER_GEN_OUTPUT:push({ finished = true })
    --     -- Clear local state; next update_state will decrement counters
    --     state.task_in_progress = nil
    --     state.task_started_at = nil
    --     state.task_meta = nil
    --   end
    -- end


    -- Update scraping window state
    if scraping_window and scraping_window.visible then
        scraping_window:update(dt)
    end

    -- Periodically write dashboard state for the live server
    if dashboard_server_running and (state.scraping or prep_ctl:busy()) then
        dashboard_write_timer = dashboard_write_timer + dt
        if dashboard_write_timer >= 0.5 then
            dashboard_write_timer = 0
            if state.phase_start_time then
                local elapsed_secs = love.timer.getTime() - state.phase_start_time
                dashboard_elapsed = format_time(elapsed_secs)
                if scraping_window then
                    local ui_eta_label = scraping_window ^ "eta_label"
                    if ui_eta_label then
                        local phase_name = state.fetch_phase and "Fetching" or "Generating"
                        ui_eta_label.text = string.format("Phase: %s  |  Elapsed: %s  |  ETA: %s", phase_name, dashboard_elapsed, dashboard_eta)
                    end
                end
            end
            metrics:measure("dashboard_write", write_dashboard_state)
        end
    end

    -- Trigger initial preview generation ONLY after splash screen is finished
    if not initial_preview_triggered and splash.finished then
        initial_preview_triggered = true
        update_preview(0)
    end
    
    if footer then
        footer:update(dt)
    end
end

function main:draw()
    love.graphics.clear(theme:read_color("main", "BACKGROUND", "#000000"))
    menu:draw()
    info_window:draw()
    scraping_window:draw()
    draw_core_reminder_popup()
    draw_recovery_popup()
    if prep_ctl:busy() then metrics:first_render() end

    local popup_active = info_window.visible or scraping_window.visible or showing_core_reminder
        or recovery_prompt ~= nil
    if footer and not popup_active then
        footer:draw()
    end

    -- Show status icon: offline icon when in offline mode, wifi icon when disconnected
    local status_icon = nil
    if offline_mode and offline_icon then
        status_icon = offline_icon
    elseif not wifi_connected and wifi_icon then
        status_icon = wifi_icon
    end

    if status_icon then
        local icon_color = theme:read_color("label", "LABEL_TEXT", "#dfe6e9")
        love.graphics.setColor(icon_color)
        local icon_width = 24 * _G.scale
        local icon_height = 24 * _G.scale
        local margin = 10 * _G.scale
        love.graphics.draw(status_icon, w_width - icon_width - margin, margin, 0, icon_width / status_icon:getWidth(),
            icon_height / status_icon:getHeight())
    end

    -- Draw Clock
    if user_config:read("main", "clockEnabled") == "1" then
        local cw, ch = love.window.getMode()
        local format = user_config:read("main", "clockFormat") == "12h" and "%I:%M %p" or "%H:%M"
        local time_str = os.date(format)

        local font = love.graphics.getFont()
        local parts = utils.split(time_str, ":")

        local margin = 10 * _G.scale
        local colon_pad = 2 * _G.scale -- Extra padding around colon
        local t_width = 0

        if #parts == 2 then
            -- Calculate custom width with padding
            t_width = font:getWidth(parts[1]) + font:getWidth(":") + font:getWidth(parts[2]) + (colon_pad * 2)
        else
            -- Fallback for safety
            t_width = font:getWidth(time_str)
        end

        -- Calculate top-right position
        local x_pos = cw - (t_width or 0) - margin
        local y_pos = margin

        -- Shift left if status icon is visible
        if (offline_mode and offline_icon) or (not wifi_connected and wifi_icon) then
            x_pos = x_pos - (24 * _G.scale) - (10 * _G.scale) -- Icon width and padding offset
        end

        -- Draw text in Accent Color
        love.graphics.setColor(theme:read_color("button", "BUTTON_FOCUS", "#cbaa0f"))

        if #parts == 2 then
            local x_cursor = x_pos
            love.graphics.print(parts[1], x_cursor, y_pos)
            x_cursor = x_cursor + font:getWidth(parts[1]) + colon_pad
            love.graphics.print(":", x_cursor, y_pos)
            x_cursor = x_cursor + font:getWidth(":") + colon_pad
            love.graphics.print(parts[2], x_cursor, y_pos)
        else
            love.graphics.print(time_str, x_pos, y_pos)
        end
    end
end

function main:keypressed(key)
    if recovery_prompt then
        local map = {["return"] = "a", escape = "b", x = "x"}
        if map[key] then answer_recovery(map[key]) end
        return
    end
    -- Preparando: só cancelar; nenhum outro início, menu ou Settings.
    if prep_ctl:busy() then
        if key == "escape" and prep_ctl.state == "preparing" then
            sound.play("nav_back")
            cancel_preparation()
        end
        return
    end
    if key == "escape" or key == "return" then
        if showing_core_reminder then
            sound.play("nav_back")
            showing_core_reminder = false
        elseif key == "escape" then
            if info_window.visible then
                sound.play("nav_back")
                info_window.visible = false
                if dashboard_server_running then toggle_dashboard_server() end
            elseif state.scraping then
                if not state.stopping then sound.play("nav_back") end
                request_stop()
            else
                sound.play("nav_back")
                quit_pending = true
                quit_timer = QUIT_DELAY
            end
        end
    end
    if key == "x" and state.scraping then
        toggle_dashboard_server()
    end
    if not state.scraping and not info_window.visible then
        menu:keypressed(key)
    end
    if key == "lalt" and not (state.pipeline and state.scraping) and not state.stopping then
        sound.play("nav_confirm")
        scenes:push("settings")
    end
end

function main:gamepadpressed(joystick, button)
    if recovery_prompt then
        if button == "a" or button == "b" or button == "x" then answer_recovery(button) end
        return true
    end
    if prep_ctl:busy() then
        if button == "b" and prep_ctl.state == "preparing" then
            sound.play("nav_back")
            cancel_preparation()
        end
        return true
    end
    -- Map 'b' button to back/cancel/escape action
    if button == "b" then
        if showing_core_reminder then
            -- User pressed B on the core reminder: save "don't show again"
            user_config:insert("main", "hideCoreReminder", "1")
            user_config:save()
            sound.play("nav_back")
            showing_core_reminder = false
        elseif info_window.visible then
            sound.play("nav_back")
            info_window.visible = false
            if dashboard_server_running then toggle_dashboard_server() end
        elseif state.scraping then
            if not state.stopping then sound.play("nav_back") end
            request_stop()
        elseif scraping_window.visible then
            sound.play("nav_back")
            scraping_window.visible = false
            state.scraping = false
        else
            sound.play("nav_back")
            quit_pending = true
            quit_timer = QUIT_DELAY
        end
        return true -- Handled, prevent global input from double-processing
    end

    -- X button: toggle dashboard server during scraping
    if button == "x" and state.scraping then
        toggle_dashboard_server()
        return true
    end

    if not state.scraping and not info_window.visible and not showing_core_reminder then
        if menu.gamepadpressed then
            menu:gamepadpressed(joystick, button)
        end
    elseif showing_core_reminder and button == "a" then
        -- Button A dismisses popup
        sound.play("nav_back")
        showing_core_reminder = false
    elseif info_window.visible and button == "a" then
        sound.play("nav_back")
        info_window.visible = false
        return true
    end
    return false -- Let global input handle D-pad navigation
end

function main:resume()
    -- Form a fresh preview generation request to clear out the one Template Maker just made
    update_preview(0)

    local current_scraper = user_config:read("main", "scraperModule") or "screenscraper"
    local warning = menu ^ "ss_warning"

    if skyscraper_config:has_credentials(current_scraper) then
        -- If we have credentials now, remove the warning if it exists
        if warning then
            -- Find and remove the warning component
            for i, child in ipairs(menu.children) do
                if child.id == "ss_warning" then
                    table.remove(menu.children, i)
                    break
                end
            end
            -- Recalculate layout
            menu:updatePosition(10, 10)
        end
    else
        -- If we don't have credentials, we need to show the correct warning
        local warn_text = current_scraper == "thegamesdb" and
            "TheGamesDB scraping is limited without an API key. Add it in Settings." or
            (current_scraper == "igdb" and
                "IGDB requires Client ID and Client Secret. Add them in Settings." or
                "Open Settings and add your ScreenScraper credentials.")
            
        if warning then
            if warning.text ~= warn_text then
                warning.text = warn_text
            end
        else
            menu = menu + label {
                id = "ss_warning",
                text = warn_text,
                icon = "warn",
                max_width = w_width * 0.95
            }
            menu:updatePosition(10, 10)
        end
    end
end

return main

-- Retomada de execuções interrompidas a partir do checkpoint v2
-- (lib.scrape_checkpoint: resumo + um arquivo por plataforma).
--
-- O checkpoint nunca é prova suficiente sozinho: uma ROM só deixa de ser
-- processada se a fonte não mudou (tamanho e data) e cada saída publicada
-- registrada ainda existe com o tamanho registrado. As imagens não são relidas
-- nem têm hash calculado. Este módulo não apaga nem altera cache, catálogo ou
-- ROMs; um recomeço só põe o job anterior de lado (um rename).
local M = {}

-- Hash djb2 (32 bits) para o perfil de configurações. Não é usado nas saídas.
local function djb2(bytes)
    local h = 5381
    for i = 1, #bytes do h = (h * 33 + bytes:byte(i)) % 4294967296 end
    return string.format("djb2:%08x", h)
end
M.digest = djb2

-- Perfil das configurações que mudam o resultado publicado. Ordem estável.
function M.fingerprint(settings)
    local keys = {}
    for k in pairs(settings or {}) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do
        local v = settings[k]
        if type(v) == "table" then
            local inner = {}
            for ik, iv in pairs(v) do if iv then inner[#inner + 1] = tostring(ik) end end
            table.sort(inner)
            v = "{" .. table.concat(inner, ",") .. "}"
        end
        parts[#parts + 1] = k .. "=" .. tostring(v)
    end
    return djb2(table.concat(parts, "\n"))
end

local function job_id()
    return string.format("%d-%04x", os.time(), math.random(0, 65535))
end

-- Decisão de recuperação (sem UI), a partir só do resumo do job.
--   fresh     nenhum trabalho anterior pendente
--   resume    job compatível e inacabado (padrão quando a retomada está ativa)
--   decision  job inacabado incompatível, resumo ilegível ou formato v1:
--             exige recomeço explícito (ou cancelar)
-- opts.resume = false desativa a retomada (equivale a recomeçar).
function M.decide(summary, warning, profile, opts)
    opts = opts or {}
    if not summary then
        if opts.resume ~= false and warning == "legacy" then
            return {action = "decision", legacy = true,
                reason = "checkpoint written in the previous format cannot establish compatibility"}
        elseif opts.resume ~= false and warning == "corrupt" then
            return {action = "decision", reason = "checkpoint summary unreadable"}
        end
        return {action = "fresh"}
    end
    if summary.finished then return {action = "fresh", previous = summary} end
    if opts.resume == false then return {action = "fresh", previous = summary, reason = "resume disabled"} end
    if summary.profile ~= profile then
        return {action = "decision", previous = summary, options = {"restart", "cancel"},
            reason = "settings or output profile changed since the interrupted job"}
    end
    return {action = "resume", previous = summary}
end

-- Posição em que o job parou e ROMs já concluídas, lidas do resumo.
function M.progress(summary)
    local done, count, index, name = 0, 0, 0, nil
    for i, p in ipairs(summary and summary.platforms or {}) do
        done = done + (p.done or 0)
        count = count + 1
        if i == summary.current then index, name = i, p.folder end
    end
    return {done = done, index = index, count = count, name = name}
end

-- Escolha a oferecer ao usuário antes de iniciar (nil = iniciar direto).
--   resume        job compatível: Retomar (padrão), Execução nova ou Cancelar
--   incompatible  ROMs/saída mudaram ou job ilegível: Re-planejar ou Cancelar
function M.prompt(decision)
    if not decision then return nil end
    if decision.action == "resume" then
        local p = M.progress(decision.previous)
        return {kind = "resume", default = "resume", options = {"resume", "fresh", "cancel"}, rows = p.done,
            platform_index = p.index, platform_count = p.count, platform_name = p.name, reason = decision.reason}
    elseif decision.action == "decision" then
        return {kind = "incompatible", default = "restart", options = {"restart", "cancel"},
            reason = decision.reason, legacy = decision.legacy}
    end
    return nil
end

-- Classifica uma ROM do job anterior contra a evidência atual.
--   skip     consolidada, fonte inalterada e todas as saídas existem com o tamanho registrado
--   repair   consolidada, mas alguma saída sumiu ou mudou de tamanho: gera e publica de novo
--   changed  a ROM mudou (tamanho/data): recomeça como nova
--   pending  qualquer outra fase (inclusive em andamento na queda)
-- info(path) -> {size = n} | nil. Nunca lê o conteúdo das saídas.
function M.classify(row, source_attrs, info)
    if not row then return "pending" end
    local has_source = row.size ~= nil and row.mtime ~= nil
    if not has_source or not source_attrs or row.size ~= source_attrs.size or row.mtime ~= source_attrs.modtime then
        return has_source and "changed" or (row.phase == "consolidated" and "repair" or "pending")
    end
    if row.phase == "failed" then return "failed" end
    if row.phase ~= "consolidated" then return "pending" end
    for _, out in pairs(row.outputs or {}) do
        local i = info(out.path)
        if not i or i.size ~= out.size then return "repair" end
    end
    return "skip"
end

local active = {}   -- diretório do job -> job dono (um único dono por checkpoint)

local Job = {}
Job.__index = Job

local function default_info(fs)
    return function(path)
        if fs.info then return fs.info(path) end
        if nativefs and nativefs.getInfo then return nativefs.getInfo(path) end
        local f = io.open(path, "rb")
        if not f then return nil end
        local size = f:seek("end")
        f:close()
        return {size = size}
    end
end

-- Abre o job desta execução. decision vem de M.decide; choice: "resume",
-- "fresh", "restart" ou "cancel". Nada é gravado aqui: a primeira gravação
-- (flush) põe o job anterior de lado, então uma preparação cancelada deixa o
-- disco exatamente como estava.
-- opts: clock (testes), interval (s entre gravações não verificadas), info.
function M.start(journal, decision, profile, choice, opts)
    opts = opts or {}
    if not journal.loaded then return nil, "checkpoint not loaded" end
    if active[journal.path] then return nil, "checkpoint already owned by an active job" end
    local action = decision.action
    if choice == "cancel" then return nil, "cancelled by user" end
    if action == "decision" then
        if choice ~= "restart" then return nil, "recovery decision required" end
        action = "restart"
    elseif action == "resume" and choice == "fresh" then
        action = "restart"
    end
    local resumed = action == "resume"
    local previous = decision.previous
    local clock = opts.clock or os.time
    local job = setmetatable({
        journal = journal, resumed = resumed, action = action, clock = clock,
        interval = opts.interval or 30, info = opts.info or default_info(journal.fs),
        data = {job_id = resumed and previous.job_id or job_id(), profile = profile},
        platforms = {}, created = {}, sources = {}, decisions = {},
        order = {}, current = resumed and previous.current or 0,
        retire_pending = not resumed, finished = false,
        last_write = clock(), last_summary = nil}, Job)
    active[journal.path] = job
    return job
end

function M.owner(path) return active[path] end

-- Estado de uma plataforma; no primeiro acesso de uma retomada, carrega o
-- arquivo dela (uma vez) como índice por nome.
function Job:platform(folder)
    local P = self.platforms[folder]
    if P then return P end
    P = {folder = folder, rows = {}, done = 0, total = 0, verified = false, soft = false, previous = {}}
    if self.resumed then
        local rows, err = self.journal:load_platform(folder)
        if rows then
            for _, row in ipairs(rows) do P.previous[row.name] = row end
        else
            P.corrupt = err or "corrupt"
        end
    end
    self.platforms[folder] = P
    self.created[#self.created + 1] = folder
    return P
end

-- Registra uma ROM e classifica o trabalho restante, inclusive falhas anteriores.
-- folder: pasta da plataforma; name: caminho da ROM relativo a ela (a chave).
-- As linhas do arquivo anterior que nenhuma ROM atual reclamar somem na
-- próxima gravação da plataforma (ROM removida).
function Job:plan(source, platform, cache, attrs, folder, name, retry_failed)
    folder, name = folder or platform, name or source
    local P = self:platform(folder)
    local previous = P.previous[name]
    if previous then P.previous[name] = nil end
    local verdict = previous and M.classify(previous, attrs, self.info) or "pending"
    if verdict == "failed" and retry_failed then verdict = "pending" end
    local replaced = P.rows[name]
    if replaced then
        P.total = P.total - 1
        if replaced.phase == "consolidated" then P.done = P.done - 1 end
    end
    if verdict == "skip" then
        P.rows[name] = previous
        P.done = P.done + 1
    elseif verdict == "failed" then
        P.rows[name] = previous
    else
        P.rows[name] = {name = name, size = attrs and attrs.size, mtime = attrs and attrs.modtime,
            phase = "pending", attempt = previous and previous.attempt or 0}
    end
    P.total = P.total + 1
    self.sources[source] = {P, name}
    self.decisions[source] = verdict
    return verdict
end

-- Fim do planejamento da plataforma: libera o índice do arquivo anterior.
function Job:finish_platform(folder)
    local P = self.platforms[folder]
    if P then
        P.dropped = next(P.previous) ~= nil
        P.previous = {}
    end
end

-- Ordem das plataformas com trabalho (posição "N de M").
function Job:set_order(folders)
    self.order = {}
    for i, folder in ipairs(folders) do
        self.order[i] = folder
        self:platform(folder)
    end
    if self.current > #self.order then self.current = 0 end
end

function Job:position()
    return self.current, #self.order, self.order[self.current]
end

-- Muda a plataforma em andamento; devolve true quando a posição mudou.
function Job:set_current(folder)
    for i, f in ipairs(self.order) do
        if f == folder then
            if self.current == i then return false end
            self.current = i
            return true
        end
    end
    return false
end

local function row_of(self, source)
    local ref = self.sources[source]
    if not ref then return nil end
    return ref[1].rows[ref[2]], ref[1]
end

-- Falhas terminais saem no próximo flush; fases em andamento são agrupadas.
function Job:phase(source, phase)
    local row, P = row_of(self, source)
    if not row or row.phase == "consolidated" then return false end
    assert(phase == "fetching" or phase == "generating" or phase == "failed" or phase == "pending",
        "Use cache_ready/consolidated for verified phases")
    if phase == "generating" then row.attempt = row.attempt + 1 end
    row.phase, row.outputs = phase, nil
    if phase == "failed" then P.verified = true else P.soft = true end
    return true
end

-- Diagnóstico do último claim de fetch (worker, tentativa, provedor). Só em memória até a
-- próxima gravação agrupada da plataforma: nenhuma gravação por claim e nunca o job inteiro.
-- Não é posse viva nem evidência: a recuperação só olha fase, atributos e saídas.
function Job:claim(source, diag)
    local row, P = row_of(self, source)
    if not row or row.phase == "consolidated" then return false end
    row.diag = {worker = diag and diag.worker, attempt = diag and diag.attempt, provider = diag and diag.provider}
    P.soft = true
    return true
end

-- Somente depois da verificação do cache persistido.
function Job:cache_ready(source)
    local row, P = row_of(self, source)
    if not row or row.phase == "consolidated" then return false end
    row.phase, row.outputs = "cache-ready", nil
    P.verified = true
    return true
end

-- Somente depois da publicação verificada. outputs: {kind = {ok, path}} como em
-- catalogue_publish.publish_rom. Guarda o tamanho lido do destino final.
function Job:consolidated(source, outputs)
    local row, P = row_of(self, source)
    if not row then return false end
    local refs = {}
    for kind, r in pairs(outputs or {}) do
        if r.ok and r.path then
            local i = self.info(r.path)
            if not i or not i.size then return false end
            refs[kind] = {path = r.path, size = i.size}
        end
    end
    if not next(refs) then return false end
    if row.phase ~= "consolidated" then P.done = P.done + 1 end
    row.phase, row.outputs = "consolidated", refs
    P.verified = true
    return true
end

function Job:summary()
    local platforms = {}
    for i, folder in ipairs(self.order) do
        local P = self.platforms[folder]
        local state = (P.total > 0 and P.done >= P.total) and "done" or (i == self.current and "active" or "pending")
        platforms[i] = {folder = folder, state = state, done = P.done, total = P.total}
    end
    return {job_id = self.data.job_id, profile = self.data.profile, finished = self.finished,
        current = self.current, platforms = platforms}
end

local function sorted_rows(P)
    local list = {}
    for _, row in pairs(P.rows) do list[#list + 1] = row end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

-- Grava as plataformas sujas (verificadas sempre; não verificadas depois do
-- intervalo; todas com force) e o resumo quando ele muda. Nunca reescreve o
-- job inteiro. A primeira gravação de um job novo põe o anterior de lado.
function Job:flush(force)
    if self.discarded then return true end
    local now = self.clock()
    local due = {}
    for _, folder in ipairs(self.created) do
        local P = self.platforms[folder]
        if P.verified or (P.soft and (force or now - self.last_write >= self.interval)) then
            due[#due + 1] = P
        end
    end
    local summary = self:summary()
    local text = self.journal.render_summary(summary)
    if #due == 0 and text == self.last_summary and not (force and self.retire_pending) then return true end
    if self.retire_pending then
        local ok, err = self.journal:retire()
        if not ok then return false, err end
        self.retire_pending = false
    else
        self.journal:ensure()
    end
    for _, P in ipairs(due) do
        if P.corrupt then
            self.journal:preserve_platform(P.folder, now)
            P.corrupt = nil
        end
        local ok, err = self.journal:save_platform(P.folder, sorted_rows(P))
        if not ok then return false, err end
        P.verified, P.soft = false, false
    end
    if text ~= self.last_summary then
        local ok, err = self.journal:save_summary(summary)
        if not ok then return false, err end
        self.last_summary = text
    end
    self.last_write = now
    return true
end

-- Encerra a posse. finished = true só quando a execução terminou normalmente.
function Job:close(finished)
    self.finished = finished == true
    local ok, err = self:flush(true)
    if active[self.journal.path] == self then active[self.journal.path] = nil end
    return ok, err
end

-- Preparação cancelada ou falha antes de qualquer despacho: libera a posse
-- sem gravar nada; o checkpoint em disco (job anterior incluído) fica intacto.
function Job:discard()
    if active[self.journal.path] == self then active[self.journal.path] = nil end
    self.discarded = true
end

function Job:counts()
    local c = {skip = 0, repair = 0, changed = 0, pending = 0, failed = 0}
    for _, v in pairs(self.decisions) do c[v] = c[v] + 1 end
    return c
end

return M

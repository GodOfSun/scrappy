-- Retomada de execuções interrompidas a partir do journal (lib.scrape_checkpoint).
--
-- O journal nunca é prova suficiente: uma ROM só deixa de ser processada se a
-- fonte, o perfil de saída e cada imagem publicada ainda conferem com o que
-- foi registrado depois da verificação. Este módulo não apaga nem altera
-- cache, catálogo ou ROMs; um recomeço explícito só troca o journal.
local publication = require("lib.catalogue_publish")

local M = {}

-- Hash djb2 (32 bits) + tamanho: barato no aparelho e suficiente para detectar
-- arte trocada ou truncada; não é uma garantia criptográfica.
function M.digest(bytes)
    local h = 5381
    for i = 1, #bytes do h = (h * 33 + bytes:byte(i)) % 4294967296 end
    return string.format("djb2:%08x", h)
end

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
    return M.digest(table.concat(parts, "\n"))
end

local function job_id()
    return string.format("%d-%04x", os.time(), math.random(0, 65535))
end

-- Decisão de recuperação (sem UI): o que fazer com o journal encontrado.
--   fresh     nenhum trabalho anterior pendente
--   resume    job compatível e inacabado (padrão quando a retomada está ativa)
--   decision  job inacabado incompatível: exige recomeço explícito (ou cancelar)
--   reconcile journal ilegível sem geração anterior válida: novo job, só evidência
-- opts.resume = false desativa a retomada (equivale a recomeçar).
function M.decide(loaded, warning, profile, opts)
    opts = opts or {}
    if not loaded then
        if warning == "corrupt" then
            return {action = "reconcile", reason = "checkpoint unreadable; using cache and catalogue evidence only"}
        end
        return {action = "fresh"}
    end
    if loaded.finished then return {action = "fresh", previous = loaded} end
    if loaded.profile ~= profile then
        return {action = "decision", previous = loaded, options = {"restart", "cancel"},
            reason = "settings or output profile changed since the interrupted job"}
    end
    if opts.resume == false then return {action = "fresh", previous = loaded, reason = "resume disabled"} end
    return {action = "resume", previous = loaded,
        reason = warning == "corrupt" and "latest checkpoint unreadable; resuming previous valid generation" or nil}
end

-- Escolha a oferecer ao usuário antes de iniciar (nil = iniciar direto).
--   resume        job compatível: Retomar (padrão), Execução nova ou Cancelar
--   incompatible  ROMs/saída mudaram: Re-planejar do zero ou Cancelar; nunca
--                 uma retomada sem qualificação
function M.prompt(decision)
    if not decision then return nil end
    if decision.action == "resume" then
        local rows = 0
        for _ in pairs(decision.previous and decision.previous.rows or {}) do rows = rows + 1 end
        return {kind = "resume", default = "resume", options = {"resume", "fresh", "cancel"}, rows = rows,
            reason = decision.reason}
    elseif decision.action == "decision" then
        return {kind = "incompatible", default = "restart", options = {"restart", "cancel"},
            reason = decision.reason}
    end
    return nil
end

-- Classifica uma ROM do job anterior contra a evidência atual.
--   skip     consolidada, fonte inalterada e todas as saídas registradas conferem
--   repair   consolidada, mas alguma saída sumiu ou mudou: gera e publica de novo
--   changed  a ROM mudou (tamanho/data): recomeça como nova
--   pending  qualquer outra fase (inclusive em andamento na queda)
function M.classify(row, source_attrs, read)
    if not row then return "pending" end
    if not row.source or not source_attrs or row.source.size ~= source_attrs.size
        or row.source.modtime ~= source_attrs.modtime then
        return row.source and "changed" or (row.phase == "consolidated" and "repair" or "pending")
    end
    if row.phase ~= "consolidated" then return "pending" end
    for _, ref in pairs(row.outputs or {}) do
        local bytes = read(ref.path)
        if not bytes or #bytes ~= ref.size or M.digest(bytes) ~= ref.digest then return "repair" end
    end
    return "skip"
end

local active = {}   -- caminho do journal -> job dono (um único dono por journal)

local Job = {}
Job.__index = Job

-- Abre o job desta execução. decision vem de M.decide; choice só é usado quando
-- decision.action == "decision" ("restart" ou "cancel").
-- opts: clock (testes), interval (s entre gravações não verificadas), fs.
function M.start(journal, decision, profile, choice, opts)
    opts = opts or {}
    -- Sem load a geração recomeçaria do zero e um slot antigo venceria o novo.
    if not journal.loaded then return nil, "checkpoint not loaded" end
    if active[journal.path] then return nil, "checkpoint already owned by an active job" end
    local action = decision.action
    if choice == "cancel" then return nil, "cancelled by user" end
    if action == "decision" then
        if choice ~= "restart" then return nil, "recovery decision required" end
        action = "restart"
    elseif action == "resume" and choice == "fresh" then
        -- Execução nova explícita: nada é pulado; cache e catálogo intactos.
        action = "restart"
    end
    local data
    if action == "resume" then
        data = decision.previous
    else
        -- O job anterior fica disponível para diagnóstico; cache e catálogo não
        -- são tocados pelo recomeço.
        if decision.previous and opts.fs then
            local json = require("lib.json")
            opts.fs.write(journal.path .. ".previous", json.encode(decision.previous))
        end
        data = {version = 1, generation = journal.generation, job_id = job_id(), profile = profile,
            rows = {}, finished = false}
    end
    local clock = opts.clock or os.time
    local job = setmetatable({journal = journal, data = data, resumed = action == "resume",
        action = action, clock = clock, interval = opts.interval or 30,
        fs = opts.fs or publication.default_fs, verified_dirty = false, soft_dirty = false,
        last_write = clock(), decisions = {}}, Job)
    active[journal.path] = job
    return job
end

function M.owner(path) return active[path] end

-- Registra uma ROM planejada e devolve "skip", "repair", "changed" ou "pending".
function Job:plan(source, platform, cache, attrs)
    local previous = self.resumed and self.data.rows[source] or nil
    local verdict = previous and M.classify(previous, attrs, self.fs.read) or "pending"
    if verdict ~= "skip" then
        self.data.rows[source] = {platform = platform, cache = cache, phase = "pending",
            attempt = previous and previous.attempt or 0, source = attrs}
        self.soft_dirty = true
    end
    self.decisions[source] = verdict
    return verdict
end

-- Fases em andamento: só em memória até a próxima gravação agrupada.
function Job:phase(source, phase)
    local row = self.data.rows[source]
    if not row or row.phase == "consolidated" then return false end
    assert(phase == "fetching" or phase == "generating" or phase == "failed" or phase == "pending",
        "Use cache_ready/consolidated for verified phases")
    if phase == "generating" then row.attempt = row.attempt + 1 end
    row.phase, row.outputs = phase, nil
    self.soft_dirty = true
    return true
end

-- Somente depois da verificação do cache persistido.
function Job:cache_ready(source)
    local row = self.data.rows[source]
    if not row or row.phase == "consolidated" then return false end
    row.phase, row.outputs = "cache-ready", nil
    self.verified_dirty = true
    return true
end

-- Somente depois da publicação verificada. outputs: {kind = {ok, path}} como em
-- catalogue_publish.publish_rom. As referências guardam tamanho e hash lidos
-- do destino final, não da fonte.
function Job:consolidated(source, outputs)
    local row = self.data.rows[source]
    if not row then return false end
    local refs = {}
    for kind, r in pairs(outputs or {}) do
        if r.ok and r.path then
            local bytes = self.fs.read(r.path)
            if not bytes then return false end
            refs[kind] = {path = r.path, size = #bytes, digest = M.digest(bytes)}
        end
    end
    if not next(refs) then return false end
    row.phase, row.outputs = "consolidated", refs
    self.verified_dirty = true
    return true
end

-- Grava se houver transição verificada, ou progresso não verificado depois do
-- intervalo. force grava sempre (fim, cancelamento).
function Job:flush(force)
    local now = self.clock()
    if not (force or self.verified_dirty
        or (self.soft_dirty and now - self.last_write >= self.interval)) then return true end
    local ok, err = self.journal:save(self.data)
    if ok then
        self.verified_dirty, self.soft_dirty, self.last_write = false, false, now
    end
    return ok, err
end

-- Encerra a posse. finished = true só quando a execução terminou normalmente.
function Job:close(finished)
    self.data.finished = finished == true
    local ok, err = self:flush(true)
    if active[self.journal.path] == self then active[self.journal.path] = nil end
    return ok, err
end

-- Preparação cancelada ou falha antes de qualquer despacho: libera a posse
-- sem gravar nada, então o journal em disco (job anterior incluído) fica
-- exatamente como estava.
function Job:discard()
    if active[self.journal.path] == self then active[self.journal.path] = nil end
    self.discarded = true
end

function Job:counts()
    local c = {skip = 0, repair = 0, changed = 0, pending = 0}
    for _, v in pairs(self.decisions) do c[v] = c[v] + 1 end
    return c
end

return M

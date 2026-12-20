-- Consolidação incremental: um único consumidor agrupa ROMs já geradas (após o
-- fim do processo do motor) por plataforma e publica cada lote ao atingir o
-- alvo. Lotes parciais são descarregados quando não há mais trabalho esperado
-- (flush). Cada ROM é verificada e confirmada de forma independente.
--
-- Dois modos:
--  * síncrono (publish(item) -> resultado): como antes;
--  * assíncrono (opts.submit): os itens vão para um publicador único e os
--    resultados voltam por Batch:settle(msg), correlacionados por
--    run/task/attempt. O trabalho pendente é limitado (reserve/limit): gerado,
--    enfileirado e em cópia contam juntos.
local Batch = {}
Batch.__index = Batch

local DEFAULT_LIMIT_BATCHES = 2

-- publish(item) -> {status = "consolidated" | "failed", reason, optional_missing}
-- opts (assíncrono): submit(item, meta) -> true | false, motivo | "done", resultado;
-- on_result(resultado); run_id; limit_batches ou limit (itens).
function Batch.new(target, publish, opts)
    opts = opts or {}
    target = tonumber(target) or 25
    assert(target >= 1 and target == math.floor(target), "Invalid consolidation target")
    assert(publish or opts.submit, "Consolidation needs a publisher")
    local limit = tonumber(opts.limit) or (tonumber(opts.limit_batches) or DEFAULT_LIMIT_BATCHES) * target
    return setmetatable({target = target, publish = publish, submit = opts.submit, on_result = opts.on_result,
        run_id = opts.run_id and tostring(opts.run_id) or nil, limit = math.max(1, math.floor(limit)),
        pending = {}, order = {}, results = {}, destinations = {}, retry = {},
        inflight = {}, inflight_count = 0, inflight_dest = {}, attempts = {},
        blocked = {}, blocked_count = 0, reserved = {}, reserved_count = 0,
        aborted = false, dead = nil, stats = {stale = 0, rejected = 0, skipped = 0}}, Batch)
end

function Batch:is_async() return self.submit ~= nil end

-- item: {source_path, platform, title, ...}. Retorna os resultados do lote
-- publicado agora (vazio se o lote ainda não encheu ou se for assíncrono).
function Batch:add(item)
    assert(item.source_path and item.platform, "Consolidation item without identity")
    if self.results[item.source_path] or self.inflight[item.source_path] then return {} end
    if self.reserved[item.source_path] then
        self.reserved[item.source_path] = nil
        self.reserved_count = self.reserved_count - 1
    end
    local key = item.platform
    if not self.pending[key] then
        self.pending[key] = {}
        self.order[#self.order + 1] = key
    end
    local list = self.pending[key]
    for _, queued in ipairs(list) do
        if queued.source_path == item.source_path then return {} end
    end
    list[#list + 1] = item
    if #list >= self.target and not self.aborted then return self:flush(key) end
    return {}
end

function Batch:pending_count(platform)
    if platform then return #(self.pending[platform] or {}) end
    local n = 0
    for _, list in pairs(self.pending) do n = n + #list end
    return n
end

-- Trabalho em aberto: reservado (em geração) + pendente + bloqueado + enfileirado/ativo.
function Batch:load()
    return self.reserved_count + self:pending_count() + self.blocked_count + self.inflight_count
end

function Batch:can_reserve()
    return not self.aborted and self:load() < self.limit
end

-- Há vaga para admitir mais uma geração? Sob pressão descarrega os lotes
-- parciais (ver reserve) e responde que não, até o publicador liberar espaço.
function Batch:admit()
    if self:can_reserve() then return true end
    if not self.aborted and self:pending_count() > 0 then self:flush() end
    return false
end

-- Reserva uma vaga antes de iniciar a geração. Sob pressão (limite atingido)
-- descarrega os lotes parciais para o publicador, evitando que fiquem
-- esperando um lote que a própria admissão bloqueada nunca completaria.
function Batch:reserve(source)
    if self.reserved[source] then return true end
    if self.aborted then return false end
    if self:load() >= self.limit then
        if self:pending_count() > 0 then self:flush() end
        return false
    end
    self.reserved[source] = true
    self.reserved_count = self.reserved_count + 1
    return true
end

function Batch:release(source)
    if self.reserved[source] then
        self.reserved[source] = nil
        self.reserved_count = self.reserved_count - 1
    end
end

local function dest_key_of(item)
    return item.platform .. "\0" .. (item.catalogue_key or item.title or item.source_path)
end

local function record(self, item, result)
    result.source_path, result.platform, result.item = item.source_path, item.platform, item
    self.results[item.source_path] = result
    if result.status == "consolidated" then
        self.retry[item.source_path] = nil
    else
        -- Fica elegível para recuperação; nada é contado como consolidado.
        self.retry[item.source_path] = item
    end
    if self.on_result then
        local ok, err = pcall(self.on_result, result)
        if not ok then result.callback_error = tostring(err) end
    end
    return result
end

local function publish_sync(self, item)
    local ok, published = pcall(self.publish, item)
    local result
    if not ok then
        result = {status = "failed", reason = "publish error: " .. tostring(published)}
    else
        result = published or {status = "failed", reason = "no result"}
    end
    return result
end

local dispatch

local function conflict(owner)
    return {status = "failed", reason = "conflict: destination already owned by " .. owner}
end

-- Envia um item ao publicador (assíncrono). Retorna o resultado imediato, se houver.
local function submit_item(self, item, dest_key)
    local source = item.source_path
    local attempt = (self.attempts[source] or 0) + 1
    self.attempts[source] = attempt
    local meta = {run_id = self.run_id, task_id = tostring(item.task_id or source), attempt = attempt}
    local ok, accepted, extra = pcall(self.submit, item, meta)
    if not ok then return record(self, item, {status = "failed", reason = "publish error: " .. tostring(accepted)}) end
    if accepted == "done" then
        local result = extra or {status = "failed", reason = "no result"}
        if result.status == "consolidated" then self.destinations[dest_key] = source end
        return record(self, item, result)
    end
    if not accepted then
        return record(self, item, {status = "failed", reason = "publish error: " .. tostring(accepted == false and extra or "not accepted")})
    end
    self.inflight[source] = {item = item, attempt = attempt, task_id = meta.task_id, state = "queued", dest_key = dest_key}
    self.inflight_count = self.inflight_count + 1
    self.inflight_dest[dest_key] = source
    return nil
end

-- Destino determinístico: mesmo título de catálogo na mesma plataforma vindo
-- de outra ROM é conflito, nunca sobrescrita de arte alheia.
dispatch = function(self, item)
    local dest_key = dest_key_of(item)
    local owner = self.destinations[dest_key]
    if owner and owner ~= item.source_path then
        return record(self, item, conflict(owner))
    end
    if not self.submit then
        local result = publish_sync(self, item)
        if result.status == "consolidated" then self.destinations[dest_key] = item.source_path end
        return record(self, item, result)
    end
    local inflight_owner = self.inflight_dest[dest_key]
    if inflight_owner and inflight_owner ~= item.source_path then
        -- O dono em voo ainda pode falhar: espera o resultado dele.
        local list = self.blocked[dest_key] or {}
        self.blocked[dest_key] = list
        list[#list + 1] = item
        self.blocked_count = self.blocked_count + 1
        return nil
    end
    return submit_item(self, item, dest_key)
end

-- Publica o lote pendente de uma plataforma (ou de todas, se nil).
-- Retorna os resultados imediatos (todos, no modo síncrono).
function Batch:flush(platform)
    local out = {}
    if self.aborted then return out end
    local keys = platform and {platform} or self.order
    for _, key in ipairs(keys) do
        local list = self.pending[key]
        if list and #list > 0 then
            self.pending[key] = {}
            for _, item in ipairs(list) do
                local result = dispatch(self, item)
                if result then out[#out + 1] = result end
            end
        end
    end
    return out
end

local function advance_blocked(self, dest_key)
    local list = self.blocked[dest_key]
    if not list then return end
    while #list > 0 do
        local item = table.remove(list, 1)
        self.blocked_count = self.blocked_count - 1
        local result = dispatch(self, item)
        -- Um item em voo volta a bloquear os seguintes; o resto espera.
        if not result and self.inflight_dest[dest_key] then break end
    end
    if #list == 0 then self.blocked[dest_key] = nil end
end

local function valid_text(v) return type(v) == "string" and v ~= "" end

-- Marca o item como ativo (a cópia começou). Ignora mensagens não correlacionadas.
function Batch:mark_active(msg)
    if type(msg) ~= "table" or tostring(msg.run_id) ~= self.run_id then return false end
    local entry = self.inflight[msg.source_path]
    if not entry or entry.attempt ~= msg.attempt or entry.task_id ~= tostring(msg.task_id) then return false end
    entry.state = "active"
    return true
end

-- Aceita só o resultado atual e correlacionado de um item em voo.
-- Retorna o resultado registrado, ou nil, motivo ("stale" | "malformed" | "skipped").
function Batch:settle(msg)
    if type(msg) ~= "table" or msg.op ~= "publish" or not valid_text(msg.source_path)
        or not valid_text(msg.run_id) or type(msg.attempt) ~= "number" then
        self.stats.rejected = self.stats.rejected + 1
        return nil, "malformed"
    end
    if tostring(msg.run_id) ~= self.run_id then
        self.stats.stale = self.stats.stale + 1
        return nil, "stale"
    end
    local entry = self.inflight[msg.source_path]
    if not entry or entry.attempt ~= msg.attempt or entry.task_id ~= tostring(msg.task_id) then
        -- Duplicado, atrasado ou de outra tarefa: não conta nem libera nada.
        self.stats.stale = self.stats.stale + 1
        return nil, "stale"
    end
    local item = entry.item
    self.inflight[msg.source_path] = nil
    self.inflight_count = self.inflight_count - 1
    if self.inflight_dest[entry.dest_key] == msg.source_path then self.inflight_dest[entry.dest_key] = nil end

    local result
    if msg.status == "skipped" then
        -- Nunca iniciado: volta a ser elegível, sem contar como falha.
        self.stats.skipped = self.stats.skipped + 1
        local list = self.pending[item.platform]
        if not list then
            list = {}
            self.pending[item.platform] = list
            self.order[#self.order + 1] = item.platform
        end
        table.insert(list, 1, item)
        advance_blocked(self, entry.dest_key)
        return nil, "skipped"
    elseif msg.status == "consolidated" and type(msg.outputs) == "table" and next(msg.outputs) then
        result = {status = "consolidated", outputs = msg.outputs, optional_missing = msg.optional_missing or {},
            failures = msg.failures or {}, elapsed = msg.elapsed}
        self.destinations[entry.dest_key] = item.source_path
    elseif msg.status == "failed" then
        result = {status = "failed", reason = tostring(msg.reason or "publication failed"),
            outputs = type(msg.outputs) == "table" and msg.outputs or {}, failures = msg.failures or {}, elapsed = msg.elapsed}
    else
        result = {status = "failed", reason = "malformed result from publisher"}
        self.stats.rejected = self.stats.rejected + 1
    end
    record(self, item, result)
    advance_blocked(self, entry.dest_key)
    return result
end

-- Para a admissão e o início de novos itens. O que já está em voo termina e
-- é registrado; o que ainda não foi enviado continua elegível (sem resultado).
function Batch:abort()
    self.aborted = true
end

-- O publicador encerrou (confirmado): nada mais está em cópia. Itens em voo
-- viram falhas recuperáveis; o que estava bloqueado volta a ser elegível.
function Batch:worker_exited(reason)
    self.aborted, self.dead = true, tostring(reason or "publisher stopped")
    local sources = {}
    for source in pairs(self.inflight) do sources[#sources + 1] = source end
    table.sort(sources)
    for _, source in ipairs(sources) do
        local entry = self.inflight[source]
        self.inflight[source] = nil
        self.inflight_count = self.inflight_count - 1
        self.inflight_dest[entry.dest_key] = nil
        record(self, entry.item, {status = "failed", reason = "publisher stopped: " .. self.dead})
    end
    for dest_key, list in pairs(self.blocked) do
        for _, item in ipairs(list) do
            self.pending[item.platform] = self.pending[item.platform] or {}
            table.insert(self.pending[item.platform], item)
        end
        self.blocked[dest_key] = nil
    end
    self.blocked_count = 0
end

function Batch:inflight_total() return self.inflight_count end

-- Itens enfileirados, em cópia ou esperando o dono do destino (para a UI).
function Batch:queue_depth() return self.inflight_count + self.blocked_count end

-- Nada em cópia nem à espera de resultado. Depois de abort(), itens não
-- enviados permanecem elegíveis e não contam; no fim normal, o restante
-- precisa ter sido enviado (flush) e confirmado.
function Batch:drained()
    if self.inflight_count > 0 then return false end
    if self.aborted then return true end
    return self:pending_count() == 0 and self.blocked_count == 0
end

-- Recupera os itens que falharam (por exemplo, depois de liberar espaço).
function Batch:retry_failed()
    local out = {}
    local items = {}
    for source, item in pairs(self.retry) do items[#items + 1] = item; self.results[source] = nil end
    table.sort(items, function(a, b) return a.source_path < b.source_path end)
    for _, item in ipairs(items) do
        local result = dispatch(self, item)
        if result then out[#out + 1] = result end
    end
    return out
end

function Batch:counts()
    local c = {consolidated = 0, failed = 0, optional_missing = 0, pending = self:pending_count(),
        queued = 0, active = 0, reserved = self.reserved_count, blocked = self.blocked_count}
    for _, entry in pairs(self.inflight) do
        if entry.state == "active" then c.active = c.active + 1 else c.queued = c.queued + 1 end
    end
    c.publishing = c.queued + c.active + c.blocked
    for _, r in pairs(self.results) do
        if r.status == "consolidated" then
            c.consolidated = c.consolidated + 1
            if r.optional_missing and #r.optional_missing > 0 then c.optional_missing = c.optional_missing + 1 end
        else
            c.failed = c.failed + 1
        end
    end
    return c
end

function Batch:failures()
    local rows = {}
    for source, r in pairs(self.results) do
        if r.status ~= "consolidated" then rows[#rows + 1] = source .. " [not consolidated]: " .. tostring(r.reason) end
    end
    table.sort(rows)
    return rows
end

return Batch

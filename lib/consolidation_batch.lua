-- Consolidação incremental: um único consumidor agrupa ROMs já geradas (após o
-- fim do processo do motor) por plataforma e publica cada lote ao atingir o
-- alvo. Lotes parciais são descarregados quando não há mais trabalho esperado
-- (flush). Cada ROM é verificada e confirmada de forma independente.
local Batch = {}
Batch.__index = Batch

-- publish(item) -> {status = "consolidated" | "failed", reason, optional_missing}
function Batch.new(target, publish)
    target = tonumber(target) or 25
    assert(target >= 1 and target == math.floor(target), "Invalid consolidation target")
    return setmetatable({target = target, publish = assert(publish), pending = {}, order = {},
        results = {}, destinations = {}, retry = {}}, Batch)
end

-- item: {source_path, platform, title, ...}. Retorna os resultados do lote
-- publicado agora (vazio se o lote ainda não encheu).
function Batch:add(item)
    assert(item.source_path and item.platform, "Consolidation item without identity")
    if self.results[item.source_path] then return {} end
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
    if #list >= self.target then return self:flush(key) end
    return {}
end

function Batch:pending_count(platform)
    if platform then return #(self.pending[platform] or {}) end
    local n = 0
    for _, list in pairs(self.pending) do n = n + #list end
    return n
end

local function publish_one(self, item)
    -- Destino determinístico: mesmo título de catálogo na mesma plataforma
    -- vindo de outra ROM é conflito, nunca sobrescrita de arte alheia.
    local dest_key = item.platform .. "\0" .. (item.catalogue_key or item.title or item.source_path)
    local owner = self.destinations[dest_key]
    local result
    if owner and owner ~= item.source_path then
        result = {status = "failed", reason = "conflict: destination already owned by " .. owner}
    else
        local ok, published = pcall(self.publish, item)
        if not ok then
            result = {status = "failed", reason = "publish error: " .. tostring(published)}
        else
            result = published or {status = "failed", reason = "no result"}
        end
        if result.status == "consolidated" then self.destinations[dest_key] = item.source_path end
    end
    result.source_path, result.platform, result.item = item.source_path, item.platform, item
    self.results[item.source_path] = result
    if result.status == "consolidated" then
        self.retry[item.source_path] = nil
    else
        -- Fica elegível para recuperação; nada é contado como consolidado.
        self.retry[item.source_path] = item
    end
    return result
end

-- Publica o lote pendente de uma plataforma (ou de todas, se nil).
function Batch:flush(platform)
    local out = {}
    local keys = platform and {platform} or self.order
    for _, key in ipairs(keys) do
        local list = self.pending[key]
        if list and #list > 0 then
            self.pending[key] = {}
            for _, item in ipairs(list) do out[#out + 1] = publish_one(self, item) end
        end
    end
    return out
end

-- Recupera os itens que falharam (por exemplo, depois de liberar espaço).
function Batch:retry_failed()
    local out = {}
    local items = {}
    for source, item in pairs(self.retry) do items[#items + 1] = item; self.results[source] = nil end
    table.sort(items, function(a, b) return a.source_path < b.source_path end)
    for _, item in ipairs(items) do out[#out + 1] = publish_one(self, item) end
    return out
end

function Batch:counts()
    local c = {consolidated = 0, failed = 0, optional_missing = 0, pending = self:pending_count()}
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

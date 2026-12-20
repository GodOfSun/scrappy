-- Descritor de publicação seguro para worker (sem LÖVE, sem estado global).
--
-- O descritor contém só dados simples (strings, booleanos, números): a
-- identidade correlacionada (run/task/attempt), a ROM de origem, a raiz do
-- catálogo, as pastas a garantir e as saídas já resolvidas (origem, destino
-- exato e bytes opcionais). Quem publica é lib.catalogue_publish, com a mesma
-- verificação de antes; este módulo não decide nada sobre UI, ledger ou
-- checkpoint.
local publish = require("lib.catalogue_publish")

local M = {}

local STATUSES = {consolidated = true, failed = true, skipped = true}
M.STATUSES = STATUSES

local function text(v) return type(v) == "string" and v ~= "" end

local function clean_path(path)
    return type(path) == "string" and path ~= "" and not path:find("%z") and not path:find("[\r\n]")
        and not path:find("/%.%./", 1) and not path:find("/%.%.$") and not path:find("^%.%./")
end

-- Destino só dentro da raiz do catálogo declarada pela própria tarefa.
local function inside(root, path)
    return clean_path(path) and path:sub(1, #root + 1) == root .. "/" and #path > #root + 1
end

local function strip_slash(path) return (path:gsub("/+$", "")) end

-- ids: {run_id, task_id, attempt, source_path, platform}
-- spec: {root = <catálogo>, dirs = {...}, outputs = {...}}
-- Retorna o descritor ou nil, motivo.
function M.descriptor(ids, spec)
    if type(ids) ~= "table" or not text(ids.run_id) or not text(ids.task_id) or not text(ids.source_path)
        or not text(ids.platform) or type(ids.attempt) ~= "number" then
        return nil, "missing identity"
    end
    if type(spec) ~= "table" or not text(spec.root) or type(spec.outputs) ~= "table" then
        return nil, "missing outputs"
    end
    local root = strip_slash(spec.root)
    local desc = {op = "publish", run_id = tostring(ids.run_id), task_id = tostring(ids.task_id),
        attempt = ids.attempt, source_path = ids.source_path, platform = ids.platform,
        root = root, dirs = {}, outputs = {}}
    for _, dir in ipairs(spec.dirs or {}) do
        if not inside(root, dir) then return nil, "directory outside catalogue: " .. tostring(dir) end
        desc.dirs[#desc.dirs + 1] = dir
    end
    for _, out in ipairs(spec.outputs) do
        if not text(out.kind) or not inside(root, out.dest) then
            return nil, "destination outside catalogue: " .. tostring(out.dest)
        end
        if out.src ~= nil and not clean_path(out.src) then return nil, "invalid source: " .. tostring(out.src) end
        if out.data ~= nil and type(out.data) ~= "string" then return nil, "invalid data for " .. out.kind end
        desc.outputs[#desc.outputs + 1] = {kind = out.kind, required = out.required == true,
            dest = out.dest, src = out.src, data = out.data, absent = out.absent == true or nil}
    end
    if #desc.outputs == 0 then return nil, "no outputs" end
    return desc
end

-- O que o worker valida antes de tocar em qualquer arquivo.
function M.validate(request)
    if type(request) ~= "table" or request.op ~= "publish" then return false, "not a publish request" end
    if not text(request.run_id) or not text(request.task_id) or not text(request.source_path)
        or type(request.attempt) ~= "number" then return false, "missing identity" end
    if not text(request.root) or type(request.outputs) ~= "table" or #request.outputs == 0 then
        return false, "missing outputs"
    end
    for _, dir in ipairs(request.dirs or {}) do
        if not inside(request.root, dir) then return false, "directory outside catalogue" end
    end
    for _, out in ipairs(request.outputs) do
        if not text(out.kind) or not inside(request.root, out.dest) then
            return false, "destination outside catalogue"
        end
        if out.src ~= nil and not clean_path(out.src) then return false, "invalid source" end
    end
    return true
end

-- Publica todas as saídas (mesma política obrigatória/opcional de antes).
-- Retorna o resultado de catalogue_publish.publish_rom.
function M.execute(desc, fs)
    fs = fs or publish.default_fs
    for _, dir in ipairs(desc.dirs or {}) do
        if not fs.exists(dir) then fs.mkdir(dir) end
    end
    return publish.publish_rom(desc.outputs, fs)
end

local function flat_outputs(outputs)
    local flat = {}
    for kind, r in pairs(outputs or {}) do flat[kind] = {ok = r.ok == true, reason = r.reason, path = r.path} end
    return flat
end

-- Mensagem de resultado correlacionada (só dados simples).
function M.result(desc, result, elapsed)
    return {op = "publish", run_id = desc.run_id, task_id = desc.task_id, attempt = desc.attempt,
        source_path = desc.source_path, platform = desc.platform, status = result.status,
        reason = result.reason, outputs = flat_outputs(result.outputs),
        optional_missing = result.optional_missing or {}, failures = result.failures or {}, elapsed = elapsed}
end

return M

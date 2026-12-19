-- Diretórios de trabalho exclusivos por execução/tarefa de geração.
-- Ficam sob <saída>/.scrappy-work (mesmo sistema de arquivos da saída) e só
-- são removidos por caminhos que este módulo construiu.
local M = {}

M.ROOT_NAME = ".scrappy-work"

local function hash(s)
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return string.format("%08x", h)
end

local function safe_name(s)
    return (tostring(s):gsub("[^%w%._%-]", "_"))
end

function M.root(output_path)
    return output_path:gsub("/+$", "") .. "/" .. M.ROOT_NAME
end

-- Nome determinístico e único: o task_id (arquivo de inclusão reservado) é
-- único na execução; o hash evita colisão quando dois IDs saneiam igual.
function M.task_dir(root, run_id, task_id)
    assert(root and run_id and task_id, "Work dir needs root, run and task")
    local base = tostring(task_id):match("([^/]+)$") or tostring(task_id)
    return string.format("%s/run-%s/%s-%s", root, safe_name(run_id), safe_name(base), hash(tostring(task_id)))
end

-- Skyscraper grava a lista em -g; algumas versões acrescentam a plataforma.
function M.metadata_files(dir, platform, pea_key)
    local files = {dir .. "/metadata.pegasus.txt"}
    if pea_key then files[#files + 1] = string.format("%s/%s/metadata.pegasus.txt", dir, pea_key) end
    if platform and platform ~= pea_key then
        files[#files + 1] = string.format("%s/%s/metadata.pegasus.txt", dir, platform)
    end
    return files
end

function M.media_path(dir) return dir .. "/media" end

-- Só aceita caminhos dentro da raiz de trabalho, sem "..".
function M.is_owned(root, path)
    if type(path) ~= "string" or type(root) ~= "string" then return false end
    if path:find("%.%.") or path:find("[\n\r'`$]") then return false end
    if not root:find(M.ROOT_NAME, 1, true) then return false end
    return path:sub(1, #root + 1) == root .. "/" and #path > #root + 1
end

local function shell_quote(path) return "'" .. path:gsub("'", "'\\''") .. "'" end

-- Remove um diretório de trabalho próprio. execute é injetável nos testes.
function M.remove(root, path, execute)
    if not M.is_owned(root, path) then return false, "not owned" end
    execute = execute or os.execute
    local ok = execute("rm -rf " .. shell_quote(path))
    return ok == true or ok == 0
end

return M

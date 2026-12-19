-- Publicação verificada de artes no catálogo (sem dependência de LÖVE).
--
-- Cada arquivo é gravado num temporário no MESMO diretório do destino (mesmo
-- sistema de arquivos), verificado e só então troca o destino por rename.
-- Um arquivo válido já existente nunca é removido antes da troca: falha de
-- escrita, cartão cheio ou interrupção deixam o anterior intacto e removem
-- apenas o temporário que esta publicação criou.
local M = {}

local PNG_SIGNATURE = "\137PNG\r\n\26\n"
local TEMP_MARK = ".scrappy-tmp-"
local sequence = 0

-- Sistema de arquivos padrão; os testes injetam um substituto.
M.default_fs = {}

function M.default_fs.read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

function M.default_fs.write(path, data)
    local f, err = io.open(path, "wb")
    if not f then return false, err end
    local ok, werr = f:write(data)
    local closed, cerr = f:close()
    if not ok then return false, werr end
    if not closed then return false, cerr end
    return true
end

function M.default_fs.rename(from, to) return os.rename(from, to) end
function M.default_fs.remove(path) return os.remove(path) end
function M.default_fs.exists(path)
    local f = io.open(path, "rb")
    if f then f:close(); return true end
    return false
end

function M.default_fs.mkdir(path)
    if nativefs and nativefs.createDirectory then return nativefs.createDirectory(path) end
    local quoted = "'" .. tostring(path):gsub("'", "'\\''") .. "'"
    local ok = os.execute("mkdir -p " .. quoted)
    return ok == true or ok == 0
end

local function parent_of(path) return path:match("^(.+)/[^/]+$") end
local function extension(path) return (path:match("%.([%w]+)$") or ""):lower() end

-- Confere o conteúdo final; expected é o tamanho em bytes esperado.
function M.verify_bytes(data, path, expected)
    if not data or #data == 0 then return false, "empty" end
    if expected and #data ~= expected then return false, "size-mismatch" end
    local ext = extension(path)
    if ext == "png" and data:sub(1, #PNG_SIGNATURE) ~= PNG_SIGNATURE then return false, "not-png" end
    if ext == "pdf" and data:sub(1, 4) ~= "%PDF" then return false, "not-pdf" end
    return true
end

function M.verify_file(fs, path, expected)
    return M.verify_bytes(fs.read(path), path, expected)
end

local function temp_path(dest)
    sequence = sequence + 1
    return string.format("%s%s%d-%d", dest, TEMP_MARK, os.time(), sequence)
end

function M.is_temp(path) return path:find(TEMP_MARK, 1, true) ~= nil end

-- Publica bytes em dest. Retorna {ok, reason, path}.
function M.publish_bytes(data, dest, fs)
    fs = fs or M.default_fs
    if not data or #data == 0 then return {ok = false, reason = "missing", path = dest} end
    local ok_src, why = M.verify_bytes(data, dest)
    if not ok_src then return {ok = false, reason = "invalid-source:" .. why, path = dest} end
    local parent = parent_of(dest)
    if parent and not fs.exists(parent) then fs.mkdir(parent) end

    local tmp = temp_path(dest)
    local written, werr = fs.write(tmp, data)
    local verified, verr = false, nil
    if written then verified, verr = M.verify_file(fs, tmp, #data) end
    if not written or not verified then
        fs.remove(tmp)
        return {ok = false, reason = "write-failed:" .. tostring(werr or verr), path = dest}
    end

    local renamed, rerr = fs.rename(tmp, dest)
    if not renamed then
        -- Alguns sistemas não substituem no rename: guarda o anterior ao lado,
        -- troca e só remove o backup depois que o novo estiver no lugar.
        local backup = dest .. TEMP_MARK .. "backup"
        local had_old = fs.exists(dest)
        if had_old and not fs.rename(dest, backup) then
            fs.remove(tmp)
            return {ok = false, reason = "replace-failed:" .. tostring(rerr), path = dest}
        end
        if not fs.rename(tmp, dest) then
            if had_old then fs.rename(backup, dest) end
            fs.remove(tmp)
            return {ok = false, reason = "replace-failed:" .. tostring(rerr), path = dest}
        end
        if had_old then fs.remove(backup) end
    end

    local final_ok, ferr = M.verify_file(fs, dest, #data)
    if not final_ok then return {ok = false, reason = "verify-failed:" .. tostring(ferr), path = dest} end
    return {ok = true, path = dest}
end

function M.publish_file(src, dest, fs)
    fs = fs or M.default_fs
    local data = src and fs.read(src)
    if not data then return {ok = false, reason = "missing", path = dest} end
    return M.publish_bytes(data, dest, fs)
end

-- Política: saídas da template selecionada são obrigatórias; texto, grid,
-- manual e vídeo são opcionais (podem faltar legitimamente na fonte).
M.REQUIRED_TYPES = {"box", "preview", "splash"}

function M.policy(template_outputs, options)
    options = options or {}
    local required, optional = {}, {}
    for _, kind in ipairs(M.REQUIRED_TYPES) do
        if template_outputs and template_outputs[kind] then required[#required + 1] = kind end
    end
    optional[#optional + 1] = "text"
    optional[#optional + 1] = "grid"
    if options.manuals then optional[#optional + 1] = "manual" end
    if options.videos then optional[#optional + 1] = "video" end
    return {required = required, optional = optional}
end

-- outputs: lista de {kind, required, dest, src=path | data=bytes | absent=true}.
-- Resultado por ROM: consolidated só quando TODAS as obrigatórias verificaram.
function M.publish_rom(outputs, fs)
    fs = fs or M.default_fs
    local result = {status = "consolidated", outputs = {}, optional_missing = {}, failures = {}}
    for _, out in ipairs(outputs) do
        local r
        if out.absent then
            r = {ok = false, reason = "missing", path = out.dest}
        elseif out.data then
            r = M.publish_bytes(out.data, out.dest, fs)
        else
            r = M.publish_file(out.src, out.dest, fs)
        end
        result.outputs[out.kind] = r
        if not r.ok then
            if out.required then
                result.status = "failed"
                result.failures[#result.failures + 1] = out.kind .. ": " .. tostring(r.reason)
            elseif r.reason == "missing" then
                result.optional_missing[#result.optional_missing + 1] = out.kind
            else
                -- Opcional presente porém não gravado: o anterior ficou intacto.
                result.failures[#result.failures + 1] = out.kind .. " (optional): " .. tostring(r.reason)
            end
        end
    end
    if result.status == "failed" then result.reason = table.concat(result.failures, "; ") end
    return result
end

return M

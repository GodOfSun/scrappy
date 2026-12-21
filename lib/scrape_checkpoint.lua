-- Checkpoint v2: um diretório por job, com um resumo pequeno (job.txt) e um
-- arquivo de progresso por plataforma (p-<slug>.tsv), ordenado por nome de ROM.
--
--   <root>/current/   job ativo ou interrompido
--   <root>/previous/  último job posto de lado por recomeço (um rename)
--   <root>/legacy/    scrape-job.0/.1 do formato v1, movidos sem ser lidos
--
-- Cada gravação passa por temporário -> conferência -> fsync -> rename -> fsync,
-- e só toca o arquivo que mudou: o custo é limitado por uma plataforma, nunca
-- pelo job inteiro. Nada aqui grava credenciais, configuração ou mensagens de
-- erro: só nomes de ROM, atributos da fonte, fase, tentativa e saídas.
local publication = require("lib.catalogue_publish")

local M = {}
M.__index = M

M.VERSION = 2
M.PHASES = {pending = true, fetching = true, ["cache-ready"] = true, generating = true,
    consolidated = true, failed = true}

local SUMMARY_HEADER = "#scrappy-job 2"
-- v2: cinco campos + saídas. v3 (só quando há diagnóstico de produtor): três campos fixos
-- opcionais (último worker, tentativa/claim, provedor reservado) antes das saídas. Um binário
-- anterior não reconhece o cabeçalho v3 e falha fechado (re-planeja); jobs sem diagnóstico
-- continuam v2 e legíveis por ele. Os campos são só diagnóstico: nunca posse viva nem prova de skip.
local PLATFORM_HEADER = "#scrappy-checkpoint 2"
local PLATFORM_HEADER_V3 = "#scrappy-checkpoint 3"
M.DIAG_FIELDS = 3

-- Nomes e caminhos com tabulação, CR, LF ou NUL não são gravados (o
-- planejador já os rejeita; o exFAT nem os permite).
function M.recordable(s)
    return type(s) == "string" and s ~= "" and not s:find("[\t\r\n%z]")
end

-- Nome de arquivo estável e válido no exFAT para a pasta da plataforma.
function M.slug(folder)
    return (tostring(folder):gsub("[^%w%._%-]", function(c) return string.format("%%%02X", c:byte()) end))
end

function M.platform_file(folder) return "p-" .. M.slug(folder) .. ".tsv" end

local function count(n) return type(n) == "number" and n >= 0 and n == math.floor(n) and n < math.huge end

-- ---------------------------------------------------------------------------
-- Sistema de arquivos padrão (LÖVE + muOS). Os testes injetam um substituto.
local ffi_ready
local function linux_ffi()
    if ffi_ready == nil then
        local ok, ffi = pcall(require, "ffi")
        ffi_ready = ok and ffi.os == "Linux"
            and pcall(ffi.cdef, [[int open(const char *pathname, int flags, ...); int fsync(int fd); int close(int fd);]])
            and ffi or false
    end
    return ffi_ready or nil
end

local function default_fs()
    local fs = setmetatable({}, {__index = publication.default_fs})
    fs.list = function(dir)
        if nativefs and nativefs.getDirectoryItems then return nativefs.getDirectoryItems(dir) or {} end
        local items, p = {}, io.popen("ls -A '" .. tostring(dir):gsub("'", "'\\''") .. "' 2>/dev/null")
        if p then for line in p:lines() do items[#items + 1] = line end p:close() end
        return items
    end
    local ffi = linux_ffi()
    if ffi then
        -- Linux/muOS: grava o arquivo e o diretório que o contém, não só os
        -- buffers do Lua. sync cobre sistemas sem fsync de diretório.
        fs.sync = function(file)
            local function flush(p)
                local fd = ffi.C.open(p, 0)
                if fd < 0 then return false end
                local success = ffi.C.fsync(fd) == 0
                ffi.C.close(fd)
                return success
            end
            if flush(file) and flush(file:match("^(.+)/[^/]+$") or ".") then return true end
            local result = os.execute("sync")
            return result == 0 or result == true
        end
    end
    return fs
end

M.default_fs = default_fs

-- root: diretório dos checkpoints (ex.: <app>/data/checkpoints).
function M.new(root, fs)
    return setmetatable({root = root, fs = fs or default_fs(), path = root .. "/current",
        loaded = false}, M)
end

function M:current(name) return self.path .. "/" .. name end

-- Grava name em current/ de forma atômica. Um corte antes do rename deixa a
-- versão anterior completa; um corte depois deixa a nova completa.
function M:write_atomic(dest, bytes)
    local fs = self.fs
    local tmp = dest .. ".tmp"
    local ok, err = fs.write(tmp, bytes)
    if not ok or fs.read(tmp) ~= bytes then
        if fs.remove then fs.remove(tmp) end
        return false, err or "incomplete checkpoint write"
    end
    if fs.sync and not fs.sync(tmp) then return false, "checkpoint sync failed" end
    local renamed, why = fs.rename(tmp, dest)
    if not renamed then return false, why or "checkpoint replace failed" end
    if fs.sync and not fs.sync(dest) then return false, "checkpoint sync failed" end
    return true
end

-- ---------------------------------------------------------------------------
-- Resumo do job.

-- summary: {job_id, profile, finished, current, platforms = {{folder, state, done, total}}}
function M.render_summary(s)
    local out = {SUMMARY_HEADER, "job_id=" .. s.job_id, "profile=" .. s.profile,
        "finished=" .. (s.finished and "1" or "0"), "current=" .. tostring(s.current or 0)}
    for i, p in ipairs(s.platforms or {}) do
        out[#out + 1] = table.concat({"platform=" .. i, p.folder, M.platform_file(p.folder),
            p.state or "pending", tostring(p.done or 0), tostring(p.total or 0)}, "\t")
    end
    out[#out + 1] = "#end"
    return table.concat(out, "\n") .. "\n"
end

function M.parse_summary(bytes)
    if type(bytes) ~= "string" then return nil end
    local lines = {}
    for line in bytes:gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
    if lines[1] ~= SUMMARY_HEADER or lines[#lines] ~= "#end" then return nil end
    local s = {platforms = {}}
    for i = 2, #lines - 1 do
        local line = lines[i]
        local key, value = line:match("^([%w_]+)=(.*)$")
        if not key then return nil end
        if key == "platform" then
            local index, folder, _, state, done, total = value:match("^(%d+)\t([^\t]+)\t([^\t]+)\t(%a+)\t(%d+)\t(%d+)$")
            if not index or tonumber(index) ~= #s.platforms + 1 then return nil end
            s.platforms[#s.platforms + 1] = {folder = folder, state = state,
                done = tonumber(done), total = tonumber(total)}
        elseif key == "job_id" or key == "profile" then
            if value == "" then return nil end
            s[key] = value
        elseif key == "finished" then
            if value ~= "0" and value ~= "1" then return nil end
            s.finished = value == "1"
        elseif key == "current" then
            s.current = tonumber(value)
            if not count(s.current) then return nil end
        end
    end
    if not s.job_id or not s.profile or s.finished == nil or s.current == nil then return nil end
    s.version = M.VERSION
    return s
end

-- Só o resumo: nenhum arquivo de plataforma nem journal v1 é lido.
--   summary, nil        job encontrado
--   nil, "corrupt"      job.txt ilegível
--   nil, "legacy"       só existe journal do formato v1
--   nil, nil            nenhum job
function M:load()
    self.loaded = true
    local bytes = self.fs.read(self:current("job.txt"))
    if bytes then
        local s = M.parse_summary(bytes)
        if s then return s end
        return nil, "corrupt"
    end
    for slot = 0, 1 do
        if self.fs.exists(self.root .. "/scrape-job." .. slot) then return nil, "legacy" end
    end
    return nil, nil
end

function M:save_summary(summary)
    return self:write_atomic(self:current("job.txt"), M.render_summary(summary))
end

-- ---------------------------------------------------------------------------
-- Progresso de uma plataforma.

local function outputs_ok(row)
    if row.phase ~= "consolidated" then return row.outputs == nil or next(row.outputs) == nil end
    if not row.outputs or not next(row.outputs) then return false end
    for kind, out in pairs(row.outputs) do
        if not M.recordable(kind) or not M.recordable(out.path) or not count(out.size) then return false end
    end
    return true
end

-- Diagnóstico de produtor de uma linha: {worker = n, attempt = n, provider = "nome"}.
-- Valores inválidos viram "-" (desconhecido); nada aqui é lido como evidência.
local function diag_fields(diag)
    local worker = diag and count(diag.worker) and tostring(diag.worker) or "-"
    local attempt = diag and count(diag.attempt) and tostring(diag.attempt) or "-"
    local provider = diag and type(diag.provider) == "string" and diag.provider:match("^[%w_]+$") or "-"
    return worker, attempt, provider
end

local function has_diag(rows)
    for _, row in ipairs(rows) do
        if row.diag and M.recordable(row.name) and M.PHASES[row.phase] and outputs_ok(row) then return true end
    end
    return false
end

-- rows: lista ordenada por name. Linhas que não podem ser gravadas são omitidas.
-- Com diagnóstico em alguma linha o arquivo inteiro usa o cabeçalho v3 (campos fixos em todas as linhas).
function M.render_platform(folder, rows)
    local v3 = has_diag(rows)
    local out = {(v3 and PLATFORM_HEADER_V3 or PLATFORM_HEADER) .. "\t" .. folder}
    local n = 0
    for _, row in ipairs(rows) do
        if M.recordable(row.name) and M.PHASES[row.phase] and outputs_ok(row) then
            local fields = {row.name, row.size and tostring(row.size) or "-", row.mtime and tostring(row.mtime) or "-",
                row.phase, tostring(row.attempt or 0)}
            if v3 then
                local worker, attempt, provider = diag_fields(row.diag)
                fields[#fields + 1], fields[#fields + 2], fields[#fields + 3] = worker, attempt, provider
            end
            if row.phase == "consolidated" then
                local kinds = {}
                for kind in pairs(row.outputs) do kinds[#kinds + 1] = kind end
                table.sort(kinds)
                for _, kind in ipairs(kinds) do
                    local o = row.outputs[kind]
                    fields[#fields + 1] = kind
                    fields[#fields + 1] = tostring(o.size)
                    fields[#fields + 1] = o.path
                end
            end
            out[#out + 1] = table.concat(fields, "\t")
            n = n + 1
        end
    end
    out[#out + 1] = "#end\t" .. n
    return table.concat(out, "\n") .. "\n", n
end

local function split_tabs(line)
    local fields, start = {}, 1
    while true do
        local i = line:find("\t", start, true)
        if not i then fields[#fields + 1] = line:sub(start); return fields end
        fields[#fields + 1] = line:sub(start, i - 1)
        start = i + 1
    end
end

local function attr(v)
    if v == "-" then return nil, true end
    local n = tonumber(v)
    return n, count(n)
end

-- Devolve a lista de linhas (na ordem do arquivo) ou nil quando o arquivo está
-- truncado, sem marca de fim, com contagem errada ou com linha inválida.
function M.parse_platform(bytes, folder)
    if type(bytes) ~= "string" or bytes:sub(-1) ~= "\n" then return nil end
    local rows, header, ended = {}, nil, false
    local fixed = 5
    for line in bytes:gmatch("([^\n]*)\n") do
        if ended then return nil end
        if not header then
            header = line
            if header == PLATFORM_HEADER_V3 .. "\t" .. folder then
                fixed = 5 + M.DIAG_FIELDS
            elseif header ~= PLATFORM_HEADER .. "\t" .. folder then
                return nil
            end
        elseif line:sub(1, 5) == "#end\t" then
            if tonumber(line:sub(6)) ~= #rows then return nil end
            ended = true
        else
            local f = split_tabs(line)
            if #f < fixed or (#f - fixed) % 3 ~= 0 then return nil end
            local size, ok_size = attr(f[2])
            local mtime, ok_mtime = attr(f[3])
            local attempt = tonumber(f[5])
            if f[1] == "" or not ok_size or not ok_mtime or not M.PHASES[f[4]] or not count(attempt) then return nil end
            local row = {name = f[1], size = size, mtime = mtime, phase = f[4], attempt = attempt}
            if fixed > 5 then
                -- Diagnóstico: "-" = desconhecido; um valor malformado invalida o arquivo (fail closed).
                local worker, claim, provider = f[6], f[7], f[8]
                local w, c = tonumber(worker), tonumber(claim)
                if (worker ~= "-" and not count(w)) or (claim ~= "-" and not count(c))
                    or (provider ~= "-" and not provider:match("^[%w_]+$")) then return nil end
                if worker ~= "-" or claim ~= "-" or provider ~= "-" then
                    row.diag = {worker = worker ~= "-" and w or nil, attempt = claim ~= "-" and c or nil,
                        provider = provider ~= "-" and provider or nil}
                end
            end
            if #f > fixed then
                row.outputs = {}
                for i = fixed + 1, #f, 3 do
                    local osize = tonumber(f[i + 1])
                    if f[i] == "" or not count(osize) or f[i + 2] == "" then return nil end
                    row.outputs[f[i]] = {size = osize, path = f[i + 2]}
                end
            end
            if not outputs_ok(row) then return nil end
            rows[#rows + 1] = row
        end
    end
    if not ended then return nil end
    return rows
end

-- rows, nil | {}, nil (sem arquivo) | nil, "corrupt"
function M:load_platform(folder)
    local bytes = self.fs.read(self:current(M.platform_file(folder)))
    if not bytes then return {} end
    local rows = M.parse_platform(bytes, folder)
    if not rows then return nil, "corrupt" end
    return rows
end

function M:save_platform(folder, rows)
    return self:write_atomic(self:current(M.platform_file(folder)), (M.render_platform(folder, rows)))
end

-- Arquivo de plataforma ilegível: guardado para diagnóstico antes de ser
-- substituído (chamado só na primeira gravação daquela plataforma).
function M:preserve_platform(folder, now)
    local file = self:current(M.platform_file(folder))
    if not self.fs.exists(file) then return true end
    return self.fs.rename(file, file .. ".corrupt-" .. tostring(now or os.time()))
end

-- ---------------------------------------------------------------------------
-- Ciclo de vida do diretório do job.

local function remove_tree(fs, dir)
    for _, name in ipairs(fs.list(dir) or {}) do fs.remove(dir .. "/" .. name) end
    fs.remove(dir)
end

-- Garante current/ para um job que continua (retomada).
function M:ensure()
    if self.fs.mkdir then self.fs.mkdir(self.path) end
    return true
end

-- Novo job: current/ vira previous/ (só a última cópia fica), journals v1 vão
-- para legacy/ sem ser abertos, e current/ volta vazio. Nada fora de <root> é
-- tocado: cache, catálogo e ROMs nunca passam por aqui.
function M:retire()
    local fs = self.fs
    local previous = self.root .. "/previous"
    if #(fs.list(self.path) or {}) > 0 then
        remove_tree(fs, previous)
        local ok, err = fs.rename(self.path, previous)
        if not ok then return false, err or "cannot set previous checkpoint aside" end
    end
    for slot = 0, 1 do
        local old = self.root .. "/scrape-job." .. slot
        if fs.exists(old) then
            if fs.mkdir then fs.mkdir(self.root .. "/legacy") end
            fs.rename(old, self.root .. "/legacy/scrape-job." .. slot)
        end
    end
    if fs.mkdir then fs.mkdir(self.path) end
    return true
end

return M

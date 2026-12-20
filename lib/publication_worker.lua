-- Lógica do worker de publicação (sem LÖVE; testável com fs/emit injetados).
--
-- Um único publicador atende pedidos em ordem (FIFO). Ele só lê as origens,
-- grava destinos do catálogo declarados no descritor e remove diretórios de
-- trabalho próprios. Nunca toca UI, ledger, checkpoint nem configuração: o
-- dono (scheduler) decide o que aceitar de cada resposta correlacionada.
local Job = require("lib.publication_job")
local Work = require("lib.consolidation_work")

local M = {}
M.__index = M

-- deps: fs (catalogue_publish.default_fs), now(), emit(msg), aborted(run_id)->bool,
-- execute(cmd) para a remoção de diretórios de trabalho.
function M.new(deps)
    return setmetatable({fs = deps.fs, now = deps.now or os.time, emit = assert(deps.emit),
        aborted = deps.aborted or function() return false end, execute = deps.execute}, M)
end

local function ids_of(request)
    if type(request) ~= "table" then return {} end
    return {run_id = request.run_id, task_id = request.task_id, attempt = request.attempt,
        source_path = request.source_path}
end

-- Retorna false para "quit".
function M:handle(request)
    if type(request) == "table" and request.op == "quit" then return false end
    if type(request) == "table" and request.op == "cleanup" then
        local ok, err = Work.remove(request.root, request.path, self.execute)
        self.emit({op = "cleanup", run_id = request.run_id, path = request.path, ok = ok == true, reason = err})
        return true
    end
    local valid, why = Job.validate(request)
    if not valid then
        local msg = ids_of(request)
        msg.op, msg.status, msg.reason = "rejected", "failed", "malformed request: " .. tostring(why)
        self.emit(msg)
        return true
    end
    local base = ids_of(request)
    base.op = "begin"
    self.emit(base)
    local t0 = self.now()
    if self.aborted(request.run_id) then
        -- Não iniciado: nada foi tocado, o item continua elegível.
        local skipped = Job.result(request, {status = "skipped", reason = "aborted before start"}, 0)
        self.emit(skipped)
        return true
    end
    local ok, result = pcall(Job.execute, request, self.fs)
    if not ok then
        result = {status = "failed", reason = "publish error: " .. tostring(result)}
    end
    self.emit(Job.result(request, result, self.now() - t0))
    return true
end

return M

-- Worker de E/S da preparação do scraping.
--
-- Executa operações indivisíveis que travariam o update do LÖVE (leitura dos
-- XML de cache, remoção do diretório de trabalho, probe de IP) e devolve o
-- resultado marcado com run_id/id. Nunca toca widgets nem o estado
-- autoritativo da execução: o dono (scenes/main.lua) decide o que aceitar.
-- Uma fila, um worker: pedidos são atendidos em ordem (FIFO).
local request_channel = love.thread.getChannel("prep_request")
local result_channel = love.thread.getChannel("prep_result")
local socket_ok, socket = pcall(require, "socket")
local now = socket_ok and socket.gettime or os.time

local WORK_ROOT_SUFFIX = "/.scrappy-work"

local function quote(path)
    return "'" .. tostring(path):gsub("'", "'\\''") .. "'"
end

while true do
    local request = request_channel:demand()
    if type(request) ~= "table" or request.op == "quit" then break end
    local t0 = now()
    local reply = {id = request.id, run_id = request.run_id, op = request.op}
    if request.op == "read" then
        local f = io.open(request.path, "rb")
        if f then
            reply.data = f:read("*a")
            f:close()
        end
    elseif request.op == "rmrf" then
        -- Só o diretório de trabalho conhecido; qualquer outro caminho é recusado.
        local path = tostring(request.path or "")
        if #path > #WORK_ROOT_SUFFIX and path:sub(-#WORK_ROOT_SUFFIX) == WORK_ROOT_SUFFIX
            and not path:find("/%.%./") and not path:find("%z") then
            -- Como antes da mudança, o status do rm não bloqueia a execução.
            reply.status = os.execute("rm -rf " .. quote(path))
            reply.ok = true
        else
            reply.ok, reply.error = false, "refused: not the work root"
        end
    elseif request.op == "ip" then
        local handle = io.popen("ip route get 8.8.8.8 | awk '{print $7}'")
        if handle then
            local result = (handle:read("*a") or ""):gsub("%s+", "")
            handle:close()
            if result ~= "" then reply.data = result end
        end
    else
        reply.error = "unknown op"
    end
    reply.elapsed = now() - t0
    result_channel:push(reply)
end

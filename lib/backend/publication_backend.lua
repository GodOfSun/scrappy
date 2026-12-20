-- Worker único de publicação de artes no catálogo.
--
-- Atende pedidos em ordem (FIFO) e devolve resultados correlacionados
-- (run/task/attempt). Não toca widgets, ledger nem checkpoint. O pedido
-- "abort" (canal próprio) impede o início de novos itens da execução; o item
-- ativo termina antes de qualquer reutilização.
local request_channel = love.thread.getChannel("publication_request")
local result_channel = love.thread.getChannel("publication_result")
local abort_channel = love.thread.getChannel("publication_abort")
local socket_ok, socket = pcall(require, "socket")
local now = socket_ok and socket.gettime or os.time

local Worker = require("lib.publication_worker")
local publish = require("lib.catalogue_publish")

local aborted = {}
local worker = Worker.new({
    fs = publish.default_fs, now = now, execute = os.execute,
    emit = function(msg) result_channel:push(msg) end,
    aborted = function(run_id)
        while true do
            local id = abort_channel:pop()
            if id == nil then break end
            aborted[tostring(id)] = true
        end
        return aborted[tostring(run_id)] == true
    end,
})

while true do
    local request = request_channel:demand()
    if not worker:handle(request) then break end
end

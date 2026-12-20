-- Scheduler-side control of the single publisher (no LÖVE dependency).
--
-- The scheduler thread alone accepts correlated results, records outcomes and
-- decides when a run may finish or halt. Finishing and halting are nonblocking
-- drains: they wait (poll by poll, from update) for in-flight copies to settle,
-- never joining the worker thread.
local Control = {}
Control.__index = Control

-- opts: batch (lib.consolidation_batch, assíncrono), pop() -> msg|nil,
-- signal_abort(run_id), alive() -> boolean[, reason], max_per_pump.
function Control.new(opts)
    return setmetatable({batch = assert(opts.batch), pop = assert(opts.pop),
        signal_abort = opts.signal_abort or function() end,
        alive = opts.alive or function() return true end,
        max_per_pump = opts.max_per_pump or 16, waiting = nil, dead = nil, ignored = 0}, Control)
end

function Control:busy() return self.waiting ~= nil end
function Control:waiting_kind() return self.waiting and self.waiting.kind or nil end

-- Resultados aceitos neste passo (para o checkpoint ser descarregado uma vez).
function Control:pump()
    local settled = 0
    for _ = 1, self.max_per_pump do
        local msg = self.pop()
        if msg == nil then break end
        if type(msg) == "table" and msg.op == "begin" then
            self.batch:mark_active(msg)
        elseif type(msg) == "table" and msg.op == "cleanup" then
            -- Remoção de diretório próprio: melhor esforço, sem efeito no resultado.
        else
            if type(msg) == "table" and msg.op == "rejected" then msg.op = "publish" end
            local result = self.batch:settle(msg)
            if result then settled = settled + 1 else self.ignored = self.ignored + 1 end
        end
    end
    local alive, why = self.alive()
    if not alive and not self.dead then
        -- Encerramento confirmado do publicador: nada continua em cópia.
        self.dead = why or "publisher thread stopped"
        self.batch:worker_exited(self.dead)
    end
    self:poll_wait()
    return settled
end

function Control:poll_wait()
    local w = self.waiting
    if w and self.batch:drained() then
        self.waiting = nil
        w.fn(w.kind)
        return true
    end
    return false
end

-- Fim normal: envia o lote parcial final e espera as confirmações.
function Control:finish(fn)
    self.waiting = {kind = "finish", fn = fn}
    self.batch:flush()
    return self:poll_wait()
end

-- Cancelamento: para a admissão, deixa a cópia ativa terminar e registra os
-- resultados verificados; o que não começou continua elegível.
function Control:halt(fn)
    self.batch:abort()
    self.signal_abort(self.batch.run_id)
    self.waiting = {kind = "halt", fn = fn}
    return self:poll_wait()
end

-- B durante o fim normal: troca para cancelamento sem perder o que já voa.
function Control:converting()
    return self.waiting and self.waiting.kind == "finish"
end

return Control

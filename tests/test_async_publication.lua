-- Publicação assíncrona: descritor, worker, lote limitado, controle de drenagem.
-- O worker real roda aqui com sistema de arquivos em memória; o transporte é
-- uma fila determinística (o teste decide quando o worker avança).
local Job = require("lib.publication_job")
local Worker = require("lib.publication_worker")
local Batch = require("lib.consolidation_batch")
local Control = require("lib.publication_control")
local publish = require("lib.catalogue_publish")
local memory_fs = require("tests.support.memory_fs")

local PNG = "\137PNG\r\n\26\n"
local ROOT = "/cat"

local function png(tag) return PNG .. tag end

-- ---------------------------------------------------------------- descritor
local ids = {run_id = "1", task_id = "t1", attempt = 1, source_path = "/roms/nes/A.zip", platform = "nes"}
local function spec_for(game, extra)
    local outputs = {
        {kind = "box", required = true, src = "/gen/" .. game .. "/box.png", dest = ROOT .. "/NES/box/" .. game .. ".png"},
        {kind = "preview", required = true, src = "/gen/" .. game .. "/preview.png", dest = ROOT .. "/NES/preview/" .. game .. ".png"},
        {kind = "text", required = false, data = "Desc\nGenre: x", dest = ROOT .. "/NES/text/" .. game .. ".txt"},
        {kind = "video", required = false, absent = true, dest = ROOT .. "/NES/preview/" .. game .. ".mp4"},
    }
    for _, out in ipairs(extra or {}) do outputs[#outputs + 1] = out end
    return {root = ROOT .. "/", dirs = {ROOT .. "/NES/box", ROOT .. "/NES/preview", ROOT .. "/NES/text"}, outputs = outputs}
end

local desc = assert(Job.descriptor(ids, spec_for("A")))
assert(desc.root == ROOT and desc.run_id == "1" and desc.attempt == 1 and #desc.outputs == 4)
assert(Job.validate(desc))
-- Só dados simples atravessam o canal.
local function plain(v, depth)
    local t = type(v)
    if t == "table" then for k, x in pairs(v) do assert(type(k) ~= "table" and plain(x)) end return true end
    return t == "string" or t == "number" or t == "boolean"
end
assert(plain(desc), "descriptor holds plain data only")

-- Destino fora do catálogo, origem suja e identidade ausente são recusados.
assert(not Job.descriptor(ids, spec_for("A", {{kind = "box", dest = "/other/box/A.png"}})))
assert(not Job.descriptor(ids, spec_for("A", {{kind = "box", dest = ROOT .. "/../etc/x.png"}})))
assert(not Job.descriptor(ids, spec_for("A", {{kind = "box", dest = ROOT .. "/NES/box/B.png", src = "/g/../x.png"}})))
assert(not Job.descriptor({run_id = "1"}, spec_for("A")))
local bad = {}
for k, v in pairs(desc) do bad[k] = v end
bad.outputs = {{kind = "box", dest = "/elsewhere/box/A.png"}}
assert(not Job.validate(bad), "worker validates destinations independently")

-- ------------------------------------------- worker x publicação síncrona
local function seed(fs, game)
    fs.files["/gen/" .. game .. "/box.png"] = png("box-" .. game)
    fs.files["/gen/" .. game .. "/preview.png"] = png("preview-" .. game)
end

local sync_fs, async_fs = memory_fs.new(), memory_fs.new()
for _, fs in ipairs({sync_fs, async_fs}) do seed(fs, "A"); fs.files[ROOT .. "/NES/box/Other.png"] = png("unrelated") end
local sync_result = Job.execute(desc, sync_fs)
local emitted = {}
local worker = Worker.new({fs = async_fs, emit = function(m) emitted[#emitted + 1] = m end})
assert(worker:handle(desc) == true)
assert(#emitted == 2 and emitted[1].op == "begin" and emitted[2].op == "publish")
local reply = emitted[2]
assert(reply.status == "consolidated" and sync_result.status == "consolidated")
assert(reply.run_id == "1" and reply.task_id == "t1" and reply.attempt == 1 and reply.source_path == ids.source_path)
for _, path in ipairs({ROOT .. "/NES/box/A.png", ROOT .. "/NES/preview/A.png", ROOT .. "/NES/text/A.txt"}) do
    assert(sync_fs.files[path] and sync_fs.files[path] == async_fs.files[path], "same bytes: " .. path)
end
assert(#reply.optional_missing == 1 and reply.optional_missing[1] == "video", "optional media may be absent")
assert(async_fs.files[ROOT .. "/NES/box/Other.png"] == png("unrelated"), "unrelated artwork untouched")
assert(async_fs.files["/gen/A/box.png"] == png("box-A"), "source kept")
assert(plain(reply))
for p in pairs(async_fs.files) do assert(not publish.is_temp(p), "no temp left: " .. p) end

-- Nome aninhado (subpasta no título) é criado e publicado.
seed(async_fs, "Sub/Game")
local nested = assert(Job.descriptor({run_id = "1", task_id = "t2", attempt = 1, source_path = "/roms/nes/Sub/Game.zip",
    platform = "nes"}, {root = ROOT, dirs = {ROOT .. "/NES/box", ROOT .. "/NES/box/Sub"},
    outputs = {{kind = "box", required = true, src = "/gen/Sub/Game/box.png", dest = ROOT .. "/NES/box/Sub/Game.png"}}}))
emitted = {}
worker:handle(nested)
assert(emitted[2].status == "consolidated" and async_fs.files[ROOT .. "/NES/box/Sub/Game.png"] == png("box-Sub/Game"))

-- Origem obrigatória ausente: falha sem apagar a arte anterior.
local fs = memory_fs.new()
fs.files[ROOT .. "/NES/box/A.png"] = png("old-valid")
fs.files["/gen/A/box.png"] = png("new-box")
-- preview ausente
emitted = {}
worker = Worker.new({fs = fs, emit = function(m) emitted[#emitted + 1] = m end})
worker:handle(desc)
assert(emitted[2].status == "failed" and emitted[2].reason:find("preview", 1, true))

-- Disco cheio / troca interrompida: o anterior permanece e nenhum temporário sobra.
fs = memory_fs.new(); seed(fs, "A")
fs.files[ROOT .. "/NES/box/A.png"] = png("old-valid")
emitted = {}
worker = Worker.new({fs = fs, emit = function(m) emitted[#emitted + 1] = m end})
fs.fail_write = function(p) return p:find("/preview/", 1, true) ~= nil end
worker:handle(desc)
assert(emitted[2].status == "failed")
for p in pairs(fs.files) do assert(not publish.is_temp(p), "temp removed after failure: " .. p) end
fs = memory_fs.new(); seed(fs, "A")
fs.files[ROOT .. "/NES/box/A.png"] = png("old-valid")
fs.fail_rename = function() return true end
emitted = {}
worker = Worker.new({fs = fs, emit = function(m) emitted[#emitted + 1] = m end})
worker:handle(desc)
assert(emitted[2].status == "failed" and fs.files[ROOT .. "/NES/box/A.png"] == png("old-valid"),
    "interrupted replace keeps previous valid artwork")

-- Erro inesperado dentro do publicador vira falha correlacionada, não queda.
emitted = {}
worker = Worker.new({fs = {exists = function() error("disk removed") end}, emit = function(m) emitted[#emitted + 1] = m end})
assert(worker:handle(desc) == true)
assert(emitted[2].status == "failed" and emitted[2].reason:find("disk removed", 1, true))

-- Pedido malformado é recusado com a identidade que tiver; quit encerra.
emitted = {}
worker = Worker.new({fs = memory_fs.new(), emit = function(m) emitted[#emitted + 1] = m end})
assert(worker:handle({op = "publish", run_id = "1", task_id = "x", attempt = 1, source_path = "/s"}) == true)
assert(emitted[1].op == "rejected" and emitted[1].task_id == "x")
assert(worker:handle("garbage") == true and emitted[2].op == "rejected")
assert(worker:handle({op = "quit"}) == false)

-- Cancelamento antes do início: nada é tocado, resultado "skipped".
fs = memory_fs.new(); seed(fs, "A")
emitted = {}
worker = Worker.new({fs = fs, emit = function(m) emitted[#emitted + 1] = m end, aborted = function(run) return run == "1" end})
worker:handle(desc)
assert(emitted[2].status == "skipped" and not fs.files[ROOT .. "/NES/box/A.png"])

-- Limpeza só de diretórios de trabalho próprios.
local cmds = {}
worker = Worker.new({fs = fs, emit = function(m) emitted[#emitted + 1] = m end, execute = function(c) cmds[#cmds + 1] = c; return 0 end})
local work_root = "/out/.scrappy-work"
worker:handle({op = "cleanup", root = work_root, path = work_root .. "/run-1/x-1"})
worker:handle({op = "cleanup", root = work_root, path = "/mnt/data/roms"})
assert(#cmds == 1 and cmds[1]:find("rm -rf", 1, true), "only owned work dirs are removed")

-- O worker não conhece UI, ledger, checkpoint nem configuração.
local function source_of(path) local f = assert(io.open(path, "rb")); local s = f:read("*a"); f:close(); return s end
for _, path in ipairs({"lib/publication_worker.lua", "lib/publication_job.lua", "lib/backend/publication_backend.lua"}) do
    local text = source_of(path)
    for _, forbidden in ipairs({"scrape_ledger", "scrape_checkpoint", "scenes", "helpers.config", "nativefs", "love.graphics"}) do
        assert(not text:find(forbidden, 1, true), path .. " must not use " .. forbidden)
    end
end

-- ------------------------------------------------------- lote assíncrono
-- Transporte determinístico: pedidos em fila; o teste avança o worker.
local function harness(target, opts)
    opts = opts or {}
    local h = {requests = {}, results = {}, results_in = {}, fs = memory_fs.new(), acks = {}, abort_ids = {}}
    h.worker = Worker.new({fs = h.fs, emit = function(m) h.results[#h.results + 1] = m end,
        aborted = function(run) return h.abort_ids[run] == true end})
    h.alive = true
    local function submit(item, meta)
        local game = item.title
        h.fs.files["/gen/" .. game .. "/box.png"] = png("box-" .. game)
        local d, why = Job.descriptor({run_id = meta.run_id, task_id = meta.task_id, attempt = meta.attempt,
            source_path = item.source_path, platform = item.platform},
            {root = ROOT, dirs = {ROOT .. "/" .. item.platform .. "/box"}, outputs = {
                {kind = "box", required = true, src = "/gen/" .. game .. "/box.png",
                    dest = ROOT .. "/" .. item.platform .. "/box/" .. (item.catalogue_key or game) .. ".png"}}})
        if not d then return false, why end
        if opts.refuse then return false, "refused" end
        h.requests[#h.requests + 1] = d
        return true
    end
    h.batch = Batch.new(target, nil, {submit = submit, run_id = "1", limit = opts.limit, limit_batches = opts.limit_batches,
        on_result = function(r) h.acks[#h.acks + 1] = r end})
    h.control = Control.new({batch = h.batch, pop = function() return table.remove(h.results, 1) end,
        signal_abort = function(run) h.abort_ids[run] = true end,
        alive = function() return h.alive, "worker died" end})
    -- Avança o worker n pedidos (a "cópia lenta" é simplesmente não avançar).
    function h.step(n)
        for _ = 1, n or 1 do
            local request = table.remove(h.requests, 1)
            if not request then return end
            h.worker:handle(request)
        end
    end
    return h
end

local function rom(platform, n)
    return {source_path = string.format("/roms/%s/%03d.zip", platform, n), platform = platform,
        title = string.format("%s-%03d", platform, n), catalogue_key = string.format("%s-%03d", platform, n)}
end

-- Cópia lenta: nada é consolidado até o worker responder; contagens distintas.
local h = harness(2)
assert(h.batch:reserve("/roms/nes/001.zip") and h.batch:reserve("/roms/nes/002.zip"))
h.batch:add(rom("nes", 1)); h.batch:add(rom("nes", 2))
assert(#h.requests == 2 and h.batch:counts().consolidated == 0 and h.batch:counts().queued == 2)
assert(not h.batch:drained() and h.batch:inflight_total() == 2)
h.control:pump()
h.step(1)
h.control:pump()
local c = h.batch:counts()
assert(c.consolidated == 1 and c.active == 0 and c.queued == 1 and #h.acks == 1)
h.results[#h.results + 1] = {op = "begin", run_id = "1", task_id = "/roms/nes/002.zip", attempt = 1, source_path = "/roms/nes/002.zip"}
h.control:pump()
assert(h.batch:counts().active == 1 and h.batch:counts().queued == 0, "active copy tracked")
h.step(1); h.control:pump()
assert(h.batch:counts().consolidated == 2 and h.batch:drained())
assert(h.fs.files[ROOT .. "/nes/box/nes-001.png"] == png("box-nes-001"))

-- Resultado duplicado, atrasado, de outra execução e malformado não contam.
local before = h.batch:counts().consolidated
local replay = {op = "publish", run_id = "1", task_id = "/roms/nes/002.zip", attempt = 1, source_path = "/roms/nes/002.zip",
    status = "consolidated", outputs = {box = {ok = true, path = "/x"}}}
assert(select(2, h.batch:settle(replay)) == "stale", "duplicate acknowledgment")
local other_run = {}
for k, v in pairs(replay) do other_run[k] = v end
other_run.run_id = "0"
assert(select(2, h.batch:settle(other_run)) == "stale", "result of a previous run")
assert(select(2, h.batch:settle("junk")) == "malformed" and select(2, h.batch:settle({op = "publish"})) == "malformed")
assert(h.batch:counts().consolidated == before and h.batch.stats.stale == 2 and h.batch.stats.rejected == 2)
assert(#h.acks == 2, "no extra acknowledgment")

-- Resultado com identidade válida mas conteúdo inválido vira falha recuperável.
h = harness(1)
h.batch:add(rom("gb", 1))
local req = h.requests[1]
local r = h.batch:settle({op = "publish", run_id = "1", task_id = req.task_id, attempt = req.attempt,
    source_path = req.source_path, status = "bogus"})
assert(r and r.status == "failed" and r.reason:find("malformed", 1, true) and h.batch.retry[req.source_path])
-- Atraso: o resultado verdadeiro de uma tentativa já fechada não reabre nada.
h.step(1); h.control:pump()
assert(h.batch:counts().consolidated == 0 and h.batch:counts().failed == 1)
-- Nova tentativa tem attempt diferente; o resultado da anterior é stale.
h.batch:retry_failed()
assert(h.requests[1].attempt == 2)

-- Falha de cópia: nada consolidado; arte anterior preservada; elegível para nova tentativa.
h = harness(1)
h.fs.files[ROOT .. "/gb/box/gb-001.png"] = png("old-valid")
h.fs.fail_rename = function() return true end
h.batch:add(rom("gb", 1)); h.step(1); h.control:pump()
c = h.batch:counts()
assert(c.consolidated == 0 and c.failed == 1 and h.fs.files[ROOT .. "/gb/box/gb-001.png"] == png("old-valid"))
assert(h.acks[1].status == "failed" and #h.batch:failures() == 1)
h.fs.fail_rename = nil
h.batch:retry_failed(); h.step(1); h.control:pump()
assert(h.batch:counts().consolidated == 1 and h.fs.files[ROOT .. "/gb/box/gb-001.png"] == png("box-gb-001"))

-- Mesmo destino de outra ROM: espera o dono em voo; conflito sem sobrescrever.
h = harness(1)
local a, b = rom("snes", 1), rom("snes", 2)
a.catalogue_key, b.catalogue_key = "Same", "Same"
h.batch:add(a); h.batch:add(b)
assert(#h.requests == 1 and h.batch.blocked_count == 1, "second owner waits for the in-flight one")
h.step(1); h.control:pump()
assert(h.batch:counts().consolidated == 1 and h.batch.results[b.source_path].reason:find("conflict", 1, true))
assert(#h.requests == 0 and h.batch.blocked_count == 0)
-- Se o dono falha, o seguinte pode publicar.
h = harness(1)
h.fs.fail_rename = function(from) return from:find("snes", 1, true) ~= nil and h.fail_first end
h.fail_first = true
h.batch:add(a); h.batch:add(b)
h.step(1); h.fail_first = false; h.control:pump()
assert(h.batch.results[a.source_path].status == "failed" and #h.requests == 1)
h.step(1); h.control:pump()
assert(h.batch.results[b.source_path].status == "consolidated")

-- ---------------------------------------------- limite, reservas e pressão
-- Fila cheia: a admissão espera sem perder itens.
h = harness(2, {limit_batches = 2})     -- limite 4
local admitted = 0
for i = 1, 6 do if h.batch:reserve(string.format("/roms/nes/%03d.zip", i)) then admitted = admitted + 1 end end
assert(admitted == 4 and not h.batch:can_reserve(), "bound counts reservations")
for i = 1, 4 do h.batch:add(rom("nes", i)) end
assert(#h.requests == 4 and h.batch:load() == 4)
assert(not h.batch:reserve("/roms/nes/005.zip"), "queue full")
h.step(2); h.control:pump()
assert(h.batch:load() == 2 and h.batch:reserve("/roms/nes/005.zip") and h.batch:reserve("/roms/nes/006.zip"))
h.batch:add(rom("nes", 5)); h.batch:add(rom("nes", 6))
h.step(4); h.control:pump()
assert(h.batch:counts().consolidated == 6 and h.batch:drained() and h.batch:load() == 0, "no lost or duplicate work")

-- Lotes parciais de várias plataformas sob pressão: descarrega e não trava.
h = harness(5, {limit = 4})
local srcs = {}
for i, p in ipairs({"nes", "gb", "nes", "gba"}) do
    srcs[i] = rom(p, i)
    assert(h.batch:reserve(srcs[i].source_path))
end
assert(not h.batch:reserve("/roms/x/9.zip"))
for _, item in ipairs(srcs) do h.batch:add(item) end
assert(#h.requests == 0 and h.batch:pending_count() == 4, "partial batches wait for the target")
assert(not h.batch:reserve("/roms/x/9.zip"), "blocked admission flushes partial batches")
assert(#h.requests == 4 and h.batch:pending_count() == 0, "pressure flush submitted every platform")
h.step(4); h.control:pump()
assert(h.batch:counts().consolidated == 4 and h.batch:reserve("/roms/x/9.zip"), "admission resumes")

-- Capacidade mínima (1 item): sempre progride.
h = harness(1, {limit = 1})
local done = 0
for i = 1, 5 do
    local item = rom("nes", i)
    assert(h.batch:reserve(item.source_path))
    assert(not h.batch:reserve("/other/" .. i), "tiny capacity is full")
    h.batch:add(item); h.step(1); h.control:pump()
    done = done + 1
end
assert(h.batch:counts().consolidated == 5 and h.batch:drained())

-- Falha de geração libera a reserva.
h = harness(3, {limit = 1})
assert(h.batch:reserve("/roms/a")); assert(not h.batch:reserve("/roms/b"))
h.batch:release("/roms/a"); assert(h.batch:reserve("/roms/b"))

-- ------------------------------------------------------------- drenagem
-- Fim normal: o lote parcial final sai e o resumo só roda depois dos resultados.
h = harness(25)
for i = 1, 3 do h.batch:add(rom("nes", i)) end
assert(#h.requests == 0)
local finished = 0
assert(h.control:finish(function() finished = finished + 1 end) == false and #h.requests == 3 and finished == 0)
h.control:pump(); assert(finished == 0 and h.control:busy())
h.step(2); h.control:pump(); assert(finished == 0, "waits for the last acknowledgment")
h.step(1); h.control:pump()
assert(finished == 1 and not h.control:busy() and h.batch:counts().consolidated == 3)
-- Sem nada pendente, conclui na hora.
h = harness(25)
assert(h.control:finish(function() finished = finished + 1 end) == true and finished == 2)

-- B durante a cópia: admissão para, a cópia ativa termina e é registrada,
-- o que não começou continua elegível e nada é contado como falha.
h = harness(2, {limit = 10})
for i = 1, 4 do h.batch:add(rom("nes", i)) end     -- 2 lotes de 2 enviados
h.batch:add(rom("gb", 1))                          -- pendente (parcial)
assert(#h.requests == 4)
h.step(2)                                          -- 001 pronto; 002 já começou a copiar...
local held = table.remove(h.results)               -- ...mas o resultado dele ainda não chegou
h.control:pump()
assert(h.batch:counts().active == 1 and h.batch:counts().consolidated == 1)
local halted = 0
assert(h.control:halt(function() halted = halted + 1 end) == false)
assert(not h.batch:reserve("/roms/nes/9") and not h.batch:can_reserve(), "admission stopped")
h.control:pump()
assert(halted == 0, "active copy still settling")
h.step(2)                                          -- 003 e 004 são "skipped" pelo worker (abortado)
h.control:pump()
assert(halted == 0 and h.batch.stats.skipped == 2, "skipped items do not release the active copy")
h.results[#h.results + 1] = held                   -- a cópia ativa termina
h.control:pump()
assert(halted == 1 and h.batch:drained())
c = h.batch:counts()
assert(c.consolidated == 2 and c.failed == 0, "verified outcomes recorded, nothing falsely failed")
assert(h.batch:pending_count() == 3, "unstarted work stays eligible (2 skipped + 1 partial)")
assert(h.fs.files[ROOT .. "/nes/box/nes-002.png"] and not h.fs.files[ROOT .. "/nes/box/nes-003.png"])
-- Novo lote não é enviado depois de abortar.
assert(#h.batch:flush() == 0 and #h.requests == 0)

-- Resultado atrasado de uma execução anterior chega depois que outra começou.
local old = harness(1)
old.batch:add(rom("nes", 1))
local late = old.requests[1]
old.step(1)
local late_msg = table.remove(old.results, #old.results)
local fresh = Batch.new(1, nil, {submit = function() return true end, run_id = "2"})
fresh:add(rom("nes", 1))
assert(select(2, fresh:settle(late_msg)) == "stale" and fresh:counts().consolidated == 0 and fresh:inflight_total() == 1)

-- Queda do worker: sem falsa conclusão; em voo vira falha recuperável.
h = harness(2)
h.batch:add(rom("nes", 1)); h.batch:add(rom("nes", 2)); h.batch:add(rom("gb", 1))
local finished_after_crash = 0
h.control:finish(function() finished_after_crash = finished_after_crash + 1 end)
h.step(1); h.control:pump()
assert(finished_after_crash == 0)
h.alive = false
h.control:pump()
c = h.batch:counts()
assert(finished_after_crash == 1, "settles once the exit is confirmed")
assert(c.consolidated == 1 and c.failed == 2, "unverified work not counted as consolidated")
assert(h.batch.retry["/roms/nes/002.zip"] and h.batch.retry["/roms/gb/001.zip"], "recoverable")
assert(h.batch.dead and not h.batch:can_reserve())
assert(h.fs.files[ROOT .. "/nes/box/nes-001.png"], "verified artwork kept")

-- Falha ao enviar (publicador indisponível): resultado imediato, recuperável.
h = harness(1, {refuse = true})
local immediate = h.batch:add(rom("nes", 1))
assert(#immediate == 1 and immediate[1].status == "failed" and immediate[1].reason:find("refused", 1, true))
assert(h.batch:drained() and h.batch.retry["/roms/nes/001.zip"])

-- Envio síncrono concluído no ato ("done") entra como resultado normal.
local sync_done = Batch.new(1, nil, {run_id = "1", submit = function() return "done", {status = "consolidated", outputs = {}} end})
assert(sync_done:add(rom("nes", 1))[1].status == "consolidated" and sync_done:drained())

-- Encerramento do app no meio da troca: o processo some sem resposta. O
-- destino anterior continua válido, nada é confirmado e a nova tentativa publica.
fs = memory_fs.new(); seed(fs, "A")
fs.files[ROOT .. "/NES/box/A.png"] = png("old-valid")
local crashing = Worker.new({fs = setmetatable({rename = function(from, to)
    if to:find("/preview/", 1, true) then error("process killed") end
    return fs.rename(from, to)
end}, {__index = fs}), emit = function() end})
local crash_emitted = {}
crashing.emit = function(m) crash_emitted[#crash_emitted + 1] = m end
-- Simula a morte: o pcall do worker real nunca devolve; aqui só descartamos a resposta.
crashing:handle(desc); crash_emitted = {}
assert(fs.files[ROOT .. "/NES/box/A.png"] ~= nil, "previous or new box stays valid")
assert(not fs.files[ROOT .. "/NES/preview/A.png"], "interrupted output was never replaced")
h = harness(1)
h.fs = fs
h.worker = Worker.new({fs = fs, emit = function(m) h.results[#h.results + 1] = m end})
h.batch:add(rom("nes", 1))                         -- nada foi confirmado: continua pendente/elegível
assert(h.batch:counts().consolidated == 0)
h.step(1); h.control:pump()
assert(h.batch:counts().consolidated == 1, "safe retry after the interruption")

-- Entrada durante uma cópia lenta: o passo da UI não espera o worker; parar
-- é cooperativo e o resumo reflete a fila.
h = harness(2)
h.batch:add(rom("nes", 1)); h.batch:add(rom("nes", 2))        -- worker parado (cópia lenta)
local t0 = os.clock()
for _ = 1, 200 do h.control:pump(); h.batch:admit(); h.batch:queue_depth() end
assert(os.clock() - t0 < 0.5, "pump never blocks on the worker")
assert(h.batch:queue_depth() == 2 and not h.batch:drained())
local Progress = require("lib.scrape_progress")
local counts = Progress.counts({["/roms/nes/001.zip"] = {generated = true, outcome = "success"},
    ["/roms/nes/002.zip"] = {generated = true, outcome = "success"}}, h.batch.results)
counts.publishing = h.batch:queue_depth()
assert(counts.generated == 2 and counts.consolidated == 0 and counts.pending == 2, "generated is not consolidated")
assert(Progress.lines(counts, "stopping").output:find("Publishing: 2", 1, true))
local halted_now = h.control:halt(function() end)
assert(halted_now == false and h.control:busy(), "stop waits without blocking")
-- Resumo final depois da queda do publicador: nada falsamente concluído.
h.alive = false; h.control:pump()
counts = Progress.counts({["/roms/nes/001.zip"] = {generated = true, outcome = "success"},
    ["/roms/nes/002.zip"] = {generated = true, outcome = "success"}}, h.batch.results)
assert(counts.completed == 0 and counts.failed == 2)
assert(Progress.summary(counts, "stopped"):find("Partial run", 1, true))

print("test_async_publication: OK")

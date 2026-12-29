local Progress = require("lib.scrape_progress")

local function sum_rom(c)
    return c.completed + c.failed + c.skipped + c.cancelled + c.pending
end

-- Cache hit: pronto sem download de rede.
local c = Progress.counts({["/r/a"] = {cache_hit = true}})
assert(c.cache_ready == 1 and c.cache_hits == 1 and c.downloaded == 0, "cache hit não é download")

-- Gerada mas não copiada: generated avança, consolidated não.
c = Progress.counts({["/r/a"] = {downloaded = true, generated = true, outcome = "success"}}, {})
assert(c.generated == 1 and c.consolidated == 0, "gerada sem publicação não é consolidada")
assert(c.completed == 0 and c.pending == 1, "gerada e não publicada continua pendente")

-- Falha parcial: uma ROM falha e as outras terminam; nada é contado duas vezes.
local entries = {
    ["/r/a"] = {downloaded = true, generated = true, outcome = "success"},
    ["/r/b"] = {cache_hit = true, generated = true, outcome = "success"},
    ["/r/c"] = {downloaded = true, outcome = "failed", reason = "engine error"},
    ["/r/d"] = {outcome = "skipped"},
    ["/r/e"] = {cache_hit = true, generated = true, outcome = "success"},
}
local results = {
    ["/r/a"] = {status = "consolidated"},
    ["/r/b"] = {status = "consolidated"},
    ["/r/e"] = {status = "failed", reason = "copy failed"},
}
c = Progress.counts(entries, results)
assert(c.total == 5 and sum_rom(c) == c.total, "categorias por ROM somam o total")
assert(c.completed == 2, "só publicadas verificadas são concluídas")
assert(c.failed == 2, "falha de geração e de consolidação contadas uma vez cada")
assert(c.skipped == 1 and c.pending == 0)
assert(c.cache_ready == 4 and c.downloaded == 2 and c.cache_hits == 2)
assert(c.generated == 3 and c.consolidated == 2)
local text = Progress.summary(c, "finished")
assert(text:find("Finished with issues", 1, true) and text:find("2 of 5", 1, true))

-- Retomada: verificada, contada como concluída, fora das fases.
c = Progress.counts({["/r/a"] = {resumed = true, outcome = "skipped"}, ["/r/b"] = {cache_hit = true}})
assert(c.resumed == 1 and c.completed == 1 and c.skipped == 0 and c.cache_ready == 1)
assert(Progress.lines(c).outcome:find("Resumed: 1", 1, true))

-- Cache hit que acabou pulado (offline sem dados) não conta como pronto.
c = Progress.counts({["/r/a"] = {cache_hit = true, outcome = "skipped"}})
assert(c.cache_ready == 0 and c.skipped == 1)

-- Cancelamento: execução parcial nunca é "Completed".
c = Progress.counts({
    ["/r/a"] = {downloaded = true, generated = true, outcome = "success"},
    ["/r/b"] = {outcome = "cancelled"},
    ["/r/c"] = {outcome = "cancelled"},
}, {["/r/a"] = {status = "consolidated"}})
assert(c.cancelled == 2 and c.completed == 1 and sum_rom(c) == 3)
local cancelled = Progress.summary(c, "cancelled")
assert(cancelled:find("Partial run", 1, true) and not cancelled:find("Completed", 1, true))
assert(Progress.lines(c, "stopping").outcome:find("^Stopping safely"), "estado parando visível")
assert(Progress.fraction(c) == 1)

-- Só "Completed" quando nada falhou nem ficou pendente.
c = Progress.counts({["/r/a"] = {generated = true, outcome = "success"}}, {["/r/a"] = {status = "consolidated"}})
assert(Progress.summary(c, "finished"):find("^Completed: 1 of 1"))

-- Nomes longos não entram nas linhas de contagem (o label trunca o resto).
local long = {}
for i = 1, 400 do long[string.format("/r/%04d-%s", i, string.rep("x", 200))] = {cache_hit = true} end
local lines = Progress.lines(Progress.counts(long))
for _, line in pairs(lines) do assert(#line < 80, "linha de contagem curta em 640x480: " .. line) end

-- Vazio.
c = Progress.counts({})
assert(c.total == 0 and Progress.fraction(c) == 0)

-- Publicação assíncrona: gerado, em cópia e consolidado são contagens distintas.
c = Progress.counts({["/r/a"] = {downloaded = true, generated = true, outcome = "success"},
    ["/r/b"] = {downloaded = true, generated = true, outcome = "success"}}, {["/r/a"] = {status = "consolidated"}})
c.publishing = 1
assert(c.generated == 2 and c.consolidated == 1 and c.pending == 1 and c.completed == 1)
lines = Progress.lines(c)
assert(lines.output:find("Generated: 2 | Consolidated: 1 | Publishing: 1", 1, true), lines.output)
assert(#lines.output < 80, "linha curta em 640x480")
assert(not Progress.lines(Progress.counts({})).output:find("Publishing", 1, true), "oculto sem cópias em andamento")
-- Parada durante a cópia: a fila continua visível ao lado de "Stopping safely".
assert(Progress.lines(c, "stopping").outcome:find("Stopping safely", 1, true))

-- Lote de fetch: aparece na linha do cache só enquanto houver mais de uma ROM no processo.
c = Progress.counts({})
c.fetch_batch = 5
lines = Progress.lines(c)
assert(lines.cache:find("| Fetch batch: 5", 1, true), lines.cache)
assert(#lines.cache < 80, "linha curta em 640x480")
assert(not Progress.lines(Progress.counts({})).cache:find("Fetch batch", 1, true))

-- Pool de produtores: só aparece com mais de um; um produtor mantém a linha de sempre.
c = Progress.counts({})
c.producers_active, c.producers = 1, 1
assert(not Progress.lines(c).cache:find("Fetches", 1, true), "um produtor não muda a UI")
c.producers_active, c.producers, c.fetch_batch = 2, 2, 5
lines = Progress.lines(c)
assert(lines.cache:find("| Fetch batch: 5 | Fetches: 2/2", 1, true), lines.cache)
assert(#lines.cache < 90, "linha curta em 640x480")
c.producers_active = 0
assert(Progress.lines(c).cache:find("Fetches: 0/2", 1, true), "produtores ociosos continuam visíveis")
assert(Progress.fraction(Progress.counts({})) == 0, "contagem de produtores não afeta a conclusão")

-- Resumed work and preparation-time skips do not contribute to current throughput.
assert(Progress.eta({pending = 10}, 20, 10) == nil)
assert(Progress.eta({pending = 8}, 0, 10) == nil)
assert(Progress.eta({pending = 8}, 20, 10) == 80)
assert(Progress.eta({pending = 5}, 20, 10) == 20)
assert(Progress.eta({pending = 0}, 20, 10) == 0)

print("test_scrape_progress: OK")

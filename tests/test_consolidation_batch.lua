local Batch = require("lib.consolidation_batch")

local published = {}
local outcomes = {}
local function publisher(item)
    published[#published + 1] = item.source_path
    local o = outcomes[item.source_path]
    if o == "fail" then return {status = "failed", reason = "box: write-failed"} end
    if o == "error" then error("disk removed") end
    return {status = "consolidated", optional_missing = o == "optional" and {"video"} or {}}
end

local function rom(platform, n, title)
    return {source_path = string.format("/roms/%s/%02d.zip", platform, n), platform = platform,
        title = title or string.format("%s-%02d", platform, n)}
end

-- Limiar: nada é publicado até o lote encher; o lote cheio sai inteiro.
local b = Batch.new(3, publisher)
assert(#b:add(rom("psp", 1)) == 0 and #b:add(rom("psp", 2)) == 0 and #published == 0)
assert(#b:add(rom("nes", 1)) == 0, "Batches are per platform")
local out = b:add(rom("psp", 3))
assert(#out == 3 and #published == 3 and b:pending_count("psp") == 0 and b:pending_count("nes") == 1)

-- Duplicatas não reentram.
assert(#b:add(rom("psp", 3)) == 0 and #b:add(rom("nes", 1)) == 0 and b:pending_count() == 1)

-- Flush do lote parcial final.
out = b:flush()
assert(#out == 1 and out[1].platform == "nes" and b:pending_count() == 0)
local c = b:counts()
assert(c.consolidated == 4 and c.failed == 0 and c.pending == 0)

-- Resultados mistos: cada ROM confirmada de forma independente.
published, outcomes = {}, {}
b = Batch.new(4, publisher)
outcomes[rom("gba", 2).source_path] = "fail"
outcomes[rom("gba", 3).source_path] = "optional"
outcomes[rom("gba", 4).source_path] = "error"
for i = 1, 4 do b:add(rom("gba", i)) end
c = b:counts()
assert(c.consolidated == 2 and c.failed == 2 and c.optional_missing == 1, "Accurate mixed counts")
local failures = b:failures()
assert(#failures == 2 and failures[1]:find("02.zip", 1, true) and failures[2]:find("disk removed", 1, true))

-- Falhas ficam elegíveis para nova tentativa; sucesso não é repetido.
outcomes = {}
published = {}
out = b:retry_failed()
assert(#out == 2 and #published == 2)
c = b:counts()
assert(c.consolidated == 4 and c.failed == 0)

-- Mesmo título de catálogo vindo de outra ROM: conflito, sem sobrescrever.
published = {}
b = Batch.new(1, publisher)
b:add(rom("snes", 1, "Same Game"))
out = b:add(rom("snes", 2, "Same Game"))
assert(#published == 1 and out[1].status == "failed" and out[1].reason:find("conflict", 1, true))
-- O mesmo título em outra plataforma não conflita.
out = b:add(rom("nes", 3, "Same Game"))
assert(out[1].status == "consolidated")
c = b:counts()
assert(c.consolidated == 2 and c.failed == 1)

print("test_consolidation_batch: OK")

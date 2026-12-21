-- Diagnóstico de produtor no checkpoint de plataforma (v3 opcional): formato, leitura do v2,
-- rejeições, recuperação inalterada e limites de gravação.
local Journal = require("lib.scrape_checkpoint")
local Resume = require("lib.scrape_resume")
local MemoryFs = require("tests.support.memory_fs")

local ROOT = "ckpt"
local now = 1000
local function clock() return now end
local PNG = "\137PNG\r\n\26\n" .. string.rep("x", 64)
local ATTR = {size = 100, modtime = 50}
local profile = Resume.fingerprint({template = "box2d", outputs = {box = true}, catalogue = "/cat"})
local function src(folder, name) return "/roms/" .. folder .. "/" .. name end

-- 1. Sem diagnóstico o arquivo é byte a byte o v2 de sempre (padrão e retrocompatibilidade).
local rows = {
    {name = "a.zip", size = 10, mtime = 20, phase = "pending", attempt = 0},
    {name = "b.zip", size = 11, mtime = 21, phase = "consolidated", attempt = 1,
        outputs = {box = {path = "/cat/box/b.png", size = 64}}},
}
local v2 = Journal.render_platform("SFC", rows)
assert(v2 == "#scrappy-checkpoint 2\tSFC\n" ..
    "a.zip\t10\t20\tpending\t0\n" ..
    "b.zip\t11\t21\tconsolidated\t1\tbox\t64\t/cat/box/b.png\n#end\t2\n", "v2 inalterado")
local parsed = assert(Journal.parse_platform(v2, "SFC"))
assert(#parsed == 2 and parsed[1].diag == nil and parsed[2].diag == nil and parsed[2].outputs.box.size == 64)

-- 2. Com diagnóstico: cabeçalho v3, campos fixos em todas as linhas, saídas depois; ida e volta.
rows[1].diag = {worker = 2, attempt = 17, provider = "thegamesdb"}
rows[2].diag = {worker = 1}                  -- parcial: o resto fica desconhecido
rows[#rows + 1] = {name = "c.zip", size = 12, mtime = 22, phase = "fetching", attempt = 0,
    diag = {provider = "a b\tbad"}}          -- provedor inválido vira desconhecido
rows[#rows + 1] = {name = "d.zip", size = 13, mtime = 23, phase = "pending", attempt = 0}
local v3 = Journal.render_platform("SFC", rows)
assert(v3:match("^#scrappy%-checkpoint 3\tSFC\n"), "cabeçalho v3")
assert(v3:find("a.zip\t10\t20\tpending\t0\t2\t17\tthegamesdb\n", 1, true))
assert(v3:find("b.zip\t11\t21\tconsolidated\t1\t1\t-\t-\tbox\t64\t/cat/box/b.png\n", 1, true))
assert(v3:find("c.zip\t12\t22\tfetching\t0\t-\t-\t-\n", 1, true))
local back = assert(Journal.parse_platform(v3, "SFC"))
assert(#back == 4)
assert(back[1].diag.worker == 2 and back[1].diag.attempt == 17 and back[1].diag.provider == "thegamesdb")
assert(back[2].diag.worker == 1 and back[2].diag.attempt == nil and back[2].outputs.box.size == 64)
assert(back[3].diag == nil and back[4].diag == nil, "tudo desconhecido: sem diagnóstico")
assert(Journal.render_platform("SFC", back) == v3, "ida e volta estável")
assert(v3:match("^#scrappy%-checkpoint 3") and not v3:match("^#scrappy%-checkpoint 2"),
    "um leitor v2 por cabeçalho exato rejeita (falha fechado)")

-- 3. Truncado, malformado ou cabeçalho desconhecido: corrupto, nunca evidência parcial.
local function bad(bytes, folder) return Journal.parse_platform(bytes, folder or "SFC") == nil end
assert(bad(v3:sub(1, #v3 - 3)), "truncado")
assert(bad((v3:gsub("#end\t%d+", "#end\t3"))), "contagem errada")
assert(bad((v3:gsub("\t2\t17\tthegamesdb", "\t2\t17"))), "campo de diagnóstico faltando")
assert(bad((v3:gsub("\t2\t17\tthegamesdb", "\tx\t17\tthegamesdb"))), "worker não numérico")
assert(bad((v3:gsub("\t2\t17\tthegamesdb", "\t2\t-1\tthegamesdb"))), "tentativa negativa")
assert(bad((v3:gsub("thegamesdb", "bad provider"))), "provedor inválido")
assert(bad((v3:gsub("%.zip\t10\t20\tpending\t0", ".zip\t10\t20\tpending\t0\textra"))), "campo a mais")
assert(bad((v3:gsub("checkpoint 3", "checkpoint 4"))), "versão desconhecida")
assert(bad(v3, "GBA"), "plataforma trocada")
assert(bad((v3:gsub("a.zip\t10\t20\tpending\t0\t2\t17\tthegamesdb", "a.zip\t10\t20\tpending\t0"))), "linha v2 dentro de arquivo v3")

-- 4. Job: claim em memória, recuperação inalterada e limites de gravação.
local function open(fs)
    local journal = Journal.new(ROOT, fs)
    local summary, warning = journal:load()
    return journal, Resume.decide(summary, warning, profile, {})
end
local function start(fs, choice)
    local journal, decision = open(fs)
    return assert(Resume.start(journal, decision, profile, choice, {clock = clock, fs = fs, info = fs.info})), decision
end
local function plan(job, folder, name)
    return job:plan(src(folder, name), folder:lower(), "/cache/" .. folder, ATTR, folder, name)
end
local fs = MemoryFs.new()
fs.files["/cat/box/g1.png"] = PNG
local job = start(fs)
for _, n in ipairs({"a.zip", "b.zip"}) do plan(job, "SFC", n) end
for _, n in ipairs({"g1.gba", "g2.gba"}) do plan(job, "GBA", n) end
for _, f in ipairs({"GBA", "SFC"}) do job:finish_platform(f) end
job:set_order({"GBA", "SFC"})
assert(job:flush(true))
fs.reset_counts()
-- Claim não grava nada por si; só marca a plataforma dela como suja (não verificada).
assert(job:set_current("GBA"))
job:phase(src("GBA", "g1.gba"), "fetching")
assert(job:claim(src("GBA", "g1.gba"), {worker = 2, attempt = 5, provider = "igdb"}))
assert(not job:claim("/roms/none/none.zip", {worker = 1}), "ROM desconhecida")
assert(job:flush())
assert(fs.count_writes("%.tsv") == 0, "nenhuma gravação por claim")
now = now + 31
assert(job:flush())
assert(fs.count_writes("p%-GBA%.tsv") == 1 and fs.count_writes("%.tsv") == 1, "só a plataforma do claim, uma vez")
assert(fs.count_writes("p%-SFC%.tsv") == 0, "o job inteiro nunca é reescrito")
local gba_file = ROOT .. "/current/" .. Journal.platform_file("GBA")
assert(fs.files[gba_file]:match("^#scrappy%-checkpoint 3\tGBA\n"))
assert(fs.files[ROOT .. "/current/" .. Journal.platform_file("SFC")] == nil or
    fs.files[ROOT .. "/current/" .. Journal.platform_file("SFC")]:match("^#scrappy%-checkpoint 2"),
    "plataformas sem diagnóstico seguem v2")
-- Verifica e consolida: a evidência vale; o diagnóstico acompanha a linha consolidada.
job:cache_ready(src("GBA", "g1.gba"))
assert(job:consolidated(src("GBA", "g1.gba"), {box = {ok = true, path = "/cat/box/g1.png"}}))
assert(not job:claim(src("GBA", "g1.gba"), {worker = 1}), "linha consolidada não é reivindicada de novo")
assert(job:flush())

-- 5. Queda com claim interrompido: a retomada trata como inacabado, sem herdar a posse.
job:phase(src("GBA", "g2.gba"), "fetching")
job:claim(src("GBA", "g2.gba"), {worker = 1, attempt = 9, provider = "igdb"})
now = now + 31
assert(job:flush())
job:discard()   -- o processo caiu: nenhuma gravação final
local resumed, decision = start(fs)
assert(decision.action == "resume" and resumed.resumed)
assert(plan(resumed, "GBA", "g1.gba") == "skip", "evidência verificada inalterada, mesmo com o formato v3")
assert(plan(resumed, "GBA", "g2.gba") == "pending", "claim interrompido continua elegível")
local interrupted = resumed.platforms.GBA.rows["g2.gba"]
assert(interrupted.phase == "pending" and interrupted.diag == nil, "novo claim; nenhum worker vivo é restaurado")
local skipped = resumed.platforms.GBA.rows["g1.gba"]
assert(skipped.phase == "consolidated" and skipped.outputs.box.size == #PNG)
resumed:finish_platform("GBA")
resumed:set_order({"GBA"})
resumed:phase(src("GBA", "g2.gba"), "fetching")
assert(resumed:claim(src("GBA", "g2.gba"), {worker = 2, attempt = 1, provider = "igdb"}))
assert(resumed:flush(true))
resumed:discard()

-- 6. Arquivo de plataforma v3 corrompido na retomada: preservado e re-planejado, como no v2.
local fs2 = MemoryFs.new()
local job2 = start(fs2)
plan(job2, "GBA", "x.gba"); job2:finish_platform("GBA"); job2:set_order({"GBA"})
job2:phase(src("GBA", "x.gba"), "fetching"); job2:claim(src("GBA", "x.gba"), {worker = 1, attempt = 1, provider = "igdb"})
assert(job2:flush(true))
job2:discard()
local file2 = ROOT .. "/current/" .. Journal.platform_file("GBA")
fs2.files[file2] = fs2.files[file2]:sub(1, #fs2.files[file2] - 3)
local job3, d3 = start(fs2)
assert(d3.action == "resume")
assert(plan(job3, "GBA", "x.gba") == "pending" and job3.platforms.GBA.corrupt == "corrupt", "ilegível: nada de evidência")
job3:discard()

print("test_parallel_checkpoint: OK")

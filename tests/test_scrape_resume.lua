-- Regras de retomada e API do Job sobre o checkpoint v2.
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
local function open(fs, opts)
    local journal = Journal.new(ROOT, fs)
    local summary, warning = journal:load()
    return journal, Resume.decide(summary, warning, (opts and opts.profile) or profile, opts)
end
local function start(fs, choice, opts)
    local journal, decision = open(fs, opts)
    return assert(Resume.start(journal, decision, (opts and opts.profile) or profile, choice,
        {clock = clock, fs = fs, info = fs.info})), decision
end
local function plan(job, folder, name, attrs)
    return job:plan(src(folder, name), folder:lower(), "/cache/" .. folder, attrs or ATTR, folder, name)
end

-- Perfil independente de ordem e sensível às saídas.
assert(Resume.fingerprint({b = 1, a = {y = true, x = true}}) == Resume.fingerprint({a = {x = true, y = true}, b = 1}))
assert(Resume.fingerprint({outputs = {box = true}}) ~= Resume.fingerprint({outputs = {box = true, splash = true}}))

-- ---------------------------------------------------------------------------
-- 2.1 classify: existência e tamanho das saídas, nunca o conteúdo.
local reads = 0
local function info_of(files) return function(p) local b = files[p]; return b and {size = #b} or nil end end
local cat = {["/cat/box/a.png"] = PNG}
local row = {name = "a.zip", size = 100, mtime = 50, phase = "consolidated", attempt = 1,
    outputs = {box = {path = "/cat/box/a.png", size = #PNG}}}
local counting = function(p) reads = reads + 1; return info_of(cat)(p) end
assert(Resume.classify(row, ATTR, counting) == "skip")
cat["/cat/box/a.png"] = PNG .. "y"
assert(Resume.classify(row, ATTR, counting) == "repair", "tamanho mudou")
cat["/cat/box/a.png"] = nil
assert(Resume.classify(row, ATTR, counting) == "repair", "saída sumiu")
cat["/cat/box/a.png"] = PNG
assert(Resume.classify(row, {size = 101, modtime = 50}, counting) == "changed")
assert(Resume.classify(row, {size = 100, modtime = 51}, counting) == "changed")
assert(Resume.classify({name = "x", phase = "consolidated", outputs = {}}, nil, counting) == "repair", "fonte desconhecida")
assert(Resume.classify({name = "x", size = 1, mtime = 1, phase = "generating", attempt = 1}, {size = 1, modtime = 1}, counting) == "pending")
assert(reads == 3, "só consulta informações de arquivo das saídas")

-- ---------------------------------------------------------------------------
-- 2.2 Execução simulada com 3 plataformas: gravações por arquivo.
local fs = MemoryFs.new()
fs.files["/cat/box/a.png"], fs.files["/cat/box/g1.png"] = PNG, PNG
local job, d0 = start(fs)
assert(d0.action == "fresh" and job.action == "fresh")
for _, n in ipairs({"a.zip", "b.zip", "c.zip"}) do assert(plan(job, "SFC", n) == "pending") end
for _, n in ipairs({"g1.gba", "g2.gba"}) do assert(plan(job, "GBA", n) == "pending") end
assert(plan(job, "PS", "p1.chd") == "pending")
for _, f in ipairs({"GBA", "PS", "SFC"}) do job:finish_platform(f) end
job:set_order({"GBA", "PS", "SFC"})
-- Nada gravado até o plano ser instalado; a instalação grava só job.txt.
assert(next(fs.writes) == nil)
assert(job:flush(true))
assert(fs.count_writes("job%.txt") == 1 and fs.count_writes("%.tsv") == 0, "instalação grava só o resumo")
fs.reset_counts()
-- Fases não verificadas só depois do intervalo, e só a plataforma suja.
assert(job:set_current("GBA"))
job:phase(src("GBA", "g1.gba"), "generating")
assert(job:flush())
assert(fs.count_writes("%.tsv") == 0 and fs.count_writes("job%.txt") == 1, "posição mudou: só o resumo")
fs.reset_counts()
now = now + 31
assert(job:flush())
assert(fs.count_writes("p%-GBA%.tsv") == 1 and fs.count_writes("%.tsv") == 1)
fs.reset_counts()
-- Transição verificada: grava só a plataforma dela (+ resumo, pois o contador mudou).
assert(not job:consolidated(src("GBA", "g1.gba"), {box = {ok = true, path = "/cat/box/missing.png"}}),
    "saída que não existe nunca é registrada")
assert(job:consolidated(src("GBA", "g1.gba"), {box = {ok = true, path = "/cat/box/g1.png"}, text = {ok = false}}))
assert(job:flush())
assert(fs.count_writes("p%-GBA%.tsv") == 1 and fs.count_writes("%.tsv") == 1 and fs.count_writes("job%.txt") == 1)
fs.reset_counts()
-- Nada mudou: nenhuma gravação.
assert(job:flush())
assert(next(fs.writes) == nil)
-- Queda aqui: o que ficou em disco é o verificado.
local _, crash = open(fs)
assert(crash.action == "resume")
local p = Resume.prompt(crash)
assert(p.kind == "resume" and p.rows == 1 and p.platform_index == 1 and p.platform_count == 3 and p.platform_name == "GBA")
-- Um segundo dono é recusado; fechar libera.
local twin = Journal.new(ROOT, fs); twin:load()
local second, why = Resume.start(twin, crash, profile, nil, {fs = fs})
assert(not second and why:find("owned"))
assert(job:close(false))
assert(Resume.owner(ROOT .. "/current") == nil)
for p2 in pairs(fs.files) do assert(not p2:find("password", 1, true)) end

-- discard: nada é gravado, inclusive num recomeço (o job anterior fica intacto).
local before = {}
for k, v in pairs(fs.files) do before[k] = v end
fs.reset_counts()
local discarded = start(fs, "fresh")
assert(discarded.action == "restart")
plan(discarded, "SFC", "a.zip")
discarded:discard()
assert(discarded:flush(true))
assert(next(fs.writes) == nil)
for k, v in pairs(before) do assert(fs.files[k] == v, k) end

-- ---------------------------------------------------------------------------
-- 2.3 Reconciliação com a pasta: nova, removida, troca com a mesma contagem.
local rfs = MemoryFs.new()
for _, n in ipairs({"a.zip", "b.zip", "c.zip"}) do rfs.files["/cat/" .. n .. ".png"] = PNG end
local r0 = start(rfs)
for _, n in ipairs({"a.zip", "b.zip", "c.zip"}) do plan(r0, "SFC", n) end
r0:set_order({"SFC"})
for _, n in ipairs({"a.zip", "b.zip", "c.zip"}) do
    assert(r0:consolidated(src("SFC", n), {box = {ok = true, path = "/cat/" .. n .. ".png"}}))
end
plan(r0, "GBA", "only.gba")     -- plataforma vazia de progresso
r0:set_order({"GBA", "SFC"})
assert(r0:close(false))
-- Pasta agora: a e c continuam, b saiu, d entrou (mesma contagem).
rfs.reset_counts()
local r1, d1 = start(rfs)
assert(d1.action == "resume" and r1.resumed)
assert(plan(r1, "SFC", "a.zip") == "skip")
assert(plan(r1, "SFC", "c.zip") == "skip")
assert(plan(r1, "SFC", "d.zip") == "pending", "ROM nova")
r1:finish_platform("SFC")
assert(r1.platforms.SFC.total == 3 and r1.platforms.SFC.done == 2)
assert(rfs.reads[ROOT .. "/current/p-SFC.tsv"] == 1, "arquivo da plataforma lido uma vez")
assert(next(r1.platforms.SFC.previous) == nil, "índice anterior liberado")
assert(plan(r1, "GBA", "only.gba") == "pending")
r1:finish_platform("GBA")
assert(r1:consolidated(src("SFC", "d.zip"), {box = {ok = true, path = "/cat/a.zip.png"}}))
assert(r1:close(false))
local back = assert(Journal.new(ROOT, rfs):load_platform("SFC"))
local names = {}
for _, r in ipairs(back) do names[#names + 1] = r.name end
assert(table.concat(names, ",") == "a.zip,c.zip,d.zip", "removida some, nova entra, ordem por nome")
-- Fonte trocada e arte apagada.
rfs.files["/cat/c.zip.png"] = nil
local r2 = start(rfs)
assert(plan(r2, "SFC", "a.zip", {size = 100, modtime = 51}) == "changed")
assert(plan(r2, "SFC", "c.zip") == "repair")
assert(r2.platforms.SFC.rows["a.zip"].phase == "pending" and r2.platforms.SFC.rows["a.zip"].outputs == nil)
assert(r2:close(false))

-- ---------------------------------------------------------------------------
-- Perfil mudou, resumo ilegível, formato v1, arquivo de plataforma corrompido.
local other = Resume.fingerprint({template = "box2d", outputs = {box = true, splash = true}, catalogue = "/cat"})
local j8, d8 = open(rfs, {profile = other})
assert(d8.action == "decision")
assert(not Resume.start(j8, d8, other, nil, {fs = rfs}))
assert(not Resume.start(j8, d8, other, "cancel", {fs = rfs}))
local fresh = assert(Resume.start(j8, d8, other, "restart", {fs = rfs, info = rfs.info}))
assert(fresh.action == "restart" and not fresh.resumed and fresh.data.job_id ~= d8.previous.job_id)
assert(plan(fresh, "SFC", "a.zip") == "pending")
assert(fresh:close(true))
assert(rfs.files[ROOT .. "/previous/job.txt"]:find(d8.previous.job_id, 1, true), "job anterior posto de lado")
local _, d9 = open(rfs, {profile = other})
assert(d9.action == "fresh", "job concluído não retoma")
assert(Resume.decide({finished = false, profile = profile, platforms = {}}, nil, profile, {resume = false}).action == "fresh")

local cfs = MemoryFs.new()
cfs.files[ROOT .. "/current/job.txt"] = "#scrappy-job 2\njob_id=x\n"
local _, dc = open(cfs)
assert(dc.action == "decision" and Resume.prompt(dc).kind == "incompatible")

local lfs = MemoryFs.new()
lfs.files[ROOT .. "/scrape-job.0"] = "{}"
local lj, dl = open(lfs)
assert(dl.action == "decision" and dl.legacy and Resume.prompt(dl).legacy)
local lnew = assert(Resume.start(lj, dl, profile, "restart", {fs = lfs, info = lfs.info}))
plan(lnew, "SFC", "a.zip")
assert(lnew:close(true))
assert(lfs.files[ROOT .. "/legacy/scrape-job.0"] == "{}" and lfs.reads[ROOT .. "/scrape-job.0"] == nil)

local pfs = MemoryFs.new()
pfs.files["/cat/x.png"] = PNG
local p0 = start(pfs)
plan(p0, "SFC", "a.zip"); plan(p0, "GBA", "g.gba")
p0:set_order({"GBA", "SFC"})
assert(p0:consolidated(src("SFC", "a.zip"), {box = {ok = true, path = "/cat/x.png"}}))
assert(p0:consolidated(src("GBA", "g.gba"), {box = {ok = true, path = "/cat/x.png"}}))
assert(p0:close(false))
pfs.files[ROOT .. "/current/p-SFC.tsv"] = "#scrappy-checkpoint 2\tSFC\na.zip\t100"
now = now + 5
local p1 = start(pfs)
assert(plan(p1, "SFC", "a.zip") == "pending", "plataforma corrompida não pula nada")
assert(plan(p1, "GBA", "g.gba") == "skip", "outras plataformas retomam normalmente")
p1:phase(src("SFC", "a.zip"), "generating")
assert(p1:close(false))
local kept = false
for k in pairs(pfs.files) do if k:find("p%-SFC%.tsv%.corrupt%-") then kept = true end end
assert(kept, "arquivo corrompido preservado para diagnóstico")

print("Checkpoint resume tests passed")

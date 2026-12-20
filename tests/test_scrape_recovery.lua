-- Fluxos de recuperação expostos na UI: retomar (padrão), execução nova,
-- job incompatível (re-planejar ou cancelar).
local Journal = require("lib.scrape_checkpoint")
local Resume = require("lib.scrape_resume")
local MemoryFs = require("tests.support.memory_fs")

local PNG = "\137PNG\r\n\26\n" .. string.rep("x", 64)
local FOLDER = "PSP"
local A, B = "a b [x].iso", "b.iso"
local ROM_A, ROM_B = "/roms/PSP/" .. A, "/roms/PSP/" .. B
local ATTR = {size = 100, modtime = 50}
local legacy = Resume.fingerprint({template = "box2d", outputs = {box = true}, catalogue = "/cat"})
local profile = Resume.fingerprint({template = "box2d", outputs = {box = true}, catalogue = "/cat", provider_routes = "selected=igdb;ports=igdb"})
local changed_provider = Resume.fingerprint({template = "box2d", outputs = {box = true}, catalogue = "/cat", provider_routes = "selected=thegamesdb;ports=thegamesdb"})
local changed_route = Resume.fingerprint({template = "box2d", outputs = {box = true}, catalogue = "/cat", provider_routes = "selected=igdb;ports=thegamesdb"})
for _, old in ipairs({legacy, changed_provider, changed_route}) do
    assert(Resume.decide({profile = old, finished = false, platforms = {}}, nil, profile).action == "decision")
end
assert(Resume.decide({profile = profile, finished = false, platforms = {}}, nil, profile).action == "resume")

local function open(fs, opts)
    local journal = Journal.new("ckpt", fs)
    local summary, warning = journal:load()
    return journal, Resume.decide(summary, warning, (opts and opts.profile) or profile, opts)
end
local function plan(job, source, name) return job:plan(source, "psp", "/cache/psp", ATTR, FOLDER, name) end

-- Job interrompido com uma ROM publicada e verificada.
local fs = MemoryFs.new()
local j0, d0 = open(fs)
assert(Resume.prompt(d0) == nil, "sem job anterior não há pergunta")
local job = assert(Resume.start(j0, d0, profile, nil, {fs = fs, info = fs.info}))
plan(job, ROM_A, A)
plan(job, ROM_B, B)
job:set_order({FOLDER})
job:set_current(FOLDER)
fs.files["/cat/box/a.png"] = PNG
assert(job:consolidated(ROM_A, {box = {ok = true, path = "/cat/box/a.png"}}))
assert(job:close(false))

-- Compatível: oferece retomar (padrão) ou execução nova, com a posição.
local j1, d1 = open(fs)
local prompt = assert(Resume.prompt(d1))
assert(prompt.kind == "resume" and prompt.default == "resume" and prompt.rows == 1)
assert(prompt.platform_index == 1 and prompt.platform_count == 1 and prompt.platform_name == FOLDER)
assert(table.concat(prompt.options, ",") == "resume,fresh,cancel")
-- Retomar: pula só a ROM verificada.
local resumed = assert(Resume.start(j1, d1, profile, prompt.default, {fs = fs, info = fs.info}))
assert(resumed.resumed and plan(resumed, ROM_A, A) == "skip")
assert(plan(resumed, ROM_B, B) == "pending")
assert(resumed:close(false))

-- Execução nova explícita: nada é pulado, catálogo intacto.
local j2, d2 = open(fs)
local fresh = assert(Resume.start(j2, d2, profile, "fresh", {fs = fs, info = fs.info}))
assert(not fresh.resumed and fresh.action == "restart")
assert(plan(fresh, ROM_A, A) == "pending")
assert(fs.files["/cat/box/a.png"] == PNG)
assert(fresh:close(false))

-- Cancelar no popup: nenhum job aberto, checkpoint intacto.
local snapshot = {}
for k, v in pairs(fs.files) do snapshot[k] = v end
local j3, d3 = open(fs)
assert(not Resume.start(j3, d3, profile, "cancel", {fs = fs}))
assert(Resume.owner("ckpt/current") == nil)
for k, v in pairs(snapshot) do assert(fs.files[k] == v, k) end

-- Retomada desativada nas configurações: sem pergunta, começa do zero.
local _, d4 = open(fs, {resume = false})
assert(d4.action == "fresh" and Resume.prompt(d4) == nil)

-- Incompatível (saída mudou): só re-planejar ou cancelar, nunca retomar.
local other = Resume.fingerprint({template = "box2d", outputs = {box = true, splash = true}, catalogue = "/cat"})
local j5, d5 = open(fs, {profile = other})
local p5 = assert(Resume.prompt(d5))
assert(p5.kind == "incompatible" and p5.default == "restart")
assert(table.concat(p5.options, ",") == "restart,cancel")
assert(not Resume.start(j5, d5, other, "resume", {fs = fs}), "sem retomada não qualificada")
assert(not Resume.start(j5, d5, other, "fresh", {fs = fs}), "incompatível exige re-planejar explícito")
local replanned = assert(Resume.start(j5, d5, other, "restart", {fs = fs, info = fs.info}))
assert(plan(replanned, ROM_A, A) == "pending")
assert(replanned:close(true))
assert(fs.files["/cat/box/a.png"] == PNG)

-- Job concluído não pergunta nada.
local _, d6 = open(fs, {profile = other})
assert(Resume.prompt(d6) == nil)

-- Formato v1: re-planejar ou cancelar, sem ler o journal antigo.
local lfs = MemoryFs.new()
lfs.files["ckpt/scrape-job.0"] = "{}"
local _, dl = open(lfs)
local pl = assert(Resume.prompt(dl))
assert(pl.kind == "incompatible" and pl.legacy)
assert(lfs.reads["ckpt/scrape-job.0"] == nil)

print("Recovery flow tests passed")

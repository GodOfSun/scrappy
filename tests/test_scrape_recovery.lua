-- Fluxos de recuperação expostos na UI: retomar (padrão), execução nova,
-- job incompatível (re-planejar ou cancelar).
local Journal = require("lib.scrape_checkpoint")
local Resume = require("lib.scrape_resume")

local function memory_fs()
    local files = {}
    return {
        files = files,
        read = function(p) return files[p] end,
        write = function(p, b) files[p] = b; return true end,
        rename = function(a, b) files[b], files[a] = files[a], nil; return true end,
        remove = function(p) files[p] = nil; return true end,
        sync = function() return true end,
    }
end

local PNG = "\137PNG\r\n\26\n" .. string.rep("x", 64)
local ROM_A, ROM_B = "/roms/psp/a b [x].iso", "/roms/psp/b.iso"
local ATTR = {size = 100, modtime = 50}
local legacy = Resume.fingerprint({template = "box2d", outputs = {box = true}, catalogue = "/cat"})
local profile = Resume.fingerprint({template = "box2d", outputs = {box = true}, catalogue = "/cat", provider_routes = "selected=igdb;ports=igdb"})
local changed_provider = Resume.fingerprint({template = "box2d", outputs = {box = true}, catalogue = "/cat", provider_routes = "selected=thegamesdb;ports=thegamesdb"})
local changed_route = Resume.fingerprint({template = "box2d", outputs = {box = true}, catalogue = "/cat", provider_routes = "selected=igdb;ports=thegamesdb"})
for _, old in ipairs({legacy, changed_provider, changed_route}) do
    assert(Resume.decide({profile = old, finished = false}, nil, profile).action == "decision")
end
assert(Resume.decide({profile = profile, finished = false}, nil, profile).action == "resume")

local function open(fs, opts)
    local journal = Journal.new("ckpt/job", fs)
    local loaded, warning = journal:load()
    return journal, Resume.decide(loaded, warning, (opts and opts.profile) or profile, opts)
end

-- Job interrompido com uma ROM publicada e verificada.
local fs = memory_fs()
local j0, d0 = open(fs)
assert(Resume.prompt(d0) == nil, "sem job anterior não há pergunta")
local job = assert(Resume.start(j0, d0, profile, nil, {fs = fs}))
job:plan(ROM_A, "psp", "/cache/psp", ATTR)
job:plan(ROM_B, "psp", "/cache/psp", ATTR)
fs.files["/cat/box/a.png"] = PNG
assert(job:consolidated(ROM_A, {box = {ok = true, path = "/cat/box/a.png"}}))
assert(job:close(false))

-- Compatível: oferece retomar (padrão) ou execução nova.
local j1, d1 = open(fs)
local prompt = assert(Resume.prompt(d1))
assert(prompt.kind == "resume" and prompt.default == "resume" and prompt.rows == 2)
assert(table.concat(prompt.options, ",") == "resume,fresh,cancel")
-- Retomar: pula só a ROM verificada.
local resumed = assert(Resume.start(j1, d1, profile, prompt.default, {fs = fs}))
assert(resumed.resumed and resumed:plan(ROM_A, "psp", "/cache/psp", ATTR) == "skip")
assert(resumed:plan(ROM_B, "psp", "/cache/psp", ATTR) == "pending")
assert(resumed:close(false))

-- Execução nova explícita: nada é pulado, catálogo intacto.
local j2, d2 = open(fs)
local fresh = assert(Resume.start(j2, d2, profile, "fresh", {fs = fs}))
assert(not fresh.resumed and fresh.action == "restart")
assert(fresh:plan(ROM_A, "psp", "/cache/psp", ATTR) == "pending")
assert(fs.files["/cat/box/a.png"] == PNG)
assert(fresh:close(false))

-- Cancelar no popup: nenhum job aberto, journal intacto.
local before = fs.files["ckpt/job.0"] .. (fs.files["ckpt/job.1"] or "")
local j3, d3 = open(fs)
assert(not Resume.start(j3, d3, profile, "cancel", {fs = fs}))
assert(Resume.owner("ckpt/job") == nil)
assert(fs.files["ckpt/job.0"] .. (fs.files["ckpt/job.1"] or "") == before)

-- Retomada desativada nas configurações: sem pergunta, começa do zero.
local _, d4 = open(fs, {resume = false})
assert(d4.action == "fresh" and Resume.prompt(d4) == nil)

-- Incompatível (saída mudou): só re-planejar ou cancelar, nunca retomar.
local other = Resume.fingerprint({template = "box2d", outputs = {box = true, splash = true}, catalogue = "/cat"})
local j5, d5 = open(fs, {profile = other})
local p5 = assert(Resume.prompt(d5))
assert(p5.kind == "incompatible" and p5.default == "restart")
assert(table.concat(p5.options, ",") == "restart,cancel")
assert(not Resume.start(j5, d5, other, "resume", {fs = fs}), "retomada não qualificada recusada")
assert(not Resume.start(j5, d5, other, "fresh", {fs = fs}), "incompatível exige re-planejar explícito")
local replanned = assert(Resume.start(j5, d5, other, "restart", {fs = fs}))
assert(not replanned.resumed and replanned:plan(ROM_A, "psp", "/cache/psp", ATTR) == "pending")
assert(replanned:close(true))

-- Job concluído não pergunta nada.
local _, d6 = open(fs, {profile = other})
assert(Resume.prompt(d6) == nil)

print("test_scrape_recovery: OK")

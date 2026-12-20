-- Checkpoint v2: resumo, arquivo por plataforma, gravação atômica e ciclo de vida.
local Journal = require("lib.scrape_checkpoint")
local MemoryFs = require("tests.support.memory_fs")

local ROOT = "/app/data/checkpoints"

-- ---------------------------------------------------------------------------
-- 1.1 Arquivo de plataforma: ida e volta, ordenação, rejeições e corrupção.
local names = {"Final Fantasy, The (USA).zip", "Chrono Trigger (USA) [!].zip", "Pokémon - Edição Azul (BR).gb",
    "sub dir/Mega Man X (USA).sfc", "a  b  (dupla).zip"}
table.sort(names)
local rows = {}
for i, n in ipairs(names) do
    rows[i] = {name = n, size = 1000 + i, mtime = 1700000000 + i, phase = "pending", attempt = 0}
end
rows[2].phase, rows[2].attempt = "consolidated", 2
rows[2].outputs = {box = {path = "/cat/SFC/box/Chrono, Trigger.png", size = 4096},
    screenshot = {path = "/cat/SFC/screenshot/Chrono.png", size = 2048}}
rows[3].size, rows[3].mtime = nil, nil       -- atributos desconhecidos (pasta-ROM)
rows[4].phase = "cache-ready"

local fs = MemoryFs.new()
local j = Journal.new(ROOT, fs)
assert(j:retire())
assert(j:save_platform("Sharp - X68000", rows))
local file = ROOT .. "/current/" .. Journal.platform_file("Sharp - X68000")
assert(file == ROOT .. "/current/p-Sharp%20-%20X68000.tsv", file)
local back = assert(j:load_platform("Sharp - X68000"))
assert(#back == #rows)
for i, r in ipairs(rows) do
    local b = back[i]
    assert(b.name == r.name and b.size == r.size and b.mtime == r.mtime and b.phase == r.phase and b.attempt == r.attempt, r.name)
end
assert(back[2].outputs.box.path == "/cat/SFC/box/Chrono, Trigger.png" and back[2].outputs.box.size == 4096)
assert(back[2].outputs.screenshot.size == 2048)
-- Sem arquivo: plataforma sem progresso.
assert(#assert(j:load_platform("GBA")) == 0)

-- Nomes com tab/CR/LF/NUL não são gravados; consolidada sem saída também não.
assert(not Journal.recordable("a\tb.zip") and not Journal.recordable("a\nb") and not Journal.recordable("a\0b"))
local text, n = Journal.render_platform("X", {{name = "ok.zip", phase = "pending", attempt = 0},
    {name = "bad\tname.zip", phase = "pending", attempt = 0}, {name = "c\r.zip", phase = "pending", attempt = 0},
    {name = "noout.zip", phase = "consolidated", attempt = 1}})
assert(n == 1 and text:find("ok.zip", 1, true) and not text:find("bad", 1, true) and not text:find("noout", 1, true))

-- Truncado, sem #end, contagem errada ou plataforma trocada: corrupto.
local good = fs.files[file]
local function corrupt(bytes)
    fs.files[file] = bytes
    local r, why = j:load_platform("Sharp - X68000")
    return r == nil and why == "corrupt"
end
assert(corrupt(good:sub(1, #good - 4)), "truncado")
assert(corrupt(good:gsub("#end\t%d+\n$", "")), "sem #end")
assert(corrupt(good:gsub("#end\t%d+", "#end\t99")), "contagem errada")
assert(corrupt(good:gsub("X68000", "X68K", 1)), "cabeçalho de outra plataforma")
assert(corrupt(good:gsub("cache%-ready", "done")), "fase inválida")
fs.files[file] = good

-- Gravação interrompida antes do rename: o arquivo anterior continua legível.
rows[1].phase = "failed"
fs.fail_rename = function() return true end
assert(not j:save_platform("Sharp - X68000", rows))
fs.fail_rename = nil
assert(fs.files[file] == good and assert(j:load_platform("Sharp - X68000"))[1].phase == "pending")
-- Gravação que relata sucesso mas fica truncada: detectada pela releitura.
fs.mangle = function(_, b) return b:sub(1, #b - 3) end
assert(not j:save_platform("Sharp - X68000", rows))
fs.mangle = nil
assert(fs.files[file] == good)
-- Gravação que falha: nenhum temporário fica para trás.
fs.fail_write = function() return true end
assert(not j:save_platform("Sharp - X68000", rows))
fs.fail_write = nil
assert(fs.files[file .. ".tmp"] == nil and fs.files[file] == good)

-- Arquivo ilegível preservado para diagnóstico.
fs.files[file] = "lixo"
assert(j:preserve_platform("Sharp - X68000", 123))
assert(fs.files[file .. ".corrupt-123"] == "lixo" and fs.files[file] == nil)

-- ---------------------------------------------------------------------------
-- Resumo: ida e volta e rejeições.
local summary = {job_id = "1700-abcd", profile = "djb2:01234567", finished = false, current = 2,
    platforms = {{folder = "GBA", state = "done", done = 10, total = 10},
        {folder = "SFC", state = "active", done = 3, total = 1915}}}
assert(j:save_summary(summary))
local loaded = assert(Journal.new(ROOT, fs):load())
assert(loaded.job_id == "1700-abcd" and loaded.profile == "djb2:01234567" and loaded.finished == false)
assert(loaded.current == 2 and #loaded.platforms == 2 and loaded.platforms[2].folder == "SFC")
assert(loaded.platforms[2].done == 3 and loaded.platforms[2].total == 1915)
local sfile = ROOT .. "/current/job.txt"
local stext = fs.files[sfile]
fs.files[sfile] = stext:gsub("#end\n$", "")
local none, why = Journal.new(ROOT, fs):load()
assert(none == nil and why == "corrupt")
fs.files[sfile] = stext:gsub("finished=0", "finished=talvez")
assert(select(2, Journal.new(ROOT, fs):load()) == "corrupt")
fs.files[sfile] = stext

-- ---------------------------------------------------------------------------
-- 1.2 Ciclo de vida: previous/ por rename, legacy/ sem leitura, nada fora da raiz.
local lfs = MemoryFs.new()
lfs.files[ROOT .. "/scrape-job.0"] = string.rep("{", 1000)
lfs.files[ROOT .. "/scrape-job.1"] = string.rep("[", 1000)
lfs.files["/cat/SFC/box/a.png"] = "PNG"
lfs.files["/cache/snes/db.xml"] = "<db/>"
local lj = Journal.new(ROOT, lfs)
local s0, w0 = lj:load()
assert(s0 == nil and w0 == "legacy")
assert(lj:retire())
assert(lfs.files[ROOT .. "/legacy/scrape-job.0"] and lfs.files[ROOT .. "/legacy/scrape-job.1"])
assert(lfs.files[ROOT .. "/scrape-job.0"] == nil)
for p in pairs(lfs.reads) do assert(not p:find("scrape-job", 1, true), "journal v1 nunca é lido: " .. p) end
assert(lj:save_summary(summary) and lj:save_platform("SFC", {{name = "a.zip", phase = "pending", attempt = 0}}))
-- Novo job: current/ vira previous/; um segundo recomeço mantém só a última cópia.
assert(lj:retire())
assert(lfs.files[ROOT .. "/previous/job.txt"] and lfs.files[ROOT .. "/previous/p-SFC.tsv"])
assert(lfs.files[ROOT .. "/current/job.txt"] == nil)
assert(lj:save_summary({job_id = "2", profile = "p", finished = false, current = 0, platforms = {}}))
assert(lj:retire())
assert(lfs.files[ROOT .. "/previous/job.txt"]:find("job_id=2", 1, true))
assert(lfs.files[ROOT .. "/previous/p-SFC.tsv"] == nil, "cópia mais antiga descartada")
-- Cache e catálogo intactos; nada removido fora da raiz dos checkpoints.
assert(lfs.files["/cat/SFC/box/a.png"] == "PNG" and lfs.files["/cache/snes/db.xml"] == "<db/>")
for _, p in ipairs(lfs.removed) do assert(p:sub(1, #ROOT) == ROOT, "remoção fora da raiz: " .. p) end
for p in pairs(lfs.writes) do assert(p:sub(1, #ROOT) == ROOT, "gravação fora da raiz: " .. p) end

-- ---------------------------------------------------------------------------
-- 1.3 Microbenchmark: montar, gravar e ler um arquivo de plataforma cresce linear.
local clock = os.clock
local function bench(count)
    local list = {}
    for i = 1, count do
        -- Nomes realistas: o número no início evita o caso patológico de hash
        -- do LuaJIT 2.1.0-beta3 (ver tests/simplify_checkpoint_trace.md).
        list[i] = {name = string.format("%04d %s (USA) (Rev %d).zip", i, ({"Super", "Mega", "Final"})[i % 3 + 1], i % 4),
            size = 524288 + i, mtime = 1700000000 + i, phase = i % 2 == 0 and "consolidated" or "pending", attempt = 1,
            outputs = i % 2 == 0 and {box = {path = "/mnt/sdcard/ARTWORK/SFC/box/" .. i .. ".png", size = 40000 + i}} or nil}
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    local bfs = MemoryFs.new()
    local bj = Journal.new(ROOT, bfs)
    bj:retire()
    -- Melhor de 5 medições, cada uma com 5 ciclos (o relógio do Windows tem ~1 ms).
    local best = math.huge
    for _ = 1, 5 do
        collectgarbage("collect")
        local t0 = clock()
        for _ = 1, 5 do
            assert(bj:save_platform("SFC", list))
            assert(#assert(bj:load_platform("SFC")) == count)
        end
        local dt = (clock() - t0) / 5
        if dt < best then best = dt end
    end
    return best, #bfs.files[ROOT .. "/current/p-SFC.tsv"]
end
local t1k = bench(1000)
local t3k, bytes3k = bench(3000)
print(string.format("checkpoint bench: 1000 rows %.1f ms, 3000 rows %.1f ms (%d KB)", t1k * 1000, t3k * 1000, math.floor(bytes3k / 1024)))
-- Linear: o custo por linha em 3.000 fica a até 1,5x do custo por linha em 1.000
-- (folga para a resolução de ~1 ms do relógio; um custo quadrático daria ~3x).
assert(t3k / 3000 <= 1.5 * math.max(t1k, 0.001) / 1000, "custo cresce linearmente com as linhas")

print("Checkpoint storage tests passed")

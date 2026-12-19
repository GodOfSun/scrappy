local work = require("lib.consolidation_work")

local root = work.root("/mnt/sdcard/out/")
assert(root == "/mnt/sdcard/out/.scrappy-work", root)

-- Nomes de ROM iguais em plataformas diferentes e IDs que saneiam igual não
-- compartilham diretório; o mesmo task_id é determinístico (retry).
local a = work.task_dir(root, "7", "/tmp/scrappy include/a b.txt")
local b = work.task_dir(root, "7", "/tmp/scrappy include/a_b.txt")
local c = work.task_dir(root, "8", "/tmp/scrappy include/a b.txt")
assert(a ~= b, "Colliding sanitized names stay distinct")
assert(a ~= c, "Runs are isolated")
assert(a == work.task_dir(root, "7", "/tmp/scrappy include/a b.txt"))
assert(not a:find(" "), a)

-- Workloads concorrentes de plataformas distintas: diretórios disjuntos.
local seen = {}
for platform = 1, 3 do
    for rom = 1, 30 do
        local dir = work.task_dir(root, "1", string.format("/tmp/inc-%d-%d", platform, rom))
        assert(not seen[dir], "Unique work dir per task")
        seen[dir] = true
        assert(work.is_owned(root, dir))
    end
end

-- Metadados lidos só do próprio diretório (com e sem subpasta da plataforma).
local files = work.metadata_files(a, "PlayStation Portable", "psp")
assert(files[1] == a .. "/metadata.pegasus.txt" and files[2] == a .. "/psp/metadata.pegasus.txt")
assert(work.media_path(a) == a .. "/media")

-- Limpeza só dentro da raiz própria.
local commands = {}
local function exec(cmd) commands[#commands + 1] = cmd; return 0 end
assert(work.remove(root, a, exec) and #commands == 1 and commands[1]:find(a, 1, true))
assert(not work.remove(root, root, exec), "Never the root itself")
assert(not work.remove(root, "/mnt/sdcard/out/psp", exec))
assert(not work.remove(root, root .. "/../psp", exec))
assert(not work.remove(root, root .. "/x'; rm -rf /", exec))
assert(not work.remove("/mnt/sdcard/out", "/mnt/sdcard/out/psp", exec), "Root must be a work root")
assert(#commands == 1)

print("test_consolidation_work: OK")

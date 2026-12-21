-- Workspaces privados do motor por slot: strings de shell, política, ownership
-- e a guarda de execuções avulsas. O motor real é verificado no aparelho.
local Workspace = require("lib.engine_workspace")
local Outcome = require("lib.scrape_outcome")

local BASE = "/mnt/mmc/Scrappy dir/it's"          -- espaços e aspas
local ROOT = Workspace.root(BASE)
assert(ROOT == BASE .. "/engine-workspaces")

-- Identidades distintas por época e papel; nada colide.
local ids, count = {}, 0
for epoch = 1, 3 do
    for _, slot in ipairs({{"fetch"}, {"gen", 1}, {"gen", 2}, {"gen", 3}}) do
        local id = Workspace.slot_id(epoch, slot[1], slot[2])
        assert(not ids[id], "duplicate slot " .. id)
        ids[id], count = true, count + 1
    end
end
assert(count == 12)
local dir_a, dir_b = Workspace.slot_dir(BASE, Workspace.slot_id(1, "gen", 1)), Workspace.slot_dir(BASE, Workspace.slot_id(1, "gen", 2))
assert(dir_a ~= dir_b and Workspace.is_owned(BASE, dir_a))
-- Nomes estranhos são saneados; o caminho continua dentro da raiz.
assert(Workspace.is_owned(BASE, Workspace.slot_dir(BASE, "../../etc")))
assert(not Workspace.slot_dir(BASE, "../../etc"):find("%.%./"))

-- Ownership: só o que este módulo construiu.
assert(not Workspace.is_owned(BASE, ROOT) and not Workspace.is_owned(BASE, BASE .. "/data/cache"))
assert(not Workspace.is_owned(BASE, ROOT .. "/../cache") and not Workspace.is_owned(BASE, "/mnt/mmc/Roms"))
assert(not Workspace.is_owned(BASE, nil))

-- Política: isola quando processos podem se sobrepor; padrão não muda.
assert(Workspace.wanted(nil, false) == false and Workspace.wanted("auto", false) == false)
assert(Workspace.wanted(nil, true) == true and Workspace.wanted("auto", true) == true)
assert(Workspace.wanted("1", false) == true and Workspace.wanted("0", true) == false)

-- Montagem mínima: só arquivos estáticos do HOME real; nunca cache nem ROMs.
local setup = Workspace.setup_script(dir_a)
assert(setup:find("'" .. BASE:gsub("'", "'\\''"):gsub("%-", "%%-") , 1) or setup:find("it'\\''s", 1, true), "quoted path")
for _, needed in ipairs({"peas.json", "platforms_idmap.csv", "tgdb_*.json", "resources", "import"}) do
    assert(setup:find(needed, 1, true), "seed " .. needed)
end
for _, forbidden in ipairs({"cache", "Roms", "ROMS", "catalogue", "config.ini", "artwork.xml"}) do
    assert(not setup:find(forbidden, 1, true), "must not seed " .. forbidden)
end
assert(setup:find('SRC="$HOME/.skyscraper"', 1, true), "seed comes from the real static HOME")
assert(setup:find('[ "$ok" = 1 ]', 1, true), "any failed copy fails the setup")

-- Comando: HOME/XDG privados só para o filho, limpeza só depois dele.
local engine = "env QT_QPA_PLATFORM=offscreen NO_COLOR=1 ./Skyscraper -p psp -c '/app/config.ini' -d '/mnt/cache'"
local command = Outcome.command(engine, dir_a)
local q = "'" .. dir_a:gsub("'", "'\\''") .. "'"
assert(command:find("env HOME=" .. q .. " XDG_DATA_HOME=" .. q .. " " .. engine, 1, true), "private HOME/XDG invocation")
assert(command:find("-d '/mnt/cache'", 1, true) and command:find("-p psp", 1, true), "route and cache path kept")
local run_at, cleanup_at = command:find("nice -n 19 env", 1, true), command:find("rm -rf " .. q, 1, true)
assert(run_at and cleanup_at and cleanup_at > run_at, "cleanup follows the child")
assert(command:find("__SCRAPPY_CHILD_EXIT__=", 1, true) and command:find('exit "$rc"', 1, true))
-- Sem workspace o comando é o de sempre.
assert(Outcome.command(engine) == "nice -n 19 " .. engine .. " 2>&1; rc=$?; printf '\\n__SCRAPPY_CHILD_EXIT__=%s\\n' \"$rc\"; exit \"$rc\"")
assert(not pcall(Outcome.command, engine, "/mnt/mmc/Roms/x"), "a workspace outside the managed root is refused")

-- Falha ao montar: o motor não roda e a tarefa falha fechada (infraestrutura).
assert(command:find("else echo " .. Workspace.FAIL_MARKER .. "; rc=97", 1, true))
local result = Outcome.new("generate")
assert(Outcome.observe(result, Workspace.FAIL_MARKER, nil, nil, false, nil) == true)
assert(Outcome.observe(result, "__SCRAPPY_CHILD_EXIT__=97") == true)
local outcome, category, err = Outcome.finish(result, true, false)
assert(outcome == "failed" and category == "infrastructure" and err:find("workspace isolation", 1, true))

-- ------------------------------------------------------------ skyscraper.run
package.loaded.globals = true
package.loaded["lib.log"] = {write = function() end}
local pushed = {fetch = {}, generate = {}}
local function channel(list) return {push = function(_, v) list[#list + 1] = v end, clear = function() end} end
package.loaded["lib.backend.channels"] = {SKYSCRAPER_INPUT = channel(pushed.fetch),
    SKYSCRAPER_GEN_INPUT = channel(pushed.generate)}
package.loaded["lib.backend.channels"].fetch_inputs = {package.loaded["lib.backend.channels"].SKYSCRAPER_INPUT}
local config_values = {main = {cacheFolder = '"/mnt/mmc/cache"'}}
package.loaded["helpers.config"] = {skyscraper_config = {read = function(_, section, key)
    return config_values[section] and config_values[section][key] end}, user_config = {read = function() return nil end}}
package.loaded["helpers.utils"] = {strip_quotes = function(s) return (tostring(s or ""):gsub('^"(.*)"$', "%1")) end,
    normalize_platform = function(p) return p and tostring(p):lower() or p end,
    strip_ansi_colors = function(s) return s end, get_filename = function(s) return s end}
package.loaded.socket = {gettime = function() return 0 end}
package.loaded["lib.parser"] = {parse = function() end}
package.loaded["helpers.wifi"] = {is_connected = function() return true end}
love, WORK_DIR = {}, "/app"
local real_popen = io.popen
io.popen = function(command)   -- readlink -f: sem links; o caminho já é físico
    local path = command:match("readlink %-f %-%- '(.-)' 2>/dev/null")
    return {read = function() return path end, close = function() return true end}
end
local engine = require("lib.skyscraper")
engine.set_workspace_base("/app/data")

-- Execuções avulsas passam sem isolamento antes de qualquer lote.
engine.run(" -p psp", "in", "psp", "generate", "game")
assert(pushed.generate[1] and not pushed.generate[1].isolate)

-- Lote serial (padrão): sem isolamento, comportamento inalterado.
assert(engine.begin_bulk({mode = "consumer", overlap = false}, nil) == false)
engine.run(" -p psp", "in", "psp", "generate", "game", {run_id = "1", task_id = "t"})
assert(not pushed.generate[2].isolate)
-- Durante o lote, requisição sem run_id é barrada (ferramentas/prévia).
assert(engine.run(" -p psp", "in", "psp", "generate", "fake-rom") == false and #pushed.generate == 2)
engine.end_bulk()

-- Sobreposição habilitada: cada requisição do lote leva a raiz dos workspaces.
assert(engine.begin_bulk({mode = "consumer", overlap = true}, "auto") == true)
engine.run(" -p psp", "in", "psp", "generate", "game", {run_id = "1", task_id = "t"})
engine.run(" -p psp", "in", "psp", "update", "game", {run_id = "1", task_id = "u"})
assert(pushed.generate[3].isolate == "/app/data" and pushed.fetch[1].isolate == "/app/data")
-- Cache não explícito (chave global): não isola, o escalonador serializa.
config_values.main.cacheFolder = nil
engine.end_bulk()
assert(engine.begin_bulk({mode = "consumer", overlap = true}, "1") == true)
engine.run(" -p psp", "in", "psp", "generate", "game", {run_id = "1", task_id = "v"})
assert(not pushed.generate[4].isolate, "ambiguous cache stays on the shared HOME, serialized")
-- Classic com um único worker de geração: sem sobreposição, sem isolamento (auto).
engine.end_bulk()
assert(engine.begin_bulk({mode = "classic"}, "auto") == false)
engine.end_bulk()
assert(engine.begin_bulk({mode = "consumer", overlap = true}, "0") == false)
engine.end_bulk()
assert(not engine.bulk_active())
io.popen = real_popen

print("test_engine_workspace: OK")

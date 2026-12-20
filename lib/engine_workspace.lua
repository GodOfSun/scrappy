-- Área de trabalho privada do motor (Skyscraper) por slot de processo.
--
-- O motor grava arquivos auxiliares mutáveis no HOME (~/.skyscraper, por
-- exemplo artwork.xml) que o bloqueio por cache não cobre. Cada slot de
-- processo gerenciado (fetch, geração, Classic) recebe um HOME/XDG privado,
-- montado a partir do HOME estático real com o mínimo necessário. Caches
-- persistentes, ROMs e saídas continuam nos caminhos explícitos configurados:
-- nada disso é copiado nem duplicado.
--
-- Este módulo só monta strings de shell e decide caminhos (sem LÖVE): o
-- backend do slot executa `setup` antes e `cleanup` depois do processo, no
-- mesmo shell, então a remoção só acontece depois que o filho terminou.
local paths = require("lib.rom_paths")

local M = {}

M.DIR_NAME = "engine-workspaces"
M.FAIL_MARKER = "__SCRAPPY_WORKSPACE_FAILED__"

-- Arquivos pequenos copiados (o motor pode reescrevê-los) e diretórios
-- estáticos grandes ligados por link simbólico (somente leitura para o motor).
M.COPY_FILES = {"peas.json", "platforms_idmap.csv"}
M.COPY_GLOBS = {"tgdb_*.json"}
M.LINK_DIRS = {"resources", "import"}

local function safe(s)
    local name = tostring(s):gsub("[^%w%._%-]", "_"):gsub("%.%.+", "_")
    return name
end

-- <base>/engine-workspaces
function M.root(base)
    assert(type(base) == "string" and base:sub(1, 1) == "/", "Workspace base must be absolute")
    return base:gsub("/+$", "") .. "/" .. M.DIR_NAME
end

-- Identidade única por época de threads e papel: um slot nunca é reutilizado
-- por outro processo enquanto o anterior pode estar ativo.
function M.slot_id(epoch, role, index)
    return string.format("e%s-%s%s", safe(epoch), safe(role), index and tostring(index) or "")
end

function M.slot_dir(base, slot)
    return M.root(base) .. "/" .. safe(slot)
end

-- Só caminhos que este módulo construiu.
function M.is_owned(base, path)
    if type(path) ~= "string" or type(base) ~= "string" then return false end
    if path:find("%.%.") or path:find("[%z\n\r]") then return false end
    local root = M.root(base)
    return path:sub(1, #root + 1) == root .. "/" and #path > #root + 1
end

-- Política: "auto" isola quando processos do motor podem se sobrepor
-- (sobreposição do Consumer ou Classic com mais de um worker de geração);
-- "1" sempre; "0" nunca. concurrent: booleano.
function M.wanted(setting, concurrent)
    setting = tostring(setting or "auto"):lower()
    if setting == "1" or setting == "true" or setting == "on" then return true end
    if setting == "0" or setting == "false" or setting == "off" then return false end
    return concurrent == true
end

-- Script de montagem (sh). $HOME do chamador é o HOME estático real. Falha
-- em qualquer cópia/link ⇒ status diferente de zero (nada é executado).
function M.setup_script(dir)
    local q = paths.quote(dir)
    local parts = {"WS=" .. q, 'SRC="$HOME/.skyscraper"', "ok=1",
        'rm -rf "$WS" && mkdir -p "$WS/.skyscraper" || ok=0'}
    for _, name in ipairs(M.COPY_FILES) do
        parts[#parts + 1] = string.format('if [ -e "$SRC/%s" ]; then cp "$SRC/%s" "$WS/.skyscraper/%s" || ok=0; fi',
            name, name, name)
    end
    for _, glob in ipairs(M.COPY_GLOBS) do
        parts[#parts + 1] = string.format('for f in "$SRC"/%s; do if [ -e "$f" ]; then cp "$f" "$WS/.skyscraper/" || ok=0; fi; done',
            glob)
    end
    for _, name in ipairs(M.LINK_DIRS) do
        parts[#parts + 1] = string.format('if [ -e "$SRC/%s" ]; then ln -s "$SRC/%s" "$WS/.skyscraper/%s" || ok=0; fi',
            name, name, name)
    end
    parts[#parts + 1] = '[ "$ok" = 1 ]'
    return "{ " .. table.concat(parts, "; ") .. "; }"
end

function M.cleanup_script(dir)
    return "rm -rf " .. paths.quote(dir)
end

-- Variáveis de ambiente do processo (apenas locais ao processo).
function M.env(dir)
    local q = paths.quote(dir)
    return "HOME=" .. q .. " XDG_DATA_HOME=" .. q
end

-- Linha completa do shell: monta, executa o motor com HOME/XDG privados e só
-- depois do término do filho remove o workspace. Falha na montagem ⇒ o motor
-- não é executado e a marca de falha é emitida (a tarefa falha fechada).
-- finish: sufixo que imprime o status do filho (lib.scrape_outcome).
function M.command(command, dir, finish)
    return string.format("if %s; then nice -n 19 env %s %s 2>&1; rc=$?; else echo %s; rc=97; fi; %s; %s",
        M.setup_script(dir), M.env(dir), command, M.FAIL_MARKER, M.cleanup_script(dir), finish)
end

-- Remove tudo o que este módulo criou (só com o motor ocioso).
function M.remove_all(base, execute)
    execute = execute or os.execute
    local ok = execute("rm -rf " .. paths.quote(M.root(base)))
    return ok == true or ok == 0
end

return M

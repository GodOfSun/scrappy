-- Auxiliar da sonda de workspaces (executado pelo LuaJIT do aparelho):
-- imprime o comando de shell REAL do produto e a checagem de bloqueio por cache.
-- Variáveis: PROBE_ENGINE_CMD, PROBE_WS_BASE, PROBE_WS_SLOT, PROBE_CACHE_A, PROBE_CACHE_B.
package.path = "./?.lua;./?/init.lua;" .. package.path
package.loaded["globals"] = true
local Outcome = require("lib.scrape_outcome")
local Workspace = require("lib.engine_workspace")
local CacheLock = require("lib.cache_lock")

local engine = assert(os.getenv("PROBE_ENGINE_CMD"), "PROBE_ENGINE_CMD")
local base, slot = assert(os.getenv("PROBE_WS_BASE")), assert(os.getenv("PROBE_WS_SLOT"))
io.write("CMD_PLAIN:", Outcome.command(engine), "\n")
io.write("CMD_ISOLATED:", Outcome.command(engine, Workspace.slot_dir(base, slot)), "\n")
io.write("WS_DIR:", Workspace.slot_dir(base, slot), "\n")

-- Mesmo cache é recusado; caches distintos coexistem (a decisão real do escalonador).
local key_a = CacheLock.resolve({platform = "a", cache = assert(os.getenv("PROBE_CACHE_A"))})
local key_b = CacheLock.resolve({platform = "b", cache = assert(os.getenv("PROBE_CACHE_B"))})
local locks = CacheLock.new()
local first, second = {}, {}
local same_rejected = locks:acquire(key_a, first) and not locks:acquire(key_a, second)
local distinct_ok = locks:acquire(key_b, second)
io.write("LOCKS:same_rejected=", tostring(same_rejected), " distinct_ok=", tostring(distinct_ok),
    " key_a=", key_a, " key_b=", key_b, "\n")

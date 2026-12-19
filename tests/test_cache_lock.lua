-- Identidade de cache por invocação e exclusão por cache (sem processos reais).
local CacheLock = require("lib.cache_lock")

local function config(values)
    return {read = function(_, section, key) return values[section] and values[section][key] end}
end
-- Simula `readlink -f`: só caminhos existentes resolvem; /mnt/sdcard é link para /mnt/mmc.
local existing = {["/"] = "/", ["/mnt"] = "/mnt", ["/mnt/mmc"] = "/mnt/mmc", ["/mnt/sdcard"] = "/mnt/mmc",
    ["/mnt/mmc/cache"] = "/mnt/mmc/cache", ["/mnt/mmc/cache/psp"] = "/mnt/mmc/cache/psp",
    ["/mnt/mmc/linked"] = "/mnt/mmc/cache/psp"}
local function realpath(path) return existing[path] end
local function resolve(platform, values, extra)
    local opts = {platform = platform, use_config = true, config = config(values), realpath = realpath}
    for k, v in pairs(extra or {}) do opts[k] = v end
    return CacheLock.resolve(opts)
end
local main_cfg = {main = {cacheFolder = '"/mnt/mmc/cache"'}}

-- Chaves idênticas: mesma pasta por rótulo, caixa, barra final, link simbólico ou -d.
local psp = resolve("psp", main_cfg)
assert(psp == "/mnt/mmc/cache/psp", "deve resolver a pasta real da plataforma: " .. tostring(psp))
assert(resolve("PSP", {main = {cacheFolder = '"/mnt/sdcard//cache/"'}}) == psp,
    "deve tratar alias de caminho e de caixa como o mesmo cache")
assert(resolve("pcengine_", main_cfg) == resolve("pcengine", main_cfg),
    "deve tratar rótulos de plataforma que compartilham pasta como o mesmo cache")
assert(resolve("pcengine_", main_cfg) == "/mnt/mmc/cache/pcengine",
    "deve resolver pasta ainda inexistente pelo ancestral real")
assert(resolve("neogeo", {}, {cache = "/mnt/mmc/linked"}) == psp,
    "deve tratar -d apontando por link para a mesma pasta como o mesmo cache")
assert(resolve("x", {}, {cache = "/mnt/mmc/cache/./neogeo/../psp"}) == psp, "deve normalizar . e ..")

-- Chaves distintas.
assert(resolve("neogeo", main_cfg) == "/mnt/mmc/cache/neogeo" and resolve("neogeo", main_cfg) ~= psp,
    "deve separar caches de plataformas diferentes")

-- Chaves ambíguas: serialização global em vez de palpite.
local G = CacheLock.GLOBAL
assert(resolve("psp", {}) == G, "deve usar chave global sem cacheFolder configurado")
assert(resolve("psp", {main = {cacheFolder = '""'}}) == G, "deve usar chave global com cacheFolder vazio")
assert(resolve("psp", {main = {cacheFolder = "data/cache"}}) == G, "deve usar chave global com caminho relativo")
assert(resolve("psp", {main = {cacheFolder = '"/mnt/mmc/cache"'}, psp = {cacheFolder = '"/x"'}}) == G,
    "deve usar chave global com cacheFolder por plataforma")
assert(resolve("psp", main_cfg, {use_config = false}) == G, "deve usar chave global sem config nem -d")
assert(resolve(nil, main_cfg) == G, "deve usar chave global sem plataforma")
assert(resolve("psp", main_cfg, {realpath = function() return nil end}) == G,
    "deve usar chave global quando nenhum caminho pode ser resolvido")
print("Cache identity tests passed")

-- Exclusão: fetch+generate e generate+generate no mesmo cache esperam o detentor.
local locks = CacheLock.new()
local fetch, gen1, gen2 = {}, {}, {}
assert(locks:acquire(psp, fetch), "deve adquirir cache livre")
assert(not locks:acquire(psp, gen1), "geração deve esperar o fetch no mesmo cache")
assert(locks:acquire("/mnt/mmc/cache/neogeo", gen1), "cache distinto não deve ser bloqueado")
assert(not locks:acquire("/mnt/mmc/cache/neogeo", gen2), "geração deve esperar outra geração no mesmo cache")
assert(not locks:acquire(G, gen2), "chave global deve esperar qualquer detentor")
assert(not locks:release(psp, gen1), "só o detentor libera o cache")
assert(locks:release(psp, fetch))
assert(locks:acquire(psp, gen2), "cache liberado após término confirmado deve ser reutilizável")
assert(locks:release(psp, gen2) and locks:release("/mnt/mmc/cache/neogeo", gen1))
assert(locks:acquire(G, fetch) and not locks:acquire(psp, gen1), "chave global deve excluir qualquer cache")
assert(locks:release(G, fetch))

-- Cancelamento: a posse persiste até o término do filho ser confirmado.
assert(locks:acquire(psp, gen1))
assert(not locks:acquire(psp, gen2), "novo acesso deve esperar o cancelamento")
locks:settle(true)
assert(locks:acquire(psp, gen2), "término confirmado deve liberar o cache")
assert(not locks:suspended())

-- Término incerto: o cache fica suspenso, inclusive para o antigo detentor.
locks:settle(false)
assert(locks:suspended(), "término incerto deve suspender o cache")
assert(not locks:release(psp, gen2), "detentor não libera cache suspenso")
assert(not locks:acquire(psp, gen1), "cache suspenso não pode ser reutilizado")
assert(not locks:acquire(G, gen1), "chave global também espera cache suspenso")
assert(locks:acquire("/mnt/mmc/cache/neogeo", gen1), "suspensão afeta só o cache envolvido")
locks:settle(true)
assert(not locks:suspended() and locks:acquire(psp, fetch), "confirmação posterior encerra a suspensão")
print("Cache lock tests passed")

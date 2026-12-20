-- Índice de cache fatiado: mesmo resultado com ou sem pausas, e consulta
-- pontual igual ao índice completo.
local CacheIndex = require("lib.cache_index")

local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end
local function same_set(a, b)
    if (a == nil) ~= (b == nil) then return false end
    if not a then return true end
    for k, v in pairs(a) do if b[k] ~= v then return false end end
    for k, v in pairs(b) do if a[k] ~= v then return false end end
    return true
end

local quick = table.concat({
    '<?xml version="1.0"?>',
    '<quickids>',
    '  <quickid filepath="/roms/SNES/Mario &amp; Luigi.sfc" timestamp="1" id="abc"/>\r',
    '  <quickid filepath="/roms/SNES/Zelda.sfc" timestamp="1" id="z1"/>',
    '',
    '  <quickid filepath="/roms/SNES/Zelda.sfc" timestamp="2" id="z2"/>',   -- a última vence
    '  <quickid filepath="relative/Kirby.sfc" timestamp="1" id="k"/>',      -- não é caminho exato
    '  <quickid filepath="/roms/SNES/NoRes.sfc" timestamp="1" id="nores"/>',
    '  <quickid filepath="/roms/SNES/&#77;etroid.sfc" timestamp="1" id="m"/>',
    '</quickids>'}, "\n")
local db = table.concat({
    '<resources>',
    '  <resource id="abc" type="title" source="ss">x</resource>',
    '  <resource id="abc" type="cover" source="ss">x</resource>',
    '  <resource id="z1" type="title" source="ss">x</resource>',
    '  <resource id="z2" type="video" source="ss">x</resource>',
    '  <resource id="k" type="title" source="ss">x</resource>',
    '  <resource id="m" type="title" source="ss">x</resource>',
    '</resources>'}, "\n")

local quick_ids, exact = CacheIndex.parse(quick, db)
assert(same_set(exact["/roms/SNES/Mario & Luigi.sfc"], {title = true, cover = true}), "entidades decodificadas")
assert(same_set(exact["/roms/SNES/Zelda.sfc"], {video = true}), "última ocorrência vence")
assert(exact["relative/Kirby.sfc"] == nil and quick_ids["relative/kirby.sfc"].title, "só caminho absoluto é exato")
assert(same_set(exact["/roms/SNES/NoRes.sfc"], {}), "sem recursos -> tabela vazia")
assert(exact["/roms/SNES/Metroid.sfc"].title, "entidade numérica")
assert(quick_ids["mario & luigi.sfc"].cover and quick_ids["/roms/snes/zelda.sfc"].video, "chaves em minúsculas")

for source, res in pairs(exact) do
    assert(same_set(CacheIndex.lookup(quick, db, source), res), "lookup = parse para " .. source)
end
assert(CacheIndex.lookup(quick, db, "/roms/SNES/Missing.sfc") == nil)
assert(CacheIndex.lookup(quick, db, "relative/Kirby.sfc") == nil)

-- Coleção grande: o parse fatiado (com pausas) dá exatamente o mesmo índice.
local q, d = {"<quickids>"}, {"<resources>"}
for i = 1, 15000 do
    q[#q + 1] = string.format('<quickid filepath="/roms/PS/Game %05d.chd" timestamp="1" id="id%d"/>', i, i)
    if i % 3 ~= 0 then d[#d + 1] = string.format('<resource id="id%d" type="title" source="ss">t</resource>', i) end
    if i % 5 == 0 then d[#d + 1] = string.format('<resource id="id%d" type="video" source="ss">v</resource>', i) end
end
q, d = table.concat(q, "\n"), table.concat(d, "\n")
local ticks = 0
local q1, e1 = CacheIndex.parse(q, d)
local q2, e2 = CacheIndex.parse(q, d, function() ticks = ticks + 1 end)
assert(ticks > 50, "parse grande cede a vez várias vezes: " .. ticks)
assert(count(e1) == 15000 and count(e2) == 15000 and count(q1) == count(q2))
for k, v in pairs(e1) do assert(same_set(v, e2[k]), k) end
for k, v in pairs(q1) do assert(same_set(v, q2[k]), k) end
assert(same_set(CacheIndex.lookup(q, d, "/roms/PS/Game 00010.chd"), {title = true, video = true}))
assert(same_set(CacheIndex.lookup(q, d, "/roms/PS/Game 00003.chd"), {}))

print("test_cache_index: OK")

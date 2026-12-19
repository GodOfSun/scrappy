local publish = require("lib.catalogue_publish")

local PNG = "\137PNG\r\n\26\n" .. string.rep("x", 32)
local OLD = "\137PNG\r\n\26\n" .. "old-valid-artwork"

-- Sistema de arquivos em memória com falhas injetáveis.
local function memfs(files)
    local fs = {files = files or {}, dirs = {}, full_after = nil, fail_rename = false, renames = 0}
    function fs.read(p) return fs.files[p] end
    function fs.exists(p) return fs.files[p] ~= nil or fs.dirs[p] == true end
    function fs.mkdir(p) fs.dirs[p] = true; return true end
    function fs.remove(p) fs.files[p] = nil; return true end
    function fs.write(p, data)
        if fs.full_after then
            -- Cartão cheio: grava só parte e reporta erro.
            fs.files[p] = data:sub(1, fs.full_after)
            return false, "No space left on device"
        end
        fs.files[p] = data
        return true
    end
    function fs.rename(a, b)
        fs.renames = fs.renames + 1
        if fs.fail_rename then return nil, "interrupted" end
        if not fs.files[a] then return nil, "no source" end
        fs.files[b], fs.files[a] = fs.files[a], nil
        return true
    end
    return fs
end

local function temps(fs)
    local n = 0
    for p in pairs(fs.files) do if publish.is_temp(p) then n = n + 1 end end
    return n
end

-- Política obrigatória x opcional.
local pol = publish.policy({box = true, preview = false, splash = true}, {videos = true})
assert(#pol.required == 2 and pol.required[1] == "box" and pol.required[2] == "splash")
local optional = table.concat(pol.optional, ",")
assert(optional == "text,grid,video", optional)

-- Cópia bem-sucedida e verificada.
local fs = memfs({["/gen/box.png"] = PNG})
local r = publish.publish_file("/gen/box.png", "/cat/box/Game.png", fs)
assert(r.ok and fs.files["/cat/box/Game.png"] == PNG and temps(fs) == 0)
assert(fs.dirs["/cat/box"], "Parent directory created")

-- Imagem obrigatória ausente: ROM não consolidada, destino anterior intacto.
fs = memfs({["/cat/box/Game.png"] = OLD})
local rom = publish.publish_rom({
    {kind = "box", required = true, src = "/gen/missing.png", dest = "/cat/box/Game.png"},
}, fs)
assert(rom.status == "failed" and rom.reason:find("box: missing", 1, true), rom.reason)
assert(fs.files["/cat/box/Game.png"] == OLD)

-- Opcional ausente com obrigatórias verificadas: consolidada, sem falsa falha.
fs = memfs({["/gen/box.png"] = PNG})
rom = publish.publish_rom({
    {kind = "box", required = true, src = "/gen/box.png", dest = "/cat/box/Game.png"},
    {kind = "video", required = false, absent = true, dest = "/cat/preview/Game.mp4"},
    {kind = "text", required = false, data = "Desc\nGenre: X", dest = "/cat/text/Game.txt"},
}, fs)
assert(rom.status == "consolidated" and #rom.optional_missing == 1 and rom.optional_missing[1] == "video")
assert(fs.files["/cat/text/Game.txt"] == "Desc\nGenre: X")

-- Fonte que não é PNG nunca substitui uma arte válida.
fs = memfs({["/gen/box.png"] = "truncated", ["/cat/box/Game.png"] = OLD})
r = publish.publish_file("/gen/box.png", "/cat/box/Game.png", fs)
assert(not r.ok and fs.files["/cat/box/Game.png"] == OLD and temps(fs) == 0)

-- Disco cheio: temporário parcial é removido, arquivo anterior preservado.
fs = memfs({["/gen/box.png"] = PNG, ["/cat/box/Game.png"] = OLD})
fs.full_after = 10
r = publish.publish_file("/gen/box.png", "/cat/box/Game.png", fs)
assert(not r.ok and r.reason:find("write-failed", 1, true), r.reason)
assert(fs.files["/cat/box/Game.png"] == OLD and temps(fs) == 0)

-- Interrupção na troca (rename falha): anterior intacto, sem temporários.
fs = memfs({["/gen/box.png"] = PNG, ["/cat/box/Game.png"] = OLD})
fs.fail_rename = true
r = publish.publish_file("/gen/box.png", "/cat/box/Game.png", fs)
assert(not r.ok and fs.files["/cat/box/Game.png"] == OLD and temps(fs) == 0)

-- Nova tentativa após liberar espaço: substitui por completo, idempotente.
fs.fail_rename = false
r = publish.publish_file("/gen/box.png", "/cat/box/Game.png", fs)
assert(r.ok and fs.files["/cat/box/Game.png"] == PNG and temps(fs) == 0)
r = publish.publish_file("/gen/box.png", "/cat/box/Game.png", fs)
local count = 0
for _ in pairs(fs.files) do count = count + 1 end
assert(r.ok and count == 2, "Retry adds no duplicate or unrelated files")

-- Rename que não substitui o destino: troca via backup, sem perder o anterior.
fs = memfs({["/gen/box.png"] = PNG, ["/cat/box/Game.png"] = OLD})
local plain = fs.rename
fs.rename = function(a, b)
    if fs.files[b] then return nil, "exists" end
    return plain(a, b)
end
r = publish.publish_file("/gen/box.png", "/cat/box/Game.png", fs)
assert(r.ok and fs.files["/cat/box/Game.png"] == PNG and temps(fs) == 0)

-- Sistema de arquivos real (aparelho/Linux): troca atômica por rename.
if package.config:sub(1, 1) == "/" then
    local dir = os.tmpname()
    os.remove(dir)
    os.execute("mkdir -p '" .. dir .. "/box'")
    local dest = dir .. "/box/Real Game.png"
    local f = assert(io.open(dest, "wb")); f:write(OLD); f:close()
    r = publish.publish_bytes(PNG, dest)
    assert(r.ok and publish.default_fs.read(dest) == PNG, tostring(r.reason))
    r = publish.publish_bytes("not a png", dest)
    assert(not r.ok and publish.default_fs.read(dest) == PNG)
    os.execute("rm -rf '" .. dir .. "'")
end

print("test_catalogue_publish: OK")

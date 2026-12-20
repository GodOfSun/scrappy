-- Sistema de arquivos em memória para os testes de checkpoint: diretórios
-- implícitos, rename de diretório inteiro e contagem de leituras/gravações.
local M = {}

function M.new()
    local fs = {files = {}, dirs = {}, reads = {}, writes = {}, removed = {}}
    local files, dirs = fs.files, fs.dirs

    local function under(path, dir) return path:sub(1, #dir + 1) == dir .. "/" end

    function fs.read(p)
        fs.reads[p] = (fs.reads[p] or 0) + 1
        return files[p]
    end
    function fs.write(p, b)
        if fs.fail_write and fs.fail_write(p, b) then return false, "simulated write failure" end
        fs.writes[p] = (fs.writes[p] or 0) + 1
        files[p] = fs.mangle and fs.mangle(p, b) or b
        return true
    end
    function fs.exists(p) return files[p] ~= nil or dirs[p] == true end
    function fs.mkdir(p) dirs[p] = true; return true end
    function fs.sync() return true end
    function fs.info(p) local b = files[p]; return b and {size = #b} or nil end
    function fs.remove(p)
        fs.removed[#fs.removed + 1] = p
        if files[p] then files[p] = nil; return true end
        if dirs[p] then dirs[p] = nil; return true end
        return nil, "not found"
    end
    function fs.rename(a, b)
        if fs.fail_rename and fs.fail_rename(a, b) then return false, "simulated rename failure" end
        if files[a] then files[b], files[a] = files[a], nil; return true end
        if not dirs[a] then return false, "not found" end
        local moved = {}
        for p, data in pairs(files) do if under(p, a) then moved[b .. p:sub(#a + 1)] = data; files[p] = nil end end
        for p, data in pairs(moved) do files[p] = data end
        dirs[a], dirs[b] = nil, true
        return true
    end
    function fs.list(dir)
        local names, seen = {}, {}
        for p in pairs(files) do
            if under(p, dir) then
                local name = p:sub(#dir + 2):match("^[^/]+")
                if not seen[name] then seen[name] = true; names[#names + 1] = name end
            end
        end
        table.sort(names)
        return names
    end
    function fs.count_writes(pattern)
        local n = 0
        for p, c in pairs(fs.writes) do if p:find(pattern) then n = n + c end end
        return n
    end
    function fs.reset_counts() fs.reads, fs.writes = {}, {} end
    return fs
end

return M

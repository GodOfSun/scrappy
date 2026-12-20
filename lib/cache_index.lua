-- Índice do cache do Skyscraper (quickid.xml + db.xml) de uma plataforma.
--
-- Mesma semântica de artwork.process_cached_by_platform (que passou a usar
-- este módulo), mas o parse pode ser fatiado: `tick` é chamado a cada
-- TICK_LINES linhas e pode ceder a vez (coroutine.yield) sem que o resultado
-- mude. Módulo puro: não lê arquivos nem altera estado global.
local M = {}

M.TICK_LINES = 256

local ENTITIES = {amp = "&", quot = "\"", apos = "'", lt = "<", gt = ">"}

function M.xml_decode(s)
    if not s then return s end
    s = s:gsub("&(%a+);", function(entity)
        return ENTITIES[entity] or ("&" .. entity .. ";")
    end)
    s = s:gsub("&#(%d+);", function(n)
        local status, char = pcall(string.char, tonumber(n))
        return status and char or ("&#" .. n .. ";")
    end)
    s = s:gsub("&#x(%x+);", function(h)
        local status, char = pcall(string.char, tonumber(h, 16))
        return status and char or ("&#x" .. h .. ";")
    end)
    return s
end
local xml_decode = M.xml_decode

-- Igual a utils.split(text, "\n"): remove \r e ignora linhas vazias.
local function each_line(text, tick, fn)
    local s = tostring(text):gsub("\r", "")
    local n = 0
    for line in s:gmatch("[^\n]+") do
        fn(line)
        n = n + 1
        if tick and n % M.TICK_LINES == 0 then tick() end
    end
end

-- Devolve quick_id_entries (chaves em minúsculas: caminho e nome) e
-- exact_entries (caminho absoluto exato), ambos -> {tipo_de_recurso = true}.
function M.parse(quickid, db, tick)
    local quick_id_entries, exact_entries, cached_games = {}, {}, {}
    each_line(quickid, tick, function(line)
        if line:find("<quickid%s") then
            local filepath = line:match('filepath="([^"]+)"')
            if filepath then
                local filename = filepath:match("([^/]+)$")
                local id = line:match('id="([^"]+)"')
                if id then
                    id = xml_decode(id)
                    local exact = xml_decode(filepath)
                    if exact:sub(1, 1) == "/" then exact_entries[exact] = id end
                    quick_id_entries[exact:lower()] = id
                    if filename then quick_id_entries[xml_decode(filename):lower()] = id end
                end
            end
        end
    end)
    each_line(db, tick, function(line)
        if line:find("<resource%s") then
            local id = line:match('id="([^"]+)"')
            local res_type = line:match('type="([^"]+)"')
            if id and res_type then
                id = xml_decode(id)
                res_type = xml_decode(res_type)
                local resources = cached_games[id]
                if not resources then resources = {}; cached_games[id] = resources end
                resources[res_type] = true
            end
        end
    end)
    local n = 0
    for key, id in pairs(quick_id_entries) do
        quick_id_entries[key] = cached_games[id] or {}
        n = n + 1
        if tick and n % M.TICK_LINES == 0 then tick() end
    end
    for source, id in pairs(exact_entries) do exact_entries[source] = cached_games[id] or {} end
    return quick_id_entries, exact_entries
end

-- Consulta pontual de uma única fonte (verificação pós-fetch do Consumer):
-- mesmo resultado que parse(...)[2][source], sem montar o índice inteiro.
-- Devolve nil quando a fonte não está no cache.
function M.lookup(quickid, db, source)
    if type(source) ~= "string" or source:sub(1, 1) ~= "/" then return nil end
    local wanted
    each_line(quickid, nil, function(line)
        if line:find("<quickid%s") then
            local filepath = line:match('filepath="([^"]+)"')
            local id = filepath and line:match('id="([^"]+)"')
            -- A última ocorrência vence, como na tabela do parse completo.
            if id and xml_decode(filepath) == source then wanted = xml_decode(id) end
        end
    end)
    if not wanted then return nil end
    local resources = {}
    each_line(db, nil, function(line)
        if line:find("<resource%s") then
            local id = line:match('id="([^"]+)"')
            if id and xml_decode(id) == wanted then
                local res_type = line:match('type="([^"]+)"')
                if res_type then resources[xml_decode(res_type)] = true end
            end
        end
    end)
    return resources
end

return M

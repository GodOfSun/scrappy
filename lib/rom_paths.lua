-- Keep filesystem identity separate from display names and shell syntax.
local paths = {}

function paths.source(directory, filename)
    assert(type(directory) == "string" and directory:sub(1, 1) == "/", "Expected absolute ROM directory")
    assert(type(filename) == "string" and filename ~= "", "Expected literal ROM filename")
    local normalized = directory:gsub("/+", "/"):gsub("/$", "")
    return normalized .. "/" .. filename
end

function paths.quote(value)
    assert(type(value) == "string" and not value:find("\0", 1, true), "Invalid shell argument")
    return "'" .. value:gsub("'", "'\\''") .. "'"
end

-- A relative filename beginning with '-' might be parsed as an option.
-- An absolute path disambiguates it; all other names retain their literal form.
function paths.positional(directory, filename)
    if filename:sub(1, 1) == "-" then filename = paths.source(directory, filename) end
    return paths.quote(filename)
end

function paths.is_path_rejection(line)
    local lower = line:lower()
    return lower:find("cannot access file", 1, true) ~= nil or
        lower:find("does neither exist", 1, true) ~= nil or
        lower:find("not found in(side) the input directory", 1, true) ~= nil or
        lower:find("doesn't exist or can't be accessed", 1, true) ~= nil
end

function paths.describe_rejection(source, diagnostic)
    return "ROM path rejected by Skyscraper: " .. source .. " | " .. diagnostic
end

-- os.tmpname reserves a unique file on the POSIX target. Ownership is transferred
-- to the caller, which must remove it once its corresponding task finishes.
function paths.create_include(filenames)
    for _, filename in ipairs(filenames) do
        if filename:find("[\r\n%z]") then
            return nil, "Unsupported include-list filename: " .. filename
        end
    end
    local name = os.tmpname()
    local file, err = io.open(name, "wb")
    if not file then os.remove(name); return nil, err end
    for _, filename in ipairs(filenames) do
        local ok, write_err = file:write(filename, "\n")
        if not ok then file:close(); os.remove(name); return nil, write_err end
    end
    local ok, close_err = file:close()
    if not ok then os.remove(name); return nil, close_err end
    return name
end

return paths

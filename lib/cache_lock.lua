-- Actual platform-cache identity for engine invocations, and the exclusive
-- ownership protocol for Scrappy-launched Skyscraper processes. It does not
-- coordinate with Skyscraper instances started outside Scrappy.
local utils = require("helpers.utils")
local paths = require("lib.rom_paths")

local M = {}
-- Conservative key used whenever the actual cache cannot be established.
-- It conflicts with every other key, which serializes all engine access.
M.GLOBAL = "*"

local function normalize(path)
    if type(path) ~= "string" or path:sub(1, 1) ~= "/" then return nil end
    local parts = {}
    for part in path:gmatch("[^/]+") do
        if part == ".." then
            parts[#parts] = nil
        elseif part ~= "." then
            parts[#parts + 1] = part
        end
    end
    return "/" .. table.concat(parts, "/")
end

-- Resolve symlinks of the longest existing ancestor; components that do not
-- exist yet (a platform cache before its first fetch) are appended literally.
local function physical(path, realpath)
    local suffix = ""
    while true do
        local resolved = normalize(realpath(path))
        if resolved then return normalize(resolved .. suffix) end
        if path == "/" then return nil end
        local parent, leaf = path:match("^(.*)/([^/]+)$")
        suffix = "/" .. leaf .. suffix
        path = parent ~= "" and parent or "/"
    end
end

local function readlink(path)
    local handle = io.popen("readlink -f -- " .. paths.quote(path) .. " 2>/dev/null")
    if not handle then return nil end
    local out = handle:read("*l")
    handle:close()
    return out ~= "" and out or nil
end

-- opts mirrors the cache-relevant arguments of one invocation:
-- platform (-p), cache (-d), use_config (-c <config> vs -c /dev/null),
-- config (reader with read(section, key)), realpath (optional, for tests).
function M.resolve(opts)
    local realpath = opts.realpath or readlink
    local platform = utils.normalize_platform(opts.platform)
    local folder
    if opts.cache then
        folder = normalize(utils.strip_quotes(opts.cache))
    elseif opts.use_config and opts.config and type(platform) == "string" and platform ~= "" then
        -- A per-platform cacheFolder has engine-specific semantics; do not guess.
        if opts.config:read(platform, "cacheFolder") then return M.GLOBAL end
        local base = normalize(utils.strip_quotes(opts.config:read("main", "cacheFolder")))
        folder = base and normalize(base .. "/" .. platform)
    end
    -- The engine default lives under $HOME, which Scrappy does not control.
    return folder and physical(folder, realpath) or M.GLOBAL
end

-- Ownership is taken before launch and returned only after the owning child
-- is known to have exited (its terminal event follows process close).
local Locks = {}
Locks.__index = Locks

function M.new()
    return setmetatable({holders = {}, suspended_keys = {}}, Locks)
end

local function blocked(self, key)
    return self.holders[key] ~= nil or self.suspended_keys[key]
end

function Locks:acquire(key, owner)
    assert(key and owner, "Cache lock needs a key and an owner")
    if blocked(self, key) or (key ~= M.GLOBAL and blocked(self, M.GLOBAL)) then return false end
    if key == M.GLOBAL and (next(self.holders) or next(self.suspended_keys)) then return false end
    self.holders[key] = owner
    return true
end

function Locks:release(key, owner)
    if self.suspended_keys[key] or self.holders[key] ~= owner then return false end
    self.holders[key] = nil
    return true
end

-- After a cancellation: confirmed termination frees every held or suspended
-- cache; otherwise every held cache stays unusable until a later confirmation.
function Locks:settle(confirmed)
    if confirmed then
        self.holders, self.suspended_keys = {}, {}
    else
        for key in pairs(self.holders) do self.suspended_keys[key] = true end
    end
end

function Locks:suspended()
    return next(self.suspended_keys) ~= nil
end

return M

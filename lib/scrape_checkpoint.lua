-- Versioned journal. Two alternating slots retain the preceding valid generation.
-- Only explicitly selected fields are serialized: never serialize engine requests,
-- configuration tables, provider credentials or arbitrary error messages.
local json = require("lib.json")
local publication = require("lib.catalogue_publish")
local Journal = {}
Journal.__index = Journal

local phases = {pending=true, fetching=true, ["cache-ready"]=true, generating=true, consolidated=true, failed=true}
local function integer(n) return type(n) == "number" and n >= 0 and n < math.huge and n == math.floor(n) end
local function string_value(s) return type(s) == "string" and #s > 0 end
local function attributes(a)
    if type(a) ~= "table" or not integer(a.size) or not integer(a.modtime) then return nil end
    return {size=a.size, modtime=a.modtime}
end

local function clean_row(row)
    if type(row) ~= "table" or not string_value(row.platform) or not string_value(row.cache)
        or not phases[row.phase] or not integer(row.attempt) then return nil end
    local clean = {platform=row.platform, cache=row.cache, phase=row.phase, attempt=row.attempt,
        source=attributes(row.source)}
    if row.source and not clean.source then return nil end
    if row.outputs then
        if type(row.outputs) ~= "table" then return nil end
        clean.outputs = {}
        for kind, ref in pairs(row.outputs) do
            if type(kind) ~= "string" or type(ref) ~= "table" or not string_value(ref.path)
                or not string_value(ref.digest) or not integer(ref.size) then return nil end
            clean.outputs[kind] = {path=ref.path, digest=ref.digest, size=ref.size}
        end
    end
    if row.phase == "consolidated" and (not clean.outputs or not next(clean.outputs)) then return nil end
    return clean
end

local function clean_job(data)
    if type(data) ~= "table" or data.version ~= 1 or not integer(data.generation)
        or not string_value(data.job_id) or not string_value(data.profile)
        or type(data.rows) ~= "table" or type(data.finished) ~= "boolean" then return nil end
    local clean = {version=1, generation=data.generation, job_id=data.job_id,
        profile=data.profile, rows={}, finished=data.finished}
    for source, row in pairs(data.rows) do
        if not string_value(source) then return nil end
        clean.rows[source] = clean_row(row)
        if not clean.rows[source] then return nil end
    end
    return clean
end

local function decode(bytes)
    if not bytes then return nil end
    local ok, parsed = pcall(json.decode, bytes)
    return ok and clean_job(parsed) or nil
end

-- ffi.cdef rejects redeclarations, and a journal is opened on every run:
-- declare once per Lua state.
local ffi_ready
local function linux_ffi()
    if ffi_ready == nil then
        local ok, ffi = pcall(require, "ffi")
        ffi_ready = ok and ffi.os == "Linux"
            and pcall(ffi.cdef, [[int open(const char *pathname, int flags, ...); int fsync(int fd); int close(int fd);]])
            and ffi or false
    end
    return ffi_ready or nil
end

function Journal.new(path, fs)
    if not fs then
        fs = setmetatable({}, {__index=publication.default_fs})
        -- Linux/muOS: flush the file and its containing directory, not just
        -- Lua's stdio buffers. sync also works on filesystems without fsync
        -- support for directories.
        local ffi = linux_ffi()
        if ffi then
            fs.sync = function(file)
                local function flush(p)
                    local fd = ffi.C.open(p, 0)
                    if fd < 0 then return false end
                    local success = ffi.C.fsync(fd) == 0
                    ffi.C.close(fd)
                    return success
                end
                if flush(file) and flush(file:match("^(.+)/[^/]+$") or ".") then return true end
                local result = os.execute("sync")
                return result == 0 or result == true
            end
        end
    end
    return setmetatable({path=path, fs=fs, generation=0}, Journal)
end

function Journal:load()
    local best, invalid
    for slot=0,1 do
        local bytes = self.fs.read(self.path .. "." .. slot)
        local data = decode(bytes)
        if bytes and not data then invalid = true end
        if data and (not best or data.generation > best.generation) then best = data end
    end
    self.generation = best and best.generation or 0
    self.loaded = true
    return best, invalid and "corrupt" or nil
end

function Journal:save(job)
    local data = clean_job(job)
    if not data then return false, "invalid journal" end
    data.generation = self.generation + 1
    local dest = self.path .. "." .. (data.generation % 2)
    local tmp = dest .. ".tmp"
    local bytes = json.encode(data)
    local ok, err = self.fs.write(tmp, bytes)
    if not ok or self.fs.read(tmp) ~= bytes then return false, err or "incomplete checkpoint write" end
    -- Preserve corrupted slots for diagnosis before replacing them. Never load
    -- temporary files as a valid generation.
    local previous = self.fs.read(dest)
    if previous and not decode(previous) then
        local diagnostic = dest .. ".corrupt-" .. os.time() .. "-" .. data.generation
        local preserved = self.fs.write(diagnostic, previous)
        if not preserved then return false, "cannot preserve corrupt checkpoint" end
    end
    if self.fs.sync and not self.fs.sync(tmp) then return false, "checkpoint sync failed" end
    local renamed, why = self.fs.rename(tmp, dest)
    if not renamed then return false, why or "checkpoint replace failed" end
    if self.fs.sync and not self.fs.sync(dest) then return false, "checkpoint sync failed" end
    self.generation, job.generation = data.generation, data.generation
    return true
end

function Journal.fresh(job_id, profile)
    return {version=1, generation=0, job_id=job_id, profile=profile, rows={}, finished=false}
end

return Journal

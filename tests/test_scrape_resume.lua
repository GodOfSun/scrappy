local Journal = require("lib.scrape_checkpoint")
local Resume = require("lib.scrape_resume")

local function memory_fs()
    local files, removed = {}, {}
    return {
        files = files, removed = removed,
        read = function(p) return files[p] end,
        write = function(p, b) files[p] = b; return true end,
        rename = function(a, b) files[b], files[a] = files[a], nil; return true end,
        remove = function(p) removed[#removed + 1] = p; files[p] = nil; return true end,
        sync = function() return true end,
    }
end

local now = 1000
local function clock() return now end
local PNG = "\137PNG\r\n\26\n" .. string.rep("x", 64)
local ROM_A, ROM_B, ROM_C = "/roms/nes/a.zip", "/roms/nes/b.zip", "/roms/nes/c.zip"
local ATTR = {size = 100, modtime = 50}
local profile = Resume.fingerprint({template = "box2d", outputs = {box = true}, catalogue = "/cat"})

local function open(fs, opts)
    local journal = Journal.new("ckpt/job", fs)
    local loaded, warning = journal:load()
    local decision = Resume.decide(loaded, warning, (opts and opts.profile) or profile, opts)
    return journal, decision
end

-- Fingerprint is order-independent and sensitive to output settings.
assert(Resume.fingerprint({b = 1, a = {y = true, x = true}}) == Resume.fingerprint({a = {x = true, y = true}, b = 1}))
assert(Resume.fingerprint({outputs = {box = true}}) ~= Resume.fingerprint({outputs = {box = true, splash = true}}))

-- ---------------------------------------------------------------------------
-- 1.2 Interruption before and after verification.
local fs = memory_fs()
local journal, decision = open(fs)
assert(decision.action == "fresh")
local job = assert(Resume.start(journal, decision, profile, nil, {clock = clock, fs = fs}))
assert(job:plan(ROM_A, "nes", "/cache/nes", ATTR) == "pending")
assert(job:plan(ROM_B, "nes", "/cache/nes", ATTR) == "pending")
assert(job:flush()) -- nothing verified and interval not elapsed: no write
assert(fs.files["ckpt/job.1"] == nil)
job:phase(ROM_A, "fetching")
assert(job:cache_ready(ROM_A))
assert(job:flush())
job:phase(ROM_A, "generating")
assert(job:flush())
-- Power loss while generating (before verification): durable state is cache-ready.
local j2, d2 = open(fs)
assert(d2.action == "resume" and d2.previous.rows[ROM_A].phase == "cache-ready")
assert(d2.previous.rows[ROM_B].phase == "pending")
-- Publication verified and flushed, then power loss: durable state is consolidated.
fs.files["/cat/box/a.png"] = PNG
assert(not job:consolidated(ROM_A, {box = {ok = true, path = "/cat/box/missing.png"}}),
    "a reference that cannot be read back is never recorded")
assert(job:consolidated(ROM_A, {box = {ok = true, path = "/cat/box/a.png"}, text = {ok = false, path = "/cat/text/a.txt"}}))
-- Interrupted before the flush: nothing claims consolidation yet.
local _, d3 = open(fs)
assert(d3.previous.rows[ROM_A].phase == "cache-ready")
assert(job:flush())
local _, d4 = open(fs)
local row = d4.previous.rows[ROM_A]
assert(row.phase == "consolidated" and row.outputs.box.size == #PNG and row.outputs.text == nil)
-- Unverified progress is coalesced until the interval elapses.
job:phase(ROM_B, "generating")
assert(job:flush())
assert(open(fs) and select(2, open(fs)).previous.rows[ROM_B].phase == "pending")
now = now + 31
assert(job:flush())
assert(select(2, open(fs)).previous.rows[ROM_B].phase == "generating")
-- No credentials or arbitrary fields reach storage.
for _, bytes in pairs(fs.files) do assert(not bytes:find("password", 1, true)) end

-- ---------------------------------------------------------------------------
-- 2.2 One active owner; abnormal stop leaves the job resumable.
local _, busy = open(fs)
local second, why = Resume.start(Journal.new("ckpt/job", fs), busy, profile, nil, {fs = fs})
assert(not second and why:find("not loaded"))
local loaded_twin = Journal.new("ckpt/job", fs); loaded_twin:load()
second, why = Resume.start(loaded_twin, busy, profile, nil, {fs = fs})
assert(not second and why:find("owned"))
assert(Resume.owner("ckpt/job") == job)
assert(job:close(false))
assert(Resume.owner("ckpt/job") == nil)

-- ---------------------------------------------------------------------------
-- 2.1 Reconciliation against current evidence.
fs.files["/cat/box/c.png"] = PNG
local j5, d5 = open(fs)
assert(d5.action == "resume")
local resumed = assert(Resume.start(j5, d5, profile, nil, {clock = clock, fs = fs}))
-- Unchanged verified output: skipped, nothing regenerated.
assert(resumed:plan(ROM_A, "nes", "/cache/nes", ATTR) == "skip")
-- In-flight phase at the stop is pending again, attempt history kept.
assert(resumed:plan(ROM_B, "nes", "/cache/nes", ATTR) == "pending")
assert(resumed.data.rows[ROM_B].attempt == 1)
-- New ROM in the folder is plain pending work.
assert(resumed:plan(ROM_C, "nes", "/cache/nes", ATTR) == "pending")
assert(resumed:consolidated(ROM_C, {box = {ok = true, path = "/cat/box/c.png"}}))
assert(resumed:close(false))
-- Missing final image: eligible for repair.
fs.files["/cat/box/a.png"] = nil
local j6, d6 = open(fs)
local r6 = assert(Resume.start(j6, d6, profile, nil, {fs = fs}))
assert(r6:plan(ROM_A, "nes", "/cache/nes", ATTR) == "repair")
assert(r6.data.rows[ROM_A].phase == "pending")
-- Image replaced by different bytes of the same size: also repair.
fs.files["/cat/box/c.png"] = "\137PNG\r\n\26\n" .. string.rep("y", 64)
assert(r6:plan(ROM_C, "nes", "/cache/nes", ATTR) == "repair")
assert(r6:close(false))
-- Changed ROM (size/modtime): restarts as new work, outputs forgotten.
fs.files["/cat/box/a.png"] = PNG
local j7, d7 = open(fs)
local r7 = assert(Resume.start(j7, d7, profile, nil, {fs = fs}))
assert(Resume.classify({phase = "consolidated", source = ATTR, outputs = {box = {path = "/cat/box/a.png", size = #PNG, digest = Resume.digest(PNG)}}},
    {size = 101, modtime = 50}, fs.read) == "changed")
assert(r7:plan(ROM_A, "nes", "/cache/nes", {size = 100, modtime = 51}) == "changed")
assert(r7.data.rows[ROM_A].outputs == nil)
-- Unknown source attributes (e.g. folder ROMs) are never skipped.
assert(Resume.classify({phase = "consolidated", outputs = {}}, nil, fs.read) == "repair")
assert(r7:close(false))

-- Changed output profile: incompatible job needs an explicit decision.
local catalogue_before = {}
for p, b in pairs(fs.files) do if p:sub(1, 5) == "/cat/" then catalogue_before[p] = b end end
local other = Resume.fingerprint({template = "box2d", outputs = {box = true, splash = true}, catalogue = "/cat"})
local j8, d8 = open(fs, {profile = other})
assert(d8.action == "decision")
local refused, reason = Resume.start(j8, d8, other, nil, {fs = fs})
assert(not refused and reason:find("decision"))
assert(not Resume.start(j8, d8, other, "cancel", {fs = fs}))
-- Explicit restart: fresh job, prior journal kept for diagnosis, catalogue untouched.
local fresh = assert(Resume.start(j8, d8, other, "restart", {fs = fs}))
assert(fresh.action == "restart" and not fresh.resumed)
assert(fresh.data.job_id ~= d8.previous.job_id)
assert(fs.files["ckpt/job.previous"]:find(d8.previous.job_id, 1, true))
assert(fresh:plan(ROM_A, "nes", "/cache/nes", ATTR) == "pending")
assert(fresh:close(true))
for p, b in pairs(catalogue_before) do assert(fs.files[p] == b, p) end
assert(#fs.removed == 0)
-- A finished job does not resume; resume disabled behaves as a fresh start.
local _, d9 = open(fs, {profile = other})
assert(d9.action == "fresh")
assert(Resume.decide({finished = false, profile = profile}, nil, profile, {resume = false}).action == "fresh")

-- ---------------------------------------------------------------------------
-- Corrupt checkpoint: previous generation or evidence-only reconcile.
local cfs = memory_fs()
local cj, cd = open(cfs)
local cjob = assert(Resume.start(cj, cd, profile, nil, {fs = cfs}))
cjob:plan(ROM_A, "nes", "/cache/nes", ATTR)
assert(cjob:cache_ready(ROM_A) and cjob:flush())   -- generation 1 -> slot 1
cjob:phase(ROM_A, "generating")
assert(cjob:close(false))                          -- generation 2 -> slot 0
cfs.files["ckpt/job.0"] = cfs.files["ckpt/job.0"]:sub(1, 20)
local _, cd2 = open(cfs)
assert(cd2.action == "resume" and cd2.reason and cd2.previous.rows[ROM_A].phase == "cache-ready")
cfs.files["ckpt/job.1"] = "garbage"
local cj3, cd3 = open(cfs)
assert(cd3.action == "reconcile")
local rj = assert(Resume.start(cj3, cd3, profile, nil, {fs = cfs}))
assert(not rj.resumed and rj:plan(ROM_A, "nes", "/cache/nes", ATTR) == "pending")
assert(rj:close(false))
local preserved = 0
for p in pairs(cfs.files) do if p:find(".corrupt-", 1, true) then preserved = preserved + 1 end end
assert(preserved >= 1, "corrupt journal kept for diagnosis")

print("Checkpoint resume tests passed")

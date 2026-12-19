local Journal = require("lib.scrape_checkpoint")
local json = require("lib.json")
local files = {}
local fs = {
    read=function(p) return files[p] end,
    write=function(p, b) files[p]=b; return true end,
    rename=function(a,b) files[b],files[a]=files[a],nil; return true end,
    sync=function() return true end
}
local journal = Journal.new("job", fs)
assert(journal:load() == nil)
local job = Journal.fresh("job1", "profile1")
job.password = "secret"
job.rows["/rom/a.zip"] = {platform="nes", cache="cache/nes", phase="pending", attempt=0,
    source={size=123, modtime=45}, credentials="secret"}
assert(journal:save(job))
assert(not files["job.1"]:find("secret", 1, true))
job.rows["/rom/a.zip"].phase = "cache-ready"
assert(journal:save(job))
assert(Journal.new("job", fs):load().rows["/rom/a.zip"].phase == "cache-ready")
-- Interrupted write never replaces the last published generation.
local write=fs.write
fs.write=function(p,b) files[p]=b:sub(1,8); return false end
job.rows["/rom/a.zip"].phase = "generating"
assert(not journal:save(job))
assert(Journal.new("job",fs):load().rows["/rom/a.zip"].phase == "cache-ready")
-- Truncated write reported as success is detected by read-back.
fs.write=function(p,b) files[p]=b:sub(1,#b-3); return true end
assert(not journal:save(job))
assert(Journal.new("job",fs):load().rows["/rom/a.zip"].phase == "cache-ready")
fs.write=write
-- Corrupt latest slot: use preceding valid slot, not the temp.
files["job.0"] = '{"version":1'
local recovery = Journal.new("job",fs)
local prior, warning = recovery:load()
assert(warning == "corrupt" and prior.rows["/rom/a.zip"].phase == "pending")
assert(recovery:save(prior))
local preserved=false
for p,b in pairs(files) do if p:find(".corrupt-",1,true) then preserved=b == '{"version":1' end end
assert(preserved)
-- Parseable but unverified completion is also invalid.
local malformed=json.decode(files["job.0"])
malformed.rows["/rom/a.zip"].phase="consolidated"
files["job.0"]=json.encode(malformed)
assert(Journal.new("job",fs):load().rows["/rom/a.zip"].phase == "pending")
print("Checkpoint storage tests passed")

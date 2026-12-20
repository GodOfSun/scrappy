#!/usr/bin/env python3
"""Offline publication and recovery checks against actual provider probe PNGs."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from parallel_cache_probe import find_app, inspect_cache, read_ini, unquote

LUA = r'''
local P = require("lib.catalogue_publish")
local J = require("lib.scrape_checkpoint")
local R = require("lib.scrape_resume")
local json = require("lib.json")
package.loaded.globals = true
package.loaded["lib.log"] = {write=function() end}
package.loaded["lib.backend.channels"] = {}
package.loaded["helpers.config"] = {skyscraper_config={}}
package.loaded["helpers.utils"] = {}
local engine = require("lib.skyscraper")
local fs = P.default_fs
local inputs = json.decode(assert(fs.read("inputs.json")))
local published = {}
local function publish(row)
    local result = P.publish_rom({{kind="box",src=row.png,dest=row.dest,required=true}})
    assert(result.status=="consolidated", result.reason)
    assert(fs.read(row.png)==fs.read(row.dest), "publication differs from generated PNG")
    return result.outputs
end
for _,row in ipairs(inputs.rows) do publish(row); published[#published+1]=row.dest end
assert(#published==36)
local a,b=inputs.recovery[1],inputs.recovery[2]
local function profile(provider)
    engine.module=provider
    return R.fingerprint({template="Cover 2D", outputs={box=true},catalogue=inputs.root,
        provider_routes=engine.provider_profile()})
end
local current,changed=profile("igdb"),profile("thegamesdb")
assert(current~=changed)
local function open(profile_value)
    local j=J.new("scrape-job")
    local old,w=j:load()
    assert(not w)
    return j,R.decide(old,w,profile_value,{resume=true})
end
local j0,d0=open(current)
assert(d0.action=="fresh")
local first=assert(R.start(j0,d0,current,nil))
assert(first:plan(a.rom,"psp",a.cache,a.attrs)=="pending")
assert(first:plan(b.rom,"psp",b.cache,b.attrs)=="pending")
assert(first:consolidated(a.rom,{box={ok=true,path=a.dest}}))
assert(first:close(false))
local original=assert(fs.read(a.dest))
local j1,d1=open(current)
assert(R.prompt(d1).kind=="resume")
local resumed=assert(R.start(j1,d1,current,"resume"))
assert(resumed:plan(a.rom,"psp",a.cache,a.attrs)=="skip")
assert(resumed:plan(b.rom,"psp",b.cache,b.attrs)=="pending")
assert(resumed:close(false))
local legacy=R.fingerprint({template="Cover 2D",outputs={box=true},catalogue=inputs.root})
assert(legacy~=current)
assert(R.decide({profile=legacy,finished=false},nil,current).action=="decision")
local j2,d2=open(changed)
assert(R.prompt(d2).kind=="incompatible")
assert(not R.start(j2,d2,changed,"resume"))
assert(not R.start(j2,d2,changed,"cancel"))
assert(fs.read(a.dest)==original)
local replan=assert(R.start(j2,d2,changed,"restart"))
assert(replan:plan(a.rom,"psp",a.cache,a.attrs)=="pending")
assert(replan:plan(b.rom,"psp",b.cache,b.attrs)=="pending")
assert(replan:close(false))
assert(fs.read(a.dest)==original, "replanning destroyed valid image")
local j3,d3=open(changed)
assert(d3.action=="resume")
local result={consolidated=#published,same_provider_skip=true,pending_rom_preserved=true,
    changed_provider_blocks_resume=true,legacy_requires_replan=true,cancel_preserves_artwork=true,
    explicit_replan_preserves_artwork=true,changed_profile_persisted=true}
assert(fs.write("lua-result.json",json.encode(result)))
'''


def snapshot(paths):
    return {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}


def main():
    if len(sys.argv) != 4:
        raise SystemExit('Usage: provider_recovery_probe.py IGDB_RUN TGDB_RUN SCREENSCRAPER_RUN')
    runs = [Path(s).resolve() for s in sys.argv[1:]]
    root = runs[0].parent
    if any(p.parent != root for p in runs):
        raise SystemExit('All runs must share the isolated provider test root')
    output = Path(tempfile.mkdtemp(prefix='recovery-', dir=root))
    print('Recovery probe output:', output, flush=True)
    rows, roms, caches = [], set(), set()
    for provider, run in zip(('igdb','thegamesdb','screenscraper'),runs):
        report = json.loads((run/'report.json').read_text())
        assert report['passed'] and report['effective']==provider
        for mode, result in sorted(report['modes'].items()):
            cache = run / mode / 'cache' / 'psp'
            caches.add(cache)
            for scenario, case in sorted(result['scenarios'].items()):
                for index, rom in enumerate(case['rows'],1):
                    files = list((run/mode/scenario/str(index)/'media').rglob('*.png'))
                    assert len(files)==1 and rom['outcome']=='success'
                    source = Path(rom['source_path'])
                    roms.add(source)
                    stat = source.stat()
                    dest = output/'catalogue'/provider/mode/scenario/f'{index}.png'
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    rows.append(dict(provider=provider,mode=mode,scenario=scenario,index=index,
                        rom=str(source),attrs=dict(size=stat.st_size,modtime=int(stat.st_mtime)),
                        cache=str(cache),png=str(files[0]),dest=str(dest)))
    selected = [r for r in rows if r['provider']=='igdb' and r['mode']=='classic' and r['scenario']=='cold']
    assert len(rows)==36 and len(selected)==2
    app = find_app(None)
    cfg = read_ini(app/'skyscraper_config.ini')
    live = Path(unquote(cfg.get('main','cacheFolder',fallback='data/cache')))
    live = (app/live).resolve() if not live.is_absolute() else live.resolve()
    caches.add(live/'psp')
    before_cache = {str(p):inspect_cache(p) for p in caches}
    before_roms = {str(p):(p.stat().st_size,p.stat().st_mtime_ns) for p in roms}
    originals = [Path(r['png']) for r in rows]
    before_pngs = snapshot(originals)
    (output/'inputs.json').write_text(json.dumps(dict(root=str(output),rows=rows,recovery=selected)))
    (output/'recovery.lua').write_text(LUA)
    repo = Path(__file__).resolve().parent.parent
    env = dict(os.environ,LUA_PATH=str(repo/'?.lua')+';'+str(repo/'?/init.lua')+';;')
    runner = [sys.executable,str(repo/'scripts/run_lua_tests.py'),'--lua-lib',str(app/'bin/libs.aarch64/libluajit-5.1.so.2'),'recovery.lua']
    rc = subprocess.call(runner,cwd=output,env=env)
    result = json.loads((output/'lua-result.json').read_text()) if rc==0 else {}
    result.update(returncode=rc,source_cache_unchanged=before_cache=={str(p):inspect_cache(p) for p in caches},
        source_roms_unchanged=before_roms=={str(p):(p.stat().st_size,p.stat().st_mtime_ns) for p in roms},
        generated_pngs_unchanged=before_pngs==snapshot(originals))
    result['passed'] = rc==0 and result.get('consolidated')==36 and all(v is True for k,v in result.items() if k not in ('returncode','consolidated'))
    (output/'report.json').write_text(json.dumps(result,indent=2))
    print(json.dumps(result,indent=2),flush=True)
    return 0 if result['passed'] else 1


if __name__=='__main__':
    sys.exit(main())

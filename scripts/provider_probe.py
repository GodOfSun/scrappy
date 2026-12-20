#!/usr/bin/env python3
"""Small, isolated on-device provider comparison. Run with Scrappy closed."""
import argparse
import json
import os
from pathlib import Path
import shlex
import signal
import subprocess
import sys
import tempfile

from parallel_cache_probe import (find_app, inspect_cache, private_environment,
                                  read_ini, select_fetch_roms, unquote)

LUA = r'''
package.loaded.globals = true
SKYSCRAPER_ERRORS = {"No such file or directory", "No files to process in cache",
    "Cannot continue!", "ScreenScraper APIv2 returned invalid / empty Json."}
package.loaded["lib.log"] = {write=function() end}
package.loaded["lib.metadata"] = {}
package.loaded["helpers.config"] = {user_config={}, skyscraper_config={}}
package.loaded["helpers.muos"] = {}
package.loaded["lib.pprint"] = function() end
package.loaded["helpers.utils"] = {normalize_platform=function(s) return s:lower() end,
    split=function(s) local r={}; for l in s:gmatch("[^\n]+") do r[#r+1]=l end; return r end,
    table_length=function(t) local n=0; for _ in pairs(t) do n=n+1 end; return n end}
nativefs = {read=function(p) local f=io.open(p,"rb"); if f then local s=f:read("*a"); f:close(); return s end end,
    getInfo=function() return true end}
local A = require("helpers.artwork")
local O, P, L = require("lib.scrape_outcome"), require("lib.scrape_pipeline"), require("lib.scrape_ledger")
local parser, paths, json = require("lib.parser"), require("lib.rom_paths"), require("lib.json")
local mode, platform = os.getenv("MODE"), os.getenv("PLATFORM")
local romroot, provider = os.getenv("ROMROOT"), os.getenv("PROVIDER")
local function resources(e)
    local all = A.process_cached_by_platform(platform, os.getenv("CACHE_ROOT")) or {}
    return all[e.source_path] or {}
end
local results = {}
for _, scenario in ipairs({"cold", "warm", "offline"}) do
    local ledger, entries = L.new(scenario), {}
    local pipe = mode == "pipeline" and P.new(2, 1) or nil
    local rows, requests = {}, 0
    for i=1,2 do
        local name = os.getenv("ROM_" .. i)
        local e={filename=name, index=i, source_path=paths.source(romroot,name)}
        entries[i]=e; ledger:add(e)
        local hit=resources(e).title==true
        if scenario=="offline" and not hit then e.outcome="skipped" end
        if pipe then pipe:add(e, platform, hit) end
        rows[i]={source_path=e.source_path, initial_cache=hit, media={}}
    end
    if pipe then pipe:seal() end
    local blocked = false
    local function dispatch(phase,e)
        assert(scenario~="offline" or phase~="fetch", "offline network request")
        local id=phase .. e.index
        local envkey=phase=="fetch" and "FETCH_" .. e.index or "GEN_" .. scenario .. "_" .. e.index
        local request={run_id=scenario, task_id=id, source_path=e.source_path, filename=e.filename,
            rom_path=romroot, provider=phase=="fetch" and provider or nil, command=assert(os.getenv(envkey))}
        ledger:register(e,phase,id)
        local r=O.execute(request,phase,parser,function(s) return s end,function() end,function() return false end)
        local ev=O.event(request,phase,r.outcome,r.category,r.error,r.title)
        if phase=="fetch" then
            requests=requests+1
            if ev.success and not resources(e).title then ev.outcome,ev.success,ev.category="failed",false,"rom" end
        end
        if pipe then assert(pipe:accept_terminal(ledger,ev,function(entry) return resources(entry).title==true end))
        else assert(ledger:accept(ev)) end
        -- No arbitrary provider output, command, token or error text persisted.
        rows[e.index][phase]={outcome=ev.outcome,category=ev.category,provider=ev.provider}
        if ev.category=="infrastructure" or ev.category=="rate_limit" or ev.category=="transient" then blocked=true end
    end
    if pipe then
        while not pipe:finished() and not blocked do local phase,e=pipe:next(); assert(phase and e); dispatch(phase,e) end
    else
        if scenario~="offline" then for _,e in ipairs(entries) do if not resources(e).title and not blocked then dispatch("fetch",e) end end end
        for _,e in ipairs(entries) do if not e.outcome and not blocked and resources(e).title then dispatch("generate",e) end end
    end
    for i,e in ipairs(entries) do
        for k in pairs(resources(e)) do rows[i].media[#rows[i].media+1]=k end
        table.sort(rows[i].media)
        rows[i].outcome=e.outcome or "pending"
    end
    results[scenario]={rows=rows,requests=requests,blocked=blocked}
    if blocked then break end
end
local f=assert(io.open("results.json","wb")); f:write(json.encode(results)); f:close()
'''


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--provider', required=True, choices=['screenscraper', 'igdb', 'thegamesdb'])
    p.add_argument('--platform', required=True)
    p.add_argument('--rom-dir', required=True)
    p.add_argument('--rom', action='append', default=[], help='Exact filename; specify twice or omit for automatic selection')
    p.add_argument('--app-dir')
    p.add_argument('--output-root', default='/mnt/sdcard/scrappy-provider-tests')
    p.add_argument('--timeout', type=int, default=300)
    a = p.parse_args()
    if not a.platform.isalnum() or a.timeout < 1:
        p.error('Invalid platform or timeout')
    app, root = find_app(a.app_dir), Path(a.rom_dir).resolve()
    cfg = read_ini(app / 'skyscraper_config.ini')
    live = Path(unquote(cfg.get('main', 'cacheFolder', fallback='data/cache')))
    live = (app / live).resolve() if not live.is_absolute() else live.resolve()
    provider = 'thegamesdb' if a.platform.lower() == 'ports' and a.provider != 'igdb' else a.provider
    creds = unquote(cfg.get(provider, 'userCreds', fallback=''))
    if not creds or creds.upper() in {'USER:PASS', 'YOUR_API_KEY'}:
        p.error('Effective provider credentials are not configured; no online request made')
    roms = [root / name for name in a.rom] if a.rom else select_fetch_roms(app, a.platform, root, 2)
    if len(roms) != 2 or len(set(roms)) != 2 or any(not x.is_file() or x.parent != root or x.is_symlink() for x in roms):
        p.error('Select two distinct files directly inside the ROM directory')
    dest = Path(a.output_root).resolve()
    if any(dest == x or x in dest.parents or dest in x.parents for x in (app, live, root)):
        p.error('Probe output must be separate from installation, ROMs, and live cache')
    dest.mkdir(parents=True, exist_ok=True)
    run = Path(tempfile.mkdtemp(prefix=provider+'-', dir=dest))
    print('Probe output:', run, flush=True)
    source = live / a.platform
    before = inspect_cache(source)
    rom_attrs = [(r.stat().st_size, r.stat().st_mtime_ns) for r in roms]
    repo = Path(__file__).resolve().parent.parent
    report = {'selected': a.provider, 'effective': provider, 'credential_configured': True, 'modes': {}}
    for mode in ('classic', 'pipeline'):
        work = run / mode
        cache = work / 'cache' / a.platform
        cache.mkdir(parents=True)
        (work / 'probe.lua').write_text(LUA, encoding='utf-8')
        with tempfile.TemporaryDirectory(prefix='scrappy-provider-config-') as td:
            config, env = private_environment(app, cfg, provider, Path(td))
            env.update(MODE=mode, PROVIDER=provider, PLATFORM=a.platform, ROMROOT=str(root), CACHE_ROOT=str(cache.parent),
                       LUA_PATH=str(repo / '?.lua') + ';' + str(repo / '?/init.lua') + ';;')
            base = [str(app / 'bin/Skyscraper.aarch64'), '-p', a.platform, '-c', str(config), '-i', str(root), '-d', str(cache), '-f', 'pegasus']
            for i, rom in enumerate(roms, 1):
                env[f'ROM_{i}'] = rom.name
                env[f'FETCH_{i}'] = shlex.join(base + ['-s', provider, '--verbosity', '1', '--stderr', '--flags', 'unattend,onlymissing', rom.name])
                for scenario in ('cold', 'warm', 'offline'):
                    out = work / scenario / str(i)
                    media = out / 'media'
                    media.mkdir(parents=True)
                    env[f'GEN_{scenario}_{i}'] = shlex.join(base + ['-g', str(out), '-o', str(media), '-a', str(app / 'templates/Cover 2D.xml'), '-t', '1', '--flags', 'unattend', '--refresh', rom.name])
            runner = [sys.executable, str(repo / 'scripts/run_lua_tests.py'), '--lua-lib', str(app / 'bin/libs.aarch64/libluajit-5.1.so.2'), 'probe.lua']
            # Engine stdout/stderr are consumed by Lua's outcome parser. Keep
            # the Lua runner's own diagnostics visible for probe failures.
            child = subprocess.Popen(runner, cwd=work, env=env, start_new_session=True, stdout=subprocess.DEVNULL)
            try:
                rc = child.wait(timeout=a.timeout)
            except subprocess.TimeoutExpired:
                os.killpg(child.pid, signal.SIGKILL); child.wait(); rc = 124
        result = work / 'results.json'
        scenarios = json.loads(result.read_text()) if result.exists() else {}
        for scenario, data in scenarios.items():
            for i, row in enumerate(data['rows'], 1):
                row['png_count'] = len(list((work / scenario / str(i) / 'media').rglob('*.png')))
        report['modes'][mode] = {'returncode': rc, 'scenarios': scenarios}
        if rc or any(v['blocked'] for v in scenarios.values()):
            break  # Do not repeat failing/unauthorized requests in another mode.
    report['source_cache_unchanged'] = before == inspect_cache(source)
    report['source_roms_unchanged'] = rom_attrs == [(r.stat().st_size, r.stat().st_mtime_ns) for r in roms]
    modes = report['modes']
    def signature(m):
        return {s: [(r['source_path'], r['outcome'], r['png_count'] > 0) for r in d['rows']] for s,d in m['scenarios'].items()}
    report['passed'] = (len(modes) == 2 and all(m['returncode'] == 0 and set(m['scenarios']) == {'cold','warm','offline'} and
        all(r['outcome'] == 'success' and r['png_count'] > 0 for d in m['scenarios'].values() for r in d['rows']) and
        m['scenarios']['warm']['requests'] == 0 and m['scenarios']['offline']['requests'] == 0 for m in modes.values()) and
        signature(modes['classic']) == signature(modes['pipeline']) and report['source_cache_unchanged'] and report['source_roms_unchanged'])
    (run / 'report.json').write_text(json.dumps(report, indent=2), encoding='utf-8')
    print(json.dumps(report, indent=2), flush=True)
    return 0 if report['passed'] else 1


if __name__ == '__main__':
    sys.exit(main())

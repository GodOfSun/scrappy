#!/usr/bin/env python3
"""Isolated PSP/NEOGEO cache-lock probe: serial vs. overlap scheduling.

The real scheduler (lib/scrape_pipeline.lua + lib/cache_lock.lua, run by the
installed LuaJIT) decides every launch; this script only starts the real
Skyscraper processes it admits and reports their terminations back. Each mode
uses its own copies of both platform caches, private HOME/configuration and
output folders. Never touches the live caches, ROMs or catalogue.
"""
import argparse
import json
import os
import pathlib
import shlex
import signal
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import xml.etree.ElementTree as ET

from parallel_cache_probe import (find_app, inspect_cache, private_environment, read_ini, select_fetch_roms,
                                  select_roms, summarized, unquote)

# Line protocol over stdin/stdout: "next" -> "<phase> <item>" | "none";
# "complete <phase> <item> <outcome> <0|1>" -> "true" | "false"; "finished".
DRIVER = r'''
package.loaded["globals"] = true
local Pipeline = require("lib.scrape_pipeline")
local CacheLock = require("lib.cache_lock")
local function env(name) return (assert(os.getenv(name), name)) end
local function say(...) io.write(...); io.write("\n"); io.flush() end
local pipeline = Pipeline.new(tonumber(env("PROBE_CAPACITY")), tonumber(env("PROBE_TARGET")),
    CacheLock.new(), env("PROBE_OVERLAP") == "1")
for i = 1, tonumber(env("PROBE_ITEMS")) do
    local key = CacheLock.resolve({platform = env("PROBE_PLATFORM_" .. i), cache = env("PROBE_CACHE_" .. i)})
    say("key ", i, " ", key)
    pipeline:add({source_path = tostring(i)}, key, env("PROBE_CACHED_" .. i) == "1")
end
local alias = CacheLock.resolve({platform = "alias", cache = env("PROBE_ALIAS")})
say("alias ", alias)
pipeline:seal()
say("ready")
for line in io.lines() do
    local words = {}
    for word in line:gmatch("%S+") do words[#words + 1] = word end
    if words[1] == "next" then
        local phase, entry = pipeline:next()
        say(phase and (phase .. " " .. entry.source_path) or "none")
    elseif words[1] == "complete" then
        say(tostring(pipeline:complete(words[2], words[3], words[4], words[5] == "1")))
    elseif words[1] == "finished" then
        say(tostring(pipeline:finished()))
    else
        break
    end
end
'''


def cached_title(cache, rom):
    """Persisted cache check equivalent to the scene's verify_pipeline_cache."""
    try:
        titles = {e.get('id') for e in ET.parse(cache / 'db.xml').iter('resource') if e.get('type') == 'title'}
        return any(e.get('id') in titles and pathlib.Path(e.get('filepath', '')).name == rom.name
                   for e in ET.parse(cache / 'quickid.xml').iter('quickid'))
    except (OSError, ET.ParseError):
        return False


def tree_state(root):
    state = {}
    for path in root.rglob('*'):
        if path.is_file():
            st = path.stat()
            state[str(path.relative_to(root))] = (st.st_size, st.st_mtime_ns)
    return state


def overlaps(processes):
    found = []
    for i, first in enumerate(processes):
        for other in processes[i + 1:]:
            seconds = min(first['end'], other['end']) - max(first['start'], other['start'])
            if seconds > 0:
                found.append(dict(first=first['label'], second=other['label'], seconds=round(seconds, 3),
                                  same_cache=first['cache_key'] == other['cache_key']))
    return found


class Driver:
    def __init__(self, command, cwd, env):
        self.proc = subprocess.Popen(command, cwd=cwd, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     text=True, bufsize=1)
        self.keys, self.alias = {}, None
        while True:
            line = self.read()
            if line == 'ready':
                break
            words = line.split(' ', 2)
            if words[0] == 'key':
                self.keys[int(words[1])] = words[2]
            elif words[0] == 'alias':
                self.alias = words[1]

    def read(self):
        line = self.proc.stdout.readline()
        if not line:
            raise RuntimeError('Lua scheduler driver exited; rc=%s' % self.proc.wait())
        return line.rstrip('\n')

    def ask(self, *words):
        self.proc.stdin.write(' '.join(words) + '\n')
        self.proc.stdin.flush()
        return self.read()

    def close(self):
        try:
            self.proc.stdin.write('quit\n')
            self.proc.stdin.close()
        except OSError:
            pass  # driver already gone; its return code tells why
        return self.proc.wait(timeout=30)


def run_mode(mode, args, app, cfg, sources, items, run, repo, engine, lua_runner):
    work = run / mode
    caches = {}
    for platform, source in sources.items():
        caches[platform] = work / 'cache' / platform
        caches[platform].parent.mkdir(parents=True, exist_ok=True)
        if source.is_dir():
            shutil.copytree(source, caches[platform])
        else:
            caches[platform].mkdir()
    # A symlinked spelling of one cache must resolve to the same lock key.
    alias = work / 'cache-alias'
    alias.symlink_to(caches[args.fetch_platform], target_is_directory=True)
    (work / 'driver.lua').write_text(DRIVER, encoding='utf-8')
    processes, observations = [], []
    origin = time.monotonic()
    with tempfile.TemporaryDirectory(prefix='scrappy-lock-config-') as td:
        config, env = private_environment(app, cfg, args.provider, pathlib.Path(td))
        home = pathlib.Path(env['HOME'])
        home_before = tree_state(home)
        lua_env = dict(env, LUA_PATH=str(repo / '?.lua') + ';' + str(repo / '?/init.lua') + ';;',
                       PROBE_OVERLAP='1' if mode == 'overlap' else '0', PROBE_CAPACITY=str(args.capacity),
                       PROBE_TARGET=str(args.batch_target), PROBE_ITEMS=str(len(items)), PROBE_ALIAS=str(alias))
        for i, item in enumerate(items, 1):
            lua_env[f'PROBE_PLATFORM_{i}'] = item['platform']
            lua_env[f'PROBE_CACHE_{i}'] = str(caches[item['platform']])
            lua_env[f'PROBE_CACHED_{i}'] = '1' if item['cached'] else '0'
        driver = Driver(lua_runner + [str(work / 'driver.lua')], work, lua_env)
        stop = threading.Event()

        def monitor():
            # Observe transient parse errors while engines write; read-only.
            while not stop.is_set():
                for platform, folder in caches.items():
                    for name in ('db.xml', 'quickid.xml'):
                        if (folder / name).exists():
                            try:
                                ET.parse(folder / name)
                            except (OSError, ET.ParseError) as exc:
                                if len(observations) < 100:
                                    observations.append(dict(time=round(time.monotonic() - origin, 3),
                                                             platform=platform, file=name, error=str(exc)))
                stop.wait(.25)

        watch = threading.Thread(target=monitor, daemon=True)
        watch.start()
        running = {}
        try:
            while True:
                while True:
                    answer = driver.ask('next')
                    if answer == 'none':
                        break
                    phase, index = answer.split()
                    if phase in running:
                        raise RuntimeError(f'Scheduler admitted a second {phase} process')
                    item = items[int(index) - 1]
                    platform, rom = item['platform'], item['rom']
                    label = f'{phase}-{index}-{platform}'
                    output = work / 'output' / platform if phase == 'generate' else work / 'fetch-output' / label
                    media = output / 'media'
                    media.mkdir(parents=True, exist_ok=True)
                    command = engine + ['-p', platform, '-c', str(config), '-i', str(item['rom_dir']),
                                        '-d', str(caches[platform]), '-g', str(output), '-o', str(media),
                                        '-f', 'pegasus', '-t', '1', '--flags', 'unattend', '--refresh']
                    command += (['-s', args.provider, '--verbosity', '1', '--stderr'] if phase == 'fetch'
                                else ['-a', str(app / 'templates/Cover 2D.xml')])
                    command.append(rom.name)
                    log = (work / (label + '.log')).open('wb')
                    proc = subprocess.Popen(command, cwd=str(work), env=env, stdout=log, stderr=subprocess.STDOUT,
                                            start_new_session=True)
                    running[phase] = dict(proc=proc, log=log, index=index, item=item, label=label,
                                          start=time.monotonic() - origin)
                    print(f'{mode}: start {label} ({rom.name})', flush=True)
                # Stall check only after asking the scheduler: a completion
                # empties `running` before the next launch is requested.
                if not running:
                    if driver.ask('finished') == 'true':
                        break
                    raise RuntimeError('Scheduler stalled with nothing running')
                for phase, run_info in list(running.items()):
                    proc, timed_out = run_info['proc'], False
                    if proc.poll() is None:
                        if time.monotonic() - origin - run_info['start'] < args.timeout:
                            continue
                        os.killpg(proc.pid, signal.SIGKILL)
                        proc.wait()
                        timed_out = True
                    run_info['log'].close()
                    end = time.monotonic() - origin
                    item = run_info['item']
                    text = (work / (run_info['label'] + '.log')).read_text(encoding='utf-8', errors='replace')
                    processed = 'successfully processed games: 1' in text.lower()
                    verified = phase == 'fetch' and cached_title(caches[item['platform']], item['rom'])
                    success = proc.returncode == 0 and not timed_out and processed and (phase == 'generate' or verified)
                    outcome = 'success' if success else 'failed'
                    reply = driver.ask('complete', phase, run_info['index'], outcome, '1' if verified else '0')
                    if reply != 'true':
                        raise RuntimeError(f'Scheduler rejected completion of {run_info["label"]}')
                    processes.append(dict(label=run_info['label'], phase=phase, platform=item['platform'],
                                          rom=item['rom'].name, cache_key=driver.keys[int(run_info['index'])],
                                          start=round(run_info['start'], 3), end=round(end, 3),
                                          returncode=proc.returncode, timed_out=timed_out, outcome=outcome,
                                          cache_verified=verified))
                    del running[phase]
                    print(f'{mode}: end {run_info["label"]} rc={proc.returncode} {outcome}', flush=True)
                if running:
                    time.sleep(.1)
        finally:
            for run_info in running.values():
                os.killpg(run_info['proc'].pid, signal.SIGKILL)
                run_info['proc'].wait()
            stop.set()
            watch.join()
            driver_rc = driver.close()
        home_after = tree_state(home)
    global_writes = sorted(name for name in set(home_before) | set(home_after)
                           if home_before.get(name) != home_after.get(name))
    finals = {platform: inspect_cache(folder) for platform, folder in caches.items()}
    return dict(
        driver_returncode=driver_rc, cache_keys={str(k): v for k, v in driver.keys.items()},
        alias_key=driver.alias, alias_same_key=driver.alias == str(caches[args.fetch_platform].resolve()),
        processes=processes, overlaps=overlaps(processes), xml_read_errors=observations,
        engine_global_writes=global_writes,
        final_xml={p: summarized(v) for p, v in finals.items()},
        final_keys={p: {n: sorted(map(list, v[n]['keys'])) for n in v} for p, v in finals.items()},
        outcomes={f'{p["phase"]}:{p["platform"]}:{p["rom"]}': p['outcome'] for p in processes},
        png_counts={platform: len(list((work / 'output' / platform / 'media').rglob('*.png')))
                    for platform in caches})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app-dir')
    parser.add_argument('--gen-platform', default='neogeo')
    parser.add_argument('--gen-rom-dir', default='/mnt/sdcard/Roms/NEOGEO')
    parser.add_argument('--gen-cache-dir', help='Exact source cache of the generation platform')
    parser.add_argument('--fetch-platform', default='psp')
    parser.add_argument('--fetch-rom-dir', default='/mnt/sdcard/Roms/PSP')
    parser.add_argument('--fetch-cache-dir', help='Exact source cache of the download platform')
    parser.add_argument('--fetch-rom', action='append', default=[], help='Exact file name to download (repeatable)')
    parser.add_argument('--games', type=int, default=3, help='Cached ROMs to generate')
    parser.add_argument('--fetch-games', type=int, default=2, help='ROMs refreshed online when --fetch-rom is absent')
    parser.add_argument('--provider', default='screenscraper')
    parser.add_argument('--capacity', type=int, default=4)
    parser.add_argument('--batch-target', type=int, default=2)
    parser.add_argument('--output-root', default='/mnt/sdcard/scrappy-lock-tests')
    parser.add_argument('--timeout', type=int, default=300, help='Per process timeout, seconds')
    args = parser.parse_args()
    if (args.games < 1 or args.fetch_games < 1 or args.timeout < 1 or args.capacity < 1 or args.batch_target < 1
            or not args.gen_platform.isalnum() or not args.fetch_platform.isalnum()
            or args.gen_platform == args.fetch_platform):
        parser.error('Invalid counts, timeout or platforms (two distinct platforms are required).')
    repo = pathlib.Path(__file__).resolve().parent.parent
    app = find_app(args.app_dir)
    cfg = read_ini(app / 'skyscraper_config.ini')
    cache_root = pathlib.Path(unquote(cfg.get('main', 'cacheFolder', fallback=str(app / 'data/cache'))))
    if not cache_root.is_absolute():
        cache_root = app / cache_root
    gen_source = pathlib.Path(args.gen_cache_dir or cache_root / args.gen_platform).resolve()
    fetch_source = pathlib.Path(args.fetch_cache_dir or cache_root / args.fetch_platform).resolve()
    gen_rom_dir = pathlib.Path(args.gen_rom_dir).resolve()
    fetch_rom_dir = pathlib.Path(args.fetch_rom_dir).resolve()
    gen_roms = select_roms(gen_source, gen_rom_dir, args.games)
    if args.fetch_rom:
        fetch_roms = [(fetch_rom_dir / name).resolve() for name in args.fetch_rom]
        if not all(p.is_file() and p.parent == fetch_rom_dir for p in fetch_roms):
            raise ValueError('Every --fetch-rom must be an existing file directly inside --fetch-rom-dir.')
    else:
        fetch_roms = select_fetch_roms(app, args.fetch_platform, fetch_rom_dir, args.fetch_games)
    output_root = pathlib.Path(args.output_root).resolve()
    if any(output_root == p or p in output_root.parents for p in (app, gen_source, fetch_source, gen_rom_dir,
                                                                    fetch_rom_dir)):
        raise ValueError('Output must be outside application, ROMs and live caches.')
    # Cached generation items come first, so the producer can overlap the first batch.
    items = [dict(platform=args.gen_platform, rom=p, rom_dir=gen_rom_dir, cached=True) for p in gen_roms]
    items += [dict(platform=args.fetch_platform, rom=p, rom_dir=fetch_rom_dir, cached=False) for p in fetch_roms]
    sources = {args.gen_platform: gen_source, args.fetch_platform: fetch_source}
    before = {p: inspect_cache(s) for p, s in sources.items()}
    roms_before = [(p.stat().st_size, p.stat().st_mtime_ns) for p in gen_roms + fetch_roms]
    output_root.mkdir(parents=True, exist_ok=True)
    run = pathlib.Path(tempfile.mkdtemp(prefix='probe-', dir=output_root))
    print('Probe output:', run, flush=True)
    print('Generate:', ', '.join(p.name for p in gen_roms), '| Fetch:', ', '.join(p.name for p in fetch_roms), flush=True)
    engine = [str(app / 'bin/Skyscraper.aarch64')]
    lua_runner = [sys.executable, str(repo / 'scripts/run_lua_tests.py'), '--lua-lib',
                  str(app / 'bin/libs.aarch64/libluajit-5.1.so.2')]
    results = {mode: run_mode(mode, args, app, cfg, sources, items, run, repo, engine, lua_runner)
               for mode in ('serial', 'overlap')}
    serial, overlap = results['serial'], results['overlap']
    distinct = [o for o in overlap['overlaps'] if not o['same_cache']]
    checks = dict(
        drivers_ok=all(r['driver_returncode'] == 0 for r in results.values()),
        distinct_cache_keys=len(set(serial['cache_keys'].values())) == 2 and '*' not in serial['cache_keys'].values(),
        alias_same_key=all(r['alias_same_key'] for r in results.values()),
        serial_without_overlap=not serial['overlaps'],
        overlap_observed=bool(distinct),
        no_same_cache_overlap=not any(o['same_cache'] for r in results.values() for o in r['overlaps']),
        final_xml_valid=all(v['valid'] for r in results.values() for x in r['final_xml'].values() for v in x.values()),
        same_final_keys=serial['final_keys'] == overlap['final_keys'],
        same_outcomes=serial['outcomes'] == overlap['outcomes'],
        same_png_counts=serial['png_counts'] == overlap['png_counts'],
        all_generated=all(v == 'success' for k, v in overlap['outcomes'].items() if k.startswith('generate:')),
        source_caches_unchanged=before == {p: inspect_cache(s) for p, s in sources.items()},
        source_roms_unchanged=roms_before == [(p.stat().st_size, p.stat().st_mtime_ns) for p in gen_roms + fetch_roms])
    report = dict(gen_platform=args.gen_platform, fetch_platform=args.fetch_platform, results=results,
                  checks=checks, passed=all(checks.values()),
                  engine_global_shared=sorted(set(overlap['engine_global_writes'])))
    (run / 'report.json').write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding='utf-8')
    print('Report:', run / 'report.json', flush=True)
    print(json.dumps(dict(checks=checks, passed=report['passed'],
                          overlaps=overlap['overlaps'], xml_read_errors=len(overlap['xml_read_errors']),
                          engine_global_shared=report['engine_global_shared']), indent=2), flush=True)
    return 0 if report['passed'] else 1


if __name__ == '__main__':
    sys.exit(main())

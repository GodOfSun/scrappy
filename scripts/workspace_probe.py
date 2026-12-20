#!/usr/bin/env python3
"""On-device probe: Skyscraper with the shared (baseline) HOME vs a private workspace.

Run with Scrappy closed. Uses private copies of the platform caches, a private
copy of the static HOME (~/.skyscraper) and private outputs; ROMs, live caches
and the catalogue are never written. The shell command under test is built by
the product code itself (lib/scrape_outcome.lua + lib/engine_workspace.lua, run
by the installed LuaJIT) so the probe cannot drift from what Scrappy executes.

Checks: output parity (PNG sha256), cache XML validity/hash, source ROM hashes,
mutable files created in HOME and CWD (baseline vs isolated), workspace removal,
two distinct caches overlapping in isolated workspaces, same-cache rejection.
"""
import argparse
import hashlib
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time

from parallel_cache_probe import find_app, inspect_cache, private_environment, read_ini, select_roms, summarized, unquote


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def tree(root):
    state = {}
    for path in sorted(root.rglob('*')):
        if path.is_file() or path.is_symlink():
            state[str(path.relative_to(root))] = sha(path) if path.is_file() and not path.is_symlink() else 'link'
    return state


def changed(before, after):
    return sorted(name for name in set(before) | set(after) if before.get(name) != after.get(name))


def lua_command(repo, app, engine_cmd, base, slot, cache_a, cache_b):
    env = dict(os.environ, PROBE_ENGINE_CMD=engine_cmd, PROBE_WS_BASE=str(base), PROBE_WS_SLOT=slot,
               PROBE_CACHE_A=str(cache_a), PROBE_CACHE_B=str(cache_b))
    out = subprocess.run([sys.executable, str(repo / 'scripts/run_lua_tests.py'), '--lua-lib',
                          str(app / 'bin/libs.aarch64/libluajit-5.1.so.2'), str(repo / 'scripts/workspace_command.lua')],
                         cwd=str(repo), env=env, capture_output=True, text=True, check=True).stdout
    values = {}
    for line in out.splitlines():
        for tag in ('CMD_PLAIN', 'CMD_ISOLATED', 'WS_DIR', 'LOCKS'):
            if line.startswith(tag + ':'):
                values[tag] = line[len(tag) + 1:]
    return values


def engine_line(app, platform, config, cache, rom_dir, output, rom, template):
    q = lambda p: "'" + str(p).replace("'", "'\\''") + "'"
    return ' '.join(['env QT_QPA_PLATFORM=offscreen NO_COLOR=1', q(app / 'bin/Skyscraper.aarch64'), '-p', platform,
                     '-c', q(config), '-d', q(cache), '-i', q(rom_dir), '-g', q(output), '-o', q(output / 'media'),
                     '-f pegasus -t 1 --flags unattend --refresh -a', q(template), q(rom.name)])


def media_hashes(output):
    return {str(p.relative_to(output)): sha(p) for p in sorted((output / 'media').rglob('*.png'))}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app-dir')
    parser.add_argument('--platform-a', default='neogeo')
    parser.add_argument('--rom-dir-a', default='/mnt/sdcard/Roms/NEOGEO')
    parser.add_argument('--cache-dir-a')
    parser.add_argument('--platform-b', default='psp')
    parser.add_argument('--rom-dir-b', default='/mnt/sdcard/Roms/PSP')
    parser.add_argument('--cache-dir-b')
    parser.add_argument('--games', type=int, default=2)
    parser.add_argument('--output-root', default='/mnt/sdcard/scrappy-workspace-tests')
    parser.add_argument('--timeout', type=int, default=300)
    args = parser.parse_args()
    repo = pathlib.Path(__file__).resolve().parent.parent
    app = find_app(args.app_dir)
    cfg = read_ini(app / 'skyscraper_config.ini')
    cache_root = pathlib.Path(unquote(cfg.get('main', 'cacheFolder', fallback=str(app / 'data/cache'))))
    sources = {args.platform_a: pathlib.Path(args.cache_dir_a or cache_root / args.platform_a).resolve(),
               args.platform_b: pathlib.Path(args.cache_dir_b or cache_root / args.platform_b).resolve()}
    rom_dirs = {args.platform_a: pathlib.Path(args.rom_dir_a).resolve(), args.platform_b: pathlib.Path(args.rom_dir_b).resolve()}
    roms = {p: select_roms(sources[p], rom_dirs[p], args.games) for p in sources}
    template = app / 'templates/Cover 2D.xml'
    output_root = pathlib.Path(args.output_root).resolve()
    if any(output_root == p or p in output_root.parents for p in [app, *sources.values(), *rom_dirs.values()]):
        raise ValueError('Output must be outside the application, ROMs and live caches.')
    output_root.mkdir(parents=True, exist_ok=True)
    run = pathlib.Path(tempfile.mkdtemp(prefix='probe-', dir=output_root))
    print('Probe output:', run, flush=True)
    rom_hashes = {str(r): sha(r) for rs in roms.values() for r in rs}
    report = dict(app=str(app), platforms=list(sources), roms={p: [r.name for r in rs] for p, rs in roms.items()}, variants={})
    for variant in ('baseline', 'isolated'):
        work = run / variant
        caches = {}
        for platform, source in sources.items():
            caches[platform] = work / 'cache' / platform
            caches[platform].parent.mkdir(parents=True, exist_ok=True)
            subprocess.run(['cp', '-a', str(source), str(caches[platform])], check=True)
        with tempfile.TemporaryDirectory(prefix='scrappy-ws-config-') as td:
            config, env = private_environment(app, cfg, 'screenscraper', pathlib.Path(td))
            home = pathlib.Path(env['HOME'])
            cwd = work / 'cwd'
            cwd.mkdir()
            home_before, cwd_before = tree(home), tree(cwd)
            cache_before = {p: summarized(inspect_cache(c)) for p, c in caches.items()}
            base = work / 'data'
            base.mkdir()
            outputs, procs = {}, []
            serial_results = {}
            # Serial: every ROM of platform A (single process at a time).
            for platform in (args.platform_a,):
                for i, rom in enumerate(roms[platform]):
                    out = work / 'output' / f'{platform}-serial'
                    out.mkdir(parents=True, exist_ok=True)
                    line = engine_line(app, platform, config, caches[platform], rom_dirs[platform], out, rom, template)
                    cmds = lua_command(repo, app, line, base, f'e1-gen{i + 1}', caches[args.platform_a], caches[args.platform_b])
                    cmd = cmds['CMD_ISOLATED'] if variant == 'isolated' else cmds['CMD_PLAIN']
                    log = work / f'{platform}-serial-{i}.log'
                    with log.open('wb') as f:
                        rc = subprocess.run(['sh', '-c', cmd], cwd=str(cwd), env=env, stdout=f, stderr=subprocess.STDOUT,
                                            timeout=args.timeout).returncode
                    text = log.read_text(encoding='utf-8', errors='replace')
                    serial_results[f'{platform}:{rom.name}'] = dict(
                        rc=rc, processed='successfully processed games: 1' in text.lower(),
                        workspace_removed=not pathlib.Path(cmds['WS_DIR']).exists(),
                        workspace_failed='__SCRAPPY_WORKSPACE_FAILED__' in text)
                    outputs[f'{platform}-serial'] = media_hashes(out)
            # Overlap: two distinct caches at the same time (isolated variant only).
            overlap = None
            if variant == 'isolated':
                running = []
                for slot, platform in enumerate((args.platform_a, args.platform_b), start=1):
                    out = work / 'output' / f'{platform}-overlap'
                    out.mkdir(parents=True, exist_ok=True)
                    rom = roms[platform][0]
                    line = engine_line(app, platform, config, caches[platform], rom_dirs[platform], out, rom, template)
                    cmds = lua_command(repo, app, line, base, f'e2-gen{slot}', caches[args.platform_a], caches[args.platform_b])
                    log = (work / f'{platform}-overlap.log').open('wb')
                    start = time.monotonic()
                    proc = subprocess.Popen(['sh', '-c', cmds['CMD_ISOLATED']], cwd=str(cwd), env=env, stdout=log,
                                            stderr=subprocess.STDOUT)
                    running.append(dict(platform=platform, proc=proc, log=log, out=out, start=start, ws=cmds['WS_DIR'],
                                        locks=cmds['LOCKS']))
                spans = []
                for r in running:
                    rc = r['proc'].wait(timeout=args.timeout)
                    r['log'].close()
                    spans.append((r['start'], time.monotonic()))
                    text = (work / f"{r['platform']}-overlap.log").read_text(encoding='utf-8', errors='replace')
                    outputs[f"{r['platform']}-overlap"] = media_hashes(r['out'])
                    r['result'] = dict(rc=rc, processed='successfully processed games: 1' in text.lower(),
                                       workspace_removed=not pathlib.Path(r['ws']).exists())
                overlap = dict(results={r['platform']: r['result'] for r in running}, locks=running[0]['locks'],
                               overlapped=max(s[0] for s in spans) < min(s[1] for s in spans))
            report['variants'][variant] = dict(
                serial=serial_results, overlap=overlap, media=outputs,
                home_changed=changed(home_before, tree(home)), cwd_changed=changed(cwd_before, tree(cwd)),
                cache_xml_before=cache_before, cache_xml_after={p: summarized(inspect_cache(c)) for p, c in caches.items()},
                leftover_workspaces=sorted(str(p) for p in (base / 'engine-workspaces').rglob('*')) if (base / 'engine-workspaces').exists() else [])
    base_media, iso_media = report['variants']['baseline']['media'], report['variants']['isolated']['media']
    iso = report['variants']['isolated']
    checks = dict(
        sources_unchanged=rom_hashes == {str(r): sha(r) for rs in roms.values() for r in rs},
        output_parity=all(base_media.get(k) == iso_media.get(k) for k in base_media if k.endswith('-serial')),
        serial_ok=all(v['rc'] == 0 and v['processed'] for var in report['variants'].values() for v in var['serial'].values()),
        no_workspace_failure=not any(v['workspace_failed'] for v in iso['serial'].values()),
        workspaces_removed=all(v['workspace_removed'] for v in iso['serial'].values())
        and all(v['workspace_removed'] for v in iso['overlap']['results'].values()) and not iso['leftover_workspaces'],
        isolated_home_untouched=not iso['home_changed'],
        overlap_observed=iso['overlap']['overlapped'],
        overlap_ok=all(v['rc'] == 0 and v['processed'] for v in iso['overlap']['results'].values()),
        same_cache_rejected='same_rejected=true' in iso['overlap']['locks'] and 'distinct_ok=true' in iso['overlap']['locks'],
        cache_xml_valid=all(x['valid'] for var in report['variants'].values() for xs in var['cache_xml_after'].values()
                            for x in xs.values()),
        cache_xml_same_as_before=all(var['cache_xml_before'] == var['cache_xml_after'] for var in report['variants'].values()),
    )
    report['checks'], report['passed'] = checks, all(checks.values())
    (run / 'report.json').write_text(json.dumps(report, indent=2, sort_keys=True), encoding='utf-8')
    summary = dict(checks=checks, passed=report['passed'],
                   baseline_home_changed=report['variants']['baseline']['home_changed'],
                   baseline_cwd_changed=report['variants']['baseline']['cwd_changed'],
                   isolated_home_changed=iso['home_changed'], isolated_cwd_changed=iso['cwd_changed'],
                   locks=iso['overlap']['locks'])
    print(json.dumps(summary, indent=2, sort_keys=True))
    return 0 if report['passed'] else 1


if __name__ == '__main__':
    sys.exit(main())

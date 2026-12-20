#!/usr/bin/env python3
"""RG35XX probe (task 1.3 of optimize-batched-rom-fetch): per-provider comparison of
individual processes versus ONE group, with the product code (lib.fetch_batch +
lib.scrape_outcome via scripts/batch_fetch_command.lua) against the real engine.

REAL NETWORK, authorized by the user, small: a few ROMs per provider, isolated cold
caches, private HOME/config (only that provider's credentials, never printed), ROMs
read-only (size/mtime checked before and after). One attempt per process: no retries,
and a provider is abandoned at the first rate-limit/auth/infrastructure outcome.
Close Scrappy first.
"""
import argparse
import json
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from batched_fetch_probe import cache_links
from parallel_cache_probe import find_app, private_environment, read_ini

STOP = ('rate_limit', 'infrastructure', 'transient')


def helper(app, repo, base, rom_dir, names, timeout):
    penv = dict(os.environ, PROBE_ENGINE_BASE=base, PROBE_ROM_DIR=str(rom_dir), PROBE_NAMES='\n'.join(names))
    started = time.monotonic()
    try:
        out = subprocess.run([sys.executable, str(repo / 'scripts/run_lua_tests.py'), '--lua-lib',
                              str(app / 'bin/libs.aarch64/libluajit-5.1.so.2'), str(repo / 'scripts/batch_fetch_command.lua')],
                             cwd=str(repo), env=penv, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return {'timeout': True, 'wall': round(time.monotonic() - started, 2), 'events': {}}
    record = {'wall': round(time.monotonic() - started, 2), 'rc': out.returncode, 'events': {}, 'stderr': out.stderr[-200:]}
    for line in out.stdout.splitlines():
        if line.startswith('RESULT:'):
            record['result'] = line[7:][:160]
        elif line.startswith('METRICS:'):
            record['metrics'] = dict(item.split('=', 1) for item in line[8:].split())
        elif line.startswith('EVENT:'):
            a, b, outcome, category, source = line[6:].split(':', 4)
            record['events'][source] = {'outcome': outcome, 'category': category}
    return record


def snapshot_roms(rom_dir, names):
    return {n: (os.stat(rom_dir / n).st_size, os.stat(rom_dir / n).st_mtime_ns) for n in names}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app-dir')
    parser.add_argument('--platform', default='segacd')
    parser.add_argument('--rom-dir', default='/mnt/sdcard/Roms/MDCD')
    parser.add_argument('--roms', nargs='+', required=True)
    parser.add_argument('--providers', nargs='+', default=['screenscraper', 'igdb', 'thegamesdb'])
    parser.add_argument('--output-root', default='/mnt/sdcard/scrappy-batched-fetch-tests')
    parser.add_argument('--timeout', type=int, default=420)
    args = parser.parse_args()
    app = find_app(args.app_dir)
    repo = app
    rom_dir = Path(args.rom_dir).resolve(strict=True)
    names = args.roms
    cfg = read_ini(app / 'skyscraper_config.ini')
    out = Path(args.output_root).resolve()
    out.mkdir(parents=True, exist_ok=True)
    run_dir = Path(tempfile.mkdtemp(prefix='providers-', dir=out))
    print('Probe output:', run_dir, flush=True)
    before = snapshot_roms(rom_dir, names)
    binary = app / 'bin/Skyscraper.aarch64'
    report = {'platform': args.platform, 'roms': names, 'providers': {}}

    for provider in args.providers:
        entry = report['providers'][provider] = {}
        if not cfg.has_option(provider, 'userCreds'):
            entry['blocker'] = 'no credentials configured for this provider'
            print(provider, entry, flush=True)
            continue
        private = run_dir / provider
        private.mkdir()
        config, penv = private_environment(app, cfg, provider, private)

        def base_for(cache, target):
            return ' '.join(['env', 'HOME=' + shlex.quote(penv['HOME']), 'XDG_DATA_HOME=' + shlex.quote(penv['XDG_DATA_HOME']),
                             'QT_QPA_PLATFORM=offscreen', 'NO_COLOR=1', 'QT_PLUGIN_PATH=' + shlex.quote(penv['QT_PLUGIN_PATH']),
                             'LD_LIBRARY_PATH=' + shlex.quote(penv['LD_LIBRARY_PATH']), shlex.quote(str(binary)),
                             '-p', args.platform, '-s', provider, '-c', shlex.quote(str(config)), '-i', shlex.quote(str(rom_dir)),
                             '-d', shlex.quote(str(cache)), '-g', shlex.quote(str(target / 'gamelist')),
                             '-o', shlex.quote(str(target / 'media')), '-f', 'pegasus', '--flags', 'unattend,onlymissing',
                             '--verbosity', '1', '--stderr'])

        def fresh(label):
            target = private / label
            for d in ('cache', 'gamelist', 'media'):
                (target / d).mkdir(parents=True)
            return target, target / 'cache'

        abandoned = False
        caches = {}
        for mode in ('individual', 'group'):
            target, cache = fresh(mode)
            caches[mode] = (target, cache)
            runs = [[n] for n in names] if mode == 'individual' else [names]
            records = []
            for group in runs:
                if abandoned:
                    break
                record = helper(app, repo, base_for(cache, target), rom_dir, group, args.timeout)
                record['names'] = group
                records.append(record)
                print(provider, mode, group, record.get('result'), record.get('metrics'), flush=True)
                if record.get('timeout') or any(e['category'] in STOP or e['outcome'] == 'cancelled'
                                                for e in record['events'].values()):
                    abandoned = True
                    entry['blocker'] = 'provider stopped (rate limit/auth/infrastructure/timeout); not retried'
            snap = cache_links(cache)
            per_rom = {n: snap['links'].get(str((rom_dir / n).resolve())) is True for n in names}
            entry[mode] = {'launches': len(records), 'runs': records,
                           'wall_total': round(sum(r['wall'] for r in records), 2),
                           'limits_queries': sum(int(r.get('metrics', {}).get('limits_queries', 0)) for r in records),
                           'xml_valid': snap['db_valid'] and snap['quickid_valid'], 'cache_ready': per_rom,
                           'unexpected_cache_paths': sorted(p for p in snap['links']
                                                            if not any(p == str((rom_dir / n).resolve()) for n in names))}
        # Warm: the same commands over the cache each mode just filled (no network expected).
        if not abandoned:
            for mode in ('individual', 'group'):
                target, cache = caches[mode]
                runs = [[n] for n in names] if mode == 'individual' else [names]
                records = [helper(app, repo, base_for(cache, target), rom_dir, group, args.timeout) for group in runs]
                entry[mode]['warm'] = {'launches': len(records), 'wall_total': round(sum(r['wall'] for r in records), 2),
                                       'limits_queries': sum(int(r.get('metrics', {}).get('limits_queries', 0)) for r in records),
                                       'results': [r.get('result') for r in records],
                                       'categories': sorted({e['category'] + '/' + e['outcome'] for r in records for e in r['events'].values()})}
                print(provider, mode, 'warm', entry[mode]['warm'], flush=True)
        # Never leave the credentials copy behind.
        shutil.rmtree(private / 'home', ignore_errors=True)
        config.unlink(missing_ok=True)

    after = snapshot_roms(rom_dir, names)
    report['roms_unchanged'] = before == after
    (run_dir / 'report.json').write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
    print('Report:', run_dir / 'report.json', flush=True)


if __name__ == '__main__':
    main()

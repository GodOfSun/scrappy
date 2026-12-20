#!/usr/bin/env python3
"""RG35XX sweep (task 4.2 of optimize-batched-rom-fetch): one provider, the same ROMs,
isolated cold caches, groups of 1/5/10/25 through the product code
(lib.fetch_batch + lib.scrape_outcome via scripts/batch_fetch_command.lua).

REAL NETWORK, authorized by the user. ROMs are read-only (size/mtime checked), caches
and output are private, credentials only in a private HOME/config removed at the end.
One attempt per process; the sweep stops at the first rate-limit/auth/infrastructure
outcome (no retries). Records launches, limits queries, wall time, engine RSS peak,
per-ROM outcomes and exact cache evidence. Close Scrappy first.
"""
import argparse
import json
import os
import shlex
import shutil
import tempfile
import threading
import time
from pathlib import Path

from batched_fetch_probe import cache_links
from batched_fetch_provider_probe import STOP, helper, snapshot_roms
from parallel_cache_probe import find_app, private_environment, read_ini


class RssSampler(threading.Thread):
    """Peak resident size (kB) of every Skyscraper process, sampled once a second."""

    def __init__(self):
        super().__init__(daemon=True)
        self.peak, self.procs, self.running = 0, 0, True

    def run(self):
        while self.running:
            total, count = 0, 0
            for pid in (p for p in os.listdir('/proc') if p.isdigit()):
                try:
                    if 'Skyscraper' not in Path('/proc/%s/comm' % pid).read_text():
                        continue
                    for line in Path('/proc/%s/status' % pid).read_text().splitlines():
                        if line.startswith('VmRSS:'):
                            total += int(line.split()[1])
                            count += 1
                except OSError:
                    continue
            self.peak, self.procs = max(self.peak, total), max(self.procs, count)
            time.sleep(1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app-dir')
    parser.add_argument('--provider', required=True)
    parser.add_argument('--platform', default='segacd')
    parser.add_argument('--rom-dir', default='/mnt/sdcard/Roms/MDCD')
    parser.add_argument('--sizes', nargs='+', type=int, default=[1, 5, 10, 25])
    parser.add_argument('--limit', type=int, default=0, help='use only the first N ROMs (sorted)')
    parser.add_argument('--output-root', default='/mnt/sdcard/scrappy-batched-fetch-tests')
    parser.add_argument('--timeout', type=int, default=1500)
    args = parser.parse_args()
    app = find_app(args.app_dir)
    rom_dir = Path(args.rom_dir).resolve(strict=True)
    names = sorted(p.name for p in rom_dir.iterdir() if p.is_file())
    if args.limit:
        names = names[:args.limit]
    cfg = read_ini(app / 'skyscraper_config.ini')
    if not cfg.has_option(args.provider, 'userCreds'):
        raise SystemExit('blocker: no credentials configured for ' + args.provider)
    out = Path(args.output_root).resolve()
    run_dir = Path(tempfile.mkdtemp(prefix='sweep-%s-' % args.provider, dir=out))
    print('Probe output:', run_dir, '| roms:', len(names), flush=True)
    before = snapshot_roms(rom_dir, names)
    private = run_dir / 'private'
    private.mkdir()
    config, penv = private_environment(app, cfg, args.provider, private)
    binary = app / 'bin/Skyscraper.aarch64'
    report = {'provider': args.provider, 'platform': args.platform, 'roms': len(names), 'sizes': {}}
    sampler = RssSampler()
    sampler.start()
    try:
        for size in args.sizes:
            target = run_dir / ('size-%d' % size)
            for d in ('cache', 'gamelist', 'media'):
                (target / d).mkdir(parents=True)
            cache = target / 'cache'
            base = ' '.join(['env', 'HOME=' + shlex.quote(penv['HOME']), 'XDG_DATA_HOME=' + shlex.quote(penv['XDG_DATA_HOME']),
                             'QT_QPA_PLATFORM=offscreen', 'NO_COLOR=1', 'QT_PLUGIN_PATH=' + shlex.quote(penv['QT_PLUGIN_PATH']),
                             'LD_LIBRARY_PATH=' + shlex.quote(penv['LD_LIBRARY_PATH']), shlex.quote(str(binary)),
                             '-p', args.platform, '-s', args.provider, '-c', shlex.quote(str(config)),
                             '-i', shlex.quote(str(rom_dir)), '-d', shlex.quote(str(cache)),
                             '-g', shlex.quote(str(target / 'gamelist')), '-o', shlex.quote(str(target / 'media')),
                             '-f', 'pegasus', '--flags', 'unattend,onlymissing', '--verbosity', '1', '--stderr'])
            groups = [names[i:i + size] for i in range(0, len(names), size)]
            sampler.peak, sampler.procs = 0, 0
            records, stopped = [], None
            started = time.monotonic()
            for group in groups:
                record = helper(app, app, base, rom_dir, group, args.timeout)
                record['names'] = len(group)
                records.append(record)
                print(args.provider, 'size', size, 'group of', len(group), record.get('result'), record['wall'], 's', flush=True)
                if record.get('timeout') or any(e['category'] in STOP or e['outcome'] == 'cancelled'
                                                for e in record['events'].values()):
                    stopped = 'provider stopped (rate limit/auth/infrastructure/timeout); sweep abandoned, not retried'
                    break
            total = time.monotonic() - started
            snap = cache_links(cache)
            ready = sum(1 for n in names if snap['links'].get(str((rom_dir / n).resolve())) is True)
            outcomes = {}
            for record in records:
                for event in record['events'].values():
                    key = event['outcome'] + '/' + event['category']
                    outcomes[key] = outcomes.get(key, 0) + 1
            report['sizes'][size] = {
                'launches': len(records), 'wall_total': round(total, 1),
                'wall_per_group': [r['wall'] for r in records],
                'limits_queries': sum(int(r.get('metrics', {}).get('limits_queries', 0)) for r in records),
                'engine_rss_peak_kb': sampler.peak, 'engine_procs_peak': sampler.procs,
                'cache_ready': ready, 'xml_valid': snap['db_valid'] and snap['quickid_valid'],
                'event_outcomes': outcomes, 'blocker': stopped,
                'results': sorted({r.get('result', 'none')[:60] for r in records})}
            (run_dir / 'report.json').write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
            if stopped:
                break
    finally:
        sampler.running = False
        shutil.rmtree(private, ignore_errors=True)  # credentials copy
    report['roms_unchanged'] = before == snapshot_roms(rom_dir, names)
    (run_dir / 'report.json').write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
    print('Report:', run_dir / 'report.json', flush=True)


if __name__ == '__main__':
    main()

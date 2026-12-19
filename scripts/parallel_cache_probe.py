#!/usr/bin/env python3
"""On-device Skyscraper concurrency probe. Never operates on the live cache.

Run with Scrappy closed; requires Python 3, the installed ARM64 Skyscraper,
and an existing cache with a few games from the selected platform.
"""
import argparse
import configparser
import fnmatch
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import time
import xml.etree.ElementTree as ET


def read_ini(path):
    cfg = configparser.ConfigParser(interpolation=None, strict=False)
    cfg.optionxform = str
    with path.open(encoding="utf-8-sig") as f:
        cfg.read_file(f)
    return cfg


def unquote(value):
    return value.strip().strip('"').strip("'")


def find_app(explicit):
    candidates = [Path(explicit)] if explicit else [
        Path(__file__).resolve().parent.parent,
        Path('/run/muos/storage/application/Scrappy/.scrappy'),
        Path('/mnt/mmc/MUOS/application/Scrappy/.scrappy'),
        Path('/mnt/sdcard/MUOS/application/Scrappy/.scrappy'),
    ]
    for path in candidates:
        if (path / 'bin/Skyscraper.aarch64').is_file() and (path / 'skyscraper_config.ini').is_file():
            return path.resolve()
    raise ValueError('Scrappy installation not found; specify --app-dir (the .scrappy directory).')


def inspect_cache(path):
    result = {}
    for name in ('db.xml', 'quickid.xml'):
        try:
            data = (path / name).read_bytes()
            root = ET.fromstring(data)
            tag = 'resource' if name == 'db.xml' else 'quickid'
            keys = set()
            for el in root.iter(tag):
                if tag == 'resource':
                    keys.add((el.get('id', ''), el.get('type', ''), el.get('source', '')))
                else:
                    keys.add((el.get('filepath', ''), el.get('id', '')))
            result[name] = {'valid': True, 'sha256': hashlib.sha256(data).hexdigest(), 'keys': keys}
        except (OSError, ET.ParseError) as exc:
            result[name] = {'valid': False, 'error': str(exc), 'keys': set()}
    return result


def summarized(snapshot):
    return {name: {**{k: v for k, v in value.items() if k != 'keys'}, 'entries': len(value['keys'])}
            for name, value in snapshot.items()}


def select_roms(cache, rom_dir, count):
    title_ids = {el.get('id') for el in ET.parse(cache / 'db.xml').iter('resource')
                 if el.get('type') == 'title'}
    known = {Path(el.get('filepath', '')).name.casefold() for el in ET.parse(cache / 'quickid.xml').iter('quickid')
             if el.get('id') in title_ids}
    files = sorted(p.resolve() for p in rom_dir.iterdir() if p.is_file() and p.name.casefold() in known)
    if len(files) < 2:
        raise ValueError('Need at least two existing ROMs with cached titles in this ROM directory.')
    return files[:count]


def select_fetch_roms(app, platform, rom_dir, count):
    # Match the installed platform definition plus Skyscraper's implicit archive formats.
    peas = json.loads((app / 'static/.skyscraper/peas.json').read_text(encoding='utf-8'))
    formats = peas.get(platform, {}).get('formats', []) + ['*.zip', '*.7z']
    files = sorted(p.resolve() for p in rom_dir.iterdir() if p.is_file() and
                   any(fnmatch.fnmatchcase(p.name.casefold(), pattern.casefold()) for pattern in formats))
    if count and not files:
        raise ValueError(f'No matching ROMs found in {rom_dir} for {platform}.')
    return files[:count]


def private_environment(app, cfg, provider, private):
    """Private HOME and minimal config.ini for probe engine runs; returns (config, env)."""
    home = private / 'home'
    native = home / '.skyscraper'
    native.mkdir(parents=True)
    static = app / 'static/.skyscraper'
    if static.is_dir():
        for entry in static.iterdir():
            if entry.is_file() and entry.name != 'config.ini':
                shutil.copy2(entry, native / entry.name)
            elif entry.name == 'resources' and entry.is_dir():
                shutil.copytree(entry, native / entry.name)
    # Only copy needed preference/credential fields. Never reuse live output paths.
    test_cfg = configparser.ConfigParser(interpolation=None)
    test_cfg.optionxform = str
    test_cfg['main'] = {'videos': 'false', 'manuals': 'false', 'subdirs': 'false',
                        'gameListBackup': 'false', 'unattend': 'true'}
    for key in ('regionPrios', 'lang', 'region', 'regionFromFilename'):
        if cfg.has_option('main', key):
            test_cfg['main'][key] = cfg.get('main', key)
    if cfg.has_option(provider, 'userCreds'):
        test_cfg[provider] = {'userCreds': cfg.get(provider, 'userCreds')}
    config = private / 'config.ini'
    with config.open('w', encoding='utf-8') as f:
        test_cfg.write(f)
    shutil.copy2(config, native / 'config.ini')
    env = dict(os.environ, HOME=str(home), XDG_DATA_HOME=str(home), QT_QPA_PLATFORM='offscreen', NO_COLOR='1',
               QT_PLUGIN_PATH=str(app / 'bin/plugins'),
               LD_LIBRARY_PATH='/usr/lib:/usr/lib/aarch64-linux-gnu:' + str(app / 'bin/libs.aarch64'))
    return config, env


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app-dir')
    parser.add_argument('--platform', default='neogeo')
    parser.add_argument('--rom-dir', default='/mnt/sdcard/Roms/NEOGEO')
    parser.add_argument('--cache-dir', help='Exact source platform cache (contains db.xml), override detection')
    parser.add_argument('--fetch-platform', help='Use a different platform for downloads; default: generation platform')
    parser.add_argument('--fetch-rom-dir', help='ROM directory of the separate download platform')
    parser.add_argument('--fetch-cache-dir', help='Exact source cache for the separate download platform')
    parser.add_argument('--output-root', default='/mnt/sdcard/scrappy-parallel-tests')
    parser.add_argument('--provider', default='screenscraper')
    parser.add_argument('--games', type=int, default=8, help='Cached ROMs to generate (minimum 2)')
    parser.add_argument('--fetch-games', type=int, default=4, help='ROMs forcibly refreshed online (0 disables online phase)')
    parser.add_argument('--timeout', type=int, default=180, help='Per process timeout, seconds')
    args = parser.parse_args()
    fetch_platform = args.fetch_platform or args.platform
    cross_platform = fetch_platform != args.platform
    if args.games < 2 or args.fetch_games < 0 or args.timeout < 1 or not args.platform.isalnum() or not fetch_platform.isalnum():
        parser.error('Invalid games, fetch-games, timeout or platform.')
    if cross_platform and not args.fetch_rom_dir:
        parser.error('--fetch-rom-dir is required for a separate download platform.')
    app = find_app(args.app_dir)
    cfg = read_ini(app / 'skyscraper_config.ini')
    cache_root = Path(unquote(cfg.get('main', 'cacheFolder', fallback=str(app / 'data/cache'))))
    if not cache_root.is_absolute():
        cache_root = app / cache_root
    source = Path(args.cache_dir) if args.cache_dir else cache_root / args.platform
    source = source.resolve()
    rom_dir = Path(args.rom_dir).resolve()
    roms = select_roms(source, rom_dir, args.games)
    fetch_rom_dir = Path(args.fetch_rom_dir).resolve() if cross_platform else rom_dir
    fetch_source = (Path(args.fetch_cache_dir) if args.fetch_cache_dir else cache_root / fetch_platform).resolve() if cross_platform else source
    fetch_roms = select_fetch_roms(app, fetch_platform, fetch_rom_dir, args.fetch_games) if cross_platform else roms[:args.fetch_games]
    output_root = Path(args.output_root).resolve()
    if any(output_root == path or path in output_root.parents for path in (source, fetch_source, app)):
        raise ValueError('Output must be outside the live cache and application.')
    output_root.mkdir(parents=True, exist_ok=True)
    run_dir = Path(tempfile.mkdtemp(prefix='probe-', dir=output_root))
    cache = run_dir / 'cache' / args.platform
    cache.parent.mkdir()
    print(f'Copying isolated cache: {source} -> {cache}', flush=True)
    shutil.copytree(source, cache, symlinks=False)
    original = inspect_cache(source)
    before = inspect_cache(cache)
    if not all(item['valid'] for item in before.values()):
        raise ValueError('Source cache has invalid XML. Test stopped before starting Skyscraper.')
    fetch_cache = run_dir / 'cache' / fetch_platform
    if cross_platform:
        if fetch_source.is_dir():
            print(f'Copying isolated download cache: {fetch_source} -> {fetch_cache}', flush=True)
            shutil.copytree(fetch_source, fetch_cache, symlinks=False)
        else:
            print(f'No existing {fetch_platform} cache; starting an empty isolated cache.', flush=True)
            fetch_cache.mkdir()
    original_fetch = inspect_cache(fetch_source)
    before_fetch = inspect_cache(fetch_cache)

    results = []
    observations = []
    lock = threading.Lock()
    timer_origin = time.monotonic()
    print('Output:', run_dir, flush=True)
    print('ROMs:', ', '.join(p.name for p in roms), flush=True)
    print('Download platform:', fetch_platform, 'ROMs:', ', '.join(p.name for p in fetch_roms), flush=True)

    # Credentials stay in private temporary storage, not in the report directory.
    with tempfile.TemporaryDirectory(prefix='scrappy-probe-config-') as td:
        config, env = private_environment(app, cfg, args.provider, Path(td))
        template = app / 'templates/Cover 2D.xml'
        binary = app / 'bin/Skyscraper.aarch64'
        if not template.is_file():
            raise ValueError('Missing Cover 2D.xml template.')

        def run(label, selected, phase, fetch=False, shared=None):
            target = run_dir / (shared or label)
            media = target / 'media'
            media.mkdir(parents=True, exist_ok=True)
            include = run_dir / (label + '.txt')
            include.write_text(''.join(str(p) + '\n' for p in selected), encoding='utf-8')
            platform = fetch_platform if fetch else args.platform
            input_dir = fetch_rom_dir if fetch else rom_dir
            resource_cache = fetch_cache if fetch else cache
            command = [str(binary), '-p', platform, '-c', str(config), '-i', str(input_dir),
                       '-d', str(resource_cache), '-g', str(target), '-o', str(media), '-f', 'pegasus',
                       '-t', '1', '--flags', 'unattend', '--includefrom', str(include), '--refresh']
            command += ['-s', args.provider, '--verbosity', '1', '--stderr'] if fetch else ['-a', str(template)]
            started = time.monotonic() - timer_origin
            log_path = run_dir / (label + '.log')
            error = None
            try:
                with log_path.open('wb') as logfile:
                    proc = subprocess.run(command, cwd=str(app), env=env, stdout=logfile,
                                          stderr=subprocess.STDOUT, timeout=args.timeout)
                rc = proc.returncode
            except (OSError, subprocess.TimeoutExpired) as exc:
                rc, error = None, type(exc).__name__
            end = time.monotonic() - timer_origin
            log_text = log_path.read_text(encoding='utf-8', errors='replace') if log_path.exists() else ''
            suspicious = [line.strip() for line in log_text.splitlines()
                          if any(word in line.lower() for word in ('not found in(side)', 'error:', 'fatal:',
                                  'cannot continue', 'invalid / empty json', 'maxrequestsper', 'maxthreadsreached',
                                  'server response status 429', 'api closed', 'failed to parse'))]
            record = dict(label=label, phase=phase, fetch=fetch, platform=platform, roms=[p.name for p in selected],
                          returncode=rc, exception=error, start=round(started, 3), end=round(end, 3),
                          png_count=len(list(media.rglob('*.png'))), warnings=suspicious[:30])
            with lock:
                results.append(record)
            print(f'{label}: rc={rc}, {end-started:.1f}s, PNGs={record["png_count"]}', flush=True)
            return record

        def monitor(stop):
            # Observe transient parse/missing errors during writes, without modifying XML.
            monitored = {args.platform: cache, fetch_platform: fetch_cache}
            seen = set()
            while not stop.is_set():
                for platform, folder in monitored.items():
                    for name in ('db.xml', 'quickid.xml'):
                        path = folder / name
                        key = (platform, name)
                        # An empty new cache has no XML until the first download completes.
                        if not path.exists() and key not in seen:
                            continue
                        seen.add(key)
                        try:
                            ET.parse(path)
                        except (OSError, ET.ParseError) as exc:
                            if len(observations) < 100:
                                observations.append({'time': round(time.monotonic()-timer_origin, 3),
                                                     'platform': platform, 'file': name, 'error': str(exc)})
                stop.wait(.25)

        baseline = run('baseline', roms, 'baseline')
        if baseline['returncode'] != 0 or baseline['png_count'] == 0 or baseline['warnings']:
            print('Baseline failed or reported an error. Parallel tests skipped; inspect baseline.log.', flush=True)
        else:
            stop = threading.Event()
            watch = threading.Thread(target=monitor, args=(stop,), daemon=True)
            watch.start()
            try:
                if args.fetch_games:
                    fetch_started = threading.Event()

                    def fetch_work():
                        fetch_started.set()
                        for i, rom in enumerate(fetch_roms, 1):
                            result = run(f'fetch-{i}', [rom], 'fetch+generate', fetch=True)
                            if result['returncode'] != 0 or result['warnings']:
                                break  # avoid repeatedly hitting an unavailable or rate-limited API

                    worker = threading.Thread(target=fetch_work)
                    worker.start()
                    fetch_started.wait()
                    # Repeated generations maximize the chance of hitting a cache write.
                    iteration = 0
                    while worker.is_alive() and iteration < 12:
                        iteration += 1
                        run(f'overlap-gen-{iteration}', roms, 'fetch+generate')
                    worker.join()
                if not cross_platform:
                    # Reproduce stock Scrappy's parallel generation against one cache and output.
                    barrier = threading.Barrier(2)

                    def generate_parallel(label, selected):
                        barrier.wait()
                        run(label, selected, 'generate+generate', shared='dual-output')

                    split = (len(roms) + 1) // 2
                    a = threading.Thread(target=generate_parallel, args=('dual-a', roms[:split]))
                    b = threading.Thread(target=generate_parallel, args=('dual-b', roms[split:]))
                    a.start(); b.start(); a.join(); b.join()
                run('after-parallel', roms, 'verification')
            finally:
                stop.set()
                watch.join()

    after = inspect_cache(cache)
    source_after = inspect_cache(source)
    after_fetch = inspect_cache(fetch_cache)
    source_fetch_after = inspect_cache(fetch_source)
    overlaps = []
    for i, first in enumerate(results):
        for other in results[i+1:]:
            if first['phase'] == other['phase'] and first['phase'] in ('fetch+generate', 'generate+generate'):
                seconds = min(first['end'], other['end']) - max(first['start'], other['start'])
                if seconds > 0 and (first['fetch'] != other['fetch'] or first['phase'] == 'generate+generate'):
                    overlaps.append({'first': first['label'], 'second': other['label'], 'seconds': round(seconds, 3)})
    report = dict(platform=args.platform, rom_dir=str(rom_dir), source_cache=str(source), test_cache=str(cache),
                  original_unchanged=all(original[k].get('sha256') == source_after[k].get('sha256') for k in original),
                  before=summarized(before), after=summarized(after),
                  removed_keys={k: sorted(before[k]['keys'] - after[k]['keys']) for k in before},
                  xml_read_errors=observations, overlaps=overlaps, processes=results,
                  dual_output_pngs=len(list((run_dir / 'dual-output/media').rglob('*.png'))))
    if cross_platform:
        report['cross_platform'] = True
        report['download_platform'] = dict(platform=fetch_platform, rom_dir=str(fetch_rom_dir),
                                           source_cache=str(fetch_source), test_cache=str(fetch_cache),
                                           original_unchanged=all(original_fetch[k].get('sha256') == source_fetch_after[k].get('sha256') and original_fetch[k]['valid'] == source_fetch_after[k]['valid'] for k in original_fetch),
                                           before=summarized(before_fetch), after=summarized(after_fetch),
                                           removed_keys={k: sorted(before_fetch[k]['keys'] - after_fetch[k]['keys']) for k in before_fetch})
    report_path = run_dir / 'report.json'
    report_path.write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding='utf-8')
    print('Report:', report_path, flush=True)
    print('Original cache XML unchanged:', report['original_unchanged'], flush=True)
    print('Overlaps:', len(overlaps), 'Transient XML errors:', len(observations), flush=True)
    if not overlaps:
        print('No actual overlap observed: concurrency result is inconclusive.', flush=True)


if __name__ == '__main__':
    main()

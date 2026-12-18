#!/usr/bin/env python3
"""RG35XX probe: compare exact positional arguments and include lists.

Runs four isolated fetches using a copy of the ROM, or synthetic fixtures
with local import via --synthetic. The source ROM, live
cache, configuration and artwork are never written. Close Scrappy first.
"""
import argparse
import configparser
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from parallel_cache_probe import find_app, read_ini, unquote


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rom', required=True, help='Exact path of the PSP ROM with double spaces')
    parser.add_argument('--app-dir', help='Path to installed .scrappy directory')
    parser.add_argument('--output-root', default='/mnt/sdcard/scrappy-rom-path-probe')
    parser.add_argument('--provider', default='screenscraper')
    parser.add_argument('--synthetic', action='store_true', help='Offline filename probe using a tiny synthetic file and local textual import')
    parser.add_argument('--timeout', type=int, default=180)
    args = parser.parse_args()
    if args.synthetic:
        args.provider = 'import'
    source = Path(args.rom).resolve(strict=True)
    if not source.is_file() or '  ' not in source.name:
        parser.error('Choose a real PSP ROM with at least two adjacent spaces in the filename.')
    if args.timeout < 1 or not args.provider.isalnum():
        parser.error('Invalid provider or timeout.')
    app = find_app(args.app_dir)
    config = read_ini(app / 'skyscraper_config.ini')
    live_cache = Path(unquote(config.get('main', 'cacheFolder', fallback='data/cache')))
    if not live_cache.is_absolute():
        live_cache = app / live_cache
    live_cache = live_cache.resolve()
    out = Path(args.output_root).resolve()
    for forbidden in (app, live_cache, source.parent):
        if out == forbidden or forbidden in out.parents:
            parser.error('Output must be outside the application, live cache and ROM directory.')
    out.mkdir(parents=True, exist_ok=True)
    run = Path(tempfile.mkdtemp(prefix='probe-', dir=out))
    before = source.stat()
    results = []
    safe_name = re.sub(r' {2,}', ' ', source.name)
    print('Probe output:', run, flush=True)
    print('Exact source filename:', repr(source.name), flush=True)
    with tempfile.TemporaryDirectory(prefix='private-', dir=run) as private_dir:
        private = Path(private_dir)
        rom_dir = private / 'roms'
        rom_dir.mkdir()
        copy = rom_dir / source.name
        if args.synthetic:
            print('Creating tiny synthetic filename fixture (no ISO copy, offline import)...', flush=True)
            copy.write_bytes(b'Scrappy synthetic path probe\n' * 32)
        else:
            print('Copying isolated ROM (may take a moment)...', flush=True)
            shutil.copy2(source, copy)
        home = private / 'home'
        native = home / '.skyscraper'
        native.mkdir(parents=True)
        for entry in (app / 'static/.skyscraper').iterdir():
            if entry.is_file() and entry.name != 'config.ini':
                shutil.copy2(entry, native / entry.name)
            elif entry.name == 'resources' and entry.is_dir():
                shutil.copytree(entry, native / entry.name)
        test = configparser.ConfigParser(interpolation=None)
        test.optionxform = str
        test['main'] = {'videos': 'false', 'manuals': 'false', 'unattend': 'true', 'gameListBackup': 'false'}
        if args.synthetic:
            import_root = native / 'import'
            textual = import_root / 'textual'
            textual.mkdir(parents=True)
            (import_root / 'definitions.dat').write_text('<game><title>###TITLE###</title></game>\n', encoding='utf-8')
            for filename in (source.name, safe_name):
                (textual / (Path(filename).stem + '.xml')).write_text('<game><title>SCRAPPY_PATH_PROBE</title></game>\n', encoding='utf-8')
            test['main']['importFolder'] = str(import_root)
        if not args.synthetic and config.has_option(args.provider, 'userCreds'):
            test[args.provider] = {'userCreds': config.get(args.provider, 'userCreds')}
        test_config = private / 'config.ini'
        with test_config.open('w', encoding='utf-8') as stream:
            test.write(stream)
        shutil.copy2(test_config, native / 'config.ini')
        env = dict(os.environ, HOME=str(home), XDG_DATA_HOME=str(home), QT_QPA_PLATFORM='offscreen',
                   NO_COLOR='1', QT_PLUGIN_PATH=str(app / 'bin/plugins'),
                   LD_LIBRARY_PATH='/usr/lib:/usr/lib/aarch64-linux-gnu:' + str(app / 'bin/libs.aarch64'))
        binary = app / 'bin/Skyscraper.aarch64'
        for variant, filename in [('double-space', source.name), ('safe-control', safe_name)]:
            if variant == 'safe-control':
                # Only the sandbox copy is renamed; the original is never changed.
                copy = copy.rename(rom_dir / filename)
            for mode in ('positional', 'include'):
                label = variant + '-' + mode
                target = private / label
                target.mkdir()
                for directory in ('cache', 'gamelist', 'media'):
                    (target / directory).mkdir()
                command = [str(binary), '-p', 'psp', '-s', args.provider, '-c', str(test_config),
                           '-i', str(rom_dir), '-d', str(target / 'cache'), '-g', str(target / 'gamelist'),
                           '-o', str(target / 'media'), '-f', 'pegasus', '-t', '1', '--flags', 'unattend',
                           '--verbosity', '1', '--stderr']
                if mode == 'positional':
                    command.append(filename)
                else:
                    include = target / 'include.txt'
                    include.write_bytes((filename + '\n').encode('utf-8'))
                    command += ['--includefrom', str(include)]
                log = run / (label + '.log')
                print('Running', label, repr(filename), flush=True)
                try:
                    with log.open('wb') as stream:
                        result = subprocess.run(command, cwd=str(app), env=env, stdout=stream,
                                                stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, timeout=args.timeout)
                    returncode, error = result.returncode, None
                except (OSError, subprocess.TimeoutExpired) as exc:
                    returncode, error = None, type(exc).__name__
                text = log.read_text(encoding='utf-8', errors='replace')
                rejected = any(phrase in text.lower() for phrase in ('cannot access file', 'does neither exist',
                               "doesn't exist or can't be accessed"))
                relevant = [line for line in text.splitlines() if any(word in line.lower() for word in
                            ('cannot access file', 'does neither exist', 'processing', 'found!', 'not found',
                             'total number of games', 'successfully processed', 'error:', 'fatal:'))]
                marker_cached = any('SCRAPPY_PATH_PROBE' in db.read_text(encoding='utf-8', errors='replace')
                                    for db in (target / 'cache').rglob('db.xml')) if args.synthetic else None
                record = {'case': label, 'filename': filename, 'returncode': returncode, 'exception': error,
                          'marker_cached': marker_cached,
                          'explicit_path_rejection': rejected, 'relevant_lines': relevant[:30]}
                results.append(record)
                print(json.dumps(record, ensure_ascii=False), flush=True)
    after = source.stat()
    summary = {'source': str(source), 'synthetic': args.synthetic, 'provider': args.provider, 'source_unchanged': before.st_size == after.st_size and
               before.st_mtime_ns == after.st_mtime_ns, 'results': results}
    report = run / 'report.json'
    report.write_text(json.dumps(summary, ensure_ascii=False, indent=2), encoding='utf-8')
    print('Report:', report, flush=True)
    print('No explicit rejection is not proof of success: check the logs for processed games or other errors.')


if __name__ == '__main__':
    main()

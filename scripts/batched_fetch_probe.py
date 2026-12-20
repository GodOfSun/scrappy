#!/usr/bin/env python3
"""RG35XX probe (tasks 1.1/1.2 of optimize-batched-rom-fetch): how does the engine
accept several ROMs in one process, and can each ROM be told apart afterwards?

Offline: provider `import` with textual metadata, synthetic ROM files and a private
HOME/cache; the real ROMs, live caches and configuration are never touched. Close
Scrappy first. Forms compared on the same fixture:

  single      one process per ROM, literal positional argument (today's behavior, control)
  multi       one process, several literal positional arguments
  include     one process, one --includefrom manifest (newline-separated)
  multi-miss  multi plus one name that does not exist

Evidence per ROM is the persisted cache (quickid.xml path -> id -> db.xml title),
never the progress text alone.
"""
import argparse
import hashlib
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
from pathlib import Path

from parallel_cache_probe import find_app

# (relative path, shared title marker or None for a title unique to the file)
CASES = [
    ('Plain Game.zip', None),
    ('Game With Spaces (USA).zip', None),
    ('Adjacent  Spaces.zip', None),
    ("O'Brien's Quest.zip", None),
    ('A\u00e7\u00e3o \u00daltima (Brasil).zip', None),
    ('Dup Title (USA).zip', 'SHARED DUP TITLE'),
    ('Dup Title (Europe).zip', 'SHARED DUP TITLE'),
    ('Dash Game - Part 2.zip', None),
    ('-Leading Dash.zip', None),
    ('sub/Nested Game.zip', None),
]
MISSING = 'Does Not Exist.zip'


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def tree_hash(root):
    return {str(p.relative_to(root)): sha(p) for p in sorted(Path(root).rglob('*')) if p.is_file()}


def marker_for(name, shared):
    return shared or 'M::' + name


def build_fixture(roms, native):
    """ROM files (unique bytes) plus the matching textual import entries."""
    import_root = native / 'import'
    textual = import_root / 'textual'
    textual.mkdir(parents=True)
    (import_root / 'definitions.dat').write_text('<game><title>###TITLE###</title></game>\n', encoding='utf-8')
    created = []
    for name, shared in CASES:
        path = roms / name
        path.parent.mkdir(parents=True, exist_ok=True)
        try:
            path.write_bytes(('Scrappy batched fetch probe\n' + name + '\n').encode('utf-8') * 16)
        except OSError as exc:
            print('  fixture not representable here, skipped:', repr(name), type(exc).__name__, flush=True)
            continue
        entry = textual / (Path(name).stem + '.xml')
        entry.write_text('<game><title>' + marker_for(name, shared) + '</title></game>\n', encoding='utf-8')
        created.append((name, shared))
    return import_root, created


def cache_links(cache):
    """{source path: True when a persisted resource exists for its quickid} (+ validity)."""
    ids, links = set(), {}
    db, quick = cache / 'db.xml', cache / 'quickid.xml'
    result = {'db_valid': True, 'quickid_valid': True}
    try:
        ids = {el.get('id') for el in ET.parse(db).iter('resource')}
    except (OSError, ET.ParseError):
        result['db_valid'] = False
    try:
        for el in ET.parse(quick).iter('quickid'):
            links[el.get('filepath', '')] = el.get('id') in ids
    except (OSError, ET.ParseError):
        result['quickid_valid'] = False
    result['links'] = links
    return result


def engine_command(binary, config, roms, cache, extra):
    return [str(binary), '-p', 'megadrive', '-s', 'import', '-c', str(config), '-i', str(roms), '-d', str(cache),
            '-g', str(cache.parent / 'gamelist'), '-o', str(cache.parent / 'media'), '-f', 'pegasus',
            '--flags', 'unattend,onlymissing', '--verbosity', '1', '--stderr'] + extra


def run(command, env, cwd, log, timeout):
    started = time.monotonic()
    try:
        with log.open('ab') as stream:
            proc = subprocess.run(command, cwd=cwd, env=env, stdout=stream, stderr=subprocess.STDOUT,
                                  stdin=subprocess.DEVNULL, timeout=timeout)
        return proc.returncode, time.monotonic() - started, None
    except (OSError, subprocess.TimeoutExpired) as exc:
        return None, time.monotonic() - started, type(exc).__name__


def evaluate(label, roms, cache, names, returncode, elapsed, error, log_text, launches):
    snap = cache_links(cache)
    per_rom = {}
    for name, shared in names:
        key = str((roms / name).resolve())
        per_rom[name] = {'cached': snap['links'].get(key) is True,
                         'mentioned_in_log': Path(name).stem in log_text}
    unexpected = sorted(p for p in snap['links'] if not any(p == str((roms / n).resolve()) for n, _ in names))
    return {'form': label, 'launches': launches, 'returncode': returncode, 'seconds': round(elapsed, 2),
            'exception': error, 'db_valid': snap['db_valid'], 'quickid_valid': snap['quickid_valid'],
            'per_rom': per_rom, 'unexpected_cache_paths': unexpected, 'cache_paths': sorted(snap['links'])[:20],
            'limits_queries': len(re.findall(r'Fetching limits', log_text)),
            'platform_runs': len(re.findall(r'Processing platform|Starting scraping run', log_text))}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app-dir')
    parser.add_argument('--output-root', default='/mnt/sdcard/scrappy-batched-fetch-tests')
    parser.add_argument('--timeout', type=int, default=120)
    args = parser.parse_args()
    app = find_app(args.app_dir)
    out = Path(args.output_root).resolve()
    for forbidden in (app,):
        if out == forbidden or forbidden in out.parents:
            parser.error('Output must be outside the application directory.')
    out.mkdir(parents=True, exist_ok=True)
    run_dir = Path(tempfile.mkdtemp(prefix='probe-', dir=out))
    print('Probe output:', run_dir, flush=True)
    binary = app / 'bin/Skyscraper.aarch64'
    private = run_dir
    roms = private / 'roms'
    roms.mkdir()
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
    import_root, names = build_fixture(roms, native)
    config = private / 'config.ini'
    config.write_text('[main]\nvideos=false\nmanuals=false\nunattend=true\ngameListBackup=false\nimportFolder=%s\n'
                      % import_root, encoding='utf-8')
    shutil.copy2(config, native / 'config.ini')
    env = dict(os.environ, HOME=str(home), XDG_DATA_HOME=str(home), QT_QPA_PLATFORM='offscreen', NO_COLOR='1',
               QT_PLUGIN_PATH=str(app / 'bin/plugins'),
               LD_LIBRARY_PATH='/usr/lib:/usr/lib/aarch64-linux-gnu:' + str(app / 'bin/libs.aarch64'))
    before = tree_hash(roms)

    help_log = run_dir / 'help.log'
    run([str(binary), '--help'], env, str(app), help_log, 30)
    help_text = help_log.read_text(encoding='utf-8', errors='replace')
    version = next((line.strip() for line in help_text.splitlines() if re.search(r'v\d+\.\d+', line)), '')
    keep = [line.strip() for line in help_text.splitlines()
            if re.search(r'includefrom|excludefrom|filename|startat|--flags|-s ', line)][:12]
    print('Engine:', version, flush=True)

    forms = []

    def fresh(label):
        target = run_dir / label
        for directory in ('cache', 'gamelist', 'media'):
            (target / directory).mkdir(parents=True)
        return target, target / 'cache', run_dir / (label + '.log')

    # Control: today's per-ROM process.
    target, cache, log = fresh('single')
    elapsed_total, last_rc, launches, error = 0.0, 0, 0, None
    for name, _ in names:
        rc, elapsed, err = run(engine_command(binary, config, roms, cache, [name if not name.startswith('-') else str((roms / name).resolve())]), env, str(app), log, args.timeout)
        elapsed_total += elapsed
        launches += 1
        last_rc = rc if rc not in (None, 0) else last_rc
        error = err or error
    text = log.read_text(encoding='utf-8', errors='replace')
    forms.append(evaluate('single', roms, cache, names, last_rc, elapsed_total, error, text, launches))
    print(json.dumps(forms[-1], ensure_ascii=False), flush=True)

    def positional(name):
        return str((roms / name).resolve()) if name.startswith('-') else name

    # Several literal positional arguments, one process.
    target, cache, log = fresh('multi')
    rc, elapsed, err = run(engine_command(binary, config, roms, cache, [positional(n) for n, _ in names]), env, str(app), log, args.timeout)
    forms.append(evaluate('multi', roms, cache, names, rc, elapsed, err, log.read_text(encoding='utf-8', errors='replace'), 1))
    print(json.dumps(forms[-1], ensure_ascii=False), flush=True)

    # Include-list manifests: names without adjacent spaces, then the adjacent-space name alone.
    safe = [(n, sh) for n, sh in names if '  ' not in n]
    adjacent = [(n, sh) for n, sh in names if '  ' in n]
    for label, group in (('include-safe', safe), ('include-adjacent', adjacent)):
        if not group:
            continue
        target, cache, log = fresh(label)
        manifest = target / 'include.txt'
        manifest.write_bytes(('\n'.join(n for n, _ in group) + '\n').encode('utf-8'))
        rc, elapsed, err = run(engine_command(binary, config, roms, cache, ['--includefrom', str(manifest)]), env, str(app), log, args.timeout)
        forms.append(evaluate(label, roms, cache, group, rc, elapsed, err, log.read_text(encoding='utf-8', errors='replace'), 1))
        print(json.dumps(forms[-1], ensure_ascii=False), flush=True)

    # Multi with one missing ROM in the middle: do the others still resolve?
    target, cache, log = fresh('multi-miss')
    mixed = [positional(n) for n, _ in names[:2]] + [MISSING] + [positional(n) for n, _ in names[2:4]]
    rc, elapsed, err = run(engine_command(binary, config, roms, cache, mixed), env, str(app), log, args.timeout)
    record = evaluate('multi-miss', roms, cache, names[:2] + names[2:4], rc, elapsed, err,
                      log.read_text(encoding='utf-8', errors='replace'), 1)
    record['missing_name_in_log'] = MISSING in log.read_text(encoding='utf-8', errors='replace')
    forms.append(record)
    print(json.dumps(record, ensure_ascii=False), flush=True)

    # Código do produto (lib.fetch_batch + lib.scrape_outcome) contra o motor real, com um processo por lote.
    repo = Path(__file__).resolve().parent.parent

    def product_run(label, group_names):
        target, cache, log = fresh(label)
        base = ' '.join(['env', 'HOME=' + shlex.quote(str(home)), 'XDG_DATA_HOME=' + shlex.quote(str(home)),
                         'QT_QPA_PLATFORM=offscreen', 'NO_COLOR=1', 'QT_PLUGIN_PATH=' + shlex.quote(str(app / 'bin/plugins')),
                         'LD_LIBRARY_PATH=' + shlex.quote(env['LD_LIBRARY_PATH']), shlex.quote(str(binary)),
                         '-p', 'megadrive', '-s', 'import', '-c', shlex.quote(str(config)), '-i', shlex.quote(str(roms)),
                         '-d', shlex.quote(str(cache)), '-g', shlex.quote(str(target / 'gamelist')),
                         '-o', shlex.quote(str(target / 'media')), '-f', 'pegasus', '--flags', 'unattend,onlymissing',
                         '--verbosity', '1', '--stderr'])
        penv = dict(os.environ, PROBE_ENGINE_BASE=base, PROBE_ROM_DIR=str(roms), PROBE_NAMES='\n'.join(group_names))
        started = time.monotonic()
        out = subprocess.run([sys.executable, str(repo / 'scripts/run_lua_tests.py'), '--lua-lib',
                              str(app / 'bin/libs.aarch64/libluajit-5.1.so.2'), str(repo / 'scripts/batch_fetch_command.lua')],
                             cwd=str(repo), env=penv, capture_output=True, text=True)
        elapsed = time.monotonic() - started
        lines = out.stdout.splitlines()
        events = {}
        for line in lines:
            if line.startswith('EVENT:'):
                task_a, task_b, outcome, category, source = line[len('EVENT:'):].split(':', 4)
                events[source] = {'task': task_a + ':' + task_b, 'outcome': outcome, 'category': category}
        snap = cache_links(cache)
        per_rom = {}
        for name in group_names:
            key = str((roms / name).resolve())
            per_rom[name] = {'event': events.get(str(roms / name)), 'cached': snap['links'].get(key) is True}
        record = {'form': label, 'seconds': round(elapsed, 2), 'lua_rc': out.returncode,
                  'summary': [l for l in lines if l.startswith(('RESULT:', 'STOP:'))], 'stderr': out.stderr[-300:],
                  'per_rom': per_rom, 'unexpected_cache_paths': sorted(
                      p for p in snap['links'] if not any(p == str((roms / n).resolve()) for n in group_names))}
        forms.append(record)
        print(json.dumps(record, ensure_ascii=False), flush=True)

    product_run('product-batch', [n for n, _ in names])
    product_run('product-miss', [n for n, _ in names[:3]] + [MISSING])

    after = tree_hash(roms)
    summary = {'engine': version, 'help_excerpt': keep, 'fixture_count': len(names), 'sources_unchanged': before == after,
               'forms': forms}
    (run_dir / 'report.json').write_text(json.dumps(summary, ensure_ascii=False, indent=2), encoding='utf-8')
    print('Report:', run_dir / 'report.json', flush=True)
    return 0


if __name__ == '__main__':
    sys.exit(main())

#!/usr/bin/env python3
"""Smoke de release no RG35XX (add-multi-provider-scheduling, tarefa 3.3).

  python3 release_smoke.py init <pacote.tar>   via SSH: cria a cópia isolada
  python3 release_smoke.py run                 pelo menu do muOS (launcher da cópia)

Usa quatro ROMs copiadas e cache, catálogo, checkpoint e configuração próprios.
Um produtor em todas as etapas, menos a última (paralelo opcional). Só a conta
ScreenScraper fica na cópia até lá. Nunca imprime credenciais.
"""
import configparser, hashlib, json, os, pathlib, re, shutil, subprocess, sys, tarfile, threading, time

LIVE = pathlib.Path('/mnt/mmc/MUOS/application/Scrappy')
FIXTURE = LIVE.parent / 'ScrappyReleaseSmoke20261222'
APP = FIXTURE / '.scrappy'
ROOT = pathlib.Path('/mnt/sdcard/scrappy-release-smoke-20261222')
CATALOGUE = pathlib.Path('/run/muos/storage/info/catalogue')
SOURCES = pathlib.Path('/mnt/sdcard/Roms')
ROMS = {'A2600': ('Asteroids (1981) (Atari) [!].a26', 'Breakout (USA).a26'),
        'GBA': ('Advance Wars (USA) (Rev 1).zip', 'Metroid Fusion (USA).zip')}
TOTAL = 4
PROVIDERS = ('screenscraper', 'thegamesdb', 'igdb')
ACCOUNT_KEYS = re.compile(r'(?i)cred|user|pass|key|secret|token|client')


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def tree(path):
    return {str(p.relative_to(path)): sha(p) for p in sorted(path.rglob('*')) if p.is_file()} if path.is_dir() else {}


def ini(path):
    cfg = configparser.ConfigParser(interpolation=None, strict=False, delimiters=('=',))
    cfg.optionxform = str
    cfg.read(path, encoding='utf-8')
    return cfg


def save(cfg, path):
    with path.open('w', encoding='utf-8') as f:
        cfg.write(f)


def app_running():
    return subprocess.run(['pidof', 'love', 'Skyscraper.aarch64', 'Skyscraper'], stdout=subprocess.DEVNULL).returncode == 0


def init(package):
    assert not app_running(), 'feche o Scrappy antes'
    assert not FIXTURE.exists() and not ROOT.exists(), 'a cópia já existe'
    skip = shutil.ignore_patterns('data', 'logs', 'tests', 'scrappy.log', '*.bak*', '__pycache__')
    shutil.copytree(LIVE / '.scrappy', APP, ignore=skip)
    if (LIVE / 'glyph').is_dir():
        shutil.copytree(LIVE / 'glyph', FIXTURE / 'glyph')
    for name in ('lib', 'scenes', 'helpers'):
        shutil.rmtree(APP / name)
    with tarfile.open(package) as tar:
        for m in tar.getmembers():
            p = pathlib.PurePosixPath(m.name)
            assert not p.is_absolute() and '..' not in p.parts and (m.isfile() or m.isdir())
        tar.extractall(APP)
    with (APP / 'main.lua').open('a') as f:
        f.write('\nif os.getenv("SCRAPPY_SMOKE_OUT") then require("release_smoke_driver") end\n')
    (APP / 'logs').mkdir()
    (APP / 'data').mkdir()
    launcher = (LIVE / 'mux_launch.sh').read_text()
    start = '"$LOVE_BINARY" . "$SCREEN_RESOLUTION" > "$LOG_FILE" 2>&1'
    assert launcher.count(start) == 1 and launcher.count('APP_NAME="Scrappy"') == 1
    launcher = launcher.replace('APP_NAME="Scrappy"', 'APP_NAME="%s"' % FIXTURE.name).replace(
        '# HELP: Scrappy', '# HELP: Scrappy Release Smoke').replace(
        start, 'SMOKE_RESOLUTION="$SCREEN_RESOLUTION" python3 -u "$APP_GAME_DIRECTORY/release_smoke.py" run > "%s/runner.log" 2>&1' % ROOT)
    (FIXTURE / 'mux_launch.sh').write_text(launcher)
    for p in (FIXTURE / 'mux_launch.sh', APP / 'bin/love', APP / 'bin/Skyscraper.aarch64'):
        p.chmod(0o755)
    for folder, names in ROMS.items():
        (ROOT / 'roms' / folder).mkdir(parents=True)
        for n in names:
            shutil.copy2(SOURCES / folder / n, ROOT / 'roms' / folder / n)
    # Configurações de partida: privadas da cópia, no eMMC/SD do aparelho.
    (ROOT / 'base').mkdir()
    for n in ('config.ini', 'skyscraper_config.ini'):
        shutil.copy2(LIVE / '.scrappy' / n, ROOT / 'base' / n)
    print('PRONTO', FIXTURE, ROOT)


def app_config(run, changes, drop=()):
    cfg = ini(ROOT / 'base/config.ini')
    for section in ('pipelineProviderRoutes', 'pipelineProviderCaps'):
        cfg.remove_section(section)
    for k in drop:
        cfg.remove_option('main', k)
    for section in ('overrides', 'platformPaths', 'platformsSelected'):
        if not cfg.has_section(section):
            cfg.add_section(section)
    for k in cfg['platformsSelected']:
        cfg['platformsSelected'][k] = '0'
    for folder in ROMS:
        cfg['platformsSelected'][folder] = '1'
        cfg['platformPaths'][folder] = str(ROOT / 'roms' / folder)
    for section, values in changes.items():
        if not cfg.has_section(section):
            cfg.add_section(section)
        cfg[section].update(values)
    save(cfg, APP / 'config.ini')


def engine_config(cache, output, accounts):
    cfg = ini(ROOT / 'base/skyscraper_config.ini')
    for p in PROVIDERS:
        if p not in accounts and cfg.has_section(p):
            for k in cfg[p]:
                if ACCOUNT_KEYS.search(k):
                    cfg[p][k] = '""'
    cfg['main'].update({'cacheFolder': '"%s"' % cache, 'gameListFolder': '"%s"' % output})
    save(cfg, APP / 'skyscraper_config.ini')


def sample(stop, peaks):
    """Pico de processos de fetch (-s <provedor>) simultâneos."""
    while not stop.is_set():
        now = {}
        for p in pathlib.Path('/proc').iterdir():
            if not p.name.isdecimal():
                continue
            try:
                args = (p / 'cmdline').read_bytes().split(b'\0')
            except OSError:
                continue
            if b'Skyscraper' in args[0] and b'-s' in args:
                name = args[args.index(b'-s') + 1].decode()
                now[name] = now.get(name, 0) + 1
        for name, n in now.items():
            peaks[name] = max(peaks.get(name, 0), n)
        peaks['total'] = max(peaks.get('total', 0), sum(now.values()))
        stop.wait(0.3)


def launch(d, action, timeout=300):
    d.mkdir(parents=True, exist_ok=True)
    for old in (APP / 'logs').glob('*'):
        old.unlink()
    env = dict(os.environ, SCRAPPY_SMOKE_ACTION=action, SCRAPPY_SMOKE_OUT=str(d / 'driver.txt'))
    stop, peaks, begin = threading.Event(), {}, time.time()
    t = threading.Thread(target=sample, args=(stop, peaks), daemon=True)
    t.start()
    try:
        with (d / 'launcher.log').open('wb') as f:
            rc = subprocess.run([str(APP / 'bin/love'), '.', os.environ['SMOKE_RESOLUTION']], cwd=APP, env=env,
                                stdout=f, stderr=f, timeout=timeout).returncode
    except subprocess.TimeoutExpired:
        rc = 'timeout'
    stop.set()
    t.join(3)
    log = ''
    for p in sorted((APP / 'logs').glob('*.log')):
        log += p.read_text(errors='replace')
        shutil.move(str(p), str(d / p.name))
    text = (d / 'driver.txt').read_text() if (d / 'driver.txt').is_file() else ''
    r = dict(line.split('=', 1) for line in text.splitlines() if '=' in line)
    fetches = {}
    for m in re.finditer(r'Generated command:.* -s (\w+) ', log):
        fetches[m.group(1)] = fetches.get(m.group(1), 0) + 1
    m = re.findall(r'\(scrappy\) ((?:Completed|Finished with issues|Partial run)[^\r\n]*)', log)
    r.update(rc=rc, wall=round(time.time() - begin, 1), fetches=fetches, peaks=peaks, summary=m[-1] if m else '',
             checkpoint=re.findall(r'\(scrappy\) (Checkpoint[^\r\n]*)', log),
             plan=re.findall(r'\(scrappy\) (Producers: [^\r\n]*)', log), orphans=app_running())
    r['verified'] = int((re.search(r'(\d+) of \d+ ROMs verified', r['summary']) or [0, -1])[1])
    return r


def run():
    assert not app_running(), 'Scrappy em execução'
    base = ROOT / time.strftime('run-%H%M%S')
    base.mkdir()
    marker = base / 'marker'
    marker.touch()
    live = {n: sha(LIVE / '.scrappy' / n) for n in ('config.ini', 'skyscraper_config.ini')}
    live_job = tree(LIVE / '.scrappy/data/checkpoints')
    roms = tree(ROOT / 'roms')
    results, checks = {}, []

    def check(name, ok, detail=''):
        checks.append((name, bool(ok), str(detail)))
        print('PASS' if ok else 'FAIL', name, detail, flush=True)

    def scenario(name, action, mode='consumer', space=None, main=None, extra=None, accounts=('screenscraper',), cold=False, cache=None):
        space = base / (space or name)
        cache = cache or space / 'cache'
        for p in (space / 'catalogue', space / 'output', cache):
            p.mkdir(parents=True, exist_ok=True)
        if cold:
            shutil.rmtree(APP / 'data/checkpoints', ignore_errors=True)
        settings = {'scrapePipelineMode': mode, 'pipelineProducers': '1', 'pipelineOverlap': '0', 'resumeJobs': '1',
                    'pipelineFetchBatchSize': '1', 'offlineMode': '0', 'scraperModule': 'screenscraper',
                    'hideCoreReminder': '1', 'timingDiagnostics': '1'}
        settings.update(main or {})
        changes = {'main': settings, 'overrides': {'cataloguePath': str(space / 'catalogue')}}
        changes.update(extra or {})
        app_config(base, changes)
        engine_config(cache, space / 'output', accounts)
        r = launch(base / 'logs' / name, action)
        r['catalogue'] = tree(space / 'catalogue')
        results[name] = r
        print('==', name, {k: v for k, v in r.items() if k != 'catalogue'}, 'files=%d' % len(r['catalogue']), flush=True)
        check(name + ': encerrou limpo', r['rc'] == 0 and not r['orphans'] and 'driver_error' not in r, r.get('result'))
        return r

    def complete(name, r):
        check(name + ': %d/%d verificadas' % (TOTAL, TOTAL), r['verified'] == TOTAL and r.get('run_status') == 'finished', r['summary'])

    def guarded(fn):
        try:
            fn()
        except Exception as e:  # uma etapa com falha não impede as seguintes
            check(fn.__name__ + ': exceção', False, repr(e))

    def install():
        for n in ('config.ini', 'skyscraper_config.ini'):
            (APP / n).unlink(missing_ok=True)
        r = results['instalacao'] = launch(base / 'logs/instalacao', 'boot')
        print('== instalacao', r, flush=True)
        made = ini(APP / 'config.ini')
        check('instalação nova: um produtor, Classic', r.get('producers') == '1' and r.get('mode') == 'classic' and
              made.get('main', 'pipelineProducers', fallback='') == '1' and r.get('warnings') == '0', r.get('result'))
        check('instalação nova: sem rotas ativas', not made.has_section('pipelineProviderRoutes') or not made.items('pipelineProviderRoutes'))

    def upgrade():
        old = ini(ROOT / 'base/config.ini')
        keys = [k for k in old['main'] if k.startswith('pipelineProducer') or k == 'pipelineOverlap']
        for k in keys:
            old.remove_option('main', k)
        save(old, APP / 'config.ini')
        engine_config(base / 'upgrade/cache', base / 'upgrade/output', ('screenscraper',))
        before = {s: dict(old[s]) for s in old.sections()}
        r = results['atualizacao'] = launch(base / 'logs/atualizacao', 'boot')
        print('== atualizacao', r, flush=True)
        after = ini(APP / 'config.ini')
        lost = [(s, k) for s in before for k, v in before[s].items() if after.get(s, k, fallback=None) != v]
        check('atualização: um produtor, modo mantido', r.get('producers') == '1' and r.get('mode') == before['main'].get('scrapePipelineMode') and
              r.get('warnings') == '0', '%s; sem %s' % (r.get('result'), keys))
        check('atualização: demais opções preservadas', not lost, lost[:5])

    def classic():
        r = scenario('classic', 'run', mode='classic', cold=True)
        complete('classic', r)
        check('classic: só ScreenScraper', set(r['fetches']) == {'screenscraper'}, r['fetches'])

    def consumer():
        r = scenario('consumer', 'run', cold=True)
        complete('consumer', r)
        check('consumer: um fetch por vez', r['peaks'].get('total') == 1 and r['fetches'] == {'screenscraper': TOTAL}, (r['peaks'], r['fetches']))
        check('consumer: plano com um produtor', any(p.startswith('Producers: 1 (requested 1)') for p in r['plan']), r['plan'])

    def offline():
        cache = base / 'consumer/cache'
        r = scenario('offline', 'run', cold=True, cache=cache, main={'offlineMode': '1'})
        complete('offline', r)
        check('offline: nenhum fetch', not r['fetches'] and not r['peaks'].get('total'), r['fetches'])
        check('offline: catálogo igual ao consumer', r['catalogue'] and r['catalogue'] == results['consumer']['catalogue'], len(r['catalogue']))

    def cancel():
        r = scenario('cancelar', 'cancel', space='retomada', cold=True, main={'pipelineBatchTarget': '1'})
        check('cancelar: parou no meio', r.get('run_status') == 'cancelled' and 0 < r['verified'] < TOTAL and
              r.get('termination_unconfirmed') == 'false', (r.get('cancel_at'), r['summary']))
        shutil.copytree(APP / 'data/checkpoints', base / 'checkpoint-cancelado')

    route = {'pipelineProviderRoutes': {'A2600': 'thegamesdb'}}

    def changed():
        before = tree(APP / 'data/checkpoints')
        r = scenario('rota-alterada', 'prompt_cancel', space='retomada', main={'offlineMode': '1', 'pipelineBatchTarget': '1'}, extra=route)
        check('rota alterada: retomada recusada', r.get('prompt') == 'incompatible' and r.get('prompt_closed') == 'true', r.get('prompt'))
        check('rota alterada: B mantém o checkpoint', before and before == tree(APP / 'data/checkpoints'))

    def resume():
        done = results['cancelar']['verified']
        r = scenario('retomar', 'run', space='retomada', main={'pipelineBatchTarget': '1'})
        complete('retomar', r)
        check('retomar: ofereceu retomada', r.get('prompt') == 'resume' and r.get('prompt_rows') == str(done), (r.get('prompt'), r.get('prompt_rows')))
        check('retomar: não refez o concluído', sum(r['fetches'].values()) <= TOTAL - done, r['fetches'])
        check('retomar: catálogo igual ao consumer', r['catalogue'] and r['catalogue'] == results['consumer']['catalogue'], len(r['catalogue']))

    def restart():
        shutil.rmtree(APP / 'data/checkpoints')
        shutil.copytree(base / 'checkpoint-cancelado', APP / 'data/checkpoints')
        r = scenario('replanejar', 'run', space='retomada', main={'offlineMode': '1', 'pipelineBatchTarget': '1'}, extra=route)
        complete('replanejar', r)
        check('replanejar: recomeço explícito', r.get('prompt') == 'incompatible' and any('choice: restart' in c for c in r['checkpoint']) and not r['fetches'], r['checkpoint'])
        check('replanejar: job anterior guardado', (APP / 'data/checkpoints/previous/job.txt').is_file())

    def parallel():
        r = scenario('paralelo', 'run', cold=True, accounts=('screenscraper', 'thegamesdb'),
                     main={'pipelineProducers': '2', 'pipelineOverlap': '1', 'engineWorkspaces': '1'},
                     extra={'pipelineProviderRoutes': {'A2600': 'thegamesdb', 'GBA': 'screenscraper'},
                            'pipelineProviderCaps': {'thegamesdb': '1', 'screenscraper': '1'}})
        complete('paralelo', r)
        p = r['peaks']
        check('paralelo: dois provedores, um fetch cada, sem IGDB', r['fetches'] == {'thegamesdb': 2, 'screenscraper': 2} and
              p.get('total') == 2 and p.get('thegamesdb') == 1 and p.get('screenscraper') == 1, (r['fetches'], p))

    for fn in (install, upgrade, classic, consumer, offline, cancel, changed, resume, restart, parallel):
        guarded(fn)
    check('app principal: configuração e checkpoint intactos', live == {n: sha(LIVE / '.scrappy' / n) for n in live} and
          live_job == tree(LIVE / '.scrappy/data/checkpoints'))
    touched = subprocess.run(['find', str(CATALOGUE) + '/', '-type', 'f', '-newer', str(marker)], capture_output=True, text=True).stdout.split('\n')
    check('catálogo real intacto', not [x for x in touched if x], len([x for x in touched if x]))
    check('ROMs copiadas intactas', roms == tree(ROOT / 'roms'))
    (base / 'results.json').write_text(json.dumps({'checks': checks, 'results': results}, indent=1, ensure_ascii=False))
    print('RESULTADO %d/%d' % (sum(c[1] for c in checks), len(checks)), base, flush=True)


if __name__ == '__main__':
    init(sys.argv[2]) if sys.argv[1] == 'init' else run()

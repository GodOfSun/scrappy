#!/usr/bin/env python3
"""Mixed valid/missing/valid Classic generation probe; offline, isolated outputs."""
import argparse
import os
import json
import pathlib
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile

from parallel_cache_probe import find_app, read_ini, unquote, select_roms, inspect_cache

LUA = r"""
package.loaded["globals"] = true
SKYSCRAPER_ERRORS = {"No such file or directory", "No files to process in cache",
    "Couldn't read artwork xml file", "Couldn't create cache folders", "Cannot continue!"}
local O = require("lib.scrape_outcome")
local L = require("lib.scrape_ledger")
local P = require("lib.parser")
local paths = require("lib.rom_paths")
local ledger = L.new("device-probe")
local root = assert(os.getenv("SCRAPPY_PROBE_ROM_ROOT"))
local results = assert(io.open("events.tsv", "w"))
for i = 1, 3 do
    local filename = assert(os.getenv("SCRAPPY_PROBE_ROM_" .. i))
    local source = paths.source(root, filename)
    local entry = {source_path=source, filename=filename}
    ledger:add(entry)
    local request = {run_id="device-probe", task_id="g" .. i, source_path=source, filename=filename,
        rom_path=root, command=assert(os.getenv("SCRAPPY_PROBE_CMD_" .. i))}
    ledger:register(entry, "generate", request.task_id)
    local logfile = assert(io.open("generation-" .. i .. ".log", "w"))
    local result = O.retry(function()
        return O.execute(request, "generate", P, function(s) return s end,
            function(line) logfile:write(line, "\n") end, function() return false end)
    end, function() error("offline probe must not require backoff") end, function() return false end)
    logfile:close()
    local event = O.event(request, "generate", result.outcome, result.category, result.error, result.title)
    assert(ledger:accept(event))
    results:write(tostring(i), "\t", event.outcome, "\t", event.category or "", "\t", filename, "\n")
    results:flush()
    if result.category == "infrastructure" or result.category == "rate_limit" then
        error("Unexpected infrastructure failure: " .. tostring(result.error))
    end
end
local counts = ledger:summary()
results:close()
assert(counts.total == 3 and counts.success == 2 and counts.failed + counts.skipped == 1
    and counts.pending == 0, "Mixed run summary incorrect")
print("Mixed run: 3 total, 2 successful, 1 failed/skipped, 0 pending")
"""

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app-dir")
    parser.add_argument("--rom-dir", default="/mnt/sdcard/Roms/NEOGEO")
    parser.add_argument("--platform", default="neogeo")
    parser.add_argument("--output-root", default="/mnt/sdcard/scrappy-fault-tests")
    parser.add_argument("--timeout", type=int, default=180)
    args = parser.parse_args()
    repo = pathlib.Path(__file__).resolve().parent.parent
    app = find_app(args.app_dir)
    cfg = read_ini(app / "skyscraper_config.ini")
    cache_root = pathlib.Path(unquote(cfg.get("main", "cacheFolder", fallback="data/cache")))
    source = ((cache_root if cache_root.is_absolute() else app / cache_root) / args.platform).resolve()
    rom_dir = pathlib.Path(args.rom_dir).resolve()
    root = pathlib.Path(args.output_root).resolve()
    if any(root == p or p in root.parents for p in (app, source, rom_dir)):
        raise ValueError("Output must be outside application, ROMs and live cache")
    valid = select_roms(source, rom_dir, 2)
    missing = "__scrappy_missing_rom_probe__.zip"
    if (rom_dir / missing).exists():
        raise ValueError("Missing ROM fixture already exists; stop without changes")
    before = inspect_cache(source)
    before_roms = [(p.stat().st_size, p.stat().st_mtime_ns) for p in valid]
    root.mkdir(parents=True, exist_ok=True)
    run = pathlib.Path(tempfile.mkdtemp(prefix="probe-", dir=root))
    print("Probe output:", run, flush=True)
    cache = run / "cache" / args.platform
    cache.parent.mkdir()
    shutil.copytree(source, cache)
    with tempfile.TemporaryDirectory(prefix="scrappy-fault-config-") as td:
        private = pathlib.Path(td)
        home = private / "home"
        static = app / "static/.skyscraper"
        native = home / ".skyscraper"
        native.mkdir(parents=True)
        for entry in static.iterdir():
            if entry.is_file() and entry.name != "config.ini":
                shutil.copy2(entry, native / entry.name)
            elif entry.name == "resources" and entry.is_dir():
                shutil.copytree(entry, native / entry.name)
        config = private / "config.ini"
        config.write_text("[main]\nvideos=false\nmanuals=false\nunattend=true\ngameListBackup=false\n")
        shutil.copy2(config, native / "config.ini")
        environment = dict(os.environ, HOME=str(home), XDG_DATA_HOME=str(home), QT_QPA_PLATFORM="offscreen",
            NO_COLOR="1", QT_PLUGIN_PATH=str(app / "bin/plugins"),
            LD_LIBRARY_PATH="/usr/lib:/usr/lib/aarch64-linux-gnu:" + str(app / "bin/libs.aarch64"),
            LUA_PATH=str(repo / "?.lua") + ";" + str(repo / "?/init.lua") + ";;",
            SCRAPPY_PROBE_ROM_ROOT=str(rom_dir))
        shutil.copytree(repo / "lib", run / "lib")
        (run / "mixed.lua").write_text(LUA, encoding="utf-8")
        filenames = [valid[0].name, missing, valid[1].name]
        for index, filename in enumerate(filenames, 1):
            output = run / f"generation-{index}"
            media = output / "media"
            media.mkdir(parents=True)
            command = [str(app / "bin/Skyscraper.aarch64"), "-p", args.platform, "-c", str(config),
                "-i", str(rom_dir), "-d", str(cache), "-g", str(output), "-o", str(media),
                "-a", str(app / "templates/Cover 2D.xml"), "-f", "pegasus", "-t", "1",
                "--flags", "unattend", "--refresh", filename]
            environment[f"SCRAPPY_PROBE_CMD_{index}"] = " ".join(shlex.quote(x) for x in command)
            environment[f"SCRAPPY_PROBE_ROM_{index}"] = filename
        runner = [sys.executable, str(repo / "scripts/run_lua_tests.py"), "--lua-lib",
            str(app / "bin/libs.aarch64/libluajit-5.1.so.2"), "mixed.lua"]
        child = subprocess.Popen(runner, cwd=run, env=environment, start_new_session=True)
        try:
            rc = child.wait(timeout=args.timeout)
        except subprocess.TimeoutExpired:
            os.killpg(child.pid, signal.SIGKILL)
            child.wait()
            rc = 124
    events_path = run / "events.tsv"
    events = events_path.read_text().splitlines() if events_path.exists() else []
    pngs = [len(list((run / f"generation-{i}" / "media").rglob("*.png"))) for i in range(1, 4)]
    cache_unchanged = before == inspect_cache(source)
    roms_unchanged = before_roms == [(p.stat().st_size, p.stat().st_mtime_ns) for p in valid]
    passed = rc == 0 and len(events) == 3 and pngs[0] > 0 and pngs[1] == 0 and pngs[2] > 0 and cache_unchanged and roms_unchanged
    report = dict(returncode=rc, events=events, png_counts=pngs, source_cache_unchanged=cache_unchanged,
        source_roms_unchanged=roms_unchanged, passed=passed)
    (run / "report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False))
    print(json.dumps(report, indent=2, ensure_ascii=False), flush=True)
    return 0 if passed else 1

if __name__ == "__main__":
    sys.exit(main())

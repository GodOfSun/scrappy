#!/usr/bin/env python3
"""Compare Classic and serial pipeline generation on two exact cached ROMs."""
import argparse
import json
import os
import pathlib
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

from parallel_cache_probe import find_app, inspect_cache, read_ini, unquote

LUA = r'''
package.loaded["globals"] = true
SKYSCRAPER_ERRORS = {"No such file or directory", "No files to process in cache",
    "Couldn't read artwork xml file", "Couldn't create cache folders", "Cannot continue!"}
local O = require("lib.scrape_outcome")
local Ledger = require("lib.scrape_ledger")
local Pipeline = require("lib.scrape_pipeline")
local parser = require("lib.parser")
local paths = require("lib.rom_paths")
local mode = assert(os.getenv("PROBE_MODE"))
local root = assert(os.getenv("PROBE_ROM_ROOT"))
local ledger = Ledger.new(mode)
local pipeline = mode == "pipeline" and Pipeline.new(2, 2) or nil
local entries = {}
for i = 1, 2 do
    local name = assert(os.getenv("PROBE_ROM_" .. i))
    local entry = {source_path = paths.source(root, name), filename = name, index = i}
    entries[i] = entry; ledger:add(entry)
    if pipeline then pipeline:add(entry, "device-cache", true) end
end
if pipeline then pipeline:seal() end
local function generate(entry)
    local i = entry.index
    local request = {run_id = mode, task_id = "gen" .. i, source_path = entry.source_path,
        filename = entry.filename, rom_path = root, command = assert(os.getenv("PROBE_CMD_" .. i))}
    ledger:register(entry, "generate", request.task_id)
    local log = assert(io.open("generation-" .. i .. ".log", "w"))
    local result = O.execute(request, "generate", parser, function(s) return s end,
        function(line) log:write(line, "\n"); if pipeline then assert(not pipeline:next()) end end,
        function() return false end)
    log:close()
    local event = O.event(request, "generate", result.outcome, result.category, result.error, result.title)
    if pipeline then assert(pipeline:accept_terminal(ledger, event, function() error("offline fetch") end))
    else assert(ledger:accept(event)) end
end
if pipeline then
    while not pipeline:finished() do
        local phase, entry = pipeline:next()
        assert(phase == "generate" and entry, "Offline run scheduled a remote fetch or stalled")
        generate(entry)
    end
    for _, item in ipairs(pipeline.ordered) do assert(item.state == "generated") end
else
    for _, entry in ipairs(entries) do generate(entry) end
end
local output = assert(io.open("events.txt", "w"))
for _, row in ipairs(ledger:report()) do output:write(row, "\n") end
output:close()
local counts = ledger:summary()
assert(counts.total == 2 and counts.success == 2 and counts.pending == 0)
print(mode .. ": 2 generated, 0 pending")
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app-dir")
    parser.add_argument("--rom-dir", default="/mnt/sdcard/Roms/NEOGEO")
    parser.add_argument("--platform", default="neogeo")
    parser.add_argument("--output-root", default="/mnt/sdcard/scrappy-pipeline-tests")
    parser.add_argument("--timeout", type=int, default=180)
    args = parser.parse_args()
    if not args.platform.isalnum() or args.timeout < 1:
        parser.error("Invalid platform or timeout")
    repo = pathlib.Path(__file__).resolve().parent.parent
    app = find_app(args.app_dir)
    config = read_ini(app / "skyscraper_config.ini")
    cache_root = pathlib.Path(unquote(config.get("main", "cacheFolder", fallback="data/cache")))
    source = ((cache_root if cache_root.is_absolute() else app / cache_root) / args.platform).resolve()
    rom_dir = pathlib.Path(args.rom_dir).resolve()
    output_root = pathlib.Path(args.output_root).resolve()
    if any(output_root == p or p in output_root.parents for p in (app, source, rom_dir)):
        raise ValueError("Output must be outside application, ROMs and live cache")
    titles = {e.get("id") for e in ET.parse(source / "db.xml").iter("resource") if e.get("type") == "title"}
    known = {e.get("filepath") for e in ET.parse(source / "quickid.xml").iter("quickid") if e.get("id") in titles}
    roms = sorted(p for p in rom_dir.iterdir() if p.is_file() and str(p) in known)[:2]
    if len(roms) != 2:
        raise ValueError("Need two ROMs with exact source paths and cached titles; choose a different ROM directory")
    before = inspect_cache(source)
    before_roms = [(p.stat().st_size, p.stat().st_mtime_ns) for p in roms]
    output_root.mkdir(parents=True, exist_ok=True)
    run = pathlib.Path(tempfile.mkdtemp(prefix="probe-", dir=output_root))
    print("Probe output:", run, flush=True)
    results = {}
    for mode in ("classic", "pipeline"):
        work = run / mode
        cache = work / "cache" / args.platform
        cache.parent.mkdir(parents=True)
        shutil.copytree(source, cache)
        (work / "compare.lua").write_text(LUA, encoding="utf-8")
        with tempfile.TemporaryDirectory(prefix="scrappy-pipeline-config-") as td:
            private = pathlib.Path(td)
            home = private / "home"
            native = home / ".skyscraper"
            native.mkdir(parents=True)
            for item in (app / "static/.skyscraper").iterdir():
                if item.is_file() and item.name != "config.ini":
                    shutil.copy2(item, native / item.name)
                elif item.name == "resources" and item.is_dir():
                    shutil.copytree(item, native / item.name)
            cfg = private / "config.ini"
            cfg.write_text("[main]\nvideos=false\nmanuals=false\nunattend=true\ngameListBackup=false\n")
            shutil.copy2(cfg, native / "config.ini")
            env = dict(os.environ, HOME=str(home), XDG_DATA_HOME=str(home), QT_QPA_PLATFORM="offscreen",
                NO_COLOR="1", QT_PLUGIN_PATH=str(app / "bin/plugins"),
                LD_LIBRARY_PATH="/usr/lib:/usr/lib/aarch64-linux-gnu:" + str(app / "bin/libs.aarch64"),
                LUA_PATH=str(repo / "?.lua") + ";" + str(repo / "?/init.lua") + ";;",
                PROBE_MODE=mode, PROBE_ROM_ROOT=str(rom_dir))
            for i, rom in enumerate(roms, 1):
                dest = work / f"generation-{i}"
                media = dest / "media"
                media.mkdir(parents=True)
                command = [str(app / "bin/Skyscraper.aarch64"), "-p", args.platform, "-c", str(cfg),
                    "-i", str(rom_dir), "-d", str(cache), "-g", str(dest), "-o", str(media),
                    "-a", str(app / "templates/Cover 2D.xml"), "-f", "pegasus", "-t", "1",
                    "--flags", "unattend", "--refresh", rom.name]
                env[f"PROBE_CMD_{i}"] = " ".join(shlex.quote(x) for x in command)
                env[f"PROBE_ROM_{i}"] = rom.name
            runner = [sys.executable, str(repo / "scripts/run_lua_tests.py"), "--lua-lib",
                str(app / "bin/libs.aarch64/libluajit-5.1.so.2"), "compare.lua"]
            child = subprocess.Popen(runner, cwd=work, env=env, start_new_session=True)
            try:
                rc = child.wait(timeout=args.timeout)
            except subprocess.TimeoutExpired:
                os.killpg(child.pid, signal.SIGKILL)
                child.wait()
                rc = 124
        events = work / "events.txt"
        results[mode] = dict(returncode=rc, events=events.read_text().splitlines() if events.exists() else [],
            png_counts=[len(list((work / f"generation-{i}" / "media").rglob("*.png"))) for i in (1, 2)])
    unchanged = before == inspect_cache(source)
    unchanged_roms = before_roms == [(p.stat().st_size, p.stat().st_mtime_ns) for p in roms]
    classic, pipeline = results["classic"], results["pipeline"]
    passed = (classic == pipeline and classic["returncode"] == 0 and len(classic["events"]) == 2
        and all(n > 0 for n in classic["png_counts"]) and unchanged and unchanged_roms)
    report = dict(results=results, source_cache_unchanged=unchanged, source_roms_unchanged=unchanged_roms, passed=passed)
    (run / "report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False))
    print(json.dumps(report, indent=2, ensure_ascii=False), flush=True)
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())

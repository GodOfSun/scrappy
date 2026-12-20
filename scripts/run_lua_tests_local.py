#!/usr/bin/env python3
"""Run Scrappy Lua test files on a PC with LuaJIT 2.1 via the `lupa` package.

Usage (from the scrappy folder):
    python scripts/run_lua_tests_local.py tests/test_*.lua syntax:scenes/main.lua

A "syntax:" prefix only compiles the file. Exits 1 if any file fails.
The device-side equivalent is scripts/run_lua_tests.py (installed LuaJIT).
"""
import pathlib
import sys

try:
    from lupa import luajit21 as lua_impl
except ImportError:  # older lupa exposes a single runtime
    import lupa as lua_impl


def main(files):
    root = pathlib.Path(__file__).resolve().parents[1]
    import os
    os.chdir(root)
    failures = 0
    for name in files:
        runtime = lua_impl.LuaRuntime(unpack_returned_tuples=True)
        runtime.execute('package.path = "./?.lua;./?/init.lua;" .. package.path')
        syntax_only = name.startswith("syntax:")
        path = name[len("syntax:"):] if syntax_only else name
        try:
            if syntax_only:
                runtime.eval('function(p) local f, e = loadfile(p); if not f then error(e) end end')(path)
            else:
                runtime.eval('function(p) return dofile(p) end')(path)
            print(f"{name}: OK", flush=True)
        except Exception as exc:  # LuaError carries the Lua traceback
            failures += 1
            print(f"{name}: FAIL {exc}", flush=True)
    return 1 if failures else 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1:]))

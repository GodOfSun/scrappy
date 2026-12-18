#!/usr/bin/env python3
"""Run Lua test files using the installed Scrappy LuaJIT shared library."""
import argparse
import ctypes
import pathlib
import sys

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua-lib", default="/run/muos/storage/application/Scrappy/.scrappy/bin/libs.aarch64/libluajit-5.1.so.2")
    parser.add_argument("files", nargs="+")
    args = parser.parse_args()
    lua = ctypes.CDLL(args.lua_lib)
    lua.luaL_newstate.restype = ctypes.c_void_p
    lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
    lua.luaL_loadfile.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
    lua.luaL_loadfile.restype = ctypes.c_int
    lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
    lua.lua_pcall.restype = ctypes.c_int
    lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
    lua.lua_tolstring.restype = ctypes.c_char_p
    lua.lua_close.argtypes = [ctypes.c_void_p]
    for filename in args.files:
        state = lua.luaL_newstate()
        if not state:
            raise RuntimeError("luaL_newstate failed")
        try:
            lua.luaL_openlibs(state)
            load_only = filename.startswith("syntax:")
            path = pathlib.Path(filename[len("syntax:"):] if load_only else filename)
            rc = lua.luaL_loadfile(state, str(path).encode())
            if not rc and not load_only:
                rc = lua.lua_pcall(state, 0, 0, 0)
            if rc:
                print(f"{filename}: {lua.lua_tolstring(state, -1, None).decode(errors='replace')}", file=sys.stderr)
                return 1
            print(f"{filename}: OK", flush=True)
        finally:
            lua.lua_close(state)
    return 0

if __name__ == "__main__":
    sys.exit(main())

"""Compile source and round-trip actual Lua 5.1 bytecode without executing addons."""

from __future__ import annotations

import argparse
from pathlib import Path
import sys


TOOLS = Path(__file__).resolve().parent
ABI = f"cp{sys.version_info.major}{sys.version_info.minor}"
sys.path.insert(0, str(TOOLS / ".python-packages" / ABI))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", type=Path, nargs="*")
    parser.add_argument("--self-check", action="store_true")
    args = parser.parse_args()
    try:
        import lupa
        from lupa.lua51 import LuaRuntime
    except ImportError as error:
        print(f"FAIL: mandatory Lua 5.1 compiler unavailable: {error}", file=sys.stderr)
        print("Run tools/OfflineTests/Initialize-Lua51.ps1 with the configured PythonExe.", file=sys.stderr)
        return 1
    if lupa.__version__ != "2.6":
        print(f"FAIL: expected pinned Lupa 2.6, found {lupa.__version__}", file=sys.stderr)
        return 1
    lua = LuaRuntime(unpack_returned_tuples=True, encoding=None)
    if lua.eval(b"_VERSION") != b"Lua 5.1":
        print("FAIL: compiler is not Lua 5.1", file=sys.stderr)
        return 1
    compile_source = lua.eval(b"""function(source)
        local chunk, err = loadstring(source)
        return chunk ~= nil, err
    end""")
    names = [f"v{index}" for index in range(1, 62)]
    excessive = "local " + ",".join(names) + "=" + ",".join("1" for _ in names)
    excessive += "; return function() return " + "+".join(names) + " end"
    ok, error = compile_source(excessive.encode())
    if ok or b"more than 60 upvalues" not in (error or b""):
        print("FAIL: compiler did not reject the 61-upvalue sensitivity control", file=sys.stderr)
        return 1
    round_trip = lua.eval(b"""function(path)
        local chunk, err = loadfile(path)
        if not chunk then return false, err end
        local bytecode = string.dump(chunk)
        local loaded, load_error = loadstring(bytecode, '@bytecode-round-trip')
        if not loaded then return false, load_error end
        return true, #bytecode
    end""")
    paths: set[Path] = set()
    for requested in args.paths:
        if not requested.exists():
            print(f"FAIL: Lua source path does not exist: {requested}", file=sys.stderr)
            return 1
        if requested.is_dir():
            paths.update(path.resolve() for path in requested.rglob("*.lua"))
        elif requested.suffix.lower() == ".lua":
            paths.add(requested.resolve())
        else:
            print(f"FAIL: expected Lua source or directory: {requested}", file=sys.stderr)
            return 1
    if not paths and not args.self_check:
        parser.error("provide at least one Lua source path")
    failures = 0
    for path in sorted(paths):
        ok, detail = round_trip(str(path).encode("utf-8"))
        if not ok:
            failures += 1
            message = detail.decode("utf-8", errors="replace") if isinstance(detail, bytes) else str(detail)
            print(f"FAIL: {path}: {message}", file=sys.stderr)
    print(f"Actual Lua 5.1 loadfile/bytecode: {len(paths)} files checked, {failures} failures; 61-upvalue control rejected.")
    return int(failures != 0)


if __name__ == "__main__":
    raise SystemExit(main())

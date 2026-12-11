"""Run an offline Lua test in the pinned actual Lua 5.1 runtime.

Designed and directed by Don Lawrence; developed using OpenAI Codex.
This executes tests, not installed addons or live game commands.
"""
import argparse
from pathlib import Path
import sys


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('test', type=Path)
    parser.add_argument('arguments', nargs='*')
    args = parser.parse_args()
    tools = Path(__file__).resolve().parent
    sys.path.insert(0, str(tools / '.python-packages' /
                          f'cp{sys.version_info.major}{sys.version_info.minor}'))
    import lupa
    from lupa.lua51 import LuaRuntime
    if lupa.__version__ != '2.6':
        raise RuntimeError('Expected pinned Lupa 2.6; run Initialize-Lua51.ps1.')
    runtime = LuaRuntime(unpack_returned_tuples=True)
    if runtime.eval('_VERSION') != 'Lua 5.1':
        raise RuntimeError('Actual Lua 5.1 is required.')
    runtime.globals().test_path = str(args.test.resolve())
    runtime.globals().arg = runtime.table_from(args.arguments)
    runtime.execute('assert(loadfile(test_path))()')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())

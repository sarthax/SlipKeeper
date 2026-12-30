"""Run the offline tests: py -3.11 tests/run.py   (needs: pip install lupa)"""
from pathlib import Path

from lupa import luajit21

root = Path(__file__).resolve().parents[1].as_posix()
lua = luajit21.LuaRuntime(unpack_returned_tuples=True)
test = lua.eval("function(p, r) return assert(loadfile(p))(r) end")
print(f"{test(root + '/tests/test.lua', root)} checks passed")

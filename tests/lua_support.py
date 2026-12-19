from pathlib import Path

from lupa import lua52

ROOT = Path(__file__).resolve().parents[1]
MOD_ROOT = ROOT / "DaredevilGuild"
LOGIC_PATH = MOD_ROOT / "modules" / "DaredevilGuild" / "logic.lua"
LANG_PATH = MOD_ROOT / "lang" / "module-daredevilguild" / "en.json"


def lua_runtime():
    return lua52.LuaRuntime(unpack_returned_tuples=True)


def compile_lua(lua, src, name="<chunk>"):
    result = lua.globals().load(src, name)
    if isinstance(result, tuple):
        chunk, err = result[0], result[1] if len(result) > 1 else None
        if chunk is None:
            raise AssertionError(f"{name}: {err}")
        return chunk
    if result is None:
        raise AssertionError(f"{name}: load returned nil")
    return result


def load_logic(lua=None):
    lua = lua or lua_runtime()
    src = LOGIC_PATH.read_text(encoding="utf-8")
    chunk = compile_lua(lua, src, str(LOGIC_PATH))
    return lua, chunk()


def lua_list(table):
    if table is None:
        return []
    length = len(table)
    return [table[i] for i in range(1, length + 1)]

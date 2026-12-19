import json
import re

from tests.lua_support import LANG_PATH, MOD_ROOT, compile_lua, lua_runtime

LUA_KEY = re.compile(r"""\bl\.([A-Z][A-Z0-9_]*)""")
LUA_KEY_STR = re.compile(r"""\bl\[\s*["']([A-Z][A-Z0-9_]*)["']\s*\]""")
PLACEHOLDER = re.compile(r"\{([A-Za-z][A-Za-z0-9_]*)\}")

DYNAMIC_PREFIXES = (
    "FLAVOUR_",
    "INTRO_",
    "RULES_",
    "WIN_",
    "TIMEOUT_",
    "CHEAT_AUTOPILOT_",
    "CHEAT_CREW_",
    "REFUSE_AUTOPILOT_",
    "REFUSE_DRIVE_",
    "REFUSE_BROKE_",
    "ACCEPT_",
)

PICK_PREFIXES = (
    "INTRO",
    "RULES",
    "WIN",
    "TIMEOUT",
    "CHEAT_AUTOPILOT",
    "CHEAT_CREW",
    "REFUSE_AUTOPILOT",
    "REFUSE_DRIVE",
    "REFUSE_BROKE",
    "ACCEPT",
)


def lua_files():
    return sorted(MOD_ROOT.rglob("*.lua"))


def load_lang():
    return json.loads(LANG_PATH.read_text(encoding="utf-8"))


def test_lua_52_syntax():
    lua = lua_runtime()
    for path in lua_files():
        src = path.read_text(encoding="utf-8")
        compile_lua(lua, src, str(path))


def test_lang_json_loads():
    data = load_lang()
    assert data
    for key, entry in data.items():
        assert re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", key), key
        assert "message" in entry, key
        assert isinstance(entry["message"], str) and entry["message"].strip(), key


def test_lang_keys_used_in_lua_exist():
    lang = load_lang()
    referenced = set()
    for path in lua_files():
        src = path.read_text(encoding="utf-8")
        referenced.update(LUA_KEY.findall(src))
        referenced.update(LUA_KEY_STR.findall(src))
    missing = []
    for key in sorted(referenced):
        if any(key.startswith(prefix) and key != prefix.rstrip("_") for prefix in DYNAMIC_PREFIXES):
            continue
        if key in PICK_PREFIXES:
            continue
        if key not in lang:
            missing.append(key)
    assert missing == [], f"Missing lang keys: {missing}"


def test_flavour_and_pick_sequences():
    lang = load_lang()
    for i in range(5):
        assert f"FLAVOUR_{i}_ADTITLE" in lang
        assert f"FLAVOUR_{i}_ADTEXT" in lang
    assert "FLAVOUR_5_ADTITLE" not in lang
    for prefix, count in (
        ("INTRO", 4),
        ("RULES", 3),
        ("WIN", 4),
        ("TIMEOUT", 3),
        ("CHEAT_AUTOPILOT", 3),
        ("CHEAT_CREW", 3),
        ("REFUSE_AUTOPILOT", 3),
        ("REFUSE_DRIVE", 2),
        ("REFUSE_BROKE", 2),
        ("ACCEPT", 3),
    ):
        for i in range(1, count + 1):
            assert f"{prefix}_{i}" in lang, f"{prefix}_{i}"
        assert f"{prefix}_{count + 1}" not in lang


def test_placeholders_are_known():
    lang = load_lang()
    allowed = {
        "name",
        "starport",
        "system",
        "time",
        "cash",
        "payout",
        "tier",
    }
    unknown = []
    for key, entry in lang.items():
        for name in PLACEHOLDER.findall(entry["message"]):
            if name not in allowed:
                unknown.append(f"{key}:{name}")
    assert unknown == [], unknown


def test_lua_interp_placeholders_exist_in_messages():
    lang = load_lang()
    flavour_text = lang["FLAVOUR_0_ADTEXT"]["message"]
    for name in ("starport", "time", "cash"):
        assert "{" + name + "}" in flavour_text
    intro = lang["INTRO_1"]["message"]
    for name in ("name", "tier", "starport", "system", "time"):
        assert "{" + name + "}" in intro

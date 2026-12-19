from __future__ import annotations

import json
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MOD = ROOT / "DaredevilGuild"
DIST = ROOT / "dist"
ZIP_PATH = DIST / "DaredevilGuild.zip"

REQUIRED = [
    MOD / "modules" / "DaredevilGuild" / "logic.lua",
    MOD / "modules" / "DaredevilGuild" / "DaredevilGuild.lua",
    MOD / "lang" / "module-daredevilguild" / "en.json",
]


def verify() -> None:
    missing = [p for p in REQUIRED if not p.is_file()]
    if missing:
        raise SystemExit("Missing required mod files:\n" + "\n".join(str(p) for p in missing))

    json.loads((MOD / "lang" / "module-daredevilguild" / "en.json").read_text(encoding="utf-8"))

    unexpected = []
    for path in MOD.rglob("*"):
        if path.is_dir():
            continue
        rel = path.relative_to(MOD).as_posix()
        if rel.startswith("modules/") or rel.startswith("lang/"):
            if path.suffix not in {".lua", ".json"}:
                unexpected.append(rel)
            continue
        unexpected.append(rel)
    if unexpected:
        raise SystemExit("DaredevilGuild/ contains unexpected files:\n" + "\n".join(unexpected))


def build_zip() -> None:
    DIST.mkdir(parents=True, exist_ok=True)
    if ZIP_PATH.exists():
        ZIP_PATH.unlink()
    with zipfile.ZipFile(ZIP_PATH, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for path in MOD.rglob("*"):
            if path.is_file():
                zf.write(path, path.relative_to(MOD).as_posix())


def main() -> int:
    verify()
    if "--zip" in sys.argv:
        build_zip()
        print(f"Wrote {ZIP_PATH}")
    else:
        print(f"{MOD} is a valid Pioneer mod folder (modules/ + lang/).")
        print("Copy it to Documents/Pioneer/mods/DaredevilGuild or run with --zip.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MOD_SRC = ROOT / "DaredevilGuild"
TEST_SRC = ROOT / "test_mod"
PIONEER_EXE = Path(os.environ.get("PIONEER_EXE", r"C:\Program Files\Pioneer\pioneer.exe"))
USER_DIR = Path.home() / "Documents" / "Pioneer"
MODS_DIR = USER_DIR / "mods"
CONFIG_INI = USER_DIR / "config.ini"
REPORT = USER_DIR / "autotest_report.json"
OUTPUT = USER_DIR / "output.txt"
MOD_DST = MODS_DIR / "DaredevilGuild"
MOD_ZIP = MODS_DIR / "DaredevilGuild.zip"
MOD_ZIP_STASH = USER_DIR / ".DaredevilGuild.zip.autotest_bak"
MOD_DIR_STASH = USER_DIR / ".DaredevilGuild.dir.autotest_bak"
TEST_DST = MODS_DIR / "DaredevilGuildTests"
TIMEOUT_S = 90


def copy_tree(src: Path, dst: Path) -> None:
    if dst.exists():
        shutil.rmtree(dst)
    shutil.copytree(src, dst)


def snapshot_user_state() -> bytes | None:
    config_backup = CONFIG_INI.read_bytes() if CONFIG_INI.exists() else None
    if MOD_ZIP.exists():
        if MOD_ZIP_STASH.exists():
            MOD_ZIP_STASH.unlink()
        shutil.move(str(MOD_ZIP), str(MOD_ZIP_STASH))
    if MOD_DST.exists():
        if MOD_DIR_STASH.exists():
            shutil.rmtree(MOD_DIR_STASH)
        shutil.move(str(MOD_DST), str(MOD_DIR_STASH))
    return config_backup


def restore_user_state(config_backup: bytes | None) -> None:
    if TEST_DST.exists():
        shutil.rmtree(TEST_DST, ignore_errors=True)
    if MOD_DST.exists():
        shutil.rmtree(MOD_DST, ignore_errors=True)
    if MOD_DIR_STASH.exists():
        shutil.move(str(MOD_DIR_STASH), str(MOD_DST))
    if MOD_ZIP_STASH.exists():
        shutil.move(str(MOD_ZIP_STASH), str(MOD_ZIP))
    if config_backup is not None:
        CONFIG_INI.write_bytes(config_backup)


def deploy() -> None:
    MODS_DIR.mkdir(parents=True, exist_ok=True)
    copy_tree(MOD_SRC, MOD_DST)
    copy_tree(TEST_SRC, TEST_DST)
    if REPORT.exists():
        REPORT.unlink()


def scan_output(text: str) -> list[str]:
    needles = (
        "[NO_JSON]",
        "Missing translation token",
        "Lua error",
        "lua error",
        "ModLoader",
        "could not load module",
        "DaredevilGuildTests FAIL",
        "DaredevilGuildTests suite error",
    )
    hits = []
    for line in text.splitlines():
        if any(n in line for n in needles):
            if "Found mod" in line or "Loaded mods:" in line:
                continue
            hits.append(line)
    return hits


def main() -> int:
    if not PIONEER_EXE.is_file():
        print(f"pioneer.exe not found: {PIONEER_EXE}", file=sys.stderr)
        return 1

    config_backup = snapshot_user_state()
    try:
        deploy()
        cmd = [
            str(PIONEER_EXE),
            "-startat=0,0,0,0,18",
            "StartFullscreen=0",
            "ScrWidth=640",
            "ScrHeight=480",
            "DisableSound=1",
            "AutoTest=daredevil",
        ]
        print("Launching:", " ".join(cmd))
        started = time.time()
        try:
            proc = subprocess.run(
                cmd,
                cwd=str(PIONEER_EXE.parent),
                timeout=TIMEOUT_S,
                check=False,
            )
        except subprocess.TimeoutExpired:
            print(f"pioneer.exe timed out after {TIMEOUT_S}s", file=sys.stderr)
            return 1
        finally:
            elapsed = time.time() - started
            print(f"pioneer.exe exited after {elapsed:.1f}s")

        output_text = OUTPUT.read_text(encoding="utf-8", errors="replace") if OUTPUT.exists() else ""
        output_hits = scan_output(output_text)

        if not REPORT.exists():
            print("autotest_report.json was not written", file=sys.stderr)
            if output_hits:
                print("output.txt hits:", file=sys.stderr)
                print("\n".join(output_hits), file=sys.stderr)
            return 1

        report = json.loads(REPORT.read_text(encoding="utf-8"))
        print(json.dumps(report, indent=2))
        failed = not report.get("ok")
        if output_hits:
            print("output.txt hits:")
            print("\n".join(output_hits))
            failed = True

        if proc.returncode not in (0, None) and failed:
            print(f"pioneer.exe return code: {proc.returncode}", file=sys.stderr)

        if failed:
            return 1
        print(f"All in-engine tests passed ({report.get('passed')}).")
        return 0
    finally:
        restore_user_state(config_backup)


if __name__ == "__main__":
    raise SystemExit(main())

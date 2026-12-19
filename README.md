<table>
  <tr>
    <td><img src="preview/image_2026-12-19_20-38-05.png" alt="Mod preview" width="100%"></td>
    <td><img src="preview/image_2026-12-19_20-38-32.png" alt="Mod preview" width="100%"></td>
    <td><img src="preview/image_2026-12-19_20-38-49.png" alt="Mod preview" width="100%"></td>
    <td><img src="preview/image_2026-12-19_20-41-27.png" alt="Mod preview" width="100%"></td>
  </tr>
</table>

# Daredevil Guild (Pioneer Mod)

A standalone Lua mod for [Pioneer](https://pioneerspacesim.net/) adding **Daredevil Guild** timed speed-bet missions for pilots who fly strictly manual, no autopilot and no crew at the controls. Created for version 20260907.

This shit's vibecoded!! Use, modify and distribute as you wish. 

### Installing into Pioneer

Use **either** the zip or the folder (not both at once):

- **Zip**: If this is on Github, the built zip is probably on the right side of the screen in the releases. Script in this repo creates dist/DaredevilGuild.zip. Copy the zip into `<PioneerData>/mods/DaredevilGuild.zip`.
- **Folder**: Copy the shippable `DaredevilGuild/` folder (the one with `modules/` and `lang/`) into `<PioneerData>/mods/`.

`<PioneerData>` is Pioneer's per-user data folder (mods, `config.ini`, saves, and logs). Possible locations:

- **Windows**: `%USERPROFILE%\Documents\Pioneer`
- **macOS**: `~/Library/Application Support/Pioneer`
- **Linux**: `~/.local/share/pioneer`, or `$XDG_DATA_HOME/pioneer` when `XDG_DATA_HOME` is set. If `~/.pioneer` already exists, Pioneer uses that legacy folder instead.

## Building & Installing the Mod

Verify that `DaredevilGuild/` is a clean, valid Pioneer mod folder:

```powershell
uv run python scripts/package_mod.py
```

Build the distributable archive at `dist/DaredevilGuild.zip` (with `modules/` and `lang/` at the archive root):

```powershell
uv run python scripts/package_mod.py --zip
```

## Repository Layout

- `DaredevilGuild/` — Shippable Pioneer mod folder (`modules/DaredevilGuild/logic.lua`, `modules/DaredevilGuild/DaredevilGuild.lua`, `lang/module-daredevilguild/en.json`).
- `test_mod/` — Dev-only Pioneer integration test mod (`modules/DaredevilGuildTests/Runner.lua`), inert unless launched with `AutoTest=daredevil`.
- `tests/` — offline Lua 5.2 static and unit tests (`pytest` + `lupa.lua52`).
- `scripts/run_integration.py` — automated in-engine test runner driving real `pioneer.exe`.
- `scripts/package_mod.py` — Validates `DaredevilGuild/` and builds `dist/DaredevilGuild.zip`.
- `pyproject.toml` — `uv`-managed Python environment for tests and packaging.

## Prerequisites

- **Pioneer** (targeted at release `20260907` / Lua 5.2; default executable path `C:\Program Files\Pioneer\pioneer.exe`).
- **[uv](https://docs.astral.sh/uv/)** (Python environment and task runner).

First time (or after dependency changes), sync the Python environment from the `DaredevilGuild/` directory:

```powershell
uv sync
```

## Running the Tests

All commands are run from `DaredevilGuild/`.

### Tier 1 — Fast Offline Tests (Lua 5.2 + Static Checks)

```powershell
uv run pytest
```

Runs in under a second with no game window using `lupa.lua52` (matching Pioneer's bundled Lua 5.2):

- Compiles all `.lua` files under `DaredevilGuild/` with Lua 5.2 `load()` to catch syntax errors or Lua 5.3/5.4-only syntax.
- Validates `DaredevilGuild/lang/module-daredevilguild/en.json` JSON syntax, token coverage, flavor sequences, and interpolation placeholders.
- Unit-tests `logic.lua` (trip classification, hyperdrive gating, time-limit & empty-fuel fallback, loaded hyperspace scaling, stake rounding, anti-cheat rules, payouts, and serialization).

### Tier 2 — Automated In-Engine Integration Tests

Temporarily modifies your real game config and data!!! Use with caution!

```powershell
uv run python scripts/run_integration.py
```

If Pioneer is installed in a non-default location, set `PIONEER_EXE` first:

```powershell
$env:PIONEER_EXE = "D:\Games\Pioneer\pioneer.exe"
uv run python scripts/run_integration.py
```

What the runner does:

1. Snapshots your `<PioneerData>/config.ini` and stashes any existing `DaredevilGuild` folder/zip in `mods/`.
2. Deploys `DaredevilGuild/` and `test_mod/` and launches `pioneer.exe` in a small muted window (`-startat=0,0,0,0,18 StartFullscreen=0 ScrWidth=640 ScrHeight=480 DisableSound=1 AutoTest=daredevil`).
3. Exercises real engine bindings inside `Runner.lua` (module load, localization, BBS adverts, hyperdrive gating, autopilot refusal, stake deduction, mid-run `EquipSet:Install(misc.autopilot)`, crew/AI detection, `2x` win payout, timeout forfeiture, savegame smoke check, and loaded Coronatrix interstellar timing).
4. Parses `autotest_report.json` and scans `output.txt` for Lua, ModLoader, or `[NO_JSON]` errors.
5. Restores your original `config.ini` and `mods/` state on exit (even on failure or timeout).

## Lua API Notes

- Pioneer's Equipment Market UI asserts that `EquipSet:Install` succeeds, and the Crew Roster calls `AIDockWith`/`AIKill` directly without a Lua veto hook. Rather than overriding core PiGUI files, the mod refuses bet acceptance if autopilot is installed and immediately fails/forfeits active bets if autopilot or crew AI is triggered mid-run.
- `misc.autopilot` also grants Pioneer's `set_speed` cruise mode, so flying without an autopilot disables both full autopilot and set-speed mode while leaving standard heading-hold flight assists available.

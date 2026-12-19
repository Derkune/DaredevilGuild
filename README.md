# Daredevil Guild (Pioneer Mod)

A standalone Lua mod for [Pioneer](https://pioneerspacesim.net/) adding **Daredevil Guild** timed speed-bet missions for pilots who fly strictly manual—no autopilot and no crew at the controls.

## What the Mod Does

- **Bulletin Board bets**: Stations offer Daredevil Guild races against the clock with in-character anti-autopilot dialogue.
- **Trip complexity tiers**:
  - **Local sprint (`moon_system`)**: Same star system and same primary planet/moon system.
  - **Race between planets (`interplanetary`)**: Different primary planets in the current star system.
  - **Race between stars (`interstellar`)**: Nearby star systems; only offered when your ship has a hyperdrive installed and within safe single-jump range (`85%` of `maxHyperspaceRange`, capped at `30 ly`).
- **Stakes & payouts**: Choose from five multipliers of the trip's base sum (`0.1x`, `0.5x`, `1x`, `2x`, `10x`). The chosen stake is deducted immediately on acceptance.
  - **Win** (dock at the destination before the deadline with no cheating): pays **2x your stake** (your stake back plus equal profit).
  - **Loss** (miss the deadline or break the rules): your stake is forfeited.
- **No-autopilot enforcement**:
  - Bets cannot be started while an autopilot module is installed.
  - Installing an autopilot mid-run (including switching to a ship that comes with one) immediately fails the bet and forfeits the stake.
  - Ordering a crew member to pilot/dock (`AIDockWith` / `AIKill`) or entering `CONTROL_AUTOPILOT` mid-run immediately fails the bet and forfeits the stake.
- **Ship-aware deadlines**: Time limits are generated in tandem with the destination from your ship's thrust/mass/fuel (`Ship:GetDurationForDistance` with an empty-fuel fallback), launch/surface docking overhead, and—for interstellar runs—hyperspace exit geometry plus `mass^1.2` hyperspace duration scaling so carrying extra hydrogen fuel in cargo stays viable.

## Repository Layout

- `mod/` — Shippable Pioneer mod folder (`modules/DaredevilGuild/logic.lua`, `modules/DaredevilGuild/DaredevilGuild.lua`, `lang/module-daredevilguild/en.json`).
- `test_mod/` — Dev-only Pioneer integration test mod (`modules/DaredevilGuildTests/Runner.lua`), inert unless launched with `AutoTest=daredevil`.
- `tests/` — Tier 1 offline Lua 5.2 static and unit tests (`pytest` + `lupa.lua52`).
- `scripts/run_integration.py` — Tier 2 automated in-engine test runner driving real `pioneer.exe`.
- `scripts/package_mod.py` — Validates `mod/` and builds `dist/DaredevilGuild.zip`.
- `pyproject.toml` — `uv`-managed Python environment for tests and packaging.

## Prerequisites

- **Pioneer** (targeted at release `20260907` / Lua 5.2; default executable path `C:\Program Files\Pioneer\pioneer.exe`).
- **[uv](https://docs.astral.sh/uv/)** (Python environment and task runner).

First time (or after dependency changes), sync the Python environment from the `DaredevilGuild/` directory:

```powershell
uv sync
```

## Building & Installing the Mod

Verify that `mod/` is a clean, valid Pioneer mod folder:

```powershell
uv run python scripts/package_mod.py
```

Build the distributable archive at `dist/DaredevilGuild.zip` (with `modules/` and `lang/` at the archive root):

```powershell
uv run python scripts/package_mod.py --zip
```

### Installing into Pioneer

Use **either** the zip or the folder (not both at once):

- **Zip**: Copy `dist/DaredevilGuild.zip` into `%USERPROFILE%\Documents\Pioneer\mods\DaredevilGuild.zip`.
- **Folder**: Copy `mod/` into `%USERPROFILE%\Documents\Pioneer\mods\DaredevilGuild\`.

## Running the Tests

All commands are run from `DaredevilGuild/`.

### Tier 1 — Fast Offline Tests (Lua 5.2 + Static Checks)

```powershell
uv run pytest
```

Runs in under a second with no game window using `lupa.lua52` (matching Pioneer's bundled Lua 5.2):
- Compiles all `.lua` files under `mod/` with Lua 5.2 `load()` to catch syntax errors or Lua 5.3/5.4-only syntax.
- Validates `mod/lang/module-daredevilguild/en.json` JSON syntax, token coverage, flavor sequences, and interpolation placeholders.
- Unit-tests `logic.lua` (trip classification, hyperdrive gating, time-limit & empty-fuel fallback, loaded hyperspace scaling, stake rounding, anti-cheat rules, payouts, and serialization).

### Tier 2 — Automated In-Engine Integration Tests

```powershell
uv run python scripts/run_integration.py
```

If Pioneer is installed in a non-default location, set `PIONEER_EXE` first:

```powershell
$env:PIONEER_EXE = "D:\Games\Pioneer\pioneer.exe"
uv run python scripts/run_integration.py
```

What the runner does:
1. Snapshots your `%USERPROFILE%\Documents\Pioneer\config.ini` and stashes any existing `DaredevilGuild` folder/zip in `mods/`.
2. Deploys `mod/` and `test_mod/` and launches `pioneer.exe` in a small muted window (`-startat=0,0,0,0,18 StartFullscreen=0 ScrWidth=640 ScrHeight=480 DisableSound=1 AutoTest=daredevil`).
3. Exercises real engine bindings inside `Runner.lua` (module load, localization, BBS adverts, hyperdrive gating, autopilot refusal, stake deduction, mid-run `EquipSet:Install(misc.autopilot)`, crew/AI detection, `2x` win payout, timeout forfeiture, savegame smoke check, and loaded Coronatrix interstellar timing).
4. Parses `autotest_report.json` and scans `output.txt` for Lua, ModLoader, or `[NO_JSON]` errors.
5. Restores your original `config.ini` and `mods/` state on exit (even on failure or timeout).

## Lua API Notes

- Pioneer's Equipment Market UI asserts that `EquipSet:Install` succeeds, and the Crew Roster calls `AIDockWith`/`AIKill` directly without a Lua veto hook. Rather than overriding core PiGUI files, the mod refuses bet acceptance if autopilot is installed and immediately fails/forfeits active bets if autopilot or crew AI is triggered mid-run.
- `misc.autopilot` also grants Pioneer's `set_speed` cruise mode, so flying without an autopilot disables both full autopilot and set-speed mode while leaving standard heading-hold flight assists available.

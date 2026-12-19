from tests.lua_support import load_logic, lua_list


def mock_player(lua, **fields):
    player = lua.table()
    defaults = {
        "autopilot_cap": 0,
        "maxHyperspaceRange": 0,
        "money": 10000,
    }
    defaults.update(fields)
    for key, value in defaults.items():
        player[key] = value
    return player


def test_trip_classification():
    lua, logic = load_logic()
    assert logic.classifyTrip(True, "earth", "earth") == "moon_system"
    assert logic.classifyTrip(True, "earth", "mars") == "interplanetary"
    assert logic.classifyTrip(False, "earth", "tau") == "interstellar"


def test_primary_planet_walk():
    lua, logic = load_logic()
    star = lua.table(superType="STAR", type="STAR_G", name="Sol")
    earth = lua.table(name="Earth", parent=star, index=3)
    moon = lua.table(name="Moon", parent=earth, index=4)
    station = lua.table(name="Cydonia", parent=moon, type="STARPORT_SURFACE")
    assert logic.getPrimaryPlanet(station).name == "Earth"
    assert logic.primaryId(station) == "idx:3"


def test_hyperdrive_gating():
    lua, logic = load_logic()
    assert logic.interstellarSearchRange(0) == 0
    assert logic.interstellarSearchRange(-4) == 0
    assert abs(logic.interstellarSearchRange(10) - 8.5) < 1e-6
    assert logic.interstellarSearchRange(40) == 30
    player = mock_player(lua, maxHyperspaceRange=0)
    ad = lua.table(tier="interstellar")
    ok, reason = logic.canAcceptBet(player, ad)
    assert ok is False
    assert reason == "no_hyperdrive"
    player.maxHyperspaceRange = 12
    ok, reason = logic.canAcceptBet(player, ad)
    assert ok is True


def test_time_limit_floor_and_empty_fuel_fallback():
    lua, logic = load_logic()
    inf = lua.eval("function() return 1/0 end")
    nan = lua.eval("function() return 0/0 end")
    zero = lua.eval("function() return 0 end")
    real = lua.eval("function(dist) return 600 end")
    t_inf = logic.computeInSystemDuration(4e8, inf, False, False)
    t_nan = logic.computeInSystemDuration(4e8, nan, False, True)
    t_zero = logic.computeInSystemDuration(1000, zero, False, False)
    t_real = logic.computeInSystemDuration(1e9, real, True, True)
    assert t_inf >= logic.MIN_DURATION
    assert t_nan >= logic.MIN_DURATION
    assert t_zero == logic.MIN_DURATION
    assert t_real >= logic.MIN_DURATION
    assert t_real % 60 == 0
    # Surface endpoints add overhead vs a same-distance in-space sprint.
    t_space = logic.computeInSystemDuration(1e9, real, False, False)
    assert t_real > t_space


def test_interstellar_duration_uses_hyper_and_arrival():
    lua, logic = load_logic()
    duration_fn = lua.eval("function(dist) return 1200 end")
    t = logic.computeInterstellarDuration(86400, logic.AU, duration_fn, False, True)
    assert t >= 86400 + logic.HYPERSPACE_OVERHEAD
    assert t % 60 == 0


def test_loaded_hyper_duration_covers_extra_fuel_cargo():
    lua, logic = load_logic()
    base = 82.1 * 3600
    # Empty Coronatrix (52t) loaded with +16t hydrogen cargo -> 68t
    actual_loaded = base * ((68.0 / 52.0) ** 1.2)
    budgeted = logic.loadedHyperDuration(base, 52.0, 16.0)
    assert budgeted > actual_loaded
    # Even with zero extra mass, minimum safety factor applies
    min_budget = logic.loadedHyperDuration(base, 52.0, 0.0)
    assert min_budget >= base * logic.HYPER_DURATION_MIN_FACTOR


def test_arrival_distance_includes_apoapsis_moon_and_exit_radius():
    lua, logic = load_logic()
    star = lua.table(superType="STAR", type="STAR_G", mass=1.989e30, radius=6.96e8)
    planet = lua.table(parent=star, apoapsis=1.2 * logic.AU, semiMajorAxis=1.0 * logic.AU, nearestJumpable=star)
    moon = lua.table(parent=planet, apoapsis=4e8, semiMajorAxis=3.8e8, nearestJumpable=star)
    station = lua.table(parent=moon, apoapsis=0, semiMajorAxis=0, nearestJumpable=star)
    dist = logic.computeArrivalDistance(station)
    exit_dist = logic.hyperspaceExitDistance(star.mass, star.radius)
    assert abs(dist - (1.2 * logic.AU + 4e8 + exit_dist)) < 1e3
    assert exit_dist > 0.1 * logic.AU


def test_stake_multipliers_and_rounding():
    lua, logic = load_logic()
    stakes = lua_list(logic.computeStakes(1000))
    assert stakes == [100, 500, 1000, 2000, 10000]
    tiny = lua_list(logic.computeStakes(40))
    assert tiny[0] == 10
    assert logic.isAllowedStake(logic.computeStakes(1000), 500) is True
    assert logic.isAllowedStake(logic.computeStakes(1000), 501) is False
    assert logic.canAfford(400, 500) is False
    assert logic.canAfford(500, 500) is True


def test_base_sum_scales_with_tier():
    lua, logic = load_logic()
    moon = logic.computeBaseSum("moon_system", 1e5)
    far_moon = logic.computeBaseSum("moon_system", 4e8)
    ip = logic.computeBaseSum("interplanetary", logic.AU)
    star = logic.computeBaseSum("interstellar", 15)
    assert 600 <= moon <= 1200
    assert moon <= far_moon <= 1200
    assert 2000 <= ip <= 4500
    assert 5000 <= star <= 10000
    assert moon < ip < star


def test_autopilot_refusal():
    lua, logic = load_logic()
    player = mock_player(lua, autopilot_cap=1)
    ad = lua.table(tier="moon_system")
    ok, reason = logic.canAcceptBet(player, ad)
    assert ok is False
    assert reason == "autopilot_installed"
    assert logic.isAdvertEnabled(player, ad) is False
    player.autopilot_cap = 0
    ok, reason = logic.canAcceptBet(player, ad)
    assert ok is True


def test_equip_install_detection():
    lua, logic = load_logic()
    autopilot = lua.table(
        capabilities=lua.table(autopilot=1),
        slot=lua.table(type="computer.autopilot", size=1),
    )
    radar = lua.table(
        capabilities=lua.table(radar=1),
        slot=lua.table(type="sensor.radar", size=1),
    )
    assert logic.isAutopilotEquipment(autopilot) is True
    assert logic.isAutopilotEquipment(radar) is False
    assert logic.slotTypeMatches("computer.autopilot", "computer") is True


def test_crew_ai_loophole():
    lua, logic = load_logic()
    player = mock_player(lua)
    player.GetCurrentAICommand = lua.eval("function() return 'CMD_DOCK' end")
    player.GetFlightControlState = lua.eval("function() return 'CONTROL_MANUAL' end")
    assert logic.isUsingAutopilotAI(player) is True
    player.GetCurrentAICommand = lua.eval("function() return nil end")
    player.GetFlightControlState = lua.eval("function() return 'CONTROL_AUTOPILOT' end")
    assert logic.isUsingAutopilotAI(player) is True
    player.GetFlightControlState = lua.eval("function() return 'CONTROL_MANUAL' end")
    assert logic.isUsingAutopilotAI(player) is False


def test_win_and_timeout_payouts():
    lua, logic = load_logic()
    ad = lua.table(
        client="Zara",
        location="path",
        duration=3600,
        tier="moon_system",
        flavour=0,
    )
    mission = logic.makeMissionFields(ad, 500, 1000)
    assert mission.reward == 1000
    assert mission.due == 4600
    assert mission.stake == 500
    assert logic.evaluateArrival(mission, 4599) == "win"
    assert logic.evaluateArrival(mission, 4601) == "timeout"
    assert logic.winPayout(500) == 1000
    mission.status = "FAILED"
    assert logic.evaluateArrival(mission, 4000) == "inactive"


def test_serialize_roundtrip_and_reset():
    lua, logic = load_logic()
    state = logic.newState()
    state.ads[1] = lua.table(tier="moon_system")
    state.missions[1] = lua.table(status="ACTIVE", stake=100)
    packed = logic.serialize(state)
    restored = logic.unserialize(packed)
    assert restored.ads[1].tier == "moon_system"
    assert restored.missions[1].stake == 100
    empty = logic.unserialize(None)
    assert len(empty.missions) == 0
    logic.resetState(restored)
    assert len(restored.ads) == 0
    assert len(restored.missions) == 0


def test_local_distance_filter():
    lua, logic = load_logic()
    assert logic.isLocalDistanceOk(500) is False
    assert logic.isLocalDistanceOk(1000) is True
    assert logic.isLocalDistanceOk(logic.MAX_LOCAL_DIST) is True
    assert logic.isLocalDistanceOk(logic.MAX_LOCAL_DIST + 1) is False

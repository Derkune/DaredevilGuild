-- Copyright © 2026 Daredevil Guild mod
-- Licensed under the terms of the GPL v3. See licenses/GPL-3.txt
--
-- Pure Lua 5.2 rules for the Daredevil Guild. No Pioneer side effects on
-- import; glue in DaredevilGuild.lua injects engine objects.

local Logic = {}

Logic.STAKE_MULTIPLIERS = { 0.1, 0.5, 1, 2, 10 }
Logic.AU = 149598000000
Logic.MIN_LOCAL_DIST = 1000
Logic.MAX_LOCAL_DIST = 20 * Logic.AU
Logic.MAX_INTERSTELLAR_LY = 30
Logic.MIN_DURATION = 25 * 60
Logic.LAUNCH_OVERHEAD = 15 * 60
Logic.SURFACE_OVERHEAD = 15 * 60
Logic.MANUAL_FACTOR = 1.55
Logic.STAKE_ROUND = 10
Logic.STAKE_FLOOR = 10
Logic.MISSION_TYPE = "DaredevilGuild"

function Logic.clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

function Logic.isFinitePositive(t)
	return type(t) == "number" and t > 0 and t < math.huge and t == t
end

function Logic.roundTo(value, step)
	step = step or 1
	return math.floor((value / step) + 0.5) * step
end

function Logic.roundToMinute(seconds)
	return math.max(Logic.MIN_DURATION, Logic.roundTo(seconds, 60))
end

function Logic.roundCredits(amount)
	local rounded = Logic.roundTo(amount, Logic.STAKE_ROUND)
	if rounded < Logic.STAKE_FLOOR then
		return Logic.STAKE_FLOOR
	end
	return rounded
end

function Logic.slotTypeMatches(actualType, filter)
	if not actualType or not filter then
		return false
	end
	return actualType == filter or string.sub(actualType, 1, #filter + 1) == filter .. "."
end

function Logic.getPrimaryPlanet(sbody)
	if not sbody then
		return nil
	end
	local body = sbody
	while body.parent do
		local parent = body.parent
		if parent.superType == "STAR" or parent.type == "GRAVPOINT" then
			return body
		end
		body = parent
	end
	return body
end

function Logic.primaryId(sbody)
	local primary = Logic.getPrimaryPlanet(sbody)
	if not primary then
		return nil
	end
	if primary.path then
		return tostring(primary.path)
	end
	if primary.index then
		return "idx:" .. tostring(primary.index)
	end
	if primary.name then
		return "name:" .. tostring(primary.name)
	end
	return tostring(primary)
end

function Logic.classifyTrip(sameSystem, originPrimaryId, destPrimaryId)
	if not sameSystem then
		return "interstellar"
	end
	if originPrimaryId ~= nil and originPrimaryId == destPrimaryId then
		return "moon_system"
	end
	return "interplanetary"
end

function Logic.isLocalDistanceOk(dist)
	return type(dist) == "number" and dist >= Logic.MIN_LOCAL_DIST and dist <= Logic.MAX_LOCAL_DIST
end

function Logic.interstellarSearchRange(maxHyperspaceRange)
	if type(maxHyperspaceRange) ~= "number" or maxHyperspaceRange <= 0 then
		return 0
	end
	if maxHyperspaceRange < Logic.MAX_INTERSTELLAR_LY then
		return maxHyperspaceRange
	end
	return Logic.MAX_INTERSTELLAR_LY
end

function Logic.computeBaseSum(tier, dist)
	dist = dist or 0
	if tier == "moon_system" then
		local t = Logic.clamp(dist / 4e8, 0, 1)
		return Logic.roundCredits(600 + 600 * t)
	elseif tier == "interplanetary" then
		local t = Logic.clamp(dist / (3 * Logic.AU), 0, 1)
		return Logic.roundCredits(2000 + 2500 * t)
	elseif tier == "interstellar" then
		local t = Logic.clamp(dist / Logic.MAX_INTERSTELLAR_LY, 0, 1)
		return Logic.roundCredits(5000 + 5000 * t)
	end
	return Logic.STAKE_FLOOR
end

function Logic.computeStakes(baseSum)
	local stakes = {}
	for i, mult in ipairs(Logic.STAKE_MULTIPLIERS) do
		stakes[i] = Logic.roundCredits(baseSum * mult)
	end
	return stakes
end

function Logic.isAllowedStake(stakes, stake)
	if type(stake) ~= "number" then
		return false
	end
	for i = 1, #stakes do
		if stakes[i] == stake then
			return true
		end
	end
	return false
end

function Logic.fallbackLocalDuration(dist)
	dist = dist or 0
	return (dist / Logic.AU) * 2 * 86400
end

function Logic.sanitizeDuration(t, dist)
	if Logic.isFinitePositive(t) then
		return t
	end
	return Logic.fallbackLocalDuration(dist)
end

function Logic.computeInSystemDuration(dist, durationForDistance, originSurface, destSurface)
	local raw
	if durationForDistance then
		raw = durationForDistance(dist)
	end
	local t = Logic.sanitizeDuration(raw, dist) * Logic.MANUAL_FACTOR
	t = t + Logic.LAUNCH_OVERHEAD
	if originSurface then
		t = t + Logic.SURFACE_OVERHEAD
	end
	if destSurface then
		t = t + Logic.SURFACE_OVERHEAD
	end
	return Logic.roundToMinute(t)
end

function Logic.computeInterstellarDuration(hyperDuration, arrivalDist, durationForDistance, originSurface, destSurface)
	local raw
	if durationForDistance then
		raw = durationForDistance(arrivalDist)
	end
	local inSys = Logic.sanitizeDuration(raw, arrivalDist) * Logic.MANUAL_FACTOR
	local t = Logic.LAUNCH_OVERHEAD + (hyperDuration or 0) + inSys
	if originSurface then
		t = t + Logic.SURFACE_OVERHEAD
	end
	if destSurface then
		t = t + Logic.SURFACE_OVERHEAD
	end
	return Logic.roundToMinute(t)
end

local function readCap(player, name)
	if not player then
		return 0
	end
	local value = player[name]
	if type(value) == "number" then
		return value
	end
	return 0
end

function Logic.isAutopilotEquipment(equip)
	if not equip then
		return false
	end
	if equip.capabilities then
		local cap = equip.capabilities.autopilot
		if type(cap) == "number" and cap > 0 then
			return true
		end
	end
	if equip.slot and equip.slot.type then
		return Logic.slotTypeMatches(equip.slot.type, "computer.autopilot")
	end
	return false
end

function Logic.hasAutopilot(player)
	if readCap(player, "autopilot_cap") > 0 then
		return true
	end
	if not player or not player.GetComponent then
		return false
	end
	local ok, equipSet = pcall(player.GetComponent, player, "EquipSet")
	if not ok or not equipSet or not equipSet.GetInstalledOfType then
		return false
	end
	local itemsOk, items = pcall(equipSet.GetInstalledOfType, equipSet, "computer.autopilot")
	if itemsOk and items and #items > 0 then
		return true
	end
	return false
end

function Logic.hasHyperdrive(player)
	if readCap(player, "maxHyperspaceRange") > 0 then
		return true
	end
	if player and player.GetInstalledHyperdrive then
		local ok, drive = pcall(player.GetInstalledHyperdrive, player)
		if ok and drive then
			return true
		end
	end
	return false
end

function Logic.isUsingAutopilotAI(player)
	if not player then
		return false
	end
	if player.GetCurrentAICommand then
		local ok, cmd = pcall(player.GetCurrentAICommand, player)
		if ok and cmd ~= nil then
			return true
		end
	end
	if player.GetFlightControlState then
		local ok, state = pcall(player.GetFlightControlState, player)
		if ok and state == "CONTROL_AUTOPILOT" then
			return true
		end
	end
	return false
end

function Logic.canAcceptBet(player, ad)
	if Logic.hasAutopilot(player) then
		return false, "autopilot_installed"
	end
	if ad and ad.tier == "interstellar" and not Logic.hasHyperdrive(player) then
		return false, "no_hyperdrive"
	end
	return true, nil
end

function Logic.isAdvertEnabled(player, ad)
	local ok = Logic.canAcceptBet(player, ad)
	return ok
end

function Logic.canAfford(money, stake)
	return type(money) == "number" and type(stake) == "number" and money >= stake
end

function Logic.makeMissionFields(ad, stake, now)
	return {
		type = Logic.MISSION_TYPE,
		client = ad.client,
		location = ad.location,
		destination = ad.location,
		due = now + ad.duration,
		reward = stake * 2,
		stake = stake,
		duration = ad.duration,
		tier = ad.tier,
		flavour = ad.flavour,
		status = "ACTIVE",
	}
end

function Logic.evaluateArrival(mission, now)
	if not mission or mission.status ~= "ACTIVE" then
		return "inactive"
	end
	if now > mission.due then
		return "timeout"
	end
	return "win"
end

function Logic.winPayout(stake)
	return stake * 2
end

function Logic.newState()
	return { ads = {}, missions = {} }
end

function Logic.serialize(state)
	state = state or Logic.newState()
	return { ads = state.ads, missions = state.missions }
end

function Logic.unserialize(data)
	if not data then
		return Logic.newState()
	end
	return {
		ads = data.ads or {},
		missions = data.missions or {},
	}
end

function Logic.resetState(state)
	if not state then
		return Logic.newState()
	end
	state.ads = {}
	state.missions = {}
	return state
end

return Logic

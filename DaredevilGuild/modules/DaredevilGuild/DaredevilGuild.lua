-- Copyright © 2026 Daredevil Guild mod
-- Licensed under the terms of the GPL v3. See licenses/GPL-3.txt

local Engine = require 'Engine'
local Lang = require 'Lang'
local Game = require 'Game'
local Space = require 'Space'
local Comms = require 'Comms'
local Event = require 'Event'
local Mission = require 'Mission'
local Format = require 'Format'
local Serializer = require 'Serializer'
local Character = require 'Character'
local PlayerState = require 'PlayerState'
local ShipDef = require 'ShipDef'
local Timer = require 'Timer'
local MissionUtils = require 'modules.MissionUtils'
local Logic = require 'modules.DaredevilGuild.logic'

local l = Lang.GetResource("module-daredevilguild")
local lc = Lang.GetResource("core")

local ads = {}
local missions = {}
local loaded_data
local equipListener
local monitorArmed = false

local Guild = {}
Guild.Logic = Logic

local function pick(prefix)
	local n = 1
	while l:get(prefix .. "_" .. n) do
		n = n + 1
	end
	n = n - 1
	if n < 1 then
		return l:get(prefix) or prefix
	end
	return l[prefix .. "_" .. Engine.rand:Integer(1, n)]
end

local function flavourCount()
	local n = 0
	while l:get("FLAVOUR_" .. n .. "_ADTITLE") do
		n = n + 1
	end
	return math.max(n, 1)
end

local function tierLabel(tier)
	if tier == "moon_system" then
		return l.TIER_MOON_SYSTEM
	elseif tier == "interstellar" then
		return l.TIER_INTERSTELLAR
	end
	return l.TIER_INTERPLANETARY
end

local function isSurfacePath(path)
	if not path then
		return false
	end
	local sbody = path.GetSystemBody and path:GetSystemBody()
	return sbody and (sbody.type == "STARPORT_SURFACE" or sbody.isGroundStation)
end

local function isSurfaceStation(station)
	return station and (station.type == "STARPORT_SURFACE")
end

local function playerDuration(dist)
	local player = Game.player
	if not player or not player.GetDurationForDistance then
		return nil
	end
	local ok, t = pcall(player.GetDurationForDistance, player, dist)
	if ok then
		return t
	end
	return nil
end

local function potentialExtraFuelMass(player, engine)
	local extra = 0
	if engine then
		local maxFuel = engine.GetMaxFuel and engine:GetMaxFuel() or engine.fuel_resv_size or 0
		local stored = engine.storedFuel or 0
		if maxFuel > stored then
			extra = extra + (maxFuel - stored)
		end
	end
	local def = player and player.shipId and ShipDef[player.shipId]
	local fuelTankMass = def and def.fuelTankMass or 0
	local fuelLeft = player and player.fuelMassLeft or 0
	if fuelTankMass > fuelLeft then
		extra = extra + (fuelTankMass - fuelLeft)
	end
	local freeCargo = 0
	if player and player.GetComponent then
		local ok, cargoMgr = pcall(player.GetComponent, player, "CargoManager")
		if ok and cargoMgr and cargoMgr.GetFreeSpace then
			local spaceOk, space = pcall(cargoMgr.GetFreeSpace, cargoMgr)
			if spaceOk and type(space) == "number" and space > 0 then
				freeCargo = space
			end
		end
	end
	if freeCargo > 0 then
		local fuelCap = fuelTankMass > 0 and fuelTankMass or freeCargo
		extra = extra + math.min(freeCargo, fuelCap)
	end
	return extra
end

local function hyperDuration(distLy)
	local player = Game.player
	local engine = player and player.GetInstalledHyperdrive and player:GetInstalledHyperdrive()
	if engine and engine.GetDuration then
		local ok, t = pcall(engine.GetDuration, engine, player, distLy)
		if ok and Logic.isFinitePositive(t) then
			local currentMass = (player.staticMass or 0) + (player.fuelMassLeft or 0)
			local extraMass = potentialExtraFuelMass(player, engine)
			return Logic.loadedHyperDuration(t, currentMass, extraMass)
		end
	end
	return distLy * 1.75 * MissionUtils.Days
end

local function arrivalDistance(destPath)
	local sbody = destPath and destPath.GetSystemBody and destPath:GetSystemBody()
	return Logic.computeArrivalDistance(sbody)
end

local function findLocalStations(station)
	local found = {}
	if not Game.system then
		return found
	end
	for _, path in ipairs(Game.system:GetStationPaths()) do
		if path ~= station.path then
			local body = Space.GetBody(path.bodyIndex)
			if body then
				local dist = station:DistanceTo(body)
				if Logic.isLocalDistanceOk(dist) then
					table.insert(found, { path = path, dist = dist })
				end
			end
		end
	end
	return found
end

local function removeMission(mission)
	for i, m in ipairs(missions) do
		if m == mission then
			table.remove(missions, i)
			return
		end
	end
end

local function hasActiveMission()
	for _, mission in ipairs(missions) do
		if mission.status == "ACTIVE" then
			return true
		end
	end
	return false
end

local function failMission(mission, kind)
	if not mission or mission.status ~= "ACTIVE" then
		return false
	end
	mission.status = "FAILED"
	local msg
	if kind == "autopilot" then
		msg = pick("CHEAT_AUTOPILOT")
	elseif kind == "crew" then
		msg = pick("CHEAT_CREW")
	else
		msg = pick("TIMEOUT")
	end
	if mission.client then
		Comms.ImportantMessage(msg, mission.client.name)
	else
		Comms.ImportantMessage(msg)
	end
	if mission.Remove then
		mission:Remove()
	end
	removeMission(mission)
	return true
end

local function winMission(mission)
	if not mission or mission.status ~= "ACTIVE" then
		return false
	end
	mission.status = "COMPLETED"
	local payout = Logic.winPayout(mission.stake)
	PlayerState.AddMoney(payout)
	local msg = string.interp(pick("WIN"), {
		payout = Format.Money(payout, false),
	})
	if mission.client then
		Comms.ImportantMessage(msg, mission.client.name)
	else
		Comms.ImportantMessage(msg)
	end
	if mission.Remove then
		mission:Remove()
	end
	removeMission(mission)
	return true
end

local function failAllActive(kind)
	local copy = {}
	for i, mission in ipairs(missions) do
		copy[i] = mission
	end
	for _, mission in ipairs(copy) do
		failMission(mission, kind)
	end
end

local function checkCheats()
	if not Game.player or not hasActiveMission() then
		return
	end
	if Logic.hasAutopilot(Game.player) then
		failAllActive("autopilot")
		return
	end
	if Logic.isUsingAutopilotAI(Game.player) then
		failAllActive("crew")
	end
end

local function onEquipChanged(op, equip, slot)
	if op == "install" and Logic.isAutopilotEquipment(equip) and hasActiveMission() then
		failAllActive("autopilot")
	end
end

local function detachEquipListener()
	if not equipListener then
		return
	end
	local player = Game.player
	if player and player.GetComponent then
		local ok, equipSet = pcall(player.GetComponent, player, "EquipSet")
		if ok and equipSet and equipSet.RemoveListener then
			pcall(equipSet.RemoveListener, equipSet, equipListener)
		end
	end
end

local function attachAntiCheat()
	detachEquipListener()
	local player = Game.player
	if not player or not player.GetComponent then
		return
	end
	local ok, equipSet = pcall(player.GetComponent, player, "EquipSet")
	if not ok or not equipSet or not equipSet.AddListener then
		return
	end
	equipListener = onEquipChanged
	equipSet:AddListener(equipListener)
	if not monitorArmed then
		monitorArmed = true
		Timer:CallEvery(1, function()
			if not Game.player or not hasActiveMission() then
				monitorArmed = false
				return true
			end
			checkCheats()
			return false
		end)
	end
	checkCheats()
end

local function armOverdue(mission)
	if Game.time < mission.due then
		Timer:CallAt(mission.due, function()
			if mission and mission.status == "ACTIVE" then
				failMission(mission, "timeout")
			end
		end)
	elseif mission.status == "ACTIVE" then
		failMission(mission, "timeout")
	end
end

local function acceptBet(ad, stake)
	local player = Game.player
	local ok, reason = Logic.canAcceptBet(player, ad)
	if not ok then
		return false, reason
	end
	if not Logic.isAllowedStake(ad.stakes, stake) then
		return false, "bad_stake"
	end
	if not Logic.canAfford(PlayerState.GetMoney(), stake) then
		return false, "broke"
	end
	PlayerState.AddMoney(-stake)
	local fields = Logic.makeMissionFields(ad, stake, Game.time)
	fields.client = ad.client
	local mission = Mission.New(fields)
	mission.stake = stake
	mission.duration = ad.duration
	mission.tier = ad.tier
	mission.flavour = ad.flavour
	table.insert(missions, mission)
	armOverdue(mission)
	attachAntiCheat()
	return true, mission
end

local function placeAdvert(station, ad)
	local sbody = ad.location:GetSystemBody()
	local sys = ad.location:GetStarSystem()
	ad.desc = string.interp(l["FLAVOUR_" .. ad.flavour .. "_ADTEXT"], {
		starport = sbody.name,
		system = sys.name,
		time = Format.Duration(ad.duration, 3),
		cash = Format.Money(ad.baseSum, false),
	})
	local ref = station:AddAdvert({
		title = l["FLAVOUR_" .. ad.flavour .. "_ADTITLE"],
		description = ad.desc,
		icon = "haul_fast",
		reward = ad.baseSum,
		location = ad.location,
		onChat = Guild.onChat,
		onDelete = Guild.onDelete,
		isEnabled = Guild.isEnabled,
	})
	ads[ref] = ad
	return ref
end

local function makeLocalAdvert(station)
	local nearby = findLocalStations(station)
	if #nearby == 0 then
		return nil
	end
	local pickDest = nearby[Engine.rand:Integer(1, #nearby)]
	local originBody = station.path:GetSystemBody()
	local destBody = pickDest.path:GetSystemBody()
	local tier = Logic.classifyTrip(true, Logic.primaryId(originBody), Logic.primaryId(destBody))
	local duration = Logic.computeInSystemDuration(
		pickDest.dist,
		playerDuration,
		isSurfaceStation(station),
		isSurfacePath(pickDest.path)
	)
	local baseSum = Logic.computeBaseSum(tier, pickDest.dist)
	local ad = {
		station = station,
		client = Character.New(),
		location = pickDest.path,
		dist = pickDest.dist,
		tier = tier,
		duration = duration,
		baseSum = baseSum,
		stakes = Logic.computeStakes(baseSum),
		flavour = Engine.rand:Integer(0, flavourCount() - 1),
		timeout = Game.time + MissionUtils.Days,
	}
	placeAdvert(station, ad)
	return ad
end

local function makeInterstellarAdvert(station)
	if not Logic.hasHyperdrive(Game.player) then
		return nil
	end
	local range = Logic.interstellarSearchRange(Game.player.maxHyperspaceRange or 0)
	if range <= 0 then
		return nil
	end
	local paths = MissionUtils.GetNearbyStationPaths(Game.system, range)
	if not paths or #paths == 0 then
		return nil
	end
	local location = paths[Engine.rand:Integer(1, #paths)]
	local distLy = location:DistanceTo(Game.system)
	local duration = Logic.computeInterstellarDuration(
		hyperDuration(distLy),
		arrivalDistance(location),
		playerDuration,
		isSurfaceStation(station),
		isSurfacePath(location)
	)
	local baseSum = Logic.computeBaseSum("interstellar", distLy)
	local ad = {
		station = station,
		client = Character.New(),
		location = location,
		dist = distLy,
		tier = "interstellar",
		duration = duration,
		baseSum = baseSum,
		stakes = Logic.computeStakes(baseSum),
		flavour = Engine.rand:Integer(0, flavourCount() - 1),
		timeout = Game.time + MissionUtils.Days,
	}
	placeAdvert(station, ad)
	return ad
end

local function makeAdvert(station, kind)
	if kind == "interstellar" then
		return makeInterstellarAdvert(station)
	end
	if kind == "local" then
		return makeLocalAdvert(station)
	end
	local ad = makeLocalAdvert(station)
	if not ad then
		ad = makeInterstellarAdvert(station)
	end
	return ad
end

local function showIntro(form, ad)
	local sbody = ad.location:GetSystemBody()
	local sys = ad.location:GetStarSystem()
	form:SetMessage(string.interp(pick("INTRO"), {
		name = ad.client.name,
		tier = tierLabel(ad.tier),
		starport = sbody.name,
		system = sys.name,
		time = Format.Duration(ad.duration, 2),
	}))
end

local function addStakeOptions(form, ad)
	for i, stake in ipairs(ad.stakes) do
		form:AddOption(string.interp(l.STAKE_OPTION, {
			cash = Format.Money(stake, false),
			payout = Format.Money(Logic.winPayout(stake), false),
		}), 100 + i)
	end
	form:AddOption(l.TELL_ME_THE_RULES, 1)
	form:AddOption(l.REPEAT_PITCH, 0)
end

function Guild.onChat(form, ref, option)
	local ad = ads[ref]
	form:Clear()
	if not ad then
		form:Close()
		return
	end
	if option == -1 then
		form:Close()
		return
	end

	form:SetFace(ad.client)
	form:AddNavButton(ad.location)

	local ok, reason = Logic.canAcceptBet(Game.player, ad)
	if not ok then
		if reason == "no_hyperdrive" then
			form:SetMessage(pick("REFUSE_DRIVE"))
		else
			form:SetMessage(pick("REFUSE_AUTOPILOT"))
		end
		return
	end

	if option >= 101 then
		local stake = ad.stakes[option - 100]
		local accepted, acceptReason = acceptBet(ad, stake)
		if not accepted then
			if acceptReason == "broke" then
				form:SetMessage(pick("REFUSE_BROKE"))
				addStakeOptions(form, ad)
				return
			end
			form:SetMessage(pick("REFUSE_AUTOPILOT"))
			return
		end
		form:RemoveAdvertOnClose()
		form:SetMessage(pick("ACCEPT"))
		return
	end

	if option == 1 then
		form:SetMessage(string.interp(pick("RULES"), {
			starport = ad.location:GetSystemBody().name,
			time = Format.Duration(ad.duration, 2),
		}))
		addStakeOptions(form, ad)
		return
	end

	showIntro(form, ad)
	addStakeOptions(form, ad)
end

function Guild.onDelete(ref)
	ads[ref] = nil
end

function Guild.isEnabled(ref)
	return ads[ref] ~= nil and Logic.isAdvertEnabled(Game.player, ads[ref])
end

local function onCreateBB(station)
	makeAdvert(station, "local")
	if Logic.hasHyperdrive(Game.player) then
		makeAdvert(station, "interstellar")
	end
end

local function onUpdateBB(station)
	for ref, ad in pairs(ads) do
		if ad.station == station and ad.timeout and ad.timeout < Game.time then
			station:RemoveAdvert(ref)
		end
	end
	if Engine.rand:Integer(12 * 60 * 60) < 60 * 60 then
		makeAdvert(station)
	end
end

local function onPlayerDocked(player, station)
	if player ~= Game.player then
		return
	end
	checkCheats()
	local copy = {}
	for i, mission in ipairs(missions) do
		copy[i] = mission
	end
	for _, mission in ipairs(copy) do
		if mission.status == "ACTIVE" and mission.destination == station.path then
			if Logic.hasAutopilot(Game.player) then
				failMission(mission, "autopilot")
			elseif Logic.isUsingAutopilotAI(Game.player) then
				failMission(mission, "crew")
			else
				local result = Logic.evaluateArrival(mission, Game.time)
				if result == "win" then
					winMission(mission)
				else
					failMission(mission, "timeout")
				end
			end
		end
	end
end

local function onAICompleted(ship)
	if ship == Game.player then
		checkCheats()
	end
end

local function onShipTypeChanged(ship)
	if ship == Game.player then
		attachAntiCheat()
	end
end

local function buildMissionDescription(mission)
	local ui = require 'pigui'
	local desc = {}
	local dist = Game.system and string.format("%.2f", Game.system:DistanceTo(mission.destination)) or "???"
	local sbody = mission.destination:GetSystemBody()
	local sys = mission.destination:GetStarSystem()
	desc.description = string.interp(pick("INTRO"), {
		name = mission.client.name,
		tier = tierLabel(mission.tier),
		starport = sbody.name,
		system = sys.name,
		time = Format.Duration(math.max(0, mission.due - Game.time), 2),
	})
	desc.details = {
		{ l.SPACEPORT, sbody.name },
		{ l.SYSTEM, ui.Format.SystemPath(mission.destination) },
		{ l.TIER, tierLabel(mission.tier) },
		{ l.DEADLINE, ui.Format.Date(mission.due) },
		{ l.STAKE, ui.Format.Money(mission.stake, false) },
		{ l.PAYOUT, ui.Format.Money(Logic.winPayout(mission.stake), false) },
		{ l.RULES_LABEL, l.RULES_SHORT },
		{ l.DISTANCE, dist .. " " .. lc.UNIT_LY },
	}
	desc.location = mission.destination
	desc.client = mission.client
	return desc
end

local function onGameStart()
	ads = {}
	missions = {}
	monitorArmed = false
	equipListener = nil
	if loaded_data then
		if loaded_data.ads then
			for _, ad in pairs(loaded_data.ads) do
				if ad.station then
					local exists = true
					if ad.station.exists then
						local ok, yes = pcall(function() return ad.station:exists() end)
						exists = (not ok) or yes
					end
					if exists then
						placeAdvert(ad.station, ad)
					end
				end
			end
		end
		missions = loaded_data.missions or {}
		for _, mission in ipairs(missions) do
			armOverdue(mission)
		end
		loaded_data = nil
	end
	if hasActiveMission() then
		attachAntiCheat()
	end
end

local function onGameEnd()
	ads = {}
	missions = {}
	loaded_data = nil
	monitorArmed = false
	equipListener = nil
end

local function serialize()
	return Logic.serialize({ ads = ads, missions = missions })
end

local function unserialize(data)
	loaded_data = Logic.unserialize(data)
end

Event.Register("onCreateBB", onCreateBB)
Event.Register("onUpdateBB", onUpdateBB)
Event.Register("onPlayerDocked", onPlayerDocked)
Event.Register("onAICompleted", onAICompleted)
Event.Register("onShipTypeChanged", onShipTypeChanged)
Event.Register("onGameStart", onGameStart)
Event.Register("onGameEnd", onGameEnd)

Mission.RegisterType(Logic.MISSION_TYPE, l.MISSION_TYPE, buildMissionDescription)
Serializer:Register("DaredevilGuild", serialize, unserialize)

Guild.makeAdvert = makeAdvert
Guild.acceptBet = acceptBet
Guild.failMission = failMission
Guild.winMission = winMission
Guild.checkCheats = checkCheats
Guild.attachAntiCheat = attachAntiCheat
Guild.onPlayerDocked = onPlayerDocked
Guild.getAds = function() return ads end
Guild.getMissions = function() return missions end

return Guild

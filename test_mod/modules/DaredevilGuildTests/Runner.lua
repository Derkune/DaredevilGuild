-- Copyright © 2026 Daredevil Guild mod
-- Dev-only in-engine tests. Inert unless AutoTest=daredevil.

local Engine = require 'Engine'

if Engine.SettingsGetString("AutoTest") ~= "daredevil" then
	return
end

local Event = require 'Event'
local Game = require 'Game'
local Timer = require 'Timer'
local PlayerState = require 'PlayerState'
local Equipment = require 'Equipment'
local Guild = require 'modules.DaredevilGuild.DaredevilGuild'
local Logic = require 'modules.DaredevilGuild.logic'

local results = {}
local finished = false
local startTicks = Engine.ticks

local function jsonEscape(s)
	s = tostring(s or "")
	s = s:gsub("\\", "\\\\")
	s = s:gsub("\"", "\\\"")
	s = s:gsub("\n", "\\n")
	s = s:gsub("\r", "\\r")
	s = s:gsub("\t", "\\t")
	return s
end

local function writeReport()
	local passed, failed = 0, 0
	for _, t in ipairs(results) do
		if t.ok then
			passed = passed + 1
		else
			failed = failed + 1
		end
	end
	local chunks = { '{"ok":' .. (failed == 0 and "true" or "false") }
	table.insert(chunks, ',"passed":' .. passed)
	table.insert(chunks, ',"failed":' .. failed)
	table.insert(chunks, ',"tests":[')
	for i, t in ipairs(results) do
		if i > 1 then
			table.insert(chunks, ",")
		end
		table.insert(chunks, '{"name":"' .. jsonEscape(t.name) .. '","ok":' .. (t.ok and "true" or "false"))
		if not t.ok then
			table.insert(chunks, ',"error":"' .. jsonEscape(t.err) .. '"')
		end
		table.insert(chunks, "}")
	end
	table.insert(chunks, "]}")
	local f = io.open("user://autotest_report.json", "w")
	if f then
		f:write(table.concat(chunks))
		f:close()
	end
end

local function quit()
	if finished then
		return
	end
	finished = true
	writeReport()
	pcall(Game.DeleteSave, "autotest_ddg")
	Engine.Quit()
end

local function check(name, fn)
	local ok, err = xpcall(fn, debug.traceback)
	table.insert(results, { name = name, ok = ok, err = ok and nil or tostring(err) })
	if not ok then
		print("DaredevilGuildTests FAIL " .. name .. ": " .. tostring(err))
	else
		print("DaredevilGuildTests PASS " .. name)
	end
end

local function assertTrue(cond, msg)
	if not cond then
		error(msg or "assertion failed", 2)
	end
end

local function countAds()
	local n = 0
	for _ in pairs(Guild.getAds()) do
		n = n + 1
	end
	return n
end

local function firstAd()
	for _, ad in pairs(Guild.getAds()) do
		return ad
	end
end

local function removeAutopilot(player)
	local equipSet = player:GetComponent("EquipSet")
	local items = equipSet:GetInstalledOfType("computer.autopilot")
	for _, equip in ipairs(items) do
		equipSet:Remove(equip)
	end
end

local function installAutopilot(player)
	local proto = Equipment.Get("misc.autopilot")
	assertTrue(proto, "misc.autopilot missing")
	local inst = proto:Instance()
	local equipSet = player:GetComponent("EquipSet")
	local slot = equipSet:GetFreeSlotForEquip(inst)
	assertTrue(slot, "no computer slot for autopilot")
	assertTrue(equipSet:Install(inst, slot), "failed to install autopilot")
	return inst
end

local function runSuite()
	local player = Game.player
	local station = player:GetDockedWith()
	assertTrue(station, "player is not docked")
	PlayerState.SetMoney(1000000)
	removeAutopilot(player)

	check("module_load", function()
		assertTrue(Guild.acceptBet ~= nil, "guild API missing")
		assertTrue(Logic.MISSION_TYPE == "DaredevilGuild", "logic missing")
	end)

	check("lang_loaded", function()
		local Lang = require 'Lang'
		local l = Lang.GetResource("module-daredevilguild")
		assertTrue(l.MISSION_TYPE == "Daredevil Guild", "bad mission type string: " .. tostring(l.MISSION_TYPE))
		assertTrue(not tostring(l.MISSION_TYPE):find("%[NO_JSON%]", 1, true), "NO_JSON in MISSION_TYPE")
	end)

	check("bbs_local_ads", function()
		if countAds() == 0 then
			local ad = Guild.makeAdvert(station, "local")
			assertTrue(ad, "could not create local advert")
		end
		assertTrue(countAds() > 0, "no daredevil ads")
		local ad = firstAd()
		assertTrue(ad.tier == "moon_system" or ad.tier == "interplanetary", "unexpected local tier " .. tostring(ad.tier))
		assertTrue(not tostring(ad.desc):find("%[NO_JSON%]", 1, true), "NO_JSON in advert")
		assertTrue(#ad.stakes == 5, "expected 5 stakes")
	end)

	check("no_interstellar_without_drive", function()
		assertTrue(not Logic.hasHyperdrive(player), "kanara should not have a jump drive")
		local before = countAds()
		local ad = Guild.makeAdvert(station, "interstellar")
		assertTrue(ad == nil, "interstellar advert should be gated")
		assertTrue(countAds() == before, "interstellar advert leaked onto the board")
	end)

	check("refuse_with_autopilot", function()
		installAutopilot(player)
		local ad = firstAd()
		assertTrue(ad, "need an advert")
		assertTrue(not Logic.canAcceptBet(player, ad), "should refuse with autopilot")
		local ok, reason = Guild.acceptBet(ad, ad.stakes[3])
		assertTrue(not ok, "accepted bet with autopilot")
		assertTrue(reason == "autopilot_installed", "wrong reason " .. tostring(reason))
		removeAutopilot(player)
	end)

	check("accept_and_stake_deducted", function()
		removeAutopilot(player)
		local ad = firstAd() or Guild.makeAdvert(station, "local")
		assertTrue(ad, "need advert")
		local before = PlayerState.GetMoney()
		local stake = ad.stakes[3]
		local ok, mission = Guild.acceptBet(ad, stake)
		assertTrue(ok, "accept failed: " .. tostring(mission))
		assertTrue(PlayerState.GetMoney() == before - stake, "stake not deducted")
		assertTrue(mission.status == "ACTIVE", "mission not active")
		assertTrue(#Guild.getMissions() == 1, "mission not tracked")
		-- abandon so later tests start clean
		Guild.failMission(mission, "timeout")
	end)

	check("midrun_autopilot_fails", function()
		removeAutopilot(player)
		local ad = firstAd() or Guild.makeAdvert(station, "local")
		local ok, mission = Guild.acceptBet(ad, ad.stakes[2])
		assertTrue(ok, "accept failed")
		Guild.attachAntiCheat()
		installAutopilot(player)
		assertTrue(mission.status == "FAILED" or #Guild.getMissions() == 0, "autopilot did not void the bet")
		removeAutopilot(player)
	end)

	check("crew_ai_fails", function()
		removeAutopilot(player)
		if player.CancelAI then
			player:CancelAI()
		end
		local ad = firstAd() or Guild.makeAdvert(station, "local")
		local ok, mission = Guild.acceptBet(ad, ad.stakes[1])
		assertTrue(ok, "accept failed")
		Guild.attachAntiCheat()
		player:SetFlightControlState("CONTROL_AUTOPILOT")
		Guild.checkCheats()
		assertTrue(mission.status == "FAILED" or #Guild.getMissions() == 0, "crew/autopilot state did not void the bet")
		player:SetFlightControlState("CONTROL_MANUAL")
		if player.CancelAI then
			player:CancelAI()
		end
	end)

	check("win_pays_double", function()
		removeAutopilot(player)
		player:SetFlightControlState("CONTROL_MANUAL")
		if player.CancelAI then
			player:CancelAI()
		end
		local ad = firstAd() or Guild.makeAdvert(station, "local")
		local stake = ad.stakes[3]
		local before = PlayerState.GetMoney()
		local ok, mission = Guild.acceptBet(ad, stake)
		assertTrue(ok, "accept failed")
		mission.destination = station.path
		mission.location = station.path
		local afterStake = PlayerState.GetMoney()
		assertTrue(afterStake == before - stake, "stake missing before win")
		Guild.onPlayerDocked(player, station)
		assertTrue(#Guild.getMissions() == 0, "mission still active after win")
		assertTrue(PlayerState.GetMoney() == afterStake + stake * 2, "win payout expected 2x stake")
	end)

	check("timeout_forfeits", function()
		removeAutopilot(player)
		local ad = firstAd() or Guild.makeAdvert(station, "local")
		local before = PlayerState.GetMoney()
		local stake = ad.stakes[1]
		local ok, mission = Guild.acceptBet(ad, stake)
		assertTrue(ok, "accept failed")
		mission.destination = station.path
		mission.due = Game.time - 10
		Guild.onPlayerDocked(player, station)
		assertTrue(#Guild.getMissions() == 0, "late mission still active")
		assertTrue(PlayerState.GetMoney() == before - stake, "timeout should forfeit the stake")
	end)

	check("savegame_smoke", function()
		removeAutopilot(player)
		local ad = firstAd() or Guild.makeAdvert(station, "local")
		local ok = Guild.acceptBet(ad, ad.stakes[1])
		assertTrue(ok, "accept failed")
		local path = Game.SaveGame("autotest_ddg")
		assertTrue(type(path) == "string" and #path > 0, "SaveGame failed")
		assertTrue(Game.CanLoadGame("autotest_ddg"), "save not listed")
		assertTrue(#Guild.getMissions() == 1, "mission lost during save")
		local packedOk, packed = pcall(function()
			return { ads = Guild.getAds(), missions = Guild.getMissions() }
		end)
		assertTrue(packedOk, "could not snapshot state")
		assertTrue(packed.missions[1].stake, "serialized mission missing stake")
		Game.DeleteSave("autotest_ddg")
		Guild.failMission(Guild.getMissions()[1], "timeout")
	end)

	check("coronatrix_interstellar_gliese299", function()
		local MissionUtils = require 'modules.MissionUtils'
		local Commodities = require 'Commodities'
		player:SetShipType("coronatrix")
		player:SetFuelPercent(100)
		local equipSet = player:GetComponent("EquipSet")
		local driveProto = Equipment.Get("hyperspace.hyperdrive_2")
		local drive = driveProto:Instance()
		local slot = equipSet:GetFreeSlotForEquip(drive)
		assertTrue(slot, "no hyperdrive slot on coronatrix")
		assertTrue(equipSet:Install(drive, slot), "failed to install hyperdrive_2")
		drive:SetFuel(player, drive:GetMaxFuel())
		local thrusterProto = Equipment.Get("thruster.default_s1")
		local tInst = thrusterProto:Instance()
		local tSlot = equipSet:GetFreeSlotForEquip(tInst)
		if tSlot then
			equipSet:Install(tInst, tSlot)
		end

		-- Generate an interstellar advert while cargo is empty (typical at dock)
		local ad = Guild.makeAdvert(station, "interstellar")
		assertTrue(ad, "expected interstellar advert with hyperdrive_2")
		assertTrue(ad.tier == "interstellar", "expected interstellar tier")

		-- Now simulate player filling cargo with 16t hydrogen before jumping
		local cargoMgr = player:GetComponent("CargoManager")
		cargoMgr:AddCommodity(Commodities.hydrogen, 16)
		local distLy = ad.location:DistanceTo(Game.system)
		local hdLoaded = drive:GetDuration(player, distLy)
		local arrDist = Logic.computeArrivalDistance(ad.location:GetSystemBody())
		local arrLoaded = player:GetDurationForDistance(arrDist)
		assertTrue(ad.duration > hdLoaded + arrLoaded * 1.4,
			string.format("interstellar deadline too tight when loaded: dur=%.1fh hdLoaded=%.1fh arrLoaded=%.1fh",
				ad.duration / 3600, hdLoaded / 3600, arrLoaded / 3600))
		assertTrue(distLy <= player.maxHyperspaceRange,
			string.format("destination %.2f ly exceeds loaded maxRange %.2f ly", distLy, player.maxHyperspaceRange))
	end)

	quit()
end

Event.Register("onGameStart", function()
	startTicks = Engine.ticks
	Timer:CallAt(Game.time + 2, function()
		local ok, err = xpcall(runSuite, debug.traceback)
		if not ok then
			table.insert(results, { name = "suite", ok = false, err = tostring(err) })
			print("DaredevilGuildTests suite error: " .. tostring(err))
			quit()
		end
	end)
	Timer:CallEvery(1, function()
		if finished then
			return true
		end
		if Engine.ticks - startTicks > 60000 then
			table.insert(results, { name = "watchdog", ok = false, err = "timed out" })
			quit()
			return true
		end
		return false
	end)
end)

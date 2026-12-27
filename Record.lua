-- Assay: records what the game says about your weapon damage, to check Assay's calculations against it.
-- Copyright (C) 2026 NatAvo. Licensed under the GNU GPL v2, like the rest of Assay.
--
-- Off by default. While on, saves a snapshot whenever your form, weapon, buffs or stats change. The game writes them
-- to WTF\Account\<account>\SavedVariables\Assay.lua on /reload or logout; tools/check_record.py reads that file.
-- Addons can't read the damage of your hits. The game's own /combatlog has them, and each snapshot has the time.
-- Never record names of characters, realms, GUIDs or item links, which can hold a crafter's GUID.
local _, addon = ...

local Record = {}
addon.Record = Record

local Sum = addon.Projection.Sum

local FORMAT = 1
local MAX_SNAPSHOTS = 2000
-- Changes come in bursts, such as a shapeshift's new form, buff and attack power
local DELAY = 0.3
local CAT, BEAR, DIRE_BEAR = 1, 5, 8 -- SpellShapeshiftForm
local FORM_AURAS = { [768] = CAT, [5487] = BEAR, [9634] = DIRE_BEAR }
local FORM_SPEED = { [CAT] = 1, [BEAR] = 2.5, [DIRE_BEAR] = 2.5 }

local function Database()
	if type(AssayRecordDB) ~= "table" or AssayRecordDB.format ~= FORMAT then
		AssayRecordDB = { format = FORMAT, enabled = false, snapshots = {} }
	end
	return AssayRecordDB
end

-- The value, or nil if the game hides it
local function Readable(value)
	if value == nil or issecretvalue(value) then return nil end
	return value
end

---@return integer[]? spellIDs nil while the game hides your buffs
local function Buffs()
	if C_Secrets and C_Secrets.ShouldAurasBeSecret() then return end
	local buffs = {}
	for i = 1, 255 do
		local aura = C_UnitAuras.GetBuffDataByIndex("player", i)
		if not aura then break end
		local id = Readable(aura.spellId)
		if id then
			table.insert(buffs, id)
		end
	end
	table.sort(buffs)
	return buffs
end

---@return integer form A SpellShapeshiftForm, or 0 for none
local function Form(buffs)
	local form = GetShapeshiftFormID and Readable(GetShapeshiftFormID())
	if form then return form end
	for _, id in ipairs(buffs or {}) do
		if FORM_AURAS[id] then
			return FORM_AURAS[id]
		end
	end
	return 0
end

local function Item(slot)
	local link = GetInventoryItemLink("player", slot)
	if not link then return end
	local id, enchant = link:match("item:(%d+):(%d*)")
	local name, _, quality, itemLevel = C_Item.GetItemInfo(link)
	return { id = tonumber(id), enchant = tonumber(enchant), name = name, quality = quality, itemLevel = itemLevel }
end

---@return table? snapshot nil while the game hides your stats
local function Snapshot()
	local low, high, _, _, bonus, penalty, percent = UnitDamage("player")
	local speed = UnitAttackSpeed("player")
	local base, positive, negative = UnitAttackPower("player")
	local crit, haste = GetCritChance(), GetMeleeHaste()
	local rating, modifier = GetCombatRatingBonus(CR_HIT_MELEE), GetHitModifier()
	if not Sum(low, high, bonus, penalty, percent, speed, base, positive, negative, crit, haste, rating, modifier) then return end

	local buffs = Buffs()
	local form = Form(buffs)
	local snapshot = {
		class = addon.class,
		level = UnitLevel("player"),
		form = form,
		low = low, high = high, bonus = bonus, penalty = penalty, percent = percent,
		speed = speed,
		attackPower = base + positive + negative,
		crit = crit, haste = haste, hit = rating + modifier,
		buffs = buffs,
		weapon = Item(INVSLOT_MAINHAND),
		offHand = Item(INVSLOT_OFFHAND),
	}

	local link = GetInventoryItemLink("player", INVSLOT_MAINHAND)
	local weapon = addon.Threat.ReadWeapon(link)
	if snapshot.weapon then
		if weapon then
			snapshot.weapon.damage, snapshot.weapon.speed = weapon.damage, weapon.speed
		end
		local has, _, _, temporary = GetWeaponEnchantInfo()
		if Readable(has) then
			snapshot.weapon.temporary = Readable(temporary)
		end
	end
	-- What Assay makes of the weapon at this moment, before attack power
	snapshot.flat = addon.Projection:GetHeldFlatDamage()
	local formSpeed = FORM_SPEED[form]
	if formSpeed then
		local paw = addon.Threat:PawDamage(link, formSpeed)
		snapshot.baseSpeed, snapshot.assay = formSpeed, paw and paw + snapshot.flat
	elseif weapon and form == 0 then
		snapshot.baseSpeed, snapshot.assay = weapon.speed, weapon.damage + snapshot.flat
	end
	return snapshot
end

local function Same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for key, value in pairs(a) do
		if key ~= "time" and not Same(value, b[key]) then return false end
	end
	for key in pairs(b) do
		if key ~= "time" and a[key] == nil then return false end
	end
	return true
end

-- Saves a snapshot if anything changed since the last one
function Record:Take()
	local db = Database()
	if not db.enabled then return end
	local snapshot = Snapshot()
	if not snapshot or Same(snapshot, db.snapshots[#db.snapshots]) then return end
	snapshot.time = time()
	table.insert(db.snapshots, snapshot)
	if #db.snapshots >= MAX_SNAPSHOTS then
		self:SetEnabled(false)
		print(("Assay: that's %d snapshots, the most Assay keeps."):format(MAX_SNAPSHOTS))
	end
end

local pending
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, isLogin)
	if event == "PLAYER_ENTERING_WORLD" and isLogin and Database().enabled then
		print("Assay: still recording your stats. Type /assay record to stop.")
	end
	if pending then return end
	pending = true
	C_Timer.After(DELAY, function()
		pending = false
		Record:Take()
	end)
end)

-- Listens to the many stat events only while recording
function Record:Listen()
	local method = Database().enabled and "RegisterEvent" or "UnregisterEvent"
	for _, event in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "UPDATE_SHAPESHIFT_FORM", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD" }) do
		events[method](events, event)
	end
	for _, event in ipairs({ "UNIT_DAMAGE", "UNIT_ATTACK_POWER", "UNIT_ATTACK_SPEED", "UNIT_STATS", "UNIT_AURA", "UNIT_INVENTORY_CHANGED" }) do
		if Database().enabled then
			events:RegisterUnitEvent(event, "player")
		else
			events:UnregisterEvent(event)
		end
	end
end

function Record:IsEnabled()
	return Database().enabled
end

function Record:SetEnabled(enabled)
	local db = Database()
	db.enabled = enabled
	self:Listen()
	if enabled then
		print("Assay: recording your weapon damage and stats. Change forms, weapons or buffs out of combat, then type /assay record again to stop.")
		self:Take()
	else
		print(("Assay: stopped recording, with %d snapshots. Type /reload to save them to disk."):format(#db.snapshots))
	end
end

function Record:Clear()
	wipe(Database().snapshots)
	print("Assay: the recording is empty now.")
	self:Take()
end

function Record:GetOption()
	return {
		type = "toggle",
		name = "Record weapon damage and stats",
		desc = "Save your form, weapon, buffs, stats and the game's damage range whenever they change, to check Assay's calculations. "
			.. "The recording stays on your computer and leaves out your character's name and realm.",
		order = 2.6,
		width = "full",
		get = function() return Record:IsEnabled() end,
		set = function(_, value) Record:SetEnabled(value) end,
	}
end

function Record:GetClearOption()
	return {
		type = "execute",
		name = "Clear the recording",
		desc = "Delete every snapshot recorded so far",
		order = 2.7,
		func = function() Record:Clear() end,
	}
end

-- Saved variables are ready once the addon has loaded
local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function() Record:Listen() end)

-- Assay: estimates a tank's threat per second, to compare items by how much threat they'd add or cost.
-- Copyright (C) 2026 NatAvo. Licensed under the GNU GPL v2, like the rest of Assay.
--
-- A simple fixed rotation with unlimited rage and mana, against a target three levels above you, attacked from the
-- front. Live numbers come from the game (weapon damage, swing speed, hit, crit, holy spell damage) and the
-- spellbook (each ability's damage, from its description). Multipliers come from Forever's spell data
-- (wago.tools, build 1.60.1.71542). A few threat bonuses the client doesn't have are Classic 1.12 values.
-- README.md lists them all: keep it in step with this file.
local _, addon = ...

local StatLogic = LibStub("AssayStatLogic")
local Stats = StatLogic.Stats

local Threat = {}
addon.Threat = Threat

-- Against a target 3 levels higher: a 15 point gap between weapon skill and defense
local MISS = 9 -- 8%, plus 1% of your hit that doesn't count against a gap of more than 10
local DODGE = 6.5
local PARRY = 14
local GLANCE, GLANCE_DAMAGE = 40, 0.65
local CRIT_SUPPRESSION = 1.8
local SPELL_MISS, MIN_SPELL_MISS = 17, 1

local GCD = 1.5

-- Forever's spell data
local BEAR_THREAT = 2.15 -- Bear Form (Passive2), 21178: +115% threat in Bear and Dire Bear Form
local DEFENSIVE_STANCE_THREAT = 1.8 -- Defensive Stance Passive, 7376: +80% threat
local RIGHTEOUS_FURY_THREAT, RIGHTEOUS_FURY_HOLY = 80, 90 -- Righteous Fury, 25780, if its description can't be read
local REVENGE_AP = 0.225 -- In Defensive Stance
local REVENGE_COOLDOWN, SHIELD_SLAM_COOLDOWN = 5, 6
local SEAL_SPELL_POWER_1H, SEAL_SPELL_POWER_2H = 0.0765, 0.12
local CONSECRATION_COOLDOWN, CONSECRATION_SPELL_POWER = 8, 0.042 * 8
local HOLY_SHIELD_COOLDOWN, HOLY_SHIELD_CHARGES, HOLY_SHIELD_SPELL_POWER = 10, 4, 0.065
local HOLY_SCHOOL = 2

-- Classic 1.12, since the client doesn't know them
local MAUL_THREAT = 1.75
local HEROIC_STRIKE_THREAT_PER_DAMAGE = 173 / 157 -- Rank 9 adds 157 damage and 173 threat
local REVENGE_THREAT = { [25288] = 355, [11601] = 315, [11600] = 275, [7379] = 235, [6574] = 195, [6572] = 155 }

-- Highest rank first
local MAUL = { 9881, 9880, 9745, 8972, 6809, 6808, 6807 }
local HEROIC_STRIKE = { 25286, 11567, 11566, 11565, 11564, 1608, 285, 284, 78 }
-- Forever's spell data has Sunder Armor's threat
local SUNDER_ARMOR = { 11597, 11596, 8380, 7405, 7386 }
local SUNDER_THREAT = { [11597] = 206, [11596] = 158, [8380] = 117, [7405] = 75, [7386] = 34 }
local REVENGE = { 25288, 11601, 11600, 7379, 6574, 6572 }
local SHIELD_SLAM = { 23925, 23924, 23923, 23922 }
local SEAL_OF_RIGHTEOUSNESS = { 20293, 20292, 20291, 20290, 20289, 20288, 20287, 20154, 21084 }
local CONSECRATION = { 20924, 20923, 20922, 20116, 26573 }
local HOLY_SHIELD = { 20928, 20927, 20925 }
local RIGHTEOUS_FURY = 25780
local DEFIANCE = 12792
local IMPROVED_REVENGE = 12797
local BEAR_FORM, DIRE_BEAR_FORM = 5487, 9634
local BEAR_SPEED = 2.5 -- SpellShapeshiftForm, for both bear forms

-------------
-- Reading --
-------------
local Sum = addon.Projection.Sum

local function Known(ranks)
	for _, id in ipairs(ranks) do
		if IsPlayerSpell(id) then
			return id
		end
	end
end

-- The first number after a word in a spell's description, as the spellbook shows it
---@return number? number nil if the spell isn't known, or the client doesn't have its description yet
local function After(id, word)
	if not id then return end
	local text = C_Spell.GetSpellDescription(id)
	if not text or issecretvalue(text) or text == "" then
		if C_Spell.RequestLoadSpellData then
			C_Spell.RequestLoadSpellData(id)
		end
		return
	end
	local number = text:gsub("(%d),(%d%d%d)", "%1%2"):match("%f[%a]" .. word .. "%s+(%d+%.?%d*)")
	return tonumber(number)
end

local function HasAura(id)
	return C_UnitAuras.GetPlayerAuraBySpellID(id) ~= nil
end

-- A weapon's average damage and speed, from its tooltip
local DAMAGE_PATTERN = "^" .. DAMAGE_TEMPLATE:gsub("%-", "%%-"):gsub("%%s", "([%%d,]+)") .. "$"
local SPEED_PATTERN = "^" .. SPEED .. "%s+([%d%.]+)"
local weaponCache = {}
---@return { damage: number, speed: number, twoHand: boolean }?
local function Weapon(link)
	if not link or link == "NOITEM" then return end
	if weaponCache[link] then return weaponCache[link] end
	local data = C_TooltipInfo.GetHyperlink(link)
	local low, high, speed
	for _, line in ipairs(data and data.lines or {}) do
		for _, text in ipairs({ line.leftText or "", line.rightText or "" }) do
			if not issecretvalue(text) then
				local a, b = text:match(DAMAGE_PATTERN)
				if a then
					low, high = tonumber((a:gsub(",", ""))), tonumber((b:gsub(",", "")))
				end
				speed = speed or tonumber(text:match(SPEED_PATTERN))
			end
		end
	end
	if not low or not speed then return end
	local weapon = { damage = (low + high) / 2, speed = speed, twoHand = select(9, C_Item.GetItemInfo(link)) == "INVTYPE_2HWEAPON" }
	weaponCache[link] = weapon
	return weapon
end

Threat.ReadWeapon = Weapon

-- A Druid's form swings a paw at the form's own speed, with the weapon's DPS. The weapon's speed doesn't matter.
---@param link string?
---@param speed number
---@return number? damage Average per swing without attack power; nil if the weapon can't be read
function Threat:PawDamage(link, speed)
	if not link then return 0 end
	local weapon = Weapon(link)
	return weapon and weapon.damage / weapon.speed * speed
end

-----------
-- Model --
-----------
---@class ThreatSwap What an item would change besides stats
---@field weaponFrom string? Main hand weapon it replaces
---@field weaponTo string? Main hand weapon it puts in its place, if any
---@field shield boolean? Whether you'd have a shield afterwards

-- Your melee numbers after the change
---@param formSpeed number? The swing speed of the Druid form you're in
local function Melee(change, swap, formSpeed)
	local low, high, _, _, _, _, percent = UnitDamage("player")
	local speed = UnitAttackSpeed("player")
	local base, positive, negative = UnitAttackPower("player")
	local attackPower = Sum(base, positive, negative)
	local hit = Sum(GetCombatRatingBonus(CR_HIT_MELEE), (GetHitModifier()))
	local crit = Sum((GetCritChance()))
	if not Sum(low, high, speed, percent) or not attackPower or not hit or not crit then return end

	local damage = (low + high) / 2
	-- Attack power adds to each swing by the weapon's own speed, without haste
	local baseSpeed = formSpeed or speed
	if not formSpeed then
		local held = Weapon(GetInventoryItemLink("player", INVSLOT_MAINHAND))
		baseSpeed = held and held.speed or speed
	end
	if formSpeed then
		local from, to = Threat:PawDamage(swap.weaponFrom, formSpeed), Threat:PawDamage(swap.weaponTo, formSpeed)
		if not from or not to then return end
		damage = damage + (to - from + change("flatWeaponDamage")) * percent
	elseif swap.weaponTo then
		local from, to = Weapon(swap.weaponFrom), Weapon(swap.weaponTo)
		if not to then return end
		from = from or { damage = 0, speed = baseSpeed }
		speed = speed * to.speed / from.speed
		damage = damage + ((to.damage - from.damage) + attackPower / 14 * (to.speed - from.speed)) * percent
		baseSpeed = to.speed
	end
	damage = damage + change(Stats.AttackPower) / 14 * baseSpeed * percent

	hit = hit + change(Stats.MeleeHit)
	crit = math.max(crit + change(Stats.MeleeCrit) - CRIT_SUPPRESSION, 0)
	local miss = math.max(MISS - hit, 0)
	local avoided = (miss + DODGE + PARRY) / 100
	-- White swings: one roll, so glancing blows push crits off the table first
	local whiteCrit = math.min(crit, math.max(100 - miss - DODGE - PARRY - GLANCE, 0)) / 100
	local white = 1 - avoided - whiteCrit + GLANCE / 100 * (GLANCE_DAMAGE - 1) + whiteCrit
	-- Abilities: they land, then they may crit
	local landed = 1 - avoided
	return {
		damage = damage,
		speed = speed,
		white = white, -- Average damage of a white swing, as a share of a normal hit
		whiteLanded = 1 - avoided, -- Share of white swings that land
		landed = landed,
		yellow = landed * (1 + crit / 100), -- Average damage of an ability, as a share of a normal hit
	}
end

local function SpellLanded(change)
	local hit = Sum(GetCombatRatingBonus(CR_HIT_SPELL), (GetSpellHitModifier()))
	if not hit then return end
	return 1 - math.max(SPELL_MISS - hit - change(Stats.SpellHit), MIN_SPELL_MISS) / 100
end

local function Druid(change, swap)
	if not HasAura(BEAR_FORM) and not HasAura(DIRE_BEAR_FORM) then return end
	local melee = Melee(change, swap, BEAR_SPEED)
	local maul = After(Known(MAUL), "by")
	if not melee or not maul then return end
	return BEAR_THREAT * MAUL_THREAT * (melee.damage + maul) * melee.yellow / melee.speed
end

local function Warrior(change, swap)
	local melee = Melee(change, swap)
	if not melee then return end
	local multiplier = DEFENSIVE_STANCE_THREAT
	if swap.shield and IsPlayerSpell(DEFIANCE) then
		multiplier = multiplier * (1 + (After(DEFIANCE, "additional") or 0) / 100)
	end

	local threat = 0
	-- Heroic Strike on every swing
	local bonus = After(Known(HEROIC_STRIKE), "by")
	if bonus then
		threat = threat + ((melee.damage + bonus) * melee.yellow + bonus * HEROIC_STRIKE_THREAT_PER_DAMAGE * melee.landed) / melee.speed
	else
		threat = threat + melee.damage * melee.white / melee.speed
	end

	-- Shield Slam and Revenge on cooldown, Sunder Armor in between
	local casts = 1 / GCD
	local slam = swap.shield and After(Known(SHIELD_SLAM), "causing")
	if slam then
		local blockValue = Sum((GetShieldBlock())) or 0
		threat = threat + (slam + blockValue + change(Stats.BlockValue)) * melee.yellow / SHIELD_SLAM_COOLDOWN
		casts = casts - 1 / SHIELD_SLAM_COOLDOWN
	end
	local revenge = Known(REVENGE)
	local low, high = After(revenge, "for"), After(revenge, "to")
	if low and high then
		local ratio = REVENGE_AP * (1 + (IsPlayerSpell(IMPROVED_REVENGE) and After(IMPROVED_REVENGE, "by") or 0) / 100)
		local damage = (low + high) / 2 + change(Stats.AttackPower) * ratio
		threat = threat + (damage * melee.yellow + REVENGE_THREAT[revenge] * melee.landed) / REVENGE_COOLDOWN
		casts = casts - 1 / REVENGE_COOLDOWN
	end
	local sunder = Known(SUNDER_ARMOR)
	if sunder then
		threat = threat + SUNDER_THREAT[sunder] * melee.landed * math.max(casts, 0)
	end
	return multiplier * threat
end

local function Paladin(change, swap)
	local melee = Melee(change, swap)
	local spellLanded = SpellLanded(change)
	local holyNow = Sum((GetSpellBonusDamage(HOLY_SCHOOL)))
	if not melee or not spellLanded or not holyNow then return end
	local holyChange = change(Stats.HolyDamage)

	local all = After(RIGHTEOUS_FURY, "generated by") or RIGHTEOUS_FURY_THREAT
	local holyBonus = After(RIGHTEOUS_FURY, "additional") or RIGHTEOUS_FURY_HOLY
	local physical = 1 + all / 100
	local holy = physical * (1 + holyBonus / 100)

	local threat = physical * melee.damage * melee.white / melee.speed
	local holyDamage = 0

	-- Seal of Righteousness on every swing that lands. Its description gives the one-handed and two-handed damage.
	local seal = Known(SEAL_OF_RIGHTEOUSNESS)
	local oneHand, twoHand = After(seal, "additional"), After(seal, "to")
	if oneHand and twoHand then
		local weapon = swap.weaponTo or GetInventoryItemLink("player", INVSLOT_MAINHAND)
		local perSwing = oneHand + holyChange * SEAL_SPELL_POWER_1H
		if weapon and select(9, C_Item.GetItemInfo(weapon)) == "INVTYPE_2HWEAPON" then
			perSwing = twoHand + holyChange * SEAL_SPELL_POWER_2H
		end
		holyDamage = holyDamage + perSwing * melee.whiteLanded / melee.speed
	end

	-- Consecration on cooldown, against one target: the damage everyone takes plus the extra for the first few
	local consecration = Known(CONSECRATION)
	local everyone = After(consecration, "doing")
	if everyone then
		local damage = everyone + (After(consecration, "additional") or 0) + holyChange * CONSECRATION_SPELL_POWER
		holyDamage = holyDamage + damage * spellLanded / CONSECRATION_COOLDOWN
	end

	-- Holy Shield on cooldown, with every charge used
	local holyShield = swap.shield and Known(HOLY_SHIELD)
	local perBlock = After(holyShield, "deals")
	if perBlock then
		local damage = perBlock + holyChange * HOLY_SHIELD_SPELL_POWER
		local extra = 1 + (After(holyShield, "causes") or 0) / 100
		holyDamage = holyDamage + damage * extra * HOLY_SHIELD_CHARGES * spellLanded / HOLY_SHIELD_COOLDOWN
	end

	return threat + holy * holyDamage
end

local models = { DRUID = Druid, WARRIOR = Warrior, PALADIN = Paladin }

-- Threat per second after the change, or nil for characters it doesn't cover
---@param change fun(stat: Stat): number
---@param swap ThreatSwap
---@return number?
function Threat:PerSecond(change, swap)
	local model = models[addon.class]
	if not model then return end
	if swap.shield == nil then
		local offHand = GetInventoryItemLink("player", INVSLOT_OFFHAND)
		swap = setmetatable({ shield = offHand and select(9, C_Item.GetItemInfo(offHand)) == "INVTYPE_SHIELD" or false }, { __index = swap })
	end
	local threat = model(change, swap)
	return threat and threat > 0 and threat or nil
end

-- Assay: projects what the character sheet would show if an item were equipped.
-- Copyright (C) 2026 NatAvo. Licensed under the GNU GPL v2, like RatingBuster, which it builds on.
--
-- StatLogic works out how an item's stats differ from the equipped item's and summaryFunc converts
-- that into derived stats. This file adds those changes to the character's live totals.
local _, addon = ...

local StatLogic = LibStub("AssayStatLogic")
local Stats = StatLogic.Stats

local Projection = {}
addon.Projection = Projection

-- Blizzard's own numbers, from PaperDollFrameStats.lua
local BASE_ENEMY_MISS_CHANCE = 5
local BASE_ENEMY_CRIT_CHANCE = 5
local PERCENT_PER_DEFENSE = 0.04
local DEFENSE_PER_LEVEL = 5

local MANA = Enum.PowerType.Mana
local FIRST_MAGIC_SCHOOL, LAST_MAGIC_SCHOOL = 2, 7

------------------
-- Live totals  --
------------------
-- The client can return "secret" values that addons may not do arithmetic on.
-- Returns the sum of the values, or nil if any of them is missing or secret.
local function Sum(...)
	local total = 0
	for i = 1, select("#", ...) do
		local value = select(i, ...)
		if issecretvalue(value) or type(value) ~= "number" then
			return nil
		end
		total = total + value
	end
	return total
end

local function First(value)
	return Sum(value)
end
Projection.Sum = Sum

local function Armor()
	local _, effective = UnitArmor("player")
	return Sum(effective)
end

local function Defense()
	local base, modifier = UnitDefenseSkill("player")
	return Sum(base, modifier)
end

local function AttackPower(getter)
	local base, positive, negative = getter("player")
	return Sum(base, positive, negative)
end

-- Like the character sheet, the lowest bonus of any school
local function SpellDamage()
	local lowest
	for school = FIRST_MAGIC_SCHOOL, LAST_MAGIC_SCHOOL do
		local bonus = Sum(GetSpellBonusDamage(school))
		if not bonus then return nil end
		lowest = math.min(lowest or bonus, bonus)
	end
	return lowest
end

-- One school's bonus, which includes what applies to every school
local function SchoolDamage(school)
	return function()
		return Sum((GetSpellBonusDamage(school)))
	end
end

local function ManaRegen(index)
	local perSecond = Sum((select(index, GetManaRegen())))
	return perSecond and perSecond * 5
end

local function PositiveOnly(value)
	return value and value > 0 and value or nil
end

-------------------
-- Derived values --
-------------------
-- Fraction of physical damage prevented, from the game's own armor formula
local function PhysicalReduction(armor)
	return Sum(C_PaperDollInfo.GetArmorEffectiveness(math.max(armor, 0), UnitLevel("player")))
end

-- How much physical damage it takes to kill you, ignoring avoidance
local function EffectiveHealth(health, reduction)
	return health / (1 - reduction)
end

local function EnemyChance(base, sign, defense)
	local skillDifference = UnitLevel("player") * DEFENSE_PER_LEVEL - defense
	return math.min(math.max(base + sign * skillDifference * PERCENT_PER_DEFENSE, 0), 100)
end

-- A Druid's weapon damage per hit in a form, without attack power
local CAT_FORM, BEAR_FORM, DIRE_BEAR_FORM = 768, 5487, 9634
local HeldFlatDamage -- Defined below, since it reads items

local function InForm(id)
	return C_UnitAuras.GetPlayerAuraBySpellID(id) ~= nil
end

---@param speed number The form's swing speed, from SpellShapeshiftForm
---@param forms integer[]
---@param otherForms integer[] Hidden while you're in one of these
local function FormWeaponDamage(speed, forms, otherForms)
	return function(change, changes)
		local known = false
		for _, id in ipairs(forms) do
			known = known or IsPlayerSpell(id)
		end
		for _, id in ipairs(otherForms) do
			known = known and not InForm(id)
		end
		if not known then return end
		local held = GetInventoryItemLink("player", INVSLOT_MAINHAND)
		local swap = changes and changes.swap or {}
		local now = addon.Threat:PawDamage(held, speed)
		local from, to = addon.Threat:PawDamage(swap.weaponFrom, speed), addon.Threat:PawDamage(swap.weaponTo, speed)
		if not now or not from or not to then return end
		return math.max(now - from + to + HeldFlatDamage() + change("flatWeaponDamage"), 0)
	end
end

----------
-- Rows --
----------
---@class ProjectionRow
---@field group string Options group the row is listed in
---@field key string Name of the row's option. Saved, so don't rename it.
---@field label string
---@field stat Stat? Stat whose change is added to the live total
---@field now fun(): number? Live total; nil hides the row
---@field value? fun(change: fun(stat: Stat): number): number? For values that aren't a plain sum: the total after a change
---@field percent boolean?
---@field decimals integer?
---@field lowerIsBetter boolean?
---@field relative boolean? Show the change as a percentage of the current value
---@field verdict string? Short name to use in the verdict line
---@field shield boolean? Drops to 0 without a shield
---@field mana boolean? Only for characters with mana
---@field class string? Only for this class
---@field includes Stat? A broader stat that `stat` includes. The row is hidden when only that one changes, since it has its own row.
local rows = {
	{ group = "projSurvival", key = "health", label = "Health", stat = Stats.Health, now = function() return First(UnitHealthMax("player")) end },
	{ group = "projSurvival", key = "armor", label = "Armor", stat = Stats.Armor, now = Armor },
	{
		group = "projSurvival", key = "physicalReduction", label = "Physical reduction", percent = true,
		value = function(change)
			local armor = Armor()
			local reduction = armor and PhysicalReduction(armor + change(Stats.Armor))
			return reduction and reduction * 100
		end,
	},
	{
		group = "projSurvival", key = "effectiveHealth", label = "Effective health", relative = true, verdict = "effective health",
		value = function(change)
			local health, armor = First(UnitHealthMax("player")), Armor()
			if not health or not armor then return end
			local reduction = PhysicalReduction(armor + change(Stats.Armor))
			return reduction and EffectiveHealth(health + change(Stats.Health), reduction)
		end,
	},
	{ group = "projSurvival", key = "dodge", label = "Dodge", stat = Stats.Dodge, percent = true, now = function() return First(GetDodgeChance()) end },
	-- A chance of 0 means the skill isn't known, or no shield is equipped
	{ group = "projSurvival", key = "parry", label = "Parry", stat = Stats.Parry, percent = true, now = function() return PositiveOnly(First(GetParryChance())) end },
	{ group = "projSurvival", key = "block", label = "Block", stat = Stats.BlockChance, percent = true, shield = true, now = function() return PositiveOnly(First(GetBlockChance())) end },
	{
		group = "projSurvival", key = "enemyMiss", label = "Enemy miss chance", percent = true,
		value = function(change)
			local defense = Defense()
			return defense and EnemyChance(BASE_ENEMY_MISS_CHANCE, -1, defense + change(Stats.Defense))
		end,
	},
	{
		group = "projSurvival", key = "enemyCrit", label = "Enemy crit chance", percent = true, lowerIsBetter = true,
		value = function(change)
			local defense = Defense()
			return defense and EnemyChance(BASE_ENEMY_CRIT_CHANCE, 1, defense + change(Stats.Defense))
		end,
	},

	{ group = "projMelee", key = "attackPower", label = "Attack power", stat = Stats.AttackPower, verdict = "attack power", now = function() return AttackPower(UnitAttackPower) end },
	{ group = "projMelee", key = "meleeCrit", label = "Melee crit", stat = Stats.MeleeCrit, percent = true, verdict = "crit", now = function() return First(GetCritChance()) end },
	{ group = "projMelee", key = "meleeHit", label = "Melee hit", stat = Stats.MeleeHit, percent = true, now = function() return Sum(GetCombatRatingBonus(CR_HIT_MELEE), (GetHitModifier())) end },
	{ group = "projMelee", key = "meleeHaste", label = "Melee haste", stat = Stats.MeleeHaste, percent = true, now = function() return First(GetMeleeHaste()) end },

	{
		group = "projMelee", key = "catWeaponDamage", label = "Weapon damage in Cat Form", decimals = 1, class = "DRUID", verdict = "weapon damage in Cat Form",
		value = FormWeaponDamage(1, { CAT_FORM }, { BEAR_FORM, DIRE_BEAR_FORM }),
	},
	{
		group = "projMelee", key = "bearWeaponDamage", label = "Weapon damage in Bear Form", decimals = 1, class = "DRUID", verdict = "weapon damage in Bear Form",
		value = FormWeaponDamage(2.5, { BEAR_FORM, DIRE_BEAR_FORM }, { CAT_FORM }),
	},

	{ group = "projRanged", key = "rangedAttackPower", label = "Ranged attack power", stat = Stats.RangedAttackPower, verdict = "ranged attack power", now = function() return AttackPower(UnitRangedAttackPower) end },
	{ group = "projRanged", key = "rangedCrit", label = "Ranged crit", stat = Stats.RangedCrit, percent = true, verdict = "ranged crit", now = function() return First(GetRangedCritChance()) end },
	{ group = "projRanged", key = "rangedHit", label = "Ranged hit", stat = Stats.RangedHit, percent = true, now = function() return Sum(GetCombatRatingBonus(CR_HIT_RANGED), (GetRangedHitModifier())) end },
	{ group = "projRanged", key = "rangedHaste", label = "Ranged haste", stat = Stats.RangedHaste, percent = true, now = function() return First(GetRangedHaste()) end },

	{ group = "projSpell", key = "spellDamage", label = "Spell damage", stat = Stats.SpellDamage, verdict = "spell damage", now = SpellDamage },
	{ group = "projSpell", key = "arcaneDamage", label = "Arcane damage", stat = Stats.ArcaneDamage, includes = Stats.SpellDamage, verdict = "arcane damage", now = SchoolDamage(7) },
	{ group = "projSpell", key = "fireDamage", label = "Fire damage", stat = Stats.FireDamage, includes = Stats.SpellDamage, verdict = "fire damage", now = SchoolDamage(3) },
	{ group = "projSpell", key = "frostDamage", label = "Frost damage", stat = Stats.FrostDamage, includes = Stats.SpellDamage, verdict = "frost damage", now = SchoolDamage(5) },
	{ group = "projSpell", key = "holyDamage", label = "Holy damage", stat = Stats.HolyDamage, includes = Stats.SpellDamage, verdict = "holy damage", now = SchoolDamage(2) },
	{ group = "projSpell", key = "natureDamage", label = "Nature damage", stat = Stats.NatureDamage, includes = Stats.SpellDamage, verdict = "nature damage", now = SchoolDamage(4) },
	{ group = "projSpell", key = "shadowDamage", label = "Shadow damage", stat = Stats.ShadowDamage, includes = Stats.SpellDamage, verdict = "shadow damage", now = SchoolDamage(6) },
	{ group = "projSpell", key = "healing", label = "Healing", stat = Stats.HealingPower, verdict = "healing", now = function() return First(GetSpellBonusHealing()) end },
	{ group = "projSpell", key = "spellCrit", label = "Spell crit", stat = Stats.SpellCrit, percent = true, verdict = "spell crit", now = function() return First(GetSpellCritChance()) end },
	{ group = "projSpell", key = "spellHit", label = "Spell hit", stat = Stats.SpellHit, percent = true, now = function() return Sum(GetCombatRatingBonus(CR_HIT_SPELL), (GetSpellHitModifier())) end },
	{ group = "projSpell", key = "spellHaste", label = "Spell haste", stat = Stats.SpellHaste, percent = true, now = function() return First(UnitSpellHaste("player")) end },

	{
		group = "projThreat", key = "threat", label = "Threat per second", relative = true, verdict = "threat",
		stats = { Stats.AttackPower, Stats.MeleeHit, Stats.MeleeCrit, Stats.SpellHit, Stats.HolyDamage },
		value = function(change, changes)
			return addon.Threat:PerSecond(change, changes and changes.swap or {})
		end,
	},
	{ group = "projMana", key = "mana", label = "Mana", stat = Stats.Mana, now = function() return PositiveOnly(First(UnitPowerMax("player", MANA))) end },
	{ group = "projMana", key = "regenCasting", label = "Mana per 5 sec, casting", stat = Stats.ManaRegen, decimals = 1, mana = true, now = function() return ManaRegen(2) end },
	{ group = "projMana", key = "regenNotCasting", label = "Mana per 5 sec, not casting", stat = Stats.ManaRegenNotCasting, decimals = 1, mana = true, now = function() return ManaRegen(1) end },
}

-- Every Stat a row needs the change of
local neededStats = { [Stats.Armor] = true, [Stats.Health] = true, [Stats.Defense] = true }
for _, row in ipairs(rows) do
	if row.stat then
		neededStats[row.stat] = true
	end
	for _, stat in ipairs(row.stats or {}) do
		neededStats[stat] = true
	end
end

-------------
-- Options --
-------------
local groups = {
	{ key = "projSurvival", name = "Survival" },
	{ key = "projMelee", name = "Melee" },
	{ key = "projRanged", name = "Ranged" },
	{ key = "projSpell", name = "Spells" },
	{ key = "projMana", name = "Mana" },
	{ key = "projThreat", name = "Threat" },
}

-- "auto" follows the class and talents. The player can change which rows each preset shows.
local presetNames = {
	auto = "Automatic",
	tank = "Tank",
	healer = "Healer",
	physical = "Physical DPS",
	magical = "Magical DPS",
}
local presetOrder = { "auto", "tank", "healer", "physical", "magical" }

local function Set(...)
	local set = {}
	for i = 1, select("#", ...) do
		set[select(i, ...)] = true
	end
	return set
end

local meleeDamage = Set("health", "attackPower", "meleeCrit", "meleeHit", "meleeHaste", "catWeaponDamage")
local rangedDamage = Set("health", "rangedAttackPower", "rangedCrit", "rangedHit", "rangedHaste")
local presetRows = {
	tank = Set(
		"health", "armor", "physicalReduction", "effectiveHealth", "dodge", "parry", "block", "enemyMiss", "enemyCrit",
		"attackPower", "meleeHit", "bearWeaponDamage", "threat"
	),
	healer = Set("health", "healing", "spellCrit", "spellHaste", "mana", "regenCasting", "regenNotCasting"),
	magical = Set(
		"health", "spellDamage", "arcaneDamage", "fireDamage", "frostDamage", "holyDamage", "natureDamage", "shadowDamage",
		"spellCrit", "spellHit", "spellHaste", "mana", "regenCasting"
	),
}

function Projection:GetPresetName()
	return presetNames[Assay.db.profile.projPreset]
end

-- Which rows the current preset shows
---@return { [string]: boolean }
local function ShownRows(profile)
	return profile.projRows[profile.projPreset]
end

---@param dialogHidden boolean? Only for the slash command
function Projection:GetPresetOption(dialogHidden)
	return {
		type = "select",
		name = "Preset",
		desc = "Which stats to show: tank, healer, physical, magical, or auto to follow your class and talents",
		order = 3,
		dialogHidden = dialogHidden,
		values = presetNames,
		sorting = presetOrder,
		get = function() return Assay.db.profile.projPreset end,
		set = function(info, value)
			Assay.db.profile.projPreset = value
			if info.uiType == "cmd" then
				print(("Assay: now using the %s preset."):format(presetNames[value]))
			end
			Projection:UpdateMouseoverCast()
		end,
	}
end

-----------------------
-- Mouseover casting --
-----------------------
-- The game's own Mouseover Cast setting sends spells from your action bars to the unit under the mouse.
-- Assay can turn it on with the Healer preset and off with the others. The game refuses the change
-- in combat, so then it waits until combat ends.
local MOUSEOVER_CVAR = "enableMouseoverCast"
local pendingMouseover

local function MouseoverCastSupported()
	return IsMouseoverCastSupported ~= nil and IsMouseoverCastSupported() and C_CVar.GetCVar(MOUSEOVER_CVAR) ~= nil
end

function Projection:UpdateMouseoverCast()
	-- For every profile, so changing to another spec's profile can turn it off again
	local profile = Assay.db and Assay.db.profile
	if not profile or not Assay.db.global.projMouseoverHealer or not MouseoverCastSupported() then
		pendingMouseover = nil
		return
	end
	local wanted = profile.projPreset == "healer" and "1" or "0"
	local state = wanted == "1" and "on" or "off"
	if C_CVar.GetCVar(MOUSEOVER_CVAR) == wanted then
		pendingMouseover = nil
	elseif InCombatLockdown() then
		if pendingMouseover ~= wanted then
			print(("Assay: mouseover casting will turn %s when combat ends."):format(state))
		end
		pendingMouseover = wanted
	else
		pendingMouseover = nil
		C_CVar.SetCVar(MOUSEOVER_CVAR, wanted)
		print(("Assay: mouseover casting %s."):format(state))
	end
end

local mouseoverEvents = CreateFrame("Frame")
mouseoverEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
mouseoverEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
mouseoverEvents:SetScript("OnEvent", function()
	Projection:UpdateMouseoverCast()
end)

function Projection:GetOptions(get, set)
	local function disabled()
		return not Assay.db.profile.showProjection
	end
	local args = {
		showProjection = {
			type = "toggle",
			name = "Show projected stats",
			desc = "Show what your character stats would become if you equipped the item",
			order = 1,
			width = "full",
		},
		projVerdict = {
			type = "toggle",
			name = "Verdict line",
			desc = "Sum up the most important changes in one line",
			order = 2,
			width = "full",
			disabled = disabled,
		},
		preset = self:GetPresetOption(),
		resetPreset = {
			type = "execute",
			name = "Reset this preset",
			desc = "Undo your changes to the stats this preset shows",
			order = 4,
			disabled = disabled,
			func = function()
				local profile = Assay.db.profile
				local shown = ShownRows(profile)
				for key, value in pairs(Assay.db.defaults.profile.projRows[profile.projPreset]) do
					shown[key] = value
				end
			end,
		},
		presetHelp = {
			type = "description",
			name = "The choices below belong to the selected preset, and each preset keeps its own. You can also switch with /assay preset tank, healer, physical, magical or auto, for example in a macro.",
			order = 5,
		},
		projMouseoverHealer = {
			type = "toggle",
			name = "Mouseover casting with the Healer preset",
			desc = "Turn on the game's Mouseover Cast setting while the Healer preset is selected, and off with any other preset. "
				.. "Spells from your action bars then go to the unit under the mouse. The game doesn't allow the change in combat, so it waits until combat ends.",
			order = 5.5,
			width = "full",
			hidden = function() return not MouseoverCastSupported() end,
			get = function() return Assay.db.global.projMouseoverHealer end,
			set = function(_, value)
				Assay.db.global.projMouseoverHealer = value
				Projection:UpdateMouseoverCast()
			end,
		},
		projConditions = {
			type = "toggle",
			name = "Conditional effects",
			desc = "Also show the stats with each item's Use effect or proc active, against the creature types an item names, and with more pieces of its set",
			order = 6,
			width = "full",
			disabled = disabled,
		},
		projSameEnchant = {
			type = "toggle",
			name = "Assume the new item gets the same enchant",
			desc = "Leave enchants out on both items, as if you'd move your enchant to the new one. Otherwise the new item counts with its own enchant, if any, and you lose the old one's.",
			order = 7,
			width = "full",
			disabled = disabled,
		},
		projTempEnchants = {
			type = "select",
			name = "Weapon oils and stones",
			desc = "What happens to a temporary enchant, such as a wizard oil or a sharpening stone, on a weapon you'd replace",
			values = { reapply = "Assume you reapply it", lose = "Count it as lost" },
			order = 8,
			disabled = disabled,
		},
	}
	args.preset.disabled = disabled
	for i, group in ipairs(groups) do
		args[group.key] = {
			type = "group",
			name = group.name,
			inline = true,
			order = 10 + i,
			disabled = disabled,
			get = function(info) return ShownRows(Assay.db.profile)[info[#info]] end,
			set = function(info, value) ShownRows(Assay.db.profile)[info[#info]] = value end,
			args = {},
		}
	end
	for i, row in ipairs(rows) do
		args[row.group].args[row.key] = {
			type = "toggle", name = row.label, order = i,
			hidden = row.class ~= nil and row.class ~= addon.class,
		}
	end
	return {
		type = "group",
		name = "Projected stats",
		desc = "Options for the projected character stats",
		order = 3,
		get = function(info) return get(info) end,
		set = function(info, value) return set(info, value) end,
		args = args,
	}
end

local meleeClasses = { WARRIOR = true, ROGUE = true, PALADIN = true, SHAMAN = true, DRUID = true }
local spellClasses = { PALADIN = true, SHAMAN = true, DRUID = true, PRIEST = true, MAGE = true, WARLOCK = true }

---@param profile table
---@param class string
---@param isPhysical boolean The talents are for a tank or physical damage dealer
---@param isCaster boolean The talents are for a caster
---@param isTank boolean The talents are for a tank
function Projection:AddDefaults(profile, class, isPhysical, isCaster, isTank)
	profile.showProjection = true
	profile.projVerdict = true
	profile.projPreset = "auto"
	profile.projConditions = true
	profile.projSameEnchant = false
	profile.projTempEnchants = "reapply"

	local autoGroups = {
		projSurvival = true,
		projMelee = meleeClasses[class] and not isCaster,
		projRanged = class == "HUNTER",
		projSpell = spellClasses[class] and not isPhysical,
		projMana = class ~= "WARRIOR" and class ~= "ROGUE",
		projThreat = isTank,
	}
	profile.projRows = { auto = {}, tank = {}, healer = {}, physical = {}, magical = {} }
	for _, row in ipairs(rows) do
		profile.projRows.auto[row.key] = autoGroups[row.group] or false
		for preset, shown in pairs(presetRows) do
			profile.projRows[preset][row.key] = shown[row.key] or false
		end
		local damage = class == "HUNTER" and rangedDamage or meleeDamage
		profile.projRows.physical[row.key] = damage[row.key] or false
	end
end

-- Until 0.2.0 there were no presets, and whole groups were turned on or off
function Projection:MigrateOptions(profile)
	for _, row in ipairs(rows) do
		if profile[row.group] ~= nil then
			profile.projRows.auto[row.key] = profile[row.group]
		end
	end
	for _, group in ipairs(groups) do
		profile[group.key] = nil
	end
end

-------------
-- Effects --
-------------
-- Stats an item gives only in some situations, which the item's totals leave out:
-- "Use:" effects, procs, bonuses against one creature type, and set bonuses you don't have yet
local USE_PREFIX = "^" .. ITEM_SPELL_TRIGGER_ONUSE
local SET_NAME = "^" .. ITEM_SET_NAME:gsub("[()]", "%%%0"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)") .. "$"
local SET_BONUS_INACTIVE = "^" .. ITEM_SET_BONUS_GRAY:gsub("[()]", "%%%0"):gsub("%%d", "(%%d+)"):gsub("%%s", "")
local SET_BONUS_ACTIVE = "^" .. ITEM_SET_BONUS:format("")

local function StripColors(text)
	return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function AddValues(stats, values)
	for _, value in ipairs(values) do
		local group = value.statGroup
		if type(group) == "table" then
			for _, stat in ipairs(group) do
				stats[stat] = (stats[stat] or 0) + value.value
			end
		elseif group then
			stats[group] = (stats[group] or 0) + value.value
		end
	end
end

---@class ItemEffect
---@field kind "use"|"proc"|"creature"|"set"
---@field key string|integer The creature type, or the set pieces needed
---@field stats { [Stat]: number }

local effectCache = {}

---@param link string
---@return { effects: ItemEffect[], setName: string?, setCount: integer? }
local function ReadEffects(link)
	local cached = effectCache[link]
	if cached then return cached end
	local result, byKey = { effects = {} }, {}
	local data = C_TooltipInfo.GetHyperlink(link)
	for i, line in ipairs(data and data.lines or {}) do
		local text = line.leftText
		if i > 1 and text and not issecretvalue(text) then
			local plain = StripColors(text):trim()
			local setName, setCount = plain:match(SET_NAME)
			if setName then
				result.setName, result.setCount = setName, tonumber(setCount)
			end
			local values = StatLogic:GetStatGroupValues(text, link, line.leftColor or HIGHLIGHT_FONT_COLOR)
			if values.ignoreSum and #values > 0 then
				local kind, key
				local pieces = tonumber(plain:match(SET_BONUS_INACTIVE))
				if values.condition then
					kind, key = "creature", values.condition
				elseif pieces then
					kind, key = "set", pieces
				elseif plain:find(USE_PREFIX) then
					kind, key = "use", "use"
				elseif not plain:find(SET_BONUS_ACTIVE) then
					-- An active set bonus is already in your totals. Anything else is a chance to trigger.
					kind, key = "proc", "proc"
				end
				if kind then
					local effect = byKey[key]
					if not effect then
						effect = { kind = kind, key = key, stats = {} }
						byKey[key] = effect
						table.insert(result.effects, effect)
					end
					AddValues(effect.stats, values)
				end
			end
		end
	end
	effectCache[link] = result
	return result
end

-- The stats of one kind of effect on these items, or nil if they have none
---@param links string[]
---@param kind string
---@param key? string|integer
---@return { [Stat]: number }?
local function EffectStats(links, kind, key)
	local total
	for _, link in ipairs(links) do
		for _, effect in ipairs(ReadEffects(link).effects) do
			if effect.kind == kind and (key == nil or effect.key == key) then
				total = total or {}
				for stat, value in pairs(effect.stats) do
					total[stat] = (total[stat] or 0) + value
				end
			end
		end
	end
	return total
end

local function EquippedLinks()
	local links = {}
	for slot = INVSLOT_FIRST_EQUIPPED, INVSLOT_LAST_EQUIPPED do
		local link = GetInventoryItemLink("player", slot)
		if link then
			table.insert(links, link)
		end
	end
	return links
end

local function CreatureName(condition)
	local pattern = _G["TOOLTIP_ITEM_STAT_AP_VS_" .. condition .. "_INCREASE"]
	return pattern and pattern:match(" against (.-)%.?$") or condition
end

--------------------------
-- Temporary enchants   --
--------------------------
-- Oils, stones and the like. Item links leave them out, but your live totals include them.
local WEAPON_SLOTS = { INVSLOT_MAINHAND, INVSLOT_OFFHAND }

---@return { [integer]: { name: string, stats: { [Stat]: number } } } enchants By slot
local function TemporaryEnchants()
	local enchants = {}
	local info = { GetWeaponEnchantInfo() }
	for i, slot in ipairs(WEAPON_SLOTS) do
		local has, enchantID = info[(i - 1) * 4 + 1], info[(i - 1) * 4 + 4]
		local link = GetInventoryItemLink("player", slot)
		if has and not issecretvalue(has) and link then
			-- The enchant is the line that the weapon you hold has and its link doesn't
			local known = {}
			local linkData = C_TooltipInfo.GetHyperlink(link)
			for _, line in ipairs(linkData and linkData.lines or {}) do
				if line.leftText and not issecretvalue(line.leftText) then
					known[StripColors(line.leftText)] = true
				end
			end
			local candidates = {}
			local held = C_TooltipInfo.GetInventoryItem("player", slot)
			for _, line in ipairs(held and held.lines or {}) do
				local text = line.leftText
				if text and not issecretvalue(text) and not known[StripColors(text)] then
					-- "Brilliant Wizard Oil (30 min)"
					table.insert(candidates, (StripColors(text):gsub("%s*%(.-%)%s*$", "")))
				end
			end
			if enchantID and not issecretvalue(enchantID) then
				table.insert(candidates, (StatLogic:GetEnchantText(enchantID):gsub("^" .. ENCHANTED_TOOLTIP_LINE:format(""), "")))
			end
			for _, text in ipairs(candidates) do
				local stats = {}
				AddValues(stats, StatLogic:GetStatGroupValues(text, link, HIGHLIGHT_FONT_COLOR))
				if next(stats) then
					enchants[slot] = { name = text, stats = stats }
					break
				end
			end
		end
	end
	return enchants
end

-- Weapon damage that doesn't depend on speed, from the enchant and the stone on the weapon you hold
local heldFlatDamage
function HeldFlatDamage()
	if not heldFlatDamage then
		local link = GetInventoryItemLink("player", INVSLOT_MAINHAND)
		local sum = link and StatLogic:GetSum(link)
		local temporary = TemporaryEnchants()[INVSLOT_MAINHAND]
		heldFlatDamage = (sum and sum[Stats.AverageWeaponDamage] or 0)
			+ (temporary and temporary.stats[Stats.AverageWeaponDamage] or 0)
	end
	return heldFlatDamage
end

function Projection:GetHeldFlatDamage()
	return HeldFlatDamage()
end

-----------------
-- Calculation --
-----------------
local cache = {}

function Projection:ClearCache()
	heldFlatDamage = nil
	wipe(cache)
	wipe(effectCache)
end

-- Equipment, set counts and weapon enchants show up in comparisons that are already cached
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
events:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player")
events:SetScript("OnEvent", function()
	Projection:ClearCache()
end)

local function IsShield(link)
	return link and link ~= "NOITEM" and select(9, C_Item.GetItemInfo(link)) == "INVTYPE_SHIELD" or false
end

local function IsWeapon(link)
	return select(12, C_Item.GetItemInfo(link)) == Enum.ItemClass.Weapon
end

-- A stat table that adds up the given tables, each times its sign
local function Combine(...)
	local sum = StatLogic.StatTable.new()
	for i = 1, select("#", ...), 2 do
		local stats, sign = select(i, ...)
		for stat, value in pairs(stats or {}) do
			if type(value) == "number" then
				sum[stat] = (rawget(sum, stat) or 0) + value * sign
			end
		end
	end
	return sum
end

---@class Scenario
---@field label string?
---@field now { [Stat]: number }? Changes to your current totals that apply before the swap
---@field after { [Stat]: number } Changes to your current totals after the swap

-- The change in each derived stat from each item this one could replace
---@return table[]? comparisons One entry per slot the item could go in
function Projection:GetComparisons(link, statModContext)
	local global, profile = Assay.db.global, Assay.db.profile
	local ignoreEnchant = profile.projSameEnchant
	local id, itemLink, equipped1, equipped2 = StatLogic:GetDiffID(link, ignoreEnchant)
	if not id then return end

	local numLines = StatLogic:GetItemTooltipNumLines(itemLink)
	local key = statModContext:CacheKey() .. id
	local cached = cache[key]
	if cached and cached.numLines == numLines then
		return cached
	end

	local diff1, diff2 = StatLogic:GetDiff(link, ignoreEnchant, {
		sumIgnoreGems = global.sumIgnoreGems,
		sumIgnoreExtraSockets = global.sumIgnoreExtraSockets,
		auto = {
			[StatLogic.SocketColor.Red] = profile.sumGemRed,
			[StatLogic.SocketColor.Yellow] = profile.sumGemYellow,
			[StatLogic.SocketColor.Blue] = profile.sumGemBlue,
			[StatLogic.SocketColor.Meta] = profile.sumGemMeta,
			[StatLogic.SocketColor.Prismatic] = profile.sumGemPrismatic,
		},
	})
	if not diff1 then return end

	local isShield = IsShield(itemLink)
	local temporary = TemporaryEnchants()
	local function Compare(diff, sumType, ...)
		local comparison = { replaced = {}, isShield = isShield, notes = {}, sections = {} }
		for i = 1, select("#", ...) do
			local equipped = select(i, ...)
			if equipped and equipped ~= "NOITEM" then
				table.insert(comparison.replaced, equipped)
				comparison.replacesShield = comparison.replacesShield or IsShield(equipped)
			end
		end

		local function SummarizeStats(sum)
			local changes = {}
			for stat in pairs(neededStats) do
				changes[stat] = addon.summaryFunc[stat](sum, statModContext, sumType, itemLink)
			end
			-- From enchants, stones and the like. The weapon's own damage range isn't in this stat.
			changes.flatWeaponDamage = sum[Stats.AverageWeaponDamage]
			return changes
		end

		-- A weapon you replace takes its oil or stone with it
		local lost = {}
		for slot, enchant in pairs(temporary) do
			local held = GetInventoryItemLink("player", slot)
			for _, replaced in ipairs(comparison.replaced) do
				if replaced == held or replaced == StatLogic:RemoveEnchant(held) then
					if profile.projTempEnchants == "lose" or not IsWeapon(itemLink) then
						table.insert(lost, enchant.stats)
						table.insert(comparison.notes, ("Counts %s as lost"):format(enchant.name))
					else
						table.insert(comparison.notes, ("Assumes you put %s on the new weapon"):format(enchant.name))
					end
				end
			end
		end
		local base = Combine(diff, 1)
		for _, stats in ipairs(lost) do
			base = Combine(base, 1, stats, -1)
		end
		-- What the threat estimate and the form rows need to know besides stats
		local mainHand = GetInventoryItemLink("player", INVSLOT_MAINHAND)
		local swap = {
			shield = comparison.isShield or IsShield(GetInventoryItemLink("player", INVSLOT_OFFHAND)) and not comparison.replacesShield,
		}
		local isMainHand = IsWeapon(itemLink) and Set("INVTYPE_WEAPON", "INVTYPE_WEAPONMAINHAND", "INVTYPE_2HWEAPON")[select(9, C_Item.GetItemInfo(itemLink))]
		for _, replaced in ipairs(comparison.replaced) do
			if mainHand and (replaced == mainHand or replaced == StatLogic:RemoveEnchant(mainHand)) then
				swap.weaponFrom, swap.weaponTo = mainHand, isMainHand and itemLink or nil
			end
		end
		if not mainHand and isMainHand and sumType == "diff1" then
			swap.weaponTo = itemLink
		end
		local function Summarize(sum)
			local changes = SummarizeStats(sum)
			changes.swap = swap
			return changes
		end
		comparison.changes = Summarize(base)

		if not profile.projConditions then
			return comparison
		end
		local new = { itemLink }
		local function Add(label, now, after)
			table.insert(comparison.sections, { label = label, now = now and SummarizeStats(Combine(now, 1)), after = Summarize(after) })
		end

		-- Each item with its own effect active
		for _, effect in ipairs({ { "use", "With Use effects active" }, { "proc", "With procs active" } }) do
			local before, after = EffectStats(comparison.replaced, effect[1]), EffectStats(new, effect[1])
			if before or after then
				Add(effect[2], before, Combine(base, 1, after, 1))
			end
		end

		-- Against a creature type, counting what everything you wear gives against it
		local creatures, order = {}, {}
		for _, links in ipairs({ new, comparison.replaced }) do
			for _, link in ipairs(links) do
				for _, effect in ipairs(ReadEffects(link).effects) do
					if effect.kind == "creature" and not creatures[effect.key] then
						creatures[effect.key] = true
						table.insert(order, effect.key)
					end
				end
			end
		end
		table.sort(order)
		local equipped = #order > 0 and EquippedLinks()
		for _, creature in ipairs(order) do
			local worn = EffectStats(equipped, "creature", creature)
			Add("Against " .. CreatureName(creature), worn, Combine(
				base, 1, worn, 1, EffectStats(comparison.replaced, "creature", creature), -1, EffectStats(new, "creature", creature), 1
			))
		end

		-- Set bonuses this item could help complete, each with the smaller ones
		local item = ReadEffects(itemLink)
		local bonuses = {}
		for _, effect in ipairs(item.effects) do
			if effect.kind == "set" then
				table.insert(bonuses, effect)
			end
		end
		table.sort(bonuses, function(a, b) return a.key < b.key end)
		local stats = {}
		for _, bonus in ipairs(bonuses) do
			stats = Combine(stats, 1, bonus.stats, 1)
			local label = ("With %d pieces of %s"):format(bonus.key, item.setName or "the set")
			if item.setCount then
				label = label .. (" (you wear %d)"):format(item.setCount)
			end
			Add(label, nil, Combine(base, 1, stats, 1))
		end
		return comparison
	end

	local comparisons = { numLines = numLines }
	if diff2 then
		comparisons[1] = Compare(diff1, "diff1", equipped1)
		-- Two identical rings, or a two-hander that fills both slots, would only repeat the first comparison
		if equipped2 ~= equipped1 then
			comparisons[2] = Compare(diff2, "diff2", equipped2)
		end
	else
		-- A two-hander replaces both the main hand and the off hand
		comparisons[1] = Compare(diff1, "diff1", equipped1, equipped2)
	end
	cache[key] = comparisons
	return comparisons
end

-- A row's total after the given changes to your current totals
---@return number?
local function RowValue(row, changes)
	local function change(stat)
		return changes and changes[stat] or 0
	end
	if row.value then
		return row.value(change, changes)
	end
	if row.mana and not PositiveOnly(First(UnitPowerMax("player", MANA))) then return end
	local now = row.now()
	return now and math.max(now + change(row.stat), 0)
end

local function Values(row, scenario, comparison)
	local now, after = RowValue(row, scenario.now), RowValue(row, scenario.after)
	if row.shield and after and comparison.replacesShield and not comparison.isShield then
		after = 0
	end
	return now, after
end

-- Whether a scenario changes the row's stat by more or less than the broader stat it includes
local function ChangesBeyondIncluded(row, scenario)
	local function own(changes)
		return changes and changes[row.stat] - changes[row.includes] or 0
	end
	return math.abs(own(scenario.after) - own(scenario.now)) >= 0.5
end

-- Values and colors for one scenario of a comparison, leaving out everything that wouldn't visibly change.
-- With a baseline, also leaves out rows that the scenario shows the same as the baseline does.
---@param scenario Scenario
---@param baseline Scenario?
---@return table[] results
function Projection:GetResults(scenario, profile, comparison, baseline)
	local results, shown = {}, ShownRows(profile)
	for _, row in ipairs(rows) do
		if shown[row.key] and (not row.includes or ChangesBeyondIncluded(row, scenario)) then
			local now, after = Values(row, scenario, comparison)
			if now and after then
				local decimals = row.percent and 2 or row.decimals or 0
				local delta = after - now
				local visible = math.abs(delta) >= 0.5 * 10 ^ -decimals
				if row.relative then
					visible = now > 0 and math.abs(delta / now) >= 0.0005
				end
				if visible and baseline then
					local baseNow, baseAfter = Values(row, baseline, comparison)
					local precision = row.relative and 0.0005 * math.abs(now) or 0.5 * 10 ^ -decimals
					visible = not baseNow or not baseAfter
						or math.abs(now - baseNow) >= precision or math.abs(after - baseAfter) >= precision
				end
				if visible then
					local suffix = row.percent and "%" or ""
					local deltaText
					if row.relative then
						deltaText = ("%+.1f%%"):format(delta / now * 100)
					else
						deltaText = ("%+." .. decimals .. "f"):format(delta) .. suffix
					end
					table.insert(results, {
						label = row.label,
						verdict = row.verdict,
						now = ("%." .. decimals .. "f"):format(now) .. suffix,
						after = ("%." .. decimals .. "f"):format(after) .. suffix,
						delta = deltaText,
						better = (delta > 0) == not row.lowerIsBetter,
					})
				end
			end
		end
	end
	return results
end

-------------
-- Tooltip --
-------------
local function Colored(text, better)
	return (better and GREEN_FONT_COLOR_CODE or RED_FONT_COLOR_CODE) .. text .. FONT_COLOR_CODE_CLOSE
end

local function ReplacedNames(comparison)
	local names = {}
	for _, link in ipairs(comparison.replaced) do
		local name = C_Item.GetItemInfo(link)
		if name then
			table.insert(names, name)
		end
	end
	return table.concat(names, " + ")
end

---@param tooltip GameTooltip
---@param lines table? Tooltip data lines, in clients with the newer tooltip system
---@param link string
---@param statModContext StatModContext
function Projection:AddToTooltip(tooltip, lines, link, statModContext)
	local isEquipment = StatLogic:GetDiffID(link)
	local isComparison = (tooltip:GetName() or ""):find("ShoppingTooltip")
	if isEquipment and not isComparison then
		addon.Report:RecordItem(link)
	end

	local profile = Assay.db.profile
	if not profile.showProjection then return end
	-- Covers the comparison tooltips, which show what's already equipped
	if C_Item.IsEquippedItem(link) then return end
	-- Without live totals there's nothing to project from, and changes worked out now could be wrong
	if not First(GetDodgeChance()) then return end
	if not isEquipment or not addon.IsValidSlotAndType(tooltip) then return end

	local function AddLine(left, leftColor, right, rightColor)
		addon.AddLine(tooltip, lines, left, leftColor, right, rightColor)
		if not isComparison then
			addon.Report:RecordLine(left, right)
		end
	end
	local function AddResults(results)
		for _, result in ipairs(results) do
			AddLine(
				result.label, NORMAL_FONT_COLOR,
				("%s -> %s (%s)"):format(result.now, result.after, Colored(result.delta, result.better)), HIGHLIGHT_FONT_COLOR
			)
		end
	end

	local comparisons = self:GetComparisons(link, statModContext)
	if not comparisons then return end

	for _, comparison in ipairs(comparisons) do
		local main = { after = comparison.changes }
		local results = self:GetResults(main, profile, comparison)
		local sections = {}
		for _, section in ipairs(comparison.sections) do
			-- Only what the condition changes
			local sectionResults = self:GetResults(section, profile, comparison, main)
			if #sectionResults > 0 then
				table.insert(sections, { label = section.label, results = sectionResults })
			end
		end
		if #results > 0 or #sections > 0 then
			local replaced = ReplacedNames(comparison)
			addon.AddLine(tooltip, lines, " ")
			AddLine(replaced == "" and "If equipped:" or ("If equipped, replacing %s:"):format(replaced), HIGHLIGHT_FONT_COLOR)
			if profile.projVerdict then
				local verdict = {}
				for _, result in ipairs(results) do
					if result.verdict then
						table.insert(verdict, Colored(result.delta .. " " .. result.verdict, result.better))
					end
				end
				if #verdict > 0 then
					AddLine(table.concat(verdict, ", "), HIGHLIGHT_FONT_COLOR)
				end
			end
			AddResults(results)
			for _, note in ipairs(comparison.notes) do
				AddLine(note, GRAY_FONT_COLOR)
			end
			for _, section in ipairs(sections) do
				AddLine(section.label .. ":", HIGHLIGHT_FONT_COLOR)
				AddResults(section.results)
			end
		end
	end
end

----------------------
-- Conversion check --
----------------------
-- Compares the conversions Assay uses with what the client reports, to catch changes after a patch
---@return { name: string, ours: number, games: number?, matches: boolean? }[]? results nil while the game hides stats
function Projection:GetCheckResults()
	local context = StatLogic:NewStatModContext({
		profile = Assay.db:GetCurrentProfile(),
		specGroup = Assay:GetDisplayedSpecGroup(),
		level = UnitLevel("player"),
	})
	local _, agility = UnitStat("player", LE_UNIT_STAT_AGILITY)
	local _, intellect = UnitStat("player", LE_UNIT_STAT_INTELLECT)
	if not Sum(agility, intellect) then
		return
	end

	local checks = {
		{ "Health per Stamina", context("ADD_HEALTH_MOD_STA"), UnitHPPerStamina("player") },
		{ "Crit per Agility", context("ADD_MELEE_CRIT_MOD_AGI"), GetCritChanceFromStat(LE_UNIT_STAT_AGILITY, agility) * 100 / agility },
		{ "Dodge per Agility", context("ADD_DODGE_MOD_AGI"), GetDodgeChanceFromAttribute() * 100 / agility },
	}
	if spellClasses[addon.class] or addon.class == "HUNTER" then
		table.insert(checks, { "Spell crit per Intellect", context("ADD_SPELL_CRIT_MOD_INT"), GetSpellCritChanceFromStat(LE_UNIT_STAT_INTELLECT, intellect) * 100 / intellect })
	end
	for _, rating in ipairs({
		{ "Defense", CR_DEFENSE_SKILL, "ADD_DEFENSE_MOD_DEFENSE_RATING" },
		{ "Dodge", CR_DODGE, "ADD_DODGE_MOD_DODGE_RATING" },
		{ "Parry", CR_PARRY, "ADD_PARRY_MOD_PARRY_RATING" },
		{ "Block", CR_BLOCK, "ADD_BLOCK_MOD_BLOCK_RATING" },
		{ "Hit", CR_HIT_MELEE, "ADD_MELEE_HIT_MOD_MELEE_HIT_RATING" },
		{ "Crit", CR_CRIT_MELEE, "ADD_MELEE_CRIT_MOD_MELEE_CRIT_RATING" },
		{ "Haste", CR_HASTE_MELEE, "ADD_MELEE_HASTE_MOD_MELEE_HASTE_RATING" },
	}) do
		local bonus = Sum(GetCombatRatingBonusForCombatRatingValue(rating[2], 100))
		table.insert(checks, { rating[1] .. " per rating point", context(rating[3]), bonus and bonus / 100 })
	end

	local results = {}
	for _, check in ipairs(checks) do
		local result = { name = check[1], ours = check[2], games = Sum(check[3]) }
		if result.games then
			-- The tables are rounded to four decimals
			result.matches = math.abs(result.ours - result.games) <= math.max(0.0001, result.games * 0.01)
		end
		table.insert(results, result)
	end
	return results
end

function Projection:Check()
	local results = self:GetCheckResults()
	if not results then
		print("Assay: the game is hiding your stats right now. Try again out of combat.")
		return
	end
	local different = 0
	for _, result in ipairs(results) do
		if result.games then
			if not result.matches then
				different = different + 1
			end
			print(("Assay: %s: %.4f, game %.4f %s"):format(result.name, result.ours, result.games, Colored(result.matches and "OK" or "DIFFERENT", result.matches)))
		else
			print(("Assay: %s: %.4f (the game gave no value to compare)"):format(result.name, result.ours))
		end
	end
	if different == 0 then
		print("Assay: no differences found.")
	else
		print(("Assay: %d conversions differ from the game. Type /assay report to report it."):format(different))
	end
end

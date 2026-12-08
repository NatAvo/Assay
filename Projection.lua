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

----------
-- Rows --
----------
---@class ProjectionRow
---@field group string Options group the row is listed in
---@field key string Name of the row's option. Saved, so don't rename it.
---@field label string
---@field stat Stat? Stat whose change is added to the live total
---@field now fun(): number? Live total; nil hides the row
---@field project? fun(change: fun(stat: Stat): number): number?, number? For values that aren't a plain sum
---@field percent boolean?
---@field decimals integer?
---@field lowerIsBetter boolean?
---@field relative boolean? Show the change as a percentage of the current value
---@field verdict string? Short name to use in the verdict line
---@field shield boolean? Drops to 0 without a shield
---@field mana boolean? Only for characters with mana
local rows = {
	{ group = "projSurvival", key = "health", label = "Health", stat = Stats.Health, now = function() return First(UnitHealthMax("player")) end },
	{ group = "projSurvival", key = "armor", label = "Armor", stat = Stats.Armor, now = Armor },
	{
		group = "projSurvival", key = "physicalReduction", label = "Physical reduction", percent = true,
		project = function(change)
			local armor = Armor()
			if not armor then return end
			local now, after = PhysicalReduction(armor), PhysicalReduction(armor + change(Stats.Armor))
			if not now or not after then return end
			return now * 100, after * 100
		end,
	},
	{
		group = "projSurvival", key = "effectiveHealth", label = "Effective health", relative = true, verdict = "effective health",
		project = function(change)
			local health, armor = First(UnitHealthMax("player")), Armor()
			if not health or not armor then return end
			local now, after = PhysicalReduction(armor), PhysicalReduction(armor + change(Stats.Armor))
			if not now or not after then return end
			return EffectiveHealth(health, now), EffectiveHealth(health + change(Stats.Health), after)
		end,
	},
	{ group = "projSurvival", key = "dodge", label = "Dodge", stat = Stats.Dodge, percent = true, now = function() return First(GetDodgeChance()) end },
	-- A chance of 0 means the skill isn't known, or no shield is equipped
	{ group = "projSurvival", key = "parry", label = "Parry", stat = Stats.Parry, percent = true, now = function() return PositiveOnly(First(GetParryChance())) end },
	{ group = "projSurvival", key = "block", label = "Block", stat = Stats.BlockChance, percent = true, shield = true, now = function() return PositiveOnly(First(GetBlockChance())) end },
	{
		group = "projSurvival", key = "enemyMiss", label = "Enemy miss chance", percent = true,
		project = function(change)
			local defense = Defense()
			if not defense then return end
			return EnemyChance(BASE_ENEMY_MISS_CHANCE, -1, defense), EnemyChance(BASE_ENEMY_MISS_CHANCE, -1, defense + change(Stats.Defense))
		end,
	},
	{
		group = "projSurvival", key = "enemyCrit", label = "Enemy crit chance", percent = true, lowerIsBetter = true,
		project = function(change)
			local defense = Defense()
			if not defense then return end
			return EnemyChance(BASE_ENEMY_CRIT_CHANCE, 1, defense), EnemyChance(BASE_ENEMY_CRIT_CHANCE, 1, defense + change(Stats.Defense))
		end,
	},

	{ group = "projMelee", key = "attackPower", label = "Attack power", stat = Stats.AttackPower, verdict = "attack power", now = function() return AttackPower(UnitAttackPower) end },
	{ group = "projMelee", key = "meleeCrit", label = "Melee crit", stat = Stats.MeleeCrit, percent = true, verdict = "crit", now = function() return First(GetCritChance()) end },
	{ group = "projMelee", key = "meleeHit", label = "Melee hit", stat = Stats.MeleeHit, percent = true, now = function() return Sum(GetCombatRatingBonus(CR_HIT_MELEE), (GetHitModifier())) end },
	{ group = "projMelee", key = "meleeHaste", label = "Melee haste", stat = Stats.MeleeHaste, percent = true, now = function() return First(GetMeleeHaste()) end },

	{ group = "projRanged", key = "rangedAttackPower", label = "Ranged attack power", stat = Stats.RangedAttackPower, verdict = "ranged attack power", now = function() return AttackPower(UnitRangedAttackPower) end },
	{ group = "projRanged", key = "rangedCrit", label = "Ranged crit", stat = Stats.RangedCrit, percent = true, verdict = "ranged crit", now = function() return First(GetRangedCritChance()) end },
	{ group = "projRanged", key = "rangedHit", label = "Ranged hit", stat = Stats.RangedHit, percent = true, now = function() return Sum(GetCombatRatingBonus(CR_HIT_RANGED), (GetRangedHitModifier())) end },
	{ group = "projRanged", key = "rangedHaste", label = "Ranged haste", stat = Stats.RangedHaste, percent = true, now = function() return First(GetRangedHaste()) end },

	{ group = "projSpell", key = "spellDamage", label = "Spell damage", stat = Stats.SpellDamage, verdict = "spell damage", now = SpellDamage },
	{ group = "projSpell", key = "healing", label = "Healing", stat = Stats.HealingPower, verdict = "healing", now = function() return First(GetSpellBonusHealing()) end },
	{ group = "projSpell", key = "spellCrit", label = "Spell crit", stat = Stats.SpellCrit, percent = true, verdict = "spell crit", now = function() return First(GetSpellCritChance()) end },
	{ group = "projSpell", key = "spellHit", label = "Spell hit", stat = Stats.SpellHit, percent = true, now = function() return Sum(GetCombatRatingBonus(CR_HIT_SPELL), (GetSpellHitModifier())) end },
	{ group = "projSpell", key = "spellHaste", label = "Spell haste", stat = Stats.SpellHaste, percent = true, now = function() return First(UnitSpellHaste("player")) end },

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

local meleeDamage = Set("health", "attackPower", "meleeCrit", "meleeHit", "meleeHaste")
local rangedDamage = Set("health", "rangedAttackPower", "rangedCrit", "rangedHit", "rangedHaste")
local presetRows = {
	tank = Set(
		"health", "armor", "physicalReduction", "effectiveHealth", "dodge", "parry", "block", "enemyMiss", "enemyCrit",
		"attackPower", "meleeHit" -- For threat
	),
	healer = Set("health", "healing", "spellCrit", "spellHaste", "mana", "regenCasting", "regenNotCasting"),
	magical = Set("health", "spellDamage", "spellCrit", "spellHit", "spellHaste", "mana", "regenCasting"),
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
		end,
	}
end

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
		args[row.group].args[row.key] = { type = "toggle", name = row.label, order = i }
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
function Projection:AddDefaults(profile, class, isPhysical, isCaster)
	profile.showProjection = true
	profile.projVerdict = true
	profile.projPreset = "auto"

	local autoGroups = {
		projSurvival = true,
		projMelee = meleeClasses[class] and not isCaster,
		projRanged = class == "HUNTER",
		projSpell = spellClasses[class] and not isPhysical,
		projMana = class ~= "WARRIOR" and class ~= "ROGUE",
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

-----------------
-- Calculation --
-----------------
local cache = {}

function Projection:ClearCache()
	wipe(cache)
end

local function IsShield(link)
	return link and link ~= "NOITEM" and select(9, C_Item.GetItemInfo(link)) == "INVTYPE_SHIELD" or false
end

-- The change in each derived stat from each item this one could replace
---@return table[]? comparisons One entry per slot the item could go in
function Projection:GetComparisons(link, statModContext)
	local global, profile = Assay.db.global, Assay.db.profile
	local id, itemLink, equipped1, equipped2 = StatLogic:GetDiffID(link, global.sumIgnoreEnchant)
	if not id then return end

	local numLines = StatLogic:GetItemTooltipNumLines(itemLink)
	local key = statModContext:CacheKey() .. id
	local cached = cache[key]
	if cached and cached.numLines == numLines then
		return cached
	end

	local diff1, diff2 = StatLogic:GetDiff(link, global.sumIgnoreEnchant, {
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
	local function Compare(diff, sumType, ...)
		local comparison = { changes = {}, replaced = {}, isShield = isShield }
		for i = 1, select("#", ...) do
			local equipped = select(i, ...)
			if equipped and equipped ~= "NOITEM" then
				table.insert(comparison.replaced, equipped)
				comparison.replacesShield = comparison.replacesShield or IsShield(equipped)
			end
		end
		for stat in pairs(neededStats) do
			comparison.changes[stat] = addon.summaryFunc[stat](diff, statModContext, sumType, itemLink)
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

---@return number? now
---@return number? after
local function ProjectRow(row, comparison)
	local function change(stat)
		return comparison.changes[stat] or 0
	end
	if row.project then
		return row.project(change)
	end
	if row.mana and not PositiveOnly(First(UnitPowerMax("player", MANA))) then return end
	local now = row.now()
	if not now then return end
	if row.shield and comparison.replacesShield and not comparison.isShield then
		return now, 0
	end
	local after = now + change(row.stat)
	return now, math.max(after, 0)
end

-- Values and colors for one comparison, leaving out everything that wouldn't visibly change
---@return table[] results
function Projection:GetResults(comparison, profile)
	local results, shown = {}, ShownRows(profile)
	for _, row in ipairs(rows) do
		if shown[row.key] then
			local now, after = ProjectRow(row, comparison)
			if now and after then
				local decimals = row.percent and 2 or row.decimals or 0
				local delta = after - now
				local visible = math.abs(delta) >= 0.5 * 10 ^ -decimals
				if row.relative then
					visible = now > 0 and math.abs(delta / now) >= 0.0005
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

	local comparisons = self:GetComparisons(link, statModContext)
	if not comparisons then return end

	for _, comparison in ipairs(comparisons) do
		local results = self:GetResults(comparison, profile)
		if #results > 0 then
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
			for _, result in ipairs(results) do
				AddLine(
					result.label, NORMAL_FONT_COLOR,
					("%s -> %s (%s)"):format(result.now, result.after, Colored(result.delta, result.better)), HIGHLIGHT_FONT_COLOR
				)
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

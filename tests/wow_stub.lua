-- A stand-in for the parts of the Forever client (1.60.1) that Assay touches.
-- The tests set World.items, World.equipped and World.player, then read the tooltip lines back.
World = {
	items = {}, equipped = {}, errors = {}, secret = false, known = {},
	player = { class = "WARRIOR", classID = 1, race = "Human", level = 60 },
}
local SECRET = {}
local function stat(value) if World.secret then return SECRET end return value end
function issecretvalue(value) return value == SECRET end

-- Lua extras the client provides
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
table.wipe = wipe
tinsert, tremove, floor, ceil, max, min, abs = table.insert, table.remove, math.floor, math.ceil, math.max, math.min, math.abs
format, strsub, strfind, strlower, strupper, strmatch, gsub, strlen, strrep, strbyte, strchar = string.format, string.sub, string.find, string.lower, string.upper, string.match, string.gsub, string.len, string.rep, string.byte, string.char
sort, unpack = table.sort, unpack
function string.trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
strtrim = string.trim
function string.split(sep, s) local out = {} for part in (s .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do out[#out + 1] = part end return unpack(out) end
strsplit = string.split
function strjoin(sep, ...) return table.concat({ ... }, sep) end
function tContains(t, v) for _, x in pairs(t) do if x == v then return true end end return false end
-- The client's format accepts positional arguments; Lua 5.1's doesn't
local rawformat = string.format
function string.format(f, ...)
	if f:find("%%%d%$") then
		local args, order = { ... }, {}
		f = f:gsub("%%(%d)%$", function(i) order[#order + 1] = args[tonumber(i)] return "%" end)
		return rawformat(f, unpack(order))
	end
	return rawformat(f, ...)
end
format = string.format
function debugstack() return "stack line 1\nstack line 2" end
function CallErrorHandler(message) World.errors[#World.errors + 1] = message end
function geterrorhandler() return error end
function securecallfunction(f, ...) return f(...) end
function xpcall_args(f, h, ...) return f(...) end
function hooksecurefunc() end
function InCombatLockdown() return World.combat == true end
-- Console variables, as strings like the client's
World.cvars = { enableMouseoverCast = "0" }
function IsMouseoverCastSupported() return true end
C_CVar = {
	GetCVar = function(name) return World.cvars[name] end,
	SetCVar = function(name, value)
		if World.combat and name == "enableMouseoverCast" then error("blocked in combat") end
		World.cvars[name] = tostring(value)
	end,
}
function GetTime() return 0 end
function GetLocale() return "enUS" end
function GetCurrentRegion() return 1 end
function GetCurrentRegionName() return "US" end
function GetRealmName() return "Test" end
function GetBuildInfo() return "1.60.1", "71309", "", 16001 end
function GetCVarBool() return false end
bit = bit or {
	band = function(a, b) local r, p = 0, 1 while a > 0 and b > 0 do if a % 2 == 1 and b % 2 == 1 then r = r + p end a, b, p = floor(a / 2), floor(b / 2), p * 2 end return r end,
	bor = function(a, b) local r, p = 0, 1 while a > 0 or b > 0 do if a % 2 == 1 or b % 2 == 1 then r = r + p end a, b, p = floor(a / 2), floor(b / 2), p * 2 end return r end,
	lshift = function(a, n) return a * 2 ^ n end,
}

-- Frames: anything not defined is a method that does nothing
local frameMeta = {}
function frameMeta.__index(_, k)
	if type(k) ~= "string" or not k:match("^%u") then return end
	if k:match("^Create") or k:match("Texture$") and k:match("^Get") then
		return function() return setmetatable({}, frameMeta) end
	end
	return function() end
end
local function Frame(name)
	local f = setmetatable({ events = {}, scripts = {} }, frameMeta)
	f.GetName = function() return name end
	f.SetScript = function(self, k, v) self.scripts[k] = v end
	f.GetScript = function(self, k) return self.scripts[k] end
	f.HookScript = function() end
	f.RegisterEvent = function(self, e) self.events[e] = true end
	f.RegisterUnitEvent = f.RegisterEvent
	f.UnregisterEvent = function(self, e) self.events[e] = nil end
	World.frames[#World.frames + 1] = f
	if name then _G[name] = f end
	return f
end
World.frames = {}
function FireEvent(event, ...)
	for i = 1, #World.frames do
		local f = World.frames[i]
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end

local colorMeta = { GetRGB = function(c) return c.r, c.g, c.b end, GetRGBA = function(c) return c.r, c.g, c.b, 1 end, WrapTextInColorCode = function(_, t) return t end, GenerateHexColor = function() return "ffffffff" end, GenerateHexColorMarkup = function() return "<n>" end }
colorMeta.__index = colorMeta
function CreateColor(r, g, b)
	local c = { r = r, g = g, b = b }
	for k, v in pairs(colorMeta) do if type(v) == "function" then c[k] = v end end
	return c
end
for _, n in ipairs({ "GREEN", "DIM_GREEN", "RED", "DULL_RED", "GRAY", "LIGHTGRAY", "ORANGE", "NORMAL", "HIGHLIGHT" }) do _G[n .. "_FONT_COLOR"] = CreateColor(1, 1, 1) end
INCREASE_STAT_COLOR = CreateColor(0, 1, 0)
GREEN_FONT_COLOR_CODE, RED_FONT_COLOR_CODE, HIGHLIGHT_FONT_COLOR_CODE, NORMAL_FONT_COLOR_CODE, FONT_COLOR_CODE_CLOSE = "<g>", "<r>", "<w>", "<n>", "</>"

local function Tooltip(name)
	local tip, lines = Frame(name), {}
	tip.CompareHeader = false
	local function FontString(side, i)
		local fs = setmetatable({}, frameMeta)
		fs.GetText = function() return side == "Left" and lines[i] or nil end
		fs.GetTextColor = function() return 1, 1, 1 end
		return fs
	end
	for i = 1, 60 do
		_G[name .. "TextLeft" .. i] = FontString("Left", i)
		_G[name .. "TextRight" .. i] = FontString("Right", i)
	end
	tip.ClearLines = function() wipe(lines) end
	tip.SetHyperlink = function(_, link)
		wipe(lines)
		local item = World.items[link]
		if item then
			lines[1] = item.name
			for i, text in ipairs(item.lines) do lines[i + 1] = text end
		end
	end
	tip.NumLines = function() return #lines end
	return tip
end
function CreateFrame(kind, name) if kind == "GameTooltip" then return Tooltip(name) end return Frame(name) end
for _, n in ipairs({ "UIParent", "WorldFrame", "ColorPickerFrame", "GameTooltip", "DEFAULT_CHAT_FRAME", "InterfaceOptionsFrame" }) do Frame(n) end
GameTooltip.IsTooltipType = function() end
SlashCmdList, StaticPopupDialogs = {}, {}
hash_SlashCmdList = {}
UISpecialFrames = {}

C_Timer = { After = function(_, f) f() end, NewTicker = function() return { Cancel = function() end } end }
EventRegistry = { RegisterFrameEventAndCallback = function() end, RegisterFrameEventAndCallbackWithHandle = function(_, _, f) f() end, UnregisterFrameEvent = function() end }
TooltipDataProcessor = { AddTooltipPreCall = function(_, f) World.preCall = f end }
C_TooltipInfo = { GetHyperlink = function(link)
	local item = World.items[link]
	if not item then return end
	local data = { lines = { { leftText = item.name } } }
	for _, text in ipairs(item.lines) do data.lines[#data.lines + 1] = { leftText = text } end
	return data
end }
-- Weapon oils and stones: World.tempEnchants[slot] = { id = 2628, text = "Brilliant Wizard Oil (30 min)" }
World.tempEnchants = {}
function C_TooltipInfo.GetInventoryItem(_, slot)
	local data = World.equipped[slot] and C_TooltipInfo.GetHyperlink(World.equipped[slot])
	local enchant = World.tempEnchants[slot]
	if data and enchant then data.lines[#data.lines + 1] = { leftText = enchant.text } end
	return data
end
function GetWeaponEnchantInfo()
	local main, off = World.tempEnchants[16], World.tempEnchants[17]
	return main ~= nil, 1800000, 0, main and main.id, off ~= nil, 1800000, 0, off and off.id
end
TooltipUtil = { GetDisplayedItem = function(tooltip) return nil, tooltip.link end }
C_AddOns = { GetAddOnMetadata = function() return "test" end, IsAddOnLoaded = function() return false end }
C_EventUtils = { IsEventValid = function() return true end }
C_Secrets = { ShouldAurasBeSecret = function() return World.secret end, ShouldUnitStatsBeSecret = function() return World.secret end }
World.auras = {}
C_UnitAuras = { GetBuffDataByIndex = function(_, i) local ids = {} for id in pairs(World.auras) do ids[#ids + 1] = id end return ids[i] and { spellId = ids[i], name = "spell" .. ids[i], applications = 0 } end, GetDebuffDataByIndex = function() end, GetPlayerAuraBySpellID = function(id) return World.auras[id] and {} or nil end }
C_System = { GetFrameStack = function() return {} end }
C_Spell = { GetSpellName = function(id) return "spell" .. id end, GetSpellInfo = function() end, GetSpellSubtext = function() end, GetSpellDescription = function(id) return World.descriptions[id] or "" end }
-- Spellbook descriptions, as the client shows them: World.descriptions[id] = "..."
World.descriptions = {}
C_Traits = {
	GetConfigInfo = function() return { treeIDs = { 1 } } end,
	GetGroupDisplayInfoByTreeID = function() return {} end,
	GetGroupCurrencyInfo = function() return {} end,
	GetNodeInfo = function() return { activeRank = 0 } end,
}
C_SpecializationInfo = {
	GetActiveSpecGroup = function() return 1 end, GetSpecialization = function() return 1 end,
	GetCombatConfigIDForSpecGroup = function() return 1 end, GetSpecializationInfo = function() end,
	GetNumSpecializationsForClassID = function() return 3 end, GetTalentInfo = function() return { rank = 0 } end,
}
setmetatable(C_SpecializationInfo, { __index = function() end })
Spell = { CreateFromSpellID = function() return { IsSpellEmpty = function() return true end } end }
Item = { CreateFromItemLink = function(_, link) return { IsItemEmpty = function() return not World.items[link] end, IsItemDataCached = function() return true end } end }
C_Item = {
	GetItemInfo = function(link)
		local i = World.items[link]
		if i then return i.name, link, i.quality or 3, 60, i.level or 60, "", "", 1, i.slot, 1, 1, i.classID or 4, i.subclassID or 4 end
	end,
	IsEquippedItem = function(link) for _, l in pairs(World.equipped) do if l == link then return true end end return false end,
	GetItemClassInfo = function(c) return "class" .. c end,
	GetItemSubClassInfo = function(c, s) return "class" .. c .. "sub" .. s end,
	GetItemInfoInstant = function() end, GetItemSetInfo = function() end, GetItemGem = function() end,
	GetItemStats = function() return {} end,
}
setmetatable(C_Item, { __index = function() return function() end end })
Enum = setmetatable({
	PowerType = { Mana = 0 },
	TooltipDataType = { Item = 0 }, TooltipDataLineType = { EquipSlot = 8 },
	ItemClass = { Weapon = 2, Gem = 3, Armor = 4, Projectile = 6, Miscellaneous = 15 },
	ItemArmorSubclass = { Generic = 0, Cloth = 1, Leather = 2, Mail = 3, Plate = 4, Shield = 6 },
	ItemMiscellaneousSubclass = { Mount = 5 },
	ItemWeaponSubclass = { Axe1H = 0, Axe2H = 1, Bows = 2, Guns = 3, Mace1H = 4, Mace2H = 5, Polearm = 6, Sword1H = 7, Sword2H = 8, Warglaive = 9, Staff = 10, Unarmed = 13, Dagger = 15, Thrown = 16, Crossbow = 18, Wand = 19 },
}, { __index = function() return setmetatable({}, { __index = function() return 0 end }) end })

LE_UNIT_STAT_STRENGTH, LE_UNIT_STAT_AGILITY, LE_UNIT_STAT_STAMINA, LE_UNIT_STAT_INTELLECT, LE_UNIT_STAT_SPIRIT = 1, 2, 3, 4, 5
LE_EXPANSION_LEVEL_CURRENT = 0
INVSLOT_AMMO, INVSLOT_HEAD, INVSLOT_NECK, INVSLOT_SHOULDER, INVSLOT_BODY, INVSLOT_CHEST, INVSLOT_WAIST, INVSLOT_LEGS, INVSLOT_FEET, INVSLOT_WRIST, INVSLOT_HAND = 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10
INVSLOT_FINGER1, INVSLOT_FINGER2, INVSLOT_TRINKET1, INVSLOT_TRINKET2, INVSLOT_BACK, INVSLOT_MAINHAND, INVSLOT_OFFHAND, INVSLOT_RANGED, INVSLOT_TABARD = 11, 12, 13, 14, 15, 16, 17, 18, 19
INVSLOT_FIRST_EQUIPPED, INVSLOT_LAST_EQUIPPED = 1, 19
CR_DEFENSE_SKILL, CR_DODGE, CR_PARRY, CR_BLOCK, CR_HIT_MELEE, CR_HIT_RANGED, CR_HIT_SPELL, CR_CRIT_MELEE, CR_HASTE_MELEE, CR_MASTERY = 2, 3, 4, 5, 6, 7, 8, 9, 18, 26

local P = World.player
function UnitName() return "Tester" end
UnitNameUnmodified = UnitName
function UnitClass() return P.class, P.class, P.classID end
function UnitRace() return P.race, P.race, 1 end
function UnitFactionGroup() return "Alliance", "Alliance" end
function UnitLevel() return P.level end
function UnitGUID() return "Player-1" end
function GetNumClasses() return 11 end
function GetClassInfo(i) return "c" .. i, "c" .. i, i end
function GetInventoryItemLink(_, slot) return World.equipped[slot] end
function GetInventoryItemID() end
function IsPlayerSpell(id) return World.known[id] or false end
IsSpellKnown = IsPlayerSpell
C_SpellBook = { IsSpellKnown = IsPlayerSpell, IsSpellInSpellBook = IsPlayerSpell, FindSpellBookSlotForSpell = function(id) return World.known[id] end }
function FindSpellBookSlotBySpellID(id) return World.known[id] and 1 or nil end
function GetShapeshiftForm() return 0 end
function GetShapeshiftFormInfo() end
function GetShapeshiftFormID() return World.form end
time = os.time
function GetNumSpecGroups() return 1 end
function GetActiveSpecGroup() return 1 end
function UnitStat(_, i) local v = P.stats and P.stats[i] or 100 return stat(v), stat(v), 0, 0 end
function UnitHealthMax() return stat(P.health) end
function UnitPowerMax() return stat(P.mana or 0) end
function UnitArmor() return stat(P.armor), stat(P.armor), stat(P.armor), 0, 0 end
function UnitDefenseSkill() return stat(P.defense), 0 end
function UnitAttackPower() return stat(P.ap or 500), stat(P.apBuff or 0), 0 end
function UnitRangedAttackPower() return stat(P.rap or 500), 0, 0 end
function GetDodgeChance() return stat(P.dodge) end
function GetParryChance() return stat(P.parry or 0) end
function GetBlockChance() return stat(P.block or 0) end
function GetCritChance() return stat(P.crit or 10) end
function GetRangedCritChance() return stat(P.crit or 10) end
function GetSpellCritChance() return stat(P.spellCrit or 5) end
function GetHitModifier() return stat(0) end
function GetRangedHitModifier() return stat(0) end
function GetSpellHitModifier() return stat(0) end
function GetCombatRating() return stat(0) end
function GetCombatRatingBonus() return stat(0) end
function GetMeleeHaste() return stat(0) end
function GetRangedHaste() return stat(0) end
function UnitSpellHaste() return stat(0) end
-- P.schoolDamage = { [school] = what you have for that school on top of the rest }
function GetSpellBonusDamage(school) return stat((P.spellDamage or 100) + (P.schoolDamage and P.schoolDamage[school] or 0)) end
-- Main hand damage and speed: P.damage = { low, high, speed }
function UnitDamage() local d = P.damage or { 100, 200, 2.5 } return stat(d[1]), stat(d[2]), 0, 0, 0, 0, stat(1) end
function UnitAttackSpeed() return stat((P.damage or { 100, 200, 2.5 })[3]), nil end
function GetShieldBlock() return stat(P.blockValue or 0) end
function GetSpellBonusHealing() return stat(P.healing or 100) end
function GetManaRegen() return stat(10), stat(2) end
-- Not the client's exact curve, only one that rises with armor
C_PaperDollInfo = { GetArmorEffectiveness = function(armor, level) return armor / (armor + 400 + 85 * level) end }

local RATINGS = { [2] = 1, [3] = 12, [4] = 15, [5] = 5, [6] = 10, [9] = 14, [18] = 10 }
function GetCombatRatingBonusForCombatRatingValue(index, value) return value / RATINGS[index] end
function UnitHPPerStamina() return P.hpPerStamina or 15 end
function GetCritChanceFromStat(_, value) return value * 0.0005 end
function GetDodgeChanceFromAttribute() return 100 * 0.0005 end
function GetSpellCritChanceFromStat(_, value) return value * 0.000167 end

-- Shows the item in GameTooltip and returns the lines Assay added
function Hover(link)
	local item = World.items[link]
	local data = { lines = { { leftText = item.name, leftColor = HIGHLIGHT_FONT_COLOR }, { leftText = "slot", type = 8, isValidInvSlot = item.usable ~= false, isValidItemType = true } } }
	for _, text in ipairs(item.lines) do data.lines[#data.lines + 1] = { leftText = text, leftColor = HIGHLIGHT_FONT_COLOR } end
	local original = #data.lines
	local tip = GameTooltip
	tip.link = link
	tip.GetOwner = function() return UIParent end
	tip.GetAnchorType = function() return "ANCHOR_RIGHT" end
	tip.GetPrimaryTooltipInfo = function() return { tooltipData = data } end
	tip.GetPrimaryTooltipData = function() return data end
	World.errors = {}
	World.preCall(tip)
	if World.errors[1] and not World.expectErrors then error(World.errors[1], 0) end
	local out = {}
	for i = original + 1, #data.lines do
		local l = data.lines[i]
		out[#out + 1] = l.leftText .. (l.rightText and ("|" .. l.rightText) or "")
	end
	World.breakdowns = {}
	for i = 3, original do World.breakdowns[i - 2] = data.lines[i].leftText end
	return table.concat(out, "\n")
end
function ClassicExpansionAtLeast() end
function ClassicExpansionAtMost() end
function IsLoggedIn() end
EventUtil = { ContinueOnAddOnLoaded = function() end }
Settings = {
	RegisterCanvasLayoutCategory = function() return {} end, RegisterCanvasLayoutSubcategory = function() return {} end,
	RegisterAddOnCategory = function() end, GetCategory = function() end,
}
function strlenutf8(s) return #s end
function SetOverrideBindingClick() end

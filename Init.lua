-- Modified for Assay (a Forever-only fork of RatingBuster), December 2026. See git history for changes.
local _, addon = ...

--------------------
-- AceAddon Setup --
--------------------
---@class RatingBuster: AceAddon, AceConsole-3.0, AceEvent-3.0, AceBucket-3.0
Assay = LibStub("AceAddon-3.0"):NewAddon("Assay", "AceConsole-3.0", "AceEvent-3.0", "AceBucket-3.0")
Assay.title = "Assay"
Assay.version = C_AddOns.GetAddOnMetadata("Assay", "Version") or "(development)"

addon.tocversion = select(4, GetBuildInfo())
addon.class = select(2, UnitClass("player"))
addon.race = select(2, UnitRace("player"))

---@class RatingBusterLocale
---@field numberPatterns table
---@field exclusions table
---@field separators table
---@field statPatterns { [Stat]: string[] }
---@field [string] string

---@class RatingBusterDefaultLocale : RatingBusterLocale
---@field [string] string|true
-- Assay: collects what's needed to report a problem and turns it into a link to a pre-filled GitHub issue.
-- Copyright (C) 2026 NatAvo. Licensed under the GNU GPL v2, like the rest of Assay.
--
-- Addons can't use the internet or the clipboard, so the player copies the link into a browser.
-- Issues are public wherever the repository is: never add names, realms, GUIDs or full item links, which can
-- hold a crafter's GUID.
local _, addon = ...

local StatLogic = LibStub("AssayStatLogic")

local Report = {}
addon.Report = Report

local ISSUE_URL = "https://github.com/NatAvo/Assay/issues/new"
-- GitHub refuses addresses over about 8,000 characters
local MAX_URL_LENGTH = 6000
-- Up to 9 characters each once encoded, so this always fits
local MAX_DESCRIPTION_LETTERS = 500
local MAX_ERRORS = 3
local MAX_STACK_LINES = 6

local KINDS = { problem = "Problem", idea = "Suggestion" }
local KIND_ORDER = { "problem", "idea" }

-- Addons that also change item tooltips
local TOOLTIP_ADDONS = { "RatingBuster", "Pawn", "TipTac", "ElvUI", "Auctionator" }

---------------
-- Recording --
---------------
local errors = {}
local lastItem

---@param message string
---@param stack string?
function Report:RecordError(message, stack)
	if issecretvalue(message) then return end
	message = tostring(message)
	for _, err in ipairs(errors) do
		if err.message == message then
			err.count = err.count + 1
			return
		end
	end
	if #errors < MAX_ERRORS then
		table.insert(errors, { message = message, stack = stack, count = 1 })
	end
end

-- Remembers the last piece of equipment shown, and later what Assay added to its tooltip
---@param link string
function Report:RecordItem(link)
	lastItem = { link = link, output = {} }
end

---@param left string
---@param right string?
function Report:RecordLine(left, right)
	if lastItem then
		table.insert(lastItem.output, right and (left .. ": " .. right) or left)
	end
end

------------------
-- Report text  --
------------------
local function StripMarkup(text)
	return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", ""))
end

-- Only lines with a number can hold stats. That also leaves out "<Made by ...>" and "<Gift from ...>".
local function IsStatLine(text)
	return text:find("%d") and not text:find("^%s*<")
end

local function AddItem(lines, title, link)
	local name = C_Item.GetItemInfo(link)
	table.insert(lines, ("%s: %s (item %s)"):format(title, name or "?", link:match("item:(%d+)") or "?"))
	local data = C_TooltipInfo.GetHyperlink(link)
	for i, line in ipairs(data and data.lines or {}) do
		local text = line.leftText
		if i > 1 and text and not issecretvalue(text) then
			text = StripMarkup(text)
			if IsStatLine(text) then
				table.insert(lines, "  " .. text)
			end
		end
	end
end

---@return string[]
function Report:GetDetails()
	local version, build = GetBuildInfo()
	local lines = {
		("Assay %s, game %s.%s, %s"):format(Assay.version, version, build, GetLocale()),
		("Level %d %s %s"):format(UnitLevel("player"), addon.race, addon.class),
		"Preset: " .. addon.Projection:GetPresetName(),
	}

	local others = {}
	for _, name in ipairs(TOOLTIP_ADDONS) do
		if C_AddOns.IsAddOnLoaded(name) then
			table.insert(others, name)
		end
	end
	if #others > 0 then
		table.insert(lines, "Also loaded: " .. table.concat(others, ", "))
	end

	for _, err in ipairs(errors) do
		table.insert(lines, "")
		table.insert(lines, ("Error (%dx): %s"):format(err.count, err.message))
		local count = 0
		for text in (err.stack or ""):gmatch("[^\n]+") do
			count = count + 1
			if count > MAX_STACK_LINES then break end
			table.insert(lines, "  " .. text)
		end
	end

	if lastItem then
		table.insert(lines, "")
		AddItem(lines, "Last item", lastItem.link)
		local _, _, equipped1, equipped2 = StatLogic:GetDiffID(lastItem.link)
		for _, equipped in pairs({ equipped1, equipped2 }) do
			if equipped ~= "NOITEM" then
				AddItem(lines, "Equipped", equipped)
			end
		end
		table.insert(lines, #lastItem.output > 0 and "Assay showed:" or "Assay showed nothing")
		for _, text in ipairs(lastItem.output) do
			table.insert(lines, "  " .. StripMarkup(text))
		end
	end

	-- A report must still work when this is what's broken
	local ok, checks = pcall(addon.Projection.GetCheckResults, addon.Projection)
	table.insert(lines, "")
	if not ok then
		table.insert(lines, "Conversion check failed: " .. tostring(checks))
	elseif not checks then
		table.insert(lines, "Conversion check: stats are hidden")
	else
		local different = {}
		for _, check in ipairs(checks) do
			if check.matches == false then
				table.insert(different, ("  %s: %.4f, game %.4f"):format(check.name, check.ours, check.games))
			end
		end
		table.insert(lines, #different == 0 and "Conversion check: no differences" or "Conversion check, different from the game:")
		for _, text in ipairs(different) do
			table.insert(lines, text)
		end
	end
	return lines
end

----------
-- Link --
----------
local function Encode(text)
	-- Not %w, which can include accented letters in some languages
	return (text:gsub("[^A-Za-z0-9%-_.~]", function(char)
		return ("%%%02X"):format(char:byte())
	end))
end

---@param kind "problem"|"idea"
---@param description string
---@param details string[]
---@return string
function Report:GetURL(kind, description, details)
	local start = ("%s?title=%s&body="):format(ISSUE_URL, Encode(KINDS[kind] .. ": "))
	if description:trim() == "" then
		description = kind == "idea" and "(Describe your idea here.)" or "(Describe what happened and what you expected.)"
	end
	if kind == "idea" then
		return start .. Encode(description)
	end

	-- Drop whole lines from the end until the address is short enough
	local function Build(count)
		local shown = table.concat(details, "\n", 1, count)
		if count < #details then
			shown = shown .. "\n(shortened)"
		end
		return start .. Encode(("%s\n\n```\n%s\n```"):format(description, shown))
	end
	local count = #details
	local url = Build(count)
	while #url > MAX_URL_LENGTH and count > 0 do
		count = count - 1
		url = Build(count)
	end
	return url
end

------------
-- Window --
------------
local window

function Report:Open()
	if window then return end
	local AceGUI = LibStub("AceGUI-3.0")
	local details = self:GetDetails()
	local kind, description = "problem", ""

	window = AceGUI:Create("Frame")
	window:SetTitle("Assay feedback")
	window:SetStatusText("Nothing is sent until you submit the page in your browser.")
	window:SetLayout("List")
	window:SetWidth(560)
	window:SetHeight(540)
	window:SetCallback("OnClose", function(widget)
		window = nil
		AceGUI:Release(widget)
	end)

	local kindBox = AceGUI:Create("Dropdown")
	kindBox:SetLabel("What is this about?")
	kindBox:SetList(KINDS, KIND_ORDER)
	kindBox:SetValue(kind)

	local descriptionBox = AceGUI:Create("MultiLineEditBox")
	descriptionBox:SetLabel("Describe it (please leave out personal information)")
	descriptionBox:SetNumLines(5)
	descriptionBox:SetMaxLetters(MAX_DESCRIPTION_LETTERS)
	descriptionBox:DisableButton(true)
	descriptionBox:SetFullWidth(true)

	local linkBox = AceGUI:Create("EditBox")
	linkBox:SetLabel("Click the link, press Ctrl+C, and paste it into your browser (needs a GitHub account)")
	linkBox:DisableButton(true)
	linkBox:SetReadOnly(true)
	linkBox:SetFullWidth(true)

	local detailsBox = AceGUI:Create("MultiLineEditBox")
	detailsBox:SetLabel("Included with a problem report")
	detailsBox:SetNumLines(13)
	detailsBox:DisableButton(true)
	detailsBox:SetReadOnly(true)
	detailsBox:SetFullWidth(true)
	detailsBox:SetText(table.concat(details, "\n"))

	local function Update()
		linkBox:SetText(Report:GetURL(kind, description, details))
	end
	kindBox:SetCallback("OnValueChanged", function(_, _, value)
		kind = value
		Update()
	end)
	descriptionBox:SetCallback("OnTextChanged", function(_, _, text)
		description = text
		Update()
	end)
	Update()

	window:AddChildren(kindBox, descriptionBox, linkBox, detailsBox)
	descriptionBox:SetFocus()
end

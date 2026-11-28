-- Path of Building
--
-- Module: MCP Tools - Config
-- The Configuration tab: its options, configuration sets and custom modifiers.
--
local T = ...

local t_insert = table.insert

-- The same list the Configuration tab builds its controls from (require caches it).
local varList = require("Modules.ConfigOptions")

local NUMBER_TYPES = { count = true, countAllowZero = true, integer = true, float = true }

-- Display text without colour codes.
local function plain(text)
	return (StripEscapes(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- An option's label as a name: without colour codes or the trailing colon.
local function optionLabel(text)
	return (plain(text):gsub("%s*:$", ""))
end

-- Every option in the order the tab lists them, with its section and the heading above it
-- (Skill Options has one per skill, for example "Arc").
local optionIndex
local function allOptions()
	if optionIndex then
		return optionIndex
	end
	optionIndex = { }
	local section, heading
	for _, data in ipairs(varList) do
		if data.section then
			section, heading = plain(data.section), nil
		elseif data.var then
			t_insert(optionIndex, { data = data, section = section, heading = heading, label = optionLabel(data.label or data.var) })
		elseif data.label then
			heading = optionLabel(data.label)
		end
	end
	return optionIndex
end

-- The Lua type the tab's default test expects for an option.
local function valueType(data)
	if data.type == "check" then
		return "boolean"
	elseif NUMBER_TYPES[data.type] then
		return "number"
	elseif data.type == "text" then
		return "string"
	end
end

-- A list option's value as the label the window shows.
local function choiceLabel(data, val)
	for _, entry in ipairs(data.list) do
		if entry.val == val then
			return plain(entry.label)
		end
	end
	if val ~= nil then
		return tostring(val)
	end
end

-- One option of the active set as the client sees it, and whether it differs from its default.
local function describeOption(tab, set, entry)
	local data = entry.data
	local current = set.input[data.var]
	-- The default the tab compares with: Path of Building's own value when it fills one in
	local default = tab:GetDefaultState(data.var, valueType(data))
	-- The test the tab uses to highlight a changed option
	local changed = current ~= nil and current ~= tab:GetDefaultState(data.var, type(current))
	local value, automatic = current, nil
	if current == nil then
		value = default
		automatic = set.placeholder[data.var] ~= nil or nil
	end
	-- As the window does: an option this build does not use is hidden, but one that is set anyway
	-- stays visible in red, unless the option hides itself when invalid.
	local eligible = tab.varControls[data.var].eligible() and true or false
	local invalid = changed and not eligible
	local option = {
		var = data.var,
		label = entry.label,
		heading = entry.heading,
		section = entry.section,
		type = data.type,
		value = value,
		default = default,
		automatic = automatic,
		shown = eligible or (invalid and not data.hideIfInvalid) or false,
		invalid = invalid or nil,
	}
	if data.type == "list" then
		option.value = choiceLabel(data, value)
		option.default = choiceLabel(data, default)
		option.choices = { }
		for _, choice in ipairs(data.list) do
			t_insert(option.choices, plain(choice.label))
		end
	end
	return option, changed
end

-- What the window calls a set or custom modifier group without a title.
local UNTITLED = "Default"

local function setTitle(set)
	return set.title or UNTITLED
end

-- The configuration sets in the order the window lists them.
local function configSets(tab)
	local sets = { }
	for _, id in ipairs(tab.configSetOrderList) do
		t_insert(sets, { id = id, title = setTitle(tab.configSets[id]), active = id == tab.activeConfigSetId })
	end
	return T.Array(sets)
end

-- A set's custom modifier groups.
local function customModifiers(set)
	local groups = { }
	for index, block in ipairs(set.customModsList or { }) do
		t_insert(groups, { index = index, title = block.title or UNTITLED, enabled = block.enabled and true or false, text = block.text or "" })
	end
	return T.Array(groups)
end

local function matches(entry, search)
	for _, text in ipairs({ entry.label, entry.data.var, entry.section or "", entry.heading or "" }) do
		if text:lower():find(search, 1, true) then
			return true
		end
	end
	return false
end

T.Tool {
	name = "config_get",
	title = "Read the Configuration tab",
	description = "Reads the Configuration tab of the open build, in the active configuration set. Without arguments it lists the "
		.. "options that differ from their default (what the window highlights); 'search' finds options by label, var name, section "
		.. "or heading (the skill a Skill Options entry belongs to) whatever their value; 'all' pages through every option. Each "
		.. "option has its var (for config_set), label, heading, section, type, value and default (list options by the label the "
		.. "window shows, with their choices), 'automatic' when Path of Building fills the value in by itself (for example the boss "
		.. "preset's enemy stats; default is then that value), and 'shown' when the window shows it for this build. 'invalid' marks "
		.. "an option that is set although this build does not use it: the window shows it in red. Also lists the configuration "
		.. "sets and the active set's custom modifier groups.",
	readOnly = true,
	idempotent = true,
	input = {
		search = { type = "string", maxLength = 100, description = "Text to look for in option labels, var names, sections and headings." },
		all = { type = "boolean", description = "List every option, changed or not, in pages." },
		limit = T.PageArgs(50).limit,
		offset = T.PageArgs(50).offset,
	},
	run = function(args)
		local build = T.Build()
		local tab = build.configTab
		local search = args.search and args.search:lower():match("^%s*(.-)%s*$")
		if search == "" then
			search = nil
		end
		local listed = search and "matching" or args.all and "all" or "changed from default"
		local active = tab.configSets[tab.activeConfigSetId]
		local list = { }
		for _, entry in ipairs(allOptions()) do
			if not search or matches(entry, search) then
				local option, changed = describeOption(tab, active, entry)
				if search or args.all or changed then
					t_insert(list, option)
				end
			end
		end
		local page, paging = T.Page(list, args, 50)
		return {
			configSet = { id = tab.activeConfigSetId, title = setTitle(active) },
			configSets = configSets(tab),
			listed = listed,
			options = page,
			page = paging,
			customModifiers = customModifiers(active),
		}
	end,
}

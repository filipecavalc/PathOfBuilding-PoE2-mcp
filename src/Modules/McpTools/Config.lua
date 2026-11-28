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

-- Every option in the order the tab lists them, with its section.
local options
local function allOptions()
	if options then
		return options
	end
	options = { }
	local section
	for _, data in ipairs(varList) do
		if data.section then
			section = plain(data.section)
		elseif data.var then
			t_insert(options, { data = data, section = section, label = optionLabel(data.label or data.var) })
		end
	end
	return options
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

-- One option as the client sees it, and whether it differs from its default.
local function describeOption(tab, entry)
	local data = entry.data
	local set = tab.configSets[tab.activeConfigSetId]
	local current = set.input[data.var]
	-- The test the tab uses to highlight a changed option
	local changed = current ~= nil and current ~= tab:GetDefaultState(data.var, type(current))
	local value, automatic = current, nil
	if current == nil then
		value = tab:GetDefaultState(data.var, valueType(data))
		automatic = set.placeholder[data.var] ~= nil or nil
	end
	local default = tab.defaultState[data.var]
	local control = tab.varControls[data.var]
	local shown = true
	if control and control.eligible then
		shown = control.eligible() and true or false
	end
	local option = {
		var = data.var,
		label = entry.label,
		section = entry.section,
		type = data.type,
		value = value,
		default = default,
		automatic = automatic,
		shown = shown,
		invalid = changed and not shown or nil,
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

local function setTitle(set)
	return set.title or "Default"
end

-- The configuration sets in the order the window lists them.
local function configSets(tab)
	local sets = { }
	for _, id in ipairs(tab.configSetOrderList) do
		t_insert(sets, { id = id, title = setTitle(tab.configSets[id]), active = id == tab.activeConfigSetId })
	end
	return T.Array(sets)
end

-- The active set's custom modifier groups.
local function customModifiers(tab)
	local groups = { }
	for index, block in ipairs(tab.configSets[tab.activeConfigSetId].customModsList or { }) do
		t_insert(groups, { index = index, title = block.title or "Default", enabled = block.enabled and true or false, text = block.text or "" })
	end
	return T.Array(groups)
end

local function matches(entry, search)
	return entry.label:lower():find(search, 1, true) or entry.data.var:lower():find(search, 1, true)
		or (entry.section or ""):lower():find(search, 1, true)
end

T.Tool {
	name = "config_get",
	title = "Read the Configuration tab",
	description = "Reads the Configuration tab of the open build, in the active configuration set. Without arguments it lists the "
		.. "options that differ from their default (what the window highlights); 'search' finds options by label, var name or section "
		.. "whatever their value; 'all' pages through every option. Each option has its var (for config_set), label, section, type, "
		.. "value and default (list options by the label the window shows, with their choices), 'automatic' when Path of Building "
		.. "fills the value in by itself (for example the boss preset's enemy stats), and 'shown' when the window shows it for this "
		.. "build ('invalid' marks an option that is set although this build does not use it). Also lists the configuration sets "
		.. "and the active set's custom modifier groups.",
	readOnly = true,
	idempotent = true,
	input = {
		search = { type = "string", maxLength = 100, description = "Text to look for in option labels, var names and sections." },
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
		local list = { }
		for _, entry in ipairs(allOptions()) do
			local option, changed = describeOption(tab, entry)
			local include
			if search then
				include = matches(entry, search)
			else
				include = args.all or changed
			end
			if include then
				t_insert(list, option)
			end
		end
		local page, paging = T.Page(list, args, 50)
		local active = tab.configSets[tab.activeConfigSetId]
		return {
			configSet = { id = tab.activeConfigSetId, title = setTitle(active) },
			configSets = configSets(tab),
			listed = listed,
			options = page,
			page = paging,
			customModifiers = customModifiers(tab),
		}
	end,
}

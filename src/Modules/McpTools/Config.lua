-- Path of Building
--
-- Module: MCP Tools - Config
-- The Configuration tab: its options, configuration sets and custom modifiers.
--
local T = ...

local t_insert = table.insert
local t_sort = table.sort
local t_concat = table.concat
local m_floor = math.floor
local m_min = math.min
local s_format = string.format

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
			t_insert(optionIndex, { index = #optionIndex + 1, data = data, section = section, heading = heading, label = optionLabel(data.label or data.var) })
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

-- A list option's choices, as the window shows them.
local function choiceLabels(data)
	local labels = { }
	for _, choice in ipairs(data.list) do
		t_insert(labels, plain(choice.label))
	end
	return T.Array(labels)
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
		option.choices = choiceLabels(data)
	end
	return option, changed
end

-- What the window calls a set or custom modifier group without a title.
local UNTITLED = "Default"

local function setTitle(set)
	return set.title or UNTITLED
end

-- The active configuration set's id and title.
local function activeSetRef(tab)
	return { id = tab.activeConfigSetId, title = setTitle(tab.configSets[tab.activeConfigSetId]) }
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

-- Options by var name.
local optionsByVar
local function optionByVar(var)
	if not optionsByVar then
		optionsByVar = { }
		for _, entry in ipairs(allOptions()) do
			optionsByVar[entry.data.var] = entry
		end
	end
	return optionsByVar[var]
end

-- How a rejection names an option it could have meant.
local function optionRef(entry)
	return { var = entry.data.var, label = entry.label, heading = entry.heading, section = entry.section }
end

-- Up to five options whose label, var or heading has the most of the words in a name.
local function closestOptions(name)
	local words = { }
	for word in name:lower():gmatch("%w+") do
		if #word > 2 then
			t_insert(words, word)
		end
	end
	local scored = { }
	for _, entry in ipairs(allOptions()) do
		local text = (entry.label .. " " .. entry.data.var .. " " .. (entry.heading or "")):lower()
		local score = 0
		for _, word in ipairs(words) do
			if text:find(word, 1, true) then
				score = score + 1
			end
		end
		if score > 0 then
			t_insert(scored, { entry = entry, score = score })
		end
	end
	t_sort(scored, function(a, b)
		return a.score > b.score or (a.score == b.score and a.entry.index < b.entry.index)
	end)
	local closest = { }
	for i = 1, m_min(5, #scored) do
		t_insert(closest, optionRef(scored[i].entry))
	end
	return closest
end

-- The option a name gives: its var, or its label as shown (ignoring case, colour codes and the
-- trailing colon). Otherwise nil, the reason and the rejection's details.
local function findOption(name)
	local entry = optionByVar(name)
	if entry then
		return entry
	end
	local wanted = optionLabel(name):lower()
	local found = { }
	for _, option in ipairs(allOptions()) do
		if option.data.var:lower() == wanted or option.label:lower() == wanted then
			t_insert(found, option)
		end
	end
	if #found == 1 then
		return found[1]
	elseif found[1] then
		local candidates = { }
		for _, option in ipairs(found) do
			t_insert(candidates, optionRef(option))
		end
		return nil, "several options have this label; give the var of the one meant", { matches = T.Array(candidates) }
	end
	return nil, "no option has this var or label; the closest are listed", { closest = T.Array(closestOptions(name)) }
end

-- A rejection as one line of text, for a failure message.
local function rejectionText(rejection)
	local text = s_format("'%s': %s", rejection.option, rejection.reason)
	local names = { }
	for _, option in ipairs(rejection.matches or rejection.closest or { }) do
		t_insert(names, option.heading and s_format("%s (%s)", option.var, option.heading) or option.var)
	end
	if rejection.choices then
		names = rejection.choices
	end
	if names[1] then
		text = text .. " (" .. t_concat(names, ", ") .. ")"
	end
	return text
end

-- The list entry a value names: its label as shown (ignoring case), or its value.
local function findChoice(data, value)
	if type(value) == "string" then
		for index, choice in ipairs(data.list) do
			if plain(choice.label):lower() == plain(value):lower() then
				return index
			end
		end
	end
	for index, choice in ipairs(data.list) do
		if choice.val == value then
			return index
		end
	end
end

-- What a number option's box would hold for a value.
local function numberText(value)
	return value == m_floor(value) and s_format("%d", value) or tostring(value)
end

-- The Configuration tab's number boxes take at most this many characters.
local NUMBER_BOX_LIMIT = 7

-- How config_set handles each kind of option, as the window's control for it does. A control's
-- state is the checkbox's tick, the box's text or the list entry's index.
--   problem(data, value): why the control would not take the value, or nil
--   state(data, value): the control's state for a value
--   default(data): the control's state at the tab's default
--   holds(control, set, data, state): whether the option already is at that state
--   set(control, data, state): put the control in that state as a click or typing does
local CONTROL_KINDS = {
	check = {
		problem = function(data, value)
			if type(value) ~= "boolean" then
				return "needs true or false"
			end
		end,
		state = function(data, value)
			return value
		end,
		default = function(data)
			return data.defaultState or false
		end,
		holds = function(control, set, data, state)
			return (set.input[data.var] or false) == state
		end,
		set = function(control, data, state)
			control.state = state
			control.changeFunc(state)
		end,
	},
	number = {
		problem = function(data, value)
			if type(value) ~= "number" then
				return "needs a number"
			end
			if data.type ~= "float" and value ~= m_floor(value) then
				return "needs a whole number"
			end
			-- The box for these takes no minus sign
			if (data.type == "count" or data.type == "float") and value < 0 then
				return "cannot be negative"
			end
			local text = numberText(value)
			if #text > NUMBER_BOX_LIMIT or text:find("e", 1, true) then
				return s_format("does not fit the box, which takes %d characters", NUMBER_BOX_LIMIT)
			end
		end,
		state = function(data, value)
			return numberText(value)
		end,
		-- An empty box lets a value Path of Building fills in by itself come back.
		default = function(data)
			return data.defaultState and numberText(data.defaultState) or ""
		end,
		-- The value an empty box shows is the automatic one, so typing that in changes nothing.
		holds = function(control, set, data, state)
			local input = set.input[data.var]
			if state == "" then
				return input == nil
			end
			if input == nil then
				input = set.placeholder[data.var]
			end
			return input == tonumber(state)
		end,
		set = function(control, data, state)
			control:SetText(state, true)
		end,
	},
	list = {
		problem = function(data, value)
			if not findChoice(data, value) then
				return "is not one of the choices", { choices = choiceLabels(data) }
			end
		end,
		state = findChoice,
		default = function(data)
			return data.defaultIndex or 1
		end,
		-- Picking the entry already selected does nothing in the window.
		holds = function(control, set, data, state)
			return control.selIndex == state
		end,
		set = function(control, data, state)
			control.selIndex = state
			control.selFunc(state, data.list[state])
		end,
	},
}

local function controlKind(data)
	return CONTROL_KINDS[NUMBER_TYPES[data.type] and "number" or data.type]
end

-- Measured: the result for 100 changed options is about 25 KB, for 200 about 47 KB, near the
-- size limit, which would only be found once the options had changed.
local MAX_OPTIONS_PER_CALL = 100

T.Tool {
	name = "config_set",
	title = "Change Configuration options",
	description = s_format("Changes Configuration options of the open build, in the active configuration set, as the controls "
		.. "in the Configuration tab do, or puts them back to their default ('reset'; a number box is emptied, so a value Path "
		.. "of Building fills in by itself comes back). Name each option by its var (from config_get) or its label as shown. "
		.. "Values: true or false for checks; numbers as the box takes them (whole numbers except float options; count and "
		.. "float options cannot be negative; at most %d characters); list options by the label shown or by value. Options are "
		.. "applied in the order the tab lists them, at most %d per call. Each value the window would not take is rejected "
		.. "with the reason (and the choices, or the options a name could mean) while the others still apply; the call fails "
		.. "when something was rejected and nothing changed. Options that already have the value, an automatic one "
		.. "included, are listed as unchanged and leave the build as it was. The result lists each changed option as "
		.. "config_get does, with its previous value, and the side bar stats that moved.", NUMBER_BOX_LIMIT, MAX_OPTIONS_PER_CALL),
	destructive = true,
	modifies = true,
	input = {
		options = { type = "object", additionalProperties = { type = { "boolean", "number", "string" } },
			description = "Options to change: var name (from config_get) or label as shown, to the new value." },
		reset = { type = "array", items = { type = "string" }, description = "Options to put back to their default, by var or label." },
	},
	run = function(args, ctx)
		local build = T.Build()
		local tab = build.configTab
		local active = tab.configSets[tab.activeConfigSetId]
		local given = { }
		for name, value in pairs(args.options or { }) do
			t_insert(given, { name = name, value = value })
		end
		t_sort(given, function(a, b)
			return a.name < b.name
		end)
		for _, name in ipairs(args.reset or { }) do
			t_insert(given, { name = name, reset = true })
		end
		if not given[1] then
			T.Fail("Give the options to change, or to reset; config_get lists them.")
		elseif #given > MAX_OPTIONS_PER_CALL then
			T.Fail("Change at most %d options in one call (%d were given); split them over several calls.", MAX_OPTIONS_PER_CALL, #given)
		end
		local requests, rejected, nameFor = { }, { }, { }
		for _, item in ipairs(given) do
			local entry, reason, details = findOption(item.name)
			if entry then
				if nameFor[entry] then
					reason, details = s_format("is the same option as '%s'", nameFor[entry]), nil
				elseif not item.reset then
					reason, details = controlKind(entry.data).problem(entry.data, item.value)
				end
			end
			if reason then
				local rejection = details or { }
				rejection.option, rejection.reason = item.name, reason
				t_insert(rejected, rejection)
			else
				nameFor[entry] = item.name
				local kind = controlKind(entry.data)
				local state
				if item.reset then
					state = kind.default(entry.data)
				else
					state = kind.state(entry.data, item.value)
				end
				t_insert(requests, { entry = entry, kind = kind, state = state })
			end
		end
		-- Top to bottom, as the tab lists them: an option others depend on comes first.
		t_sort(requests, function(a, b)
			return a.entry.index < b.entry.index
		end)
		local changed, unchanged = { }, { }
		for _, request in ipairs(requests) do
			local data = request.entry.data
			local control = tab.varControls[data.var]
			if request.kind.holds(control, active, data, request.state) then
				t_insert(unchanged, data.var)
			else
				local before = describeOption(tab, active, request.entry)
				request.kind.set(control, data, request.state)
				ctx:Changed()
				t_insert(changed, { entry = request.entry, previous = before.value })
			end
		end
		if not changed[1] and rejected[1] then
			local lines = { }
			for _, rejection in ipairs(rejected) do
				t_insert(lines, rejectionText(rejection))
			end
			local already = unchanged[1] and s_format(" Already so: %s.", t_concat(unchanged, ", ")) or ""
			T.Fail("Nothing was changed.%s %s", already, t_concat(lines, "; "))
		end
		build:ProcessBuildFlag()
		local result = { configSet = activeSetRef(tab), changed = T.Array(), unchanged = T.Array(unchanged), rejected = T.Array(rejected) }
		local unused = { }
		for _, change in ipairs(changed) do
			local option = describeOption(tab, active, change.entry)
			option.previous = change.previous
			t_insert(result.changed, option)
			if option.invalid then
				t_insert(unused, option.var)
			end
		end
		if unused[1] then
			result.note = s_format("This build does not use %s: the window shows such an option in red, or hides it.", t_concat(unused, ", "))
		end
		return result
	end,
}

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
			configSet = activeSetRef(tab),
			configSets = configSets(tab),
			listed = listed,
			options = page,
			page = paging,
			customModifiers = customModifiers(active),
		}
	end,
}

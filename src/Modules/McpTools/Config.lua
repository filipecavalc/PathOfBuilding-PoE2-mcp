-- Path of Building
--
-- Module: MCP Tools - Config
-- The Configuration tab: its options, configuration sets and custom modifiers.
--
local T = ...

local t_insert = table.insert
local t_sort = table.sort
local t_remove = table.remove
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

local function activeSet(tab)
	return tab.configSets[tab.activeConfigSetId]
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

-- The lines of a custom modifier group's text that Path of Building does not recognise, by the
-- tab's own rule: after colour codes and spaces are stripped, parseMod gives mods and nothing extra.
local function unrecognisedLines(text)
	local lines = { }
	for line in (text or ""):gmatch("([^\n]*)\n?") do
		local stripped = StripEscapes(line):match("^%s*(.-)%s*$")
		if stripped ~= "" then
			local mods, extra = modLib.parseMod(stripped)
			if not mods or extra then
				t_insert(lines, stripped)
			end
		end
	end
	return lines
end

-- A set's custom modifier groups, with the lines Path of Building does not recognise when asked.
local function customModifiers(set, withUnrecognised)
	local groups = { }
	for index, block in ipairs(set.customModsList or { }) do
		local group = { index = index, title = block.title or UNTITLED, enabled = block.enabled and true or false, text = block.text or "" }
		if withUnrecognised then
			local lines = unrecognisedLines(block.text)
			group.unrecognised = lines[1] and T.Array(lines) or nil
		end
		t_insert(groups, group)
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
	local closest = closestOptions(name)
	if not closest[1] then
		return nil, "no option has this var or label, nor one close to it; config_get's search finds options by any word"
	end
	return nil, "no option has this var or label; the closest are listed", { closest = T.Array(closest) }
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
--   input(data, state): the value the control's change writes into the set's input for that state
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
		input = function(data, state)
			return state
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
		-- An empty box holds the automatic value, or else the tab's default (which saving drops
		-- anyway), so typing that in changes nothing.
		holds = function(control, set, data, state)
			local input = set.input[data.var]
			if state == "" then
				return input == nil
			end
			if input == nil then
				input = set.placeholder[data.var]
			end
			if input == nil then
				input = data.defaultState or 0
			end
			return input == tonumber(state)
		end,
		set = function(control, data, state)
			control:SetText(state, true)
		end,
		input = function(data, state)
			return tonumber(state)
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
		input = function(data, state)
			return data.list[state].val
		end,
	},
}

local function controlKind(data)
	return CONTROL_KINDS[NUMBER_TYPES[data.type] and "number" or data.type]
end

local function titleOf(tab, id)
	return setTitle(tab.configSets[id])
end

-- The configuration set a client names, by id or by title (ignoring case, colour codes and spaces
-- at either end), or fail saying which to give.
local function findSet(tab, target)
	return T.FindSetId(tab.configSetOrderList, function(id)
		return titleOf(tab, id)
	end, target, "configuration set")
end

-- The set a request names, or the active one when it names none and that is allowed.
local function targetSet(tab, request, verb, activeByDefault)
	if request.target ~= nil then
		return findSet(tab, request.target)
	elseif activeByDefault then
		return tab.activeConfigSetId
	end
	T.Fail("Say which set to %s ('target': its id or title).", verb)
end

-- Check a configuration set request, before anything changes. Returns its plan: the custom modifier
-- groups of the set it will leave active, and run(), which acts as the set selector and the Manage
-- dialog do and returns what was done, or nil when nothing changed.
local function planSetAction(tab, request)
	local service = new("ConfigSetService"):ConfigSetService(tab)
	local activeGroups = activeSet(tab).customModsList
	if request.action == "new" then
		local name = T.CheckSetTitle(request.name)
		-- A new set starts with one empty group (ConfigTab:CreateConfigSet).
		return { groups = { { title = UNTITLED, text = "" } }, run = function()
			service:NewConfigSet(name)
			return s_format("Created '%s' (id %d); it is now the active set.", name, tab.activeConfigSetId)
		end }
	elseif request.action == "copy" then
		local id = targetSet(tab, request, "copy", true)
		local source = titleOf(tab, id)
		local name = T.CopyTitle(source, request.name)
		return { groups = tab.configSets[id].customModsList, run = function()
			service:CopyConfigSet(id, name)
			return s_format("Copied '%s' to '%s' (id %d); the copy is now the active set.", source, name, tab.activeConfigSetId)
		end }
	elseif request.action == "rename" then
		local id = targetSet(tab, request, "rename", true)
		local old = titleOf(tab, id)
		local name = T.CheckSetTitle(request.name)
		return { groups = activeGroups, run = function()
			if tab.configSets[id].title == name then
				return nil
			end
			service:RenameConfigSet(id, name)
			return s_format("Renamed '%s' to '%s'.", old, name)
		end }
	elseif request.action == "delete" then
		local id = targetSet(tab, request, "delete")
		local title = titleOf(tab, id)
		if #tab.configSetOrderList == 1 then
			T.Fail("'%s' is the last configuration set and a build always keeps one; create or copy another set first.", title)
		end
		local orderIndex, nextActive = T.AfterDelete(tab.configSetOrderList, id, tab.activeConfigSetId)
		return { groups = tab.configSets[nextActive].customModsList, run = function()
			service:DeleteConfigSet(id, orderIndex)
			return s_format("Deleted '%s'; '%s' is the active set.", title, titleOf(tab, tab.activeConfigSetId))
		end }
	elseif request.action == "switch" then
		local id = targetSet(tab, request, "switch to")
		return { groups = tab.configSets[id].customModsList, run = function()
			if id == tab.activeConfigSetId then
				return nil
			end
			tab:SetActiveConfigSet(id)
			tab:AddUndoState()
			return s_format("'%s' is now the active set.", titleOf(tab, id))
		end }
	end
end

-- Measured on real builds: their custom modifiers come to at most about 150 bytes of text. A set's
-- groups may take this much of a result as config_get and config_set list them (titles, text and
-- unrecognised lines, as encoded). config_get's 200-option page and config_set's result for 100
-- options carry them: with 10000 bytes of text they measured about 45.5 KB and 36 KB, too near the
-- 48 KB limit; with 5000, about 40 KB and 31 KB.
local MODIFIER_GROUPS_LIMIT = 5000

-- The group a request names in a list of groups: by position, or by title (ignoring case, colour
-- codes and spaces at either end). Fails saying which to give.
local function findGroup(groups, ref, where)
	if ref == nil then
		T.Fail("%s: say which group ('group': its position or title).", where)
	end
	local entries = { }
	for index, group in ipairs(groups) do
		t_insert(entries, { key = index, label = group.title })
	end
	return T.FindEntry(entries, ref, "custom modifier group", "position", where .. ": ")
end

-- Text as a group's text box takes it: no control characters but tabs and line breaks. Also says
-- whether characters were stripped.
local function boxText(text)
	local cleaned, count = text:gsub("\r\n", "\n"):gsub("[^%C\t\n]", "")
	return cleaned, count > 0
end

-- A title as a group's title box takes it: no control characters.
local function boxTitle(title)
	local cleaned, count = title:gsub("%c", "")
	return cleaned, count > 0
end

-- A group's text with lines added, as config_set appends them: on a new line.
local function appendedText(old, text)
	if text == "" then
		return old
	end
	return old .. ((old ~= "" and not old:match("\n$")) and "\n" or "") .. text
end

-- Tick or untick a group's checkbox as a click does; returns whether it changed.
local function tickEnabled(controls, state)
	if controls.enableCheck.state == state then
		return false
	end
	controls.enableCheck.state = state
	controls.enableCheck.changeFunc(state)
	return true
end

-- How config_set changes custom modifier groups. Each action says what it needs, how it changes a
-- planned copy of the groups (so that every change is checked before anything changes), and how it
-- makes the change with the group's own controls (or the Add Mod Group button). apply returns
-- whether anything changed.
local MODIFIER_ACTIONS = {
	add = {
		plan = function(groups, step)
			-- The button's own title for a new group
			t_insert(groups, { title = step.title or "Group " .. (#groups + 1), enabled = true, text = step.text or "" })
		end,
		apply = function(tab, step)
			tab.controls.customModsAddBlock.onClick()
			local controls = tab.customModsBlockControls[#tab.customModsBlockControls].controls
			if step.title and step.title ~= controls.titleEdit.buf then
				controls.titleEdit:SetText(step.title, true)
			end
			if step.text and step.text ~= "" then
				controls.textEdit:SetText(step.text, true)
			end
			return true
		end,
	},
	append = {
		needsText = true,
		plan = function(groups, step)
			groups[step.index].text = appendedText(groups[step.index].text, step.text)
		end,
		apply = function(tab, step, controls)
			local text = appendedText(controls.textEdit.buf, step.text)
			if text == controls.textEdit.buf then
				return false
			end
			controls.textEdit:SetText(text, true)
			return true
		end,
	},
	replace = {
		needsText = true,
		plan = function(groups, step)
			groups[step.index].text = step.text
		end,
		apply = function(tab, step, controls)
			if controls.textEdit.buf == step.text then
				return false
			end
			controls.textEdit:SetText(step.text, true)
			return true
		end,
	},
	enable = {
		plan = function(groups, step)
			groups[step.index].enabled = true
		end,
		apply = function(tab, step, controls)
			return tickEnabled(controls, true)
		end,
	},
	disable = {
		plan = function(groups, step)
			groups[step.index].enabled = false
		end,
		apply = function(tab, step, controls)
			return tickEnabled(controls, false)
		end,
	},
	rename = {
		needsTitle = true,
		plan = function(groups, step)
			groups[step.index].title = step.title
		end,
		apply = function(tab, step, controls)
			if controls.titleEdit.buf == step.title then
				return false
			end
			controls.titleEdit:SetText(step.title, true)
			return true
		end,
	},
	delete = {
		plan = function(groups, step)
			t_remove(groups, step.index)
			-- The delete button leaves an empty group behind the last one.
			if not groups[1] then
				t_insert(groups, { title = UNTITLED, enabled = true, text = "" })
			end
		end,
		apply = function(tab, step, controls)
			controls.deleteBtn.onClick()
			return true
		end,
	},
}

-- The groups as a result lists them, from a planned copy.
local function plannedGroupsSize(groups)
	return T.EncodedSize(customModifiers({ customModsList = groups }, true))
end

-- Check custom modifier requests against a set's groups as they would become, one after another,
-- so that a wrong one is refused before anything changes. Returns the steps, each with the
-- position of its group, and whether characters the boxes do not take were stripped.
local function planModifiers(blocks, requests)
	local groups = { }
	for _, block in ipairs(blocks) do
		t_insert(groups, { title = block.title or UNTITLED, enabled = block.enabled ~= false, text = block.text or "" })
	end
	local size = plannedGroupsSize(groups)
	local steps, stripped = { }, false
	for n, request in ipairs(requests) do
		local where = s_format("modifiers[%d] (%s)", n - 1, request.action)
		local action = MODIFIER_ACTIONS[request.action]
		local step = { action = action }
		if request.text then
			local any
			step.text, any = boxText(request.text)
			stripped = stripped or any
		end
		if request.title then
			local any
			step.title, any = boxTitle(request.title)
			stripped = stripped or any
		end
		if action.needsText and not step.text then
			T.Fail("%s: give the 'text'.", where)
		elseif action.needsTitle and not step.title then
			T.Fail("%s: give the new 'title'.", where)
		end
		if request.action ~= "add" then
			step.index = findGroup(groups, request.group, where)
		end
		action.plan(groups, step)
		-- Only growth is refused, so a build already past the limit can always shrink.
		local newSize = plannedGroupsSize(groups)
		if newSize > MODIFIER_GROUPS_LIMIT and newSize > size then
			T.Fail("%s: the set's custom modifier groups would take %d bytes of the result; at most %d fit. Shorten or delete groups.",
				where, newSize, MODIFIER_GROUPS_LIMIT)
		end
		size = newSize
		t_insert(steps, step)
	end
	return steps, stripped
end

-- Make one planned change; returns whether anything changed.
local function applyModifier(tab, step)
	local block = step.index and tab.customModsBlockControls[step.index]
	return step.action.apply(tab, step, block and block.controls)
end

-- Measured: the result for 100 changed options is about 25 KB, for 200 about 47 KB, near the
-- size limit, which would only be found once the options had changed. The list of sets adds about
-- 50 bytes per set (real builds had up to 6).
local MAX_OPTIONS_PER_CALL = 100

-- Check the options a call gives ({ name, value } or { name, reset = true }) as the window's controls take
-- values. Returns the requests for those the controls take, as the tab lists them top to bottom (an option
-- others depend on comes first), and the rejections of the others, each with the reason.
local function optionRequests(given)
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
	t_sort(requests, function(a, b)
		return a.entry.index < b.entry.index
	end)
	return requests, rejected
end

-- The rejections as one line of text each, for a failure message.
local function rejectionLines(rejected)
	local lines = { }
	for _, rejection in ipairs(rejected) do
		t_insert(lines, rejectionText(rejection))
	end
	return lines
end

-- The options a call gives, by name in order.
local function givenOptions(options)
	local given = { }
	for name, value in pairs(options or { }) do
		t_insert(given, { name = name, value = value })
	end
	t_sort(given, function(a, b)
		return a.name < b.name
	end)
	return given
end

-- How config_set's 'options' and simulate's 'config' name the options and their values.
local OPTIONS_INPUT_DESCRIPTION = "var name (from config_get) or label as shown, to the new value"

T.Tool {
	name = "config_set",
	title = "Change Configuration options and sets",
	description = s_format("Configuration sets: 'set' switches the active set, creates one, copies one with its options (both "
		.. "make the new set active), renames or deletes one (never the last), as the set selector and the Manage dialog do; "
		.. "name a set by id or title, and give the id when two share a title. Titles are not blank and at most %d bytes. The set "
		.. "action runs first, so options given with it apply to the set it leaves active; when it is refused, nothing changes. "
		.. "The result lists every set with its id, title and whether it is active. "
		.. "Custom modifiers: 'modifiers' adds a group (as Add Mod Group does), appends lines to or replaces a group's text, "
		.. "enables or disables, renames or deletes a group, with the group's own controls, one change after another; name a "
		.. "group by position or title, and give the position when two share a title. A set's groups may take at most %d "
		.. "bytes of the result (titles, text and unrecognised lines), and a change past that is refused unless it shrinks "
		.. "them. Every change is checked first: a wrong group or a missing text refuses the whole call, before anything "
		.. "changes. When the call changes sets or groups, the result lists the active set's groups, each with the lines Path of Building does not recognise "
		.. "('unrecognised'; the window shows them in another colour, and they count for nothing). "
		.. "Options: changes Configuration options of the open build, in the active configuration set, as the controls "
		.. "in the Configuration tab do, or puts them back to their default ('reset'; a number box is emptied, so a value Path "
		.. "of Building fills in by itself comes back). Name each option by its var (from config_get) or its label as shown. "
		.. "Values: true or false for checks; numbers as the box takes them (whole numbers except float options; count and "
		.. "float options cannot be negative; at most %d characters); list options by the label shown or by value. Options are "
		.. "applied in the order the tab lists them, at most %d per call. Each value the window would not take is rejected "
		.. "with the reason (and the choices, or the options a name could mean) while the others still apply; the call fails "
		.. "when something was rejected and nothing changed. Options that already have the value, an automatic one "
		.. "included, are listed as unchanged and leave the build as it was. The result lists each changed option as "
		.. "config_get does, with its previous value, and the side bar stats that moved.", T.SET_TITLE_LIMIT, MODIFIER_GROUPS_LIMIT,
		NUMBER_BOX_LIMIT, MAX_OPTIONS_PER_CALL),
	destructive = true,
	modifies = true,
	input = {
		options = { type = "object", additionalProperties = { type = { "boolean", "number", "string" } },
			description = "Options to change: " .. OPTIONS_INPUT_DESCRIPTION .. "." },
		reset = { type = "array", items = { type = "string" }, description = "Options to put back to their default, by var or label." },
		set = {
			type = "object",
			description = "A configuration set action, run before the options so they apply to the set it leaves active.",
			properties = {
				action = { type = "string", enum = { "switch", "new", "copy", "rename", "delete" }, description = "What to do." },
				target = { type = { "integer", "string" }, description = "The set to act on, by id or title (config_get lists them)." },
				name = { type = "string", description = "The title for a new, copied or renamed set." },
			},
			required = { "action" },
			additionalProperties = false,
		},
		modifiers = {
			type = "array",
			maxItems = 20,
			description = "Changes to the active set's custom modifier groups, made one after another after the set action.",
			items = {
				type = "object",
				properties = {
					action = { type = "string", enum = { "add", "append", "replace", "enable", "disable", "rename", "delete" }, description = "What to do." },
					group = { type = { "integer", "string" }, description = "The group, by position (as config_get lists them) or title; not for add." },
					title = { type = "string", maxLength = 200, description = "The title for add or rename." },
					text = { type = "string", maxLength = MODIFIER_GROUPS_LIMIT, description = "Modifier lines for add, append or replace, one per line." },
				},
				required = { "action" },
				additionalProperties = false,
			},
		},
	},
	run = function(args, ctx)
		local build = T.Build()
		local tab = build.configTab
		local given = givenOptions(args.options)
		for _, name in ipairs(args.reset or { }) do
			t_insert(given, { name = name, reset = true })
		end
		local modifierRequests = args.modifiers or { }
		if not given[1] and not args.set and not modifierRequests[1] then
			T.Fail("Give the options to change or to reset, a set action or custom modifier changes; config_get lists them.")
		elseif #given > MAX_OPTIONS_PER_CALL then
			T.Fail("Change at most %d options in one call (%d were given); split them over several calls.", MAX_OPTIONS_PER_CALL, #given)
		end
		local requests, rejected = optionRequests(given)
		-- Everything is checked before anything changes: the options above, the set action, then the
		-- custom modifier changes against the groups of the set it leaves active. The set action runs
		-- first, so the options and modifier changes apply to that set.
		local setPlan = args.set and planSetAction(tab, args.set)
		local groups = setPlan and setPlan.groups or activeSet(tab).customModsList
		local modifierSteps, strippedCharacters = planModifiers(groups, modifierRequests)
		local setChange = setPlan and setPlan.run()
		if setChange then
			ctx:Changed()
		end
		local modifiersChanged = false
		for _, step in ipairs(modifierSteps) do
			if applyModifier(tab, step) then
				modifiersChanged = true
				ctx:Changed()
			end
		end
		local active = activeSet(tab)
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
		if not changed[1] and not setChange and not modifiersChanged and rejected[1] then
			local lines = rejectionLines(rejected)
			local already = unchanged[1] and s_format(" Already so: %s.", t_concat(unchanged, ", ")) or ""
			T.Fail("Nothing was changed.%s %s", already, t_concat(lines, "; "))
		end
		build:ProcessBuildFlag()
		local result = { configSet = activeSetRef(tab), configSets = configSets(tab), setChange = setChange or nil,
			changed = T.Array(), unchanged = T.Array(unchanged), rejected = T.Array(rejected) }
		if args.set or modifierRequests[1] then
			result.customModifiers = customModifiers(active, true)
		end
		local notes = { }
		if strippedCharacters then
			t_insert(notes, "Control characters the group boxes do not take were removed from the modifier text or title.")
		end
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
			t_insert(notes, s_format("This build does not use %s: the window shows such an option in red, or hides it.", t_concat(unused, ", ")))
		end
		result.note = notes[1] and t_concat(notes, " ") or nil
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

------------------------------------------------------------------------------
-- simulate
------------------------------------------------------------------------------

-- simulate's argument for the Configuration tab, as config_set's 'options' takes it.
T.SIMULATE_CONFIG_INPUT = {
	config = { type = "object", additionalProperties = { type = { "boolean", "number", "string" } },
		description = "Configuration options for this calculation only, in the active configuration set: " .. OPTIONS_INPUT_DESCRIPTION
			.. ", as config_set's 'options' takes them; put back afterwards." },
}

--- simulate's Configuration options: checked as config_set checks them, a value the window would not take
--- refusing the call; set in the active configuration set only while fn works the change out, as the
--- Configuration tab's tooltip works an option out, and put back. Returns simulated (each option as
--- config_get lists it, with the value it has now as 'previous'; nil without options), notes, and
--- withOptions(fn), which runs fn with the options set (fn alone without options).
function T.SimulateConfig(build, options)
	local tab = build.configTab
	local set = activeSet(tab)
	local given = givenOptions(options)
	if #given > MAX_OPTIONS_PER_CALL then
		T.Fail("config: give at most %d options in one call (%d were given); split them over several calls.", MAX_OPTIONS_PER_CALL, #given)
	end
	local requests, rejected = optionRequests(given)
	if rejected[1] then
		T.Fail("config: %s. Give values the window takes; config_get lists each option with its choices.", t_concat(rejectionLines(rejected), "; "))
	end
	local changes, unchanged = { }, { }
	for _, request in ipairs(requests) do
		local data = request.entry.data
		if request.kind.holds(tab.varControls[data.var], set, data, request.state) then
			t_insert(unchanged, data.var)
		else
			t_insert(changes, { entry = request.entry, input = request.kind.input(data, request.state), state = request.state })
		end
	end
	local function withOptions(fn)
		if not changes[1] then
			return fn()
		end
		-- As the tab's tooltip: the inputs set and the modifiers built from them, then put back as they were,
		-- with the build's recalculation flag that building them raises
		local buildFlag, previousInputs, previousChoices = build.buildFlag, { }, { }
		for i, change in ipairs(changes) do
			local data = change.entry.data
			previousInputs[i] = set.input[data.var]
			set.input[data.var] = change.input
			-- Some options read a list's choice from its control (the boss option's Uber and Pinnacle data)
			if data.type == "list" then
				local control = tab.varControls[data.var]
				previousChoices[i] = control.selIndex
				control.selIndex = change.state
			end
		end
		local done, result = pcall(function()
			tab:BuildModList()
			return fn()
		end)
		for i = #changes, 1, -1 do
			local data = changes[i].entry.data
			set.input[data.var] = previousInputs[i]
			if previousChoices[i] then
				tab.varControls[data.var].selIndex = previousChoices[i]
			end
		end
		tab:BuildModList()
		build.buildFlag = buildFlag
		if not done then
			error(result, 0)
		end
		return result
	end
	local previous = { }
	for i, change in ipairs(changes) do
		previous[i] = describeOption(tab, set, change.entry).value
	end
	local simulated = withOptions(function()
		local list = { }
		for i, change in ipairs(changes) do
			local option = describeOption(tab, set, change.entry)
			option.previous = previous[i]
			t_insert(list, option)
		end
		return list
	end)
	local notes, invalid = { }, { }
	for _, option in ipairs(simulated) do
		if option.invalid then
			t_insert(invalid, option.var)
		end
	end
	if unchanged[1] then
		t_insert(notes, s_format("Already so, so not simulated: %s.", t_concat(unchanged, ", ")))
	end
	if invalid[1] then
		t_insert(notes, s_format("The build as it is now, without the other changes simulated, does not use %s: the window shows "
			.. "such an option in red, or hides it.", t_concat(invalid, ", ")))
	end
	return { simulated = simulated[1] and T.Array(simulated) or nil, notes = notes, withOptions = withOptions }
end

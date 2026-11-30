-- Path of Building
--
-- Module: MCP Tools - Calcs
-- What a change would do, worked out with Path of Building's own calculator as its tooltips work it out
-- (simulate), and the Calcs tab.
--
-- simulate checks its changes with the other tabs' own checks, which their tool files give it through T
-- (Items, Tree, Config); this file loads only after them, and only if they loaded.
--
local T = ...

local t_insert = table.insert
local t_concat = table.concat
local s_format = string.format

assert(T.SimulateItems and T.SIMULATE_ITEMS_INPUT, "simulate needs the Items tools, which did not load")
assert(T.SimulatePassives and T.SIMULATE_TREE_INPUT, "simulate needs the Tree tools, which did not load")
assert(T.SimulateConfig and T.SIMULATE_CONFIG_INPUT, "simulate needs the Configuration tools, which did not load")

-- A number fit for JSON (dkjson refuses NaN and infinities), as calculated.
local function finite(value)
	if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return nil
	end
	return value
end

-- Raw output values before and after, for the fields asked; the fields neither calculation has.
local function rawValues(before, after, fields)
	local values, missing = { }, { }
	for _, field in ipairs(fields) do
		local old, new = before[field], after[field]
		if type(old) == "number" or type(new) == "number" then
			values[field] = { before = finite(old), after = finite(new) }
		else
			t_insert(missing, field)
		end
	end
	return T.Object(values), missing
end

-- Add the notes a part of the simulation gives to the result's.
local function addNotes(notes, more)
	for _, note in ipairs(more) do
		t_insert(notes, note)
	end
end

local SIMULATE_INPUT = {
	fields = { type = "array", maxItems = 100, items = { type = "string", maxLength = 100 }, description = "Output fields "
		.. "(Path of Building's names, as build_stats takes them: 'Life', 'FullDPS', 'TotalEHP') to give before and after, unrounded." },
}
for _, input in ipairs({ T.SIMULATE_ITEMS_INPUT, T.SIMULATE_TREE_INPUT, T.SIMULATE_CONFIG_INPUT }) do
	for key, schema in pairs(input) do
		SIMULATE_INPUT[key] = schema
	end
end

T.Tool {
	name = "simulate",
	title = "Simulate a change",
	description = "Works out what a change would do to the open build, without making it, with Path of Building's own "
		.. "calculator, as its tooltips work out an item, a rune, a flask or a charm. One item ('equip', as an items_set "
		.. "'equip' change: a build item, a new item's text, a unique or a rare template, in a slot or the first empty one that "
		.. "takes it) or one slot emptied ('unequip') or one character rune ('characterRune'), since the calculator compares one "
		.. "slot at a time; with it, flasks and charms turned on or off ('toggle'), and passives removed and allocated ('remove', "
		.. "'allocate', as tree_set takes them: weapon sets, attributes, the shortest path, the passives that depend on a removed "
		.. "one, another ascendancy of the class), worked out on a copy of the tree as the tree selector's tooltip works out "
		.. "another tree; and Configuration options ('config', as config_set's 'options' takes them), set in the active "
		.. "configuration set for the calculation only, as the Configuration tab's tooltips work an option out. Everything is "
		.. "checked as items_set, tree_set and config_set check it before anything is worked out, and one change that cannot be "
		.. "made, or a value the window would not take, refuses the call. The result: what was simulated (for passives, what was added, removed and "
		.. "moved, the jewels left in sockets taken off, and the top bar's point counter afterwards), the side bar stats that change as Path of Building's "
		.. "tooltips word them ('statChanges'), the side bar's warnings about attribute requirements afterwards, and the 'fields' "
		.. "asked for before and after, unrounded. Nothing in the build or the window changes.",
	readOnly = true,
	idempotent = true,
	input = SIMULATE_INPUT,
	run = function(args)
		local build = T.Build()
		build:ProcessBuildFlag()
		-- The passives first: the items' jewel sockets are checked against the tree they leave
		local passives = (args.remove or args.allocate) and T.SimulatePassives(build, args)
		local items = T.SimulateItems(build, args, passives and passives.spec)
		local simulated, notes = items.simulated, items.notes
		if passives then
			items.override.spec = passives.spec
			simulated.passives = passives.simulated
			addNotes(notes, passives.notes)
		end
		local config = T.SimulateConfig(build, args.config)
		simulated.config = config.simulated
		addNotes(notes, config.notes)
		if not next(simulated) then
			T.Fail("Nothing to simulate.%s Give 'equip', 'unequip', 'characterRune', 'toggle', 'remove', 'allocate' or 'config'.",
				notes[1] and (" " .. t_concat(notes, " ")) or "")
		end
		local calcFunc, base = build.calcsTab:GetMiscCalculator()
		local function calculate()
			return items.withToggles(function()
				return calcFunc(items.override)
			end)
		end
		local output = config.withOptions(calculate)
		if passives then
			simulated.passives.points = passives.points(output)
		end
		local result = {
			simulated = simulated,
			statChanges = T.StatChanges(build, base, output),
			unmetRequirements = T.UnmetRequirements(build, output),
			notes = notes[1] and T.Array(notes) or nil,
		}
		if args.fields then
			local values, missing = rawValues(base, output, args.fields)
			result.values = values
			result.missing = missing[1] and T.Array(missing) or nil
		end
		return result
	end,
}

------------------------------------------------------------------------------
-- The Calcs tab
------------------------------------------------------------------------------

-- The Calcs tab's cells come in pages of this many (at most CELLS_MAX).
local CELLS_PAGE = 50
local CELLS_MAX = 200

-- The Calcs tab's calculation modes, as its Calculation Mode list offers them.
local CALC_MODES = { "UNBUFFED", "BUFFED", "COMBAT", "EFFECTIVE" }

local function clean(text)
	if text == nil then
		return nil
	end
	return (StripEscapes(tostring(text)):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- The view's actor: the minion when the tab shows the minion's stats.
local function viewActor(view)
	return view.input.showMinion and view.calcsEnv.minion or view.calcsEnv.player
end

-- A view of the Calcs tab: a stand-in for the tab that reads the calculation and selection made for a call
-- (CheckFlag and the breakdown read calcsEnv and input from it).
local function standInView(calcsTab, env, input)
	return setmetatable({ calcsEnv = env, input = input }, { __index = calcsTab })
end

-- The Calcs tab's skill selection controls (its first section, View Skill Details).
local function skillControls(calcsTab)
	return calcsTab.sectionList[1].controls
end

-- A dropdown's entries as { key = position, label = as shown }; the dropdowns it does not show offer none.
local function dropdownEntries(control)
	local entries = { }
	if control.shown ~= false then
		for i, entry in ipairs(control.list) do
			t_insert(entries, { key = i, label = clean(type(entry) == "table" and entry.label or entry) })
		end
	end
	return entries
end

-- What the Calcs tab's dropdowns offer for a selection, as the tab fills them before drawing
-- (buildMode:RefreshSkillSelectControls), and the active skill it details.
local function skillChoices(build, skillNumber)
	local controls = skillControls(build.calcsTab)
	build:RefreshSkillSelectControls(controls, skillNumber, "Calcs")
	local group = build.skillsTab.socketGroupList[skillNumber]
	local skills = group and group.displaySkillListCalcs or { }
	local choices = {
		groups = build.skillsTab.socketGroupList[1] and dropdownEntries(controls.mainSocketGroup) or { },
		activeSkills = group and dropdownEntries(controls.mainSkill) or { },
		statSets = group and dropdownEntries(controls.statSet) or { },
		skillParts = group and dropdownEntries(controls.mainSkillPart) or { },
	}
	choices.group = choices.groups[controls.mainSocketGroup.selIndex]
	choices.activeSkill = choices.activeSkills[controls.mainSkill.selIndex]
	choices.statSet = choices.statSets[controls.statSet.selIndex]
	choices.skillPart = choices.skillParts[controls.mainSkillPart.selIndex]
	return choices, skills[group and group.mainActiveSkillCalcs or 1]
end

-- What a calculation in the Calcs tab's mode writes on the skill groups and their gems: the "...Calcs"
-- choices (CalcSetup and CalcActiveSkill clamp or fill in the active skill, skill part, minion and minion
-- skill of the group they calculate), which the build saves. Not the skill lists it shows, which every such
-- calculation makes again.
local function isCalcsChoice(key)
	return type(key) == "string" and key:match("Calcs$") and key ~= "displaySkillListCalcs"
end

local function calcsChoices(build)
	local saved = { }
	local function save(object)
		local fields = { }
		for key, value in pairs(object) do
			if isCalcsChoice(key) then
				fields[key] = type(value) == "table" and copyTable(value) or value
			end
		end
		t_insert(saved, { object = object, fields = fields })
	end
	for _, group in ipairs(build.skillsTab.socketGroupList) do
		save(group)
		for _, gem in ipairs(group.gemList or { }) do
			save(gem)
		end
	end
	return saved
end

-- Put the "...Calcs" choices back as calcsChoices saved them, those a calculation added since taken away.
local function restoreCalcsChoices(saved)
	for _, entry in ipairs(saved) do
		for key in pairs(entry.object) do
			if isCalcsChoice(key) and entry.fields[key] == nil then
				entry.object[key] = nil
			end
		end
		for key, value in pairs(entry.fields) do
			entry.object[key] = value
		end
	end
end

-- Run fn(view) on the Calcs tab as it shows the skill group, active skill, stat set, skill part, mode and
-- actor asked for, chosen one after another as its dropdowns are (each list depends on the ones above it),
-- each calculated as the tab calculates. The tab's own selection and the choices the build saves are put
-- back afterwards, and the tab's calculation and dropdowns made again when another was made; nothing
-- else changes.
local function withCalcsView(build, args, fn)
	local calcsTab = build.calcsTab
	local input = copyTable(calcsTab.input, true)
	local env = calcsTab.calcsEnv
	local saved = calcsChoices(build)
	local recalculated = false
	local function calculate()
		recalculated = true
		-- The calculation reads the tab's input
		local own = calcsTab.input
		calcsTab.input = input
		local done, result = pcall(calcsTab.calcs.buildOutput, build, "CALCS")
		calcsTab.input = own
		if not done then
			error(result, 0)
		end
		env = result
	end
	-- A choice in one of the tab's dropdowns: the entry named (argument: the argument naming it; what: what
	-- the dropdown lists), then choose(index, activeSkill) as its change does, and a calculation
	local function pick(listName, argument, what, ref, choose)
		local choices, activeSkill = skillChoices(build, input.skill_number)
		local entries = choices[listName]
		if not entries[1] then
			T.Fail("%s: the Calcs tab offers no %s for this skill.", argument, what)
		end
		choose(T.FindEntry(entries, ref, what, "position", argument .. ": "), activeSkill)
		calculate()
	end
	local done, result = pcall(function()
		if args.group ~= nil then
			pick("groups", "group", "skill group", args.group, function(index)
				input.skill_number = index
			end)
		end
		local group = build.skillsTab.socketGroupList[input.skill_number]
		if args.activeSkill ~= nil then
			pick("activeSkills", "activeSkill", "active skill", args.activeSkill, function(index)
				group.mainActiveSkillCalcs = index
			end)
		end
		if args.statSet ~= nil then
			pick("statSets", "statSet", "stat set", args.statSet, function(index, activeSkill)
				local effect = activeSkill.activeEffect
				effect.srcInstance.statSetCalcs = effect.srcInstance.statSetCalcs or { }
				effect.srcInstance.statSetCalcs[effect.grantedEffect.id] = index
			end)
		end
		if args.skillPart ~= nil then
			pick("skillParts", "skillPart", "skill part", args.skillPart, function(index, activeSkill)
				activeSkill.activeEffect.srcInstance.skillPartCalcs = index
			end)
		end
		if args.mode and args.mode ~= input.misc_buffMode then
			input.misc_buffMode = args.mode
			calculate()
		end
		if args.minion ~= nil then
			if args.minion and not env.minion then
				T.Fail("minion: the Calcs tab's skill has no minion, so there are no minion stats to show.")
			end
			input.showMinion = args.minion or nil
		end
		local view = standInView(calcsTab, env, input)
		view.choices = skillChoices(build, input.skill_number)
		return fn(view)
	end)
	restoreCalcsChoices(saved)
	if recalculated then
		-- The tab's own calculation again, as CalcsTab:BuildOutput makes it, with its pinned breakdown
		calcsTab.calcsEnv = calcsTab.calcs.buildOutput(build, "CALCS")
		calcsTab.calcsOutput = calcsTab.calcsEnv.player.output
		if calcsTab.displayData then
			calcsTab.controls.breakdown:SetBreakdownData()
			calcsTab.controls.breakdown:SetBreakdownData(calcsTab.displayData, calcsTab.displayPinned)
		end
		-- Its own calculation may fill in its choices again, as it did before
		restoreCalcsChoices(saved)
	end
	-- The dropdowns as the tab fills them before drawing
	calcsTab.sectionList[1]:updateFunc()
	if not done then
		error(result, 0)
	end
	return result
end

-- What the Calcs tab shows: the skill group, active skill, stat set, skill part, mode and actor, with the
-- choices its dropdowns offer for them.
local function describeView(view)
	local choices = view.choices
	local function labels(entries)
		local list = { }
		for _, entry in ipairs(entries) do
			t_insert(list, entry.label)
		end
		return list[2] and T.Array(list) or nil
	end
	return {
		group = choices.group and choices.group.key,
		groupLabel = choices.group and choices.group.label,
		groups = labels(choices.groups),
		activeSkill = choices.activeSkill and choices.activeSkill.label,
		activeSkills = labels(choices.activeSkills),
		statSet = choices.statSet and choices.statSet.label,
		statSets = labels(choices.statSets),
		skillPart = choices.skillPart and choices.skillPart.label,
		skillParts = labels(choices.skillParts),
		mode = view.input.misc_buffMode,
		actor = viewActor(view) == view.calcsEnv.minion and "minion" or "player",
		hasMinion = view.calcsEnv.minion ~= nil,
	}
end

-- A subsection whose first row has no label holds the column headers (Physical, Lightning, ...).
local function columnHeaders(subSection)
	local first = subSection.data[1]
	if not first or first.label then
		return nil
	end
	local headers = { }
	for i, cell in ipairs(first) do
		headers[i] = cell.format and (clean(cell.format):gsub(":$", "")) or nil
	end
	return headers
end

-- Every labelled cell of the Calcs tab, in the tab's order, and whether the tab shows it for the view's
-- skill (the CheckFlag tests CalcSectionControl:UpdateSize makes, whatever is collapsed). A subsection's
-- title may show a value too (Life's unreserved and total): that comes first, with no row.
local function collectCells(view)
	local cells = { }
	for _, section in ipairs(view.sectionList) do
		local sectionShown = view:CheckFlag(section)
		for subIndex, subSection in ipairs(section.subSection) do
			local extra = subSection.data.extra
			if extra then
				t_insert(cells, {
					id = s_format("%s/%d/title", section.id, subIndex),
					section = section.id,
					subsection = clean(subSection.label),
					output = extra:match("{%d*:?output:([%a%.]+)}"),
					hasBreakdown = false,
					shown = sectionShown and true or false,
					colData = { format = extra },
				})
			end
			local headers = columnHeaders(subSection)
			for rowIndex, rowData in ipairs(subSection.data) do
				if rowData.label then
					local rowShown = sectionShown and view:CheckFlag(rowData)
					for colIndex, colData in ipairs(rowData) do
						if colData.format then
							t_insert(cells, {
								id = s_format("%s/%d/%d/%d", section.id, subIndex, rowIndex, colIndex),
								section = section.id,
								subsection = clean(subSection.label),
								row = clean(rowData.label),
								column = headers and headers[colIndex] or nil,
								output = colData.format:match("{%d*:?output:([%a%.]+)}"),
								hasBreakdown = colData[1] ~= nil,
								shown = rowShown and view:CheckFlag(colData) and true or false,
								colData = colData,
							})
						end
					end
				end
			end
		end
	end
	return cells
end

-- Letters and digits only, lower case: how names are compared.
local function normalise(text)
	return (tostring(text or ""):lower():gsub("[^%w]", ""))
end

-- Whether every word of a filter is in one of the cell's names: section, subsection, row, column, output.
local function cellMatches(cell, filter)
	local names = normalise(t_concat({ cell.section, cell.subsection or "", cell.row or "", cell.column or "", cell.output or "" }, " "))
	for word in tostring(filter or ""):gmatch("%S+") do
		if not names:find(normalise(word), 1, true) then
			return false
		end
	end
	return true
end

-- The value a cell shows, as the tab writes it; nil when the tab does not show the cell.
local function cellValue(view, cell)
	if not cell.shown then
		return nil
	end
	local done, value = pcall(formatCalcStr, cell.colData.format, viewActor(view), cell.colData)
	return done and clean(value) or nil
end

-- A cell as the result lists it; withShown adds whether the tab shows it.
local function publicCell(view, cell, withShown)
	local listed = {
		id = cell.id,
		section = cell.section,
		subsection = cell.subsection,
		row = cell.row,
		column = cell.column,
		value = cellValue(view, cell),
		output = cell.output,
		hasBreakdown = cell.hasBreakdown or nil,
	}
	if withShown then
		listed.shown = cell.shown
	end
	return listed
end

local VIEW_INPUT = {
	group = { type = { "integer", "string" }, description = "The skill group the Calcs tab details, by position or label, as its Socket Group list (default: the tab's choice)." },
	activeSkill = { type = { "integer", "string" }, description = "The group's active skill, by position or name, as the Active Skill list." },
	statSet = { type = { "integer", "string" }, description = "The skill's stat set, by position or label, as the Stat Set list." },
	skillPart = { type = { "integer", "string" }, description = "The skill part, by position or name, for skills with parts." },
	mode = { type = "string", enum = CALC_MODES, description = "The Calculation Mode: UNBUFFED, BUFFED, COMBAT or EFFECTIVE (Effective DPS)." },
	minion = { type = "boolean", description = "Show the minion's stats, as 'Show Minion Stats'." },
}

local CALCS_INPUT = {
	filter = { type = "string", maxLength = 100, description = "Only cells whose section, subsection, row, column or output name hold every word ('crit chance', 'fire resist')." },
	section = { type = "string", maxLength = 100, description = "Only cells of this section or subsection, by its name ('Life', 'Offence', 'Resists')." },
	includeHidden = { type = "boolean", description = "Also list the cells the tab hides for this skill (without a value)." },
	limit = T.PageArgs(CELLS_PAGE, CELLS_MAX).limit,
	offset = T.PageArgs(CELLS_PAGE, CELLS_MAX).offset,
}
for key, schema in pairs(VIEW_INPUT) do
	CALCS_INPUT[key] = schema
end

T.Tool {
	name = "calcs_breakdown",
	title = "Read the Calcs tab",
	description = "Reads Path of Building's Calcs tab: its sections and cells (section, subsection, row, column, the value shown "
		.. "and whether it has a breakdown), in the tab's order, in pages, narrowed with 'filter' words and 'section'. The tab "
		.. "details one skill in one calculation mode; 'group', 'activeSkill', 'statSet', 'skillPart', 'mode' and 'minion' choose "
		.. "another for this call, as its dropdowns would, one after another, and the result's 'view' says what is shown and what "
		.. "the dropdowns offer. The tab's own selection is put back afterwards; nothing in the build changes.",
	readOnly = true,
	idempotent = true,
	input = CALCS_INPUT,
	run = function(args)
		local build = T.Build()
		build:ProcessBuildFlag()
		return withCalcsView(build, args, function(view)
			local list, sections, seen = { }, { }, { }
			local wanted = args.section and normalise(args.section)
			for _, cell in ipairs(collectCells(view)) do
				if (cell.shown or args.includeHidden) and cellMatches(cell, args.filter)
					and (not wanted or normalise(cell.section) == wanted or normalise(cell.subsection) == wanted) then
					t_insert(list, cell)
					if not seen[cell.section] then
						seen[cell.section] = true
						t_insert(sections, cell.section)
					end
				end
			end
			local page, paging = T.Page(list, args, CELLS_PAGE, CELLS_MAX)
			local cells = { }
			for _, cell in ipairs(page) do
				t_insert(cells, publicCell(view, cell, args.includeHidden))
			end
			return {
				view = describeView(view),
				sections = T.Array(sections),
				cells = T.Array(cells),
				page = paging,
			}
		end)
	end,
}

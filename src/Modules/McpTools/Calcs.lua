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
				notes[1] and (" " .. table.concat(notes, " ")) or "")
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

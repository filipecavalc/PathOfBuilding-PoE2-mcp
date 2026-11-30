-- Path of Building
--
-- Module: MCP Tools - Calcs
-- What a change would do, worked out with Path of Building's own calculator as its tooltips work it out
-- (simulate), and the Calcs tab.
--
-- simulate checks its changes with the other tabs' own checks, which their tool files give it through T
-- (Items); this file loads only after them, and only if they loaded.
--
local T = ...

local t_insert = table.insert

assert(T.SimulateItems and T.SIMULATE_ITEMS_INPUT, "simulate needs the Items tools, which did not load")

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

local SIMULATE_INPUT = {
	fields = { type = "array", maxItems = 100, items = { type = "string", maxLength = 100 }, description = "Output fields "
		.. "(Path of Building's names, as build_stats takes them: 'Life', 'FullDPS', 'TotalEHP') to give before and after, unrounded." },
}
for key, schema in pairs(T.SIMULATE_ITEMS_INPUT) do
	SIMULATE_INPUT[key] = schema
end

T.Tool {
	name = "simulate",
	title = "Simulate a change",
	description = "Works out what a change would do to the open build, without making it, with Path of Building's own "
		.. "calculator, as its tooltips work out an item, a rune, a flask or a charm. One item ('equip', as an items_set "
		.. "'equip' change: a build item, a new item's text, a unique or a rare template, in a slot or the first empty one that "
		.. "takes it) or one slot emptied ('unequip') or one character rune ('characterRune'), since the calculator compares one "
		.. "slot at a time; with it, flasks and charms turned on or off ('toggle'). Everything is checked as items_set checks it "
		.. "before anything is worked out. The result: what was simulated, the side bar stats that change as Path of Building's "
		.. "tooltips word them ('statChanges'), the side bar's warnings about attribute requirements afterwards, and the 'fields' "
		.. "asked for before and after, unrounded. Nothing in the build or the window changes.",
	readOnly = true,
	idempotent = true,
	input = SIMULATE_INPUT,
	run = function(args)
		local build = T.Build()
		build:ProcessBuildFlag()
		local items = T.SimulateItems(build, args)
		if not next(items.simulated) then
			T.Fail("Nothing to simulate: give 'equip', 'unequip', 'characterRune' or 'toggle'.")
		end
		local calcFunc, base = build.calcsTab:GetMiscCalculator()
		local output = items.withToggles(function()
			return calcFunc(items.override)
		end)
		local result = {
			simulated = items.simulated,
			statChanges = T.StatChanges(build, base, output),
			unmetRequirements = T.UnmetRequirements(build, output),
			notes = items.notes[1] and T.Array(items.notes) or nil,
		}
		if args.fields then
			local values, missing = rawValues(base, output, args.fields)
			result.values = values
			result.missing = missing[1] and T.Array(missing) or nil
		end
		return result
	end,
}

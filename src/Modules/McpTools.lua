-- Path of Building
--
-- Module: MCP Tools
-- The tool framework of the local MCP server (Modules/McpServer): tools are
-- registered by tool files (Modules/McpTools/*.lua) and called on the main
-- thread between frames, on the same objects the UI uses.
--
-- Rules every tool call follows:
--  * Nothing that changes the build, replaces it, or opens one of PoB's
--    dialogs runs while the user has a dialog open.
--  * A change marks the build as unsaved and recalculates it as PoB itself
--    does; the server never saves on its own.
--  * Dialogs a tool opens are closed again; the user's own are left alone.
--
local McpProtocol = LoadModule("Modules/McpProtocol")

local t_insert = table.insert
local t_remove = table.remove
local t_concat = table.concat
local s_format = string.format
local m_min = math.min
local m_max = math.max
local m_floor = math.floor
local m_ceil = math.ceil

local M = { }

-- Largest result a tool returns unless it sets its own maxBytes. Each tool's
-- limit is set from what it returns for real builds.
M.DEFAULT_MAX_BYTES = 48 * 1024

local CHANGES_STAY = " (Changes made before this error stay, and show in Path of Building as unsaved.)"
local DIALOG_OPEN ="A dialog is open in Path of Building; ask the user to finish or close it first, then try again."

local function failureMessage(err)
	if type(err) == "table" and err.mcpFailure then
		return err.mcpFailure
	end
	return "Path of Building raised an error: " .. tostring(err)
end

-- The dialogs open now, so that only those a tool opens itself are closed later.
local function openPopups()
	local set = { }
	for _, popup in ipairs(main.popups) do
		set[popup] = true
	end
	return set
end

-- Close the dialogs opened since, the way PoB closes them (main:ClosePopup closes
-- the top one). Dialogs open on top, so the user's own stay below and stay open.
local function closePopupsOpenedSince(before)
	while main.popups[1] and not before[main.popups[1]] do
		main:ClosePopup()
	end
end

-- pcall(fn, ...), then close any dialog fn opened and left open.
local function runClosingDialogs(fn, ...)
	local before = openPopups()
	local results = { pcall(fn, ...) }
	closePopupsOpenedSince(before)
	return unpack(results, 1, table.maxn(results))
end

-- Whether a tool changes or replaces the open build.
local function changesBuild(def)
	return def.modifies or def.replacesBuild
end

local INSTRUCTIONS = t_concat({
	"This server drives the Path of Building (PoE2) window open on the user's computer: builds for Path of Exile 2.",
	"All numbers come from Path of Building's own calculations for the open build.",
	"Start with app_status, and read the open build with build_stats before changing anything.",
	"Changes made here show in the window and mark the build as unsaved; the server never saves on its own.",
	"Never discard the user's unsaved work unless they agreed.",
	"For the Configuration tab (enemy, buffs, conditions, configuration sets, custom modifiers), read it with config_get first and give config_set the var names it lists.",
	"For skills and gems, read the Skills tab with skills_get first; skills_rank_supports answers after a few seconds, while the window keeps working.",
	"For items, item sets and weapon sets, read the Items tab with items_get first; items_db_search finds uniques and rare templates, and sorting it by a stat answers after a few seconds, while the window keeps working.",
	"For the passive tree (weapon set passives, attribute nodes, quest rewards and other passives with choices, the tree list), read it with tree_get first and find passives with tree_search; tree_node_power answers after some seconds, while the window keeps working.",
	"To compare the open build with another (a guide, a saved build, a copy of itself), add it with compare_set and read the differences with compare_get.",
	"import_character imports the user's own characters once they signed in on the Import/Export tab; only the user can sign in.",
	"To see what an item, a rune, flasks or charms, passives or Configuration options would change before changing anything, use simulate; to see how a number is made, read the Calcs tab with calcs_breakdown and break a cell down with its 'stat'.",
	"For the trade site, trade_query builds the Items tab Trader's weighted search for a slot, trade_search runs a search and measures the listings on the build, and trade_price prices an item pasted from the game; the trade site allows few searches, so search only when the user asks.",
	"For loadouts (a tree, an item set, a skill set and a configuration set that go together), read them with loadouts_get; loadouts_set switches loadouts and creates, copies, renames and deletes them as the Manage dialog does.",
	"For the spectre and beast libraries (the monsters Spectre and Companion skills choose from), use skills_minions; then pick the main skill's minion with skills_set.",
	"items_craft crafts items (bases, prefixes and suffixes, Add modifier sources, anoints) and only returns their text; try one with simulate and equip it with items_set.",
	"For the Party tab (other party members' auras, curses and the rest, from builds exported with Export Support), read it with party_get and change it with party_set; party_set also turns the open build's own Export Support on or off.",
	"builds_manage copies, renames, moves and deletes saved builds and folders, build_export_planner writes .build files for the in-game build planner and build_import_planner adds a tree or skills from one, and build_upload publishes the build and returns its link; deleting and uploading need the user's agreement (user_agreed).",
	"The prompts price_check, analyze_build, best_upgrade and party_setup walk through common jobs with these tools.",
	"Tools that change the build or use one of Path of Building's dialogs refuse while the user has a dialog open.",
}, " ")

-- MCP prompts: ready requests a client offers its user (often as slash commands), each a user message that walks the
-- client through the tools for one job. Every tool a prompt names must exist (spec/System/TestMcpPrompts_spec.lua).
local LANGUAGE = "Answer in the language the user writes in. Keep game terms (item, base, mod, gem, skill, passive and "
	.. "stat names) exactly as Path of Building shows them, untranslated."

local PROMPTS = {
	{
		name = "price_check",
		title = "Price check an item",
		description = "Prices an item the user wants to sell: quick sale, fair and ceiling prices from comparable trade site "
			.. "listings, with what the price is based on and how to list it.",
		arguments = {
			{ name = "item", description = "The item text as the game copies it (Ctrl+Alt+C; Ctrl+C works too).", required = true },
		},
		text = function(args)
			return t_concat({
				"Price this Path of Exile 2 item, which the user wants to sell. The item, as the game copies it:",
				"",
				args.item,
				"",
				"Do everything yourself with Path of Building's tools: do not ask the user to open links, click or copy listings. "
					.. "Never guess a price; if something is missing, say what.",
				"",
				"Steps:",
				"1. Call trade_price with 'item' set to the text above, as it is. Pass 'league' only if the user names one; "
					.. "otherwise the tool picks it. It reads the item, picks what drives its price, runs at most 3 searches of "
					.. "Instant Buyout listings (loosening or tightening them itself), converts every price with the Currency "
					.. "Exchange rates and sums up the cheapest listings. It needs Path of Building logged in to Path of Exile "
					.. "(the Import/Export tab's 'Authorize with Path of Exile'), except for bulk items, and no build. If it "
					.. "says Path of Building is not logged in, ask the user to log in there, and stop.",
				"2. Read 'verdict':",
				"   - 'priced': use price.quickSale, price.fair and price.ceiling, 'confidence', 'reasons', 'notes', "
					.. "'filters', 'searches' and 'link'.",
				"   - 'cheap': it sells for under an exalted orb. Answer \"vendor it, or under 1 exalted orb\", with how many "
					.. "listings were found and the cheapest price, without refining.",
				"   - 'bulk' (currency, runes, soul cores, gems, fragments, essences, omens): trade_price priced it itself, "
					.. "per item ('each') and for the stack ('stack'); 'source' says whether from the Currency Exchange or "
					.. "from the offers on the trade site's currency exchange.",
				"   - 'not found': no recent comparable listings. For an item that is not bulk, call trade_price again with "
					.. "'drop' set to the key of the least important filter (the last in 'filters'). If there are still none, "
					.. "say the item needs pricing by hand and give the last search's 'link'.",
				"   - 'not priced': the listings, or the bulk item, are only in currencies with no Currency Exchange rate; "
					.. "say so, with 'reasons'.",
				"3. If the confidence is low, explain why from 'reasons'. Refine (with 'drop', or a 'query' of your own) only "
					.. "if the user asks.",
				"4. If the trade site's rate limit stops it, wait the seconds it says and try once more. Price one item at a time.",
				"",
				"Answer in this format:",
				"- Range: quick sale, fair and ceiling, in exalted orbs, with the divine orb equivalent when over about 1 "
					.. "divine ('divineInExalted' is the rate). For a bulk item, per item and for the stack.",
				"- Basis:",
				"  - how many comparable listings were found and how many went into the price ('searches': total and listings);",
				"  - the search used and what it asked for ('filters': each one's text and minimum; 'item': base, rarity, "
					.. "item level, corruption);",
				"  - the confidence;",
				"  - the link ('link') for the user to check.",
				"- Why:",
				"  - the 2 or 3 things that drive the price (the first entries of 'filters');",
				"  - what the search loosened or tightened ('notes');",
				"  - the item's lines the trade site has no filter for ('unmatched'), if any.",
				"- How to list it:",
				"  - in exalted orbs below about 1 divine, in divine orbs above;",
				"  - an Instant Buyout listing sells at its price without asking, so check the price before listing;",
				"  - if it does not sell in about a day, lower it to the fair or the quick sale price.",
				"",
				"Rules:",
				"- Read only: never buy, never message a seller, never list the item.",
				"- Speak only of what the result shows. 'filters' holds everything the search asked for: do not say a filter "
					.. "was missing without looking there, and do not move the range on a hunch (\"it should be worth more "
					.. "because...\"). If you think something was left out, say what, and offer a search with 'query' or 'drop'.",
				"- The numbers are Path of Building's and can differ from the lines as pasted (defences and weapon damage are "
					.. "the item's totals). Use the tool's numbers, and if you quote a line, give both values.",
				"- If the text was copied with Ctrl+C (no modifier tiers in it), say that Ctrl+Alt+C gives a more exact price.",
				"- Reach the trade site only through Path of Building's tools, never from a terminal or a browser. Never ask "
					.. "for a cookie, a token or a password.",
				"- " .. LANGUAGE,
			}, "\n")
		end,
	},
	{
		name = "analyze_build",
		title = "Analyze the open build",
		description = "Reviews the build open in Path of Building: offence, defence, warnings and the changes that would help "
			.. "most, measured before they are recommended.",
		arguments = {
			{ name = "focus", description = "What to focus on, for example 'bossing', 'mapping' or 'defence' (optional).", required = false },
		},
		text = function(args)
			return t_concat({
				"Analyze the Path of Exile 2 build open in Path of Building" .. (args.focus and (", focusing on " .. args.focus) or "") .. ".",
				"",
				"1. Call app_status. If no build is open, ask the user which one to open (builds_list lists the saved ones; "
					.. "build_open opens one), and stop until they say.",
				"2. Read build_stats (the side bar, Path of Building's warnings, the main skill) and config_get: the enemy, "
					.. "buffs and conditions the numbers assume. Say which assumptions matter.",
				"3. Read the build with tree_get, items_get and skills_get, and build_notes for the author's own notes.",
				"4. Report its strengths and weaknesses, and every warning Path of Building shows. To explain where a number "
					.. "comes from, read it with calcs_breakdown.",
				"5. Look for the changes that would help most: tree_node_power for passives, skills_rank_supports for gems, "
					.. "items_db_search for uniques. Measure every change with simulate before recommending it, and quote the "
					.. "numbers it returns; never estimate them.",
				"6. Do not change the build unless the user asks. If they do, say what changed; nothing is saved until build_save.",
				"",
				LANGUAGE,
			}, "\n")
		end,
	},
	{
		name = "best_upgrade",
		title = "Find the best upgrade",
		description = "Finds and measures item upgrades for the open build: uniques, rare templates and, when the user "
			.. "agrees, trade site listings, ranked by what each would change.",
		arguments = {
			{ name = "slot", description = "The slot to upgrade, for example 'Helmet' or 'Ring 1' (optional: otherwise the weakest).", required = false },
			{ name = "budget", description = "The most to spend, for example '20 exalted' or '2 divine' (optional).", required = false },
		},
		text = function(args)
			return t_concat({
				"Find the best item upgrade for the Path of Exile 2 build open in Path of Building"
					.. (args.slot and (", for the " .. args.slot .. " slot") or "")
					.. (args.budget and (", spending at most " .. args.budget) or "") .. ".",
				"",
				"1. Read build_stats (resistances, attributes, Spirit, warnings) and items_get (the items equipped"
					.. (args.slot and ", and the one in that slot" or "") .. ").",
				args.slot and "2. Say what the current item gives and what the build lacks."
					or "2. Pick the 2 or 3 slots most worth upgrading (a weak item, missing resistances or attributes) and say why.",
				"3. Find candidates:",
				"   - uniques and Path of Building's rare templates with items_db_search (sorted by the stat that matters);",
				"   - an item made to order with items_craft, which returns its text;",
				"   - the trade site: trade_query builds the Items tab Trader's weighted search for a slot, and trade_search runs "
					.. "it and measures every listing on the build, with its price"
					.. (args.budget and " (pass the budget as 'maxPrice' and 'maxPriceCurrency')" or "")
					.. ". It needs Path of Building logged in to Path of Exile, and the trade site allows few searches: "
					.. (args.budget and "search once per slot." or "search only if the user agrees."),
				"4. Measure every candidate with simulate in that slot and rank them by the change it measures, with unmet "
					.. "attribute requirements and prices. Quote the numbers; never estimate them.",
				"5. Equip one with items_set only if the user asks. Nothing is bought: give the trade listing for the user to buy.",
				"",
				LANGUAGE,
			}, "\n")
		end,
	},
	{
		name = "party_setup",
		title = "Set up a party member",
		description = "Imports a support player's build into the open build's Party tab and shows what their auras, curses "
			.. "and buffs change.",
		arguments = {
			{ name = "support", description = "The support player's build code or build link (pobb.in, poe.ninja, ...), exported with Export Support.", required = true },
		},
		text = function(args)
			return t_concat({
				"Add this support player's build to the Party tab of the Path of Exile 2 build open in Path of Building:",
				"",
				args.support,
				"",
				"1. Read party_get: what is imported now and whether party effects are on. If something is imported already, "
					.. "ask the user whether to add to it or replace it before importing.",
				"2. Import the build above with party_set. If it carries no party data, say the support player has to turn on "
					.. "Export Support in their build's Import/Export tab and share the build again.",
				"3. Say what was imported (auras, curses, warcries, buffs, enemy conditions) and the side bar changes party_set "
					.. "reports. Check config_get for options the party effects depend on.",
				"4. Change nothing else unless the user asks; nothing is saved until build_save.",
				"",
				LANGUAGE,
			}, "\n")
		end,
	},
}

local promptsByName = { }
for _, def in ipairs(PROMPTS) do
	promptsByName[def.name] = def
end

local Registry = { }
Registry.__index = Registry

--- Create an empty tool registry.
--- @param deps table Overrides for tests: clock (ms)
function M.New(deps)
	local registry = setmetatable({
		deps = deps or { },
		defs = { },
		defsByName = { },
		loadErrors = { },
		pending = { },
		-- The resolve functions handed to deferred tools, with their pending call.
		pendingByResolver = setmetatable({ }, { __mode = "k" }),
		instructions = INSTRUCTIONS,
	}, Registry)
	registry.T = registry:Helpers()
	registry.tools = {
		list = function()
			return registry.defs
		end,
		find = function(name)
			return registry.defsByName[name]
		end,
		call = function(def, args, finish)
			return registry:Call(def, args, finish)
		end,
	}
	-- The prompts, for the protocol, which checks their arguments before get.
	registry.prompts = {
		list = function()
			return PROMPTS
		end,
		find = function(name)
			return promptsByName[name]
		end,
		get = function(def, args)
			return { def.text(args) }
		end,
	}
	return registry
end

-- Check a tool definition and fill in its input schema and annotations.
local function prepareTool(def)
	local name = def.name
	assert(type(name) == "string" and name:match("^[%w_%.%-]+$") and #name <= 128, "MCP tool names are 1 to 128 letters, digits, '_', '.' or '-': " .. tostring(name))
	assert(type(def.run) == "function", "MCP tool " .. name .. " has no run function")
	assert(not (def.readOnly and (def.modifies or def.replacesBuild)), "MCP tool " .. name .. " is read-only but changes the build")
	local input = def.input or { }
	for _, required in ipairs(def.required or { }) do
		assert(input[required], "MCP tool " .. name .. " requires '" .. tostring(required) .. "', which is not one of its arguments")
	end
	def.inputSchema = {
		type = "object",
		properties = McpProtocol.Object(input),
		additionalProperties = false,
	}
	if def.required and def.required[1] then
		def.inputSchema.required = def.required
	end
	local schemaErr = McpProtocol.CheckSchema(def.inputSchema, name)
	assert(not schemaErr, schemaErr)
	def.annotations = McpProtocol.Object({
		title = def.title,
		readOnlyHint = def.readOnly == true,
		destructiveHint = not def.readOnly and def.destructive == true,
		idempotentHint = def.idempotent == true,
		openWorldHint = def.openWorld == true,
	})
	return def
end

--- Load one tool file. Its tools are registered only if the whole file loads.
--- @param name string The file's name, for error messages
--- @param chunk function chunk(T) registers tools through T.Tool
--- @return boolean ok
--- @return string|nil err
function Registry:Load(name, chunk)
	local staged = { }
	self.staging = staged
	local ok, err = pcall(chunk, self.T)
	self.staging = nil
	if ok then
		for _, def in ipairs(staged) do
			if self.defsByName[def.name] then
				ok, err = false, "duplicate MCP tool " .. def.name
				break
			end
		end
	end
	if not ok then
		local message = s_format("could not load the %s tools: %s", name, tostring(err))
		t_insert(self.loadErrors, message)
		ConPrintf("MCP server: %s", message)
		return false, message
	end
	for _, def in ipairs(staged) do
		t_insert(self.defs, def)
		self.defsByName[def.name] = def
	end
	return true
end

-- The text Path of Building writes into a tooltip, as lines without colour codes or blank lines.
-- fill(tooltip) is given a stand-in that takes AddLine and AddSeparator.
local function tooltipLines(fill)
	local collector = { lines = { } }
	function collector:AddLine(_, text)
		for line in tostring(text):gmatch("[^\n]+") do
			local clean = line:gsub("%^x%x%x%x%x%x%x", ""):gsub("%^%d", ""):gsub("^%s+", ""):gsub("%s+$", "")
			if clean ~= "" then
				t_insert(self.lines, clean)
			end
		end
	end
	function collector:AddSeparator() end
	fill(collector)
	return McpProtocol.Array(collector.lines)
end

-- The side bar stats that differ between two calculations, as Path of Building's comparison tooltips word them.
local function statChanges(build, base, output)
	local lines = tooltipLines(function(tooltip)
		build:AddStatComparesToTooltip(tooltip, base, output, "Changes:")
	end)
	if lines[1] == "Changes:" then
		table.remove(lines, 1)
	end
	return lines
end

-- The side bar's warnings about attribute requirements a calculation does not meet, in its own words
-- (the Strength, Dexterity and Intelligence Required stats' warnings).
local function unmetRequirements(build, output)
	local lines = { }
	for _, statData in ipairs(build.displayStats) do
		if statData.stat and statData.stat:match("^Req%a+$") and statData.warnFunc and statData.condFunc then
			local value = output[statData.stat]
			if value and statData.condFunc(value, output) then
				t_insert(lines, statData.warnFunc(value, output))
			end
		end
	end
	return McpProtocol.Array(lines)
end

-- The helpers tool files receive as T.
function Registry:Helpers()
	local registry = self
	local T = { }
	T.Object = McpProtocol.Object
	T.Array = McpProtocol.Array
	--- The size of a value in a result, in bytes as it is sent.
	function T.EncodedSize(value)
		return #McpProtocol.Encode(value)
	end
	--- The text Path of Building writes into a tooltip, as lines: fill(tooltip) writes it.
	T.TooltipLines = tooltipLines
	--- The side bar stats that differ from base to output, as Path of Building's comparison tooltips word them.
	T.StatChanges = statChanges
	--- The side bar's warnings about attribute requirements output does not meet, in its own words.
	T.UnmetRequirements = unmetRequirements

	--- The set managers' name boxes (configuration, skill and item sets) take at most this many bytes.
	T.SET_TITLE_LIMIT = 100

	--- A set title as the set managers' name box would take it, or fail saying why not.
	function T.CheckSetTitle(name)
		if type(name) ~= "string" or not name:match("%S") then
			T.Fail("Give the set a name ('name'); it cannot be blank.")
		elseif #name > T.SET_TITLE_LIMIT then
			T.Fail("The name is %d bytes long; the name box takes %d (characters outside ASCII take 2 to 4 bytes each). Give a shorter one.", #name, T.SET_TITLE_LIMIT)
		elseif name:find("%c") then
			T.Fail("The name cannot contain line breaks, tabs or other control characters; give it without them.")
		end
		return name
	end

	--- The id of the set a client names among the set ids in order (configuration, skill or item sets), by
	--- id or title (titleOf(id)); fails saying which to give. what: "item set"; prefix as T.FindEntry's.
	function T.FindSetId(order, titleOf, ref, what, prefix)
		local entries = { }
		for _, id in ipairs(order) do
			t_insert(entries, { key = id, label = titleOf(id) })
		end
		return T.FindEntry(entries, ref, what, "id", prefix)
	end

	--- What the window calls a passive tree or a set without a title.
	T.UNTITLED = "Default"
	--- A passive tree's or set's title as the window shows it.
	function T.Title(treeOrSet)
		return treeOrSet.title or T.UNTITLED
	end

	--- The set kinds, by the name T.FindSet takes: the tab, its order list, its sets, its active set's id
	--- and what a message calls one.
	T.SET_KINDS = {
		item = { tab = "itemsTab", order = "itemSetOrderList", sets = "itemSets", active = "activeItemSetId", what = "item set" },
		skill = { tab = "skillsTab", order = "skillSetOrderList", sets = "skillSets", active = "activeSkillSetId", what = "skill set" },
		config = { tab = "configTab", order = "configSetOrderList", sets = "configSets", active = "activeConfigSetId", what = "configuration set" },
	}

	--- The index of the passive tree a client names, by index or title, as tree_get lists them; fails
	--- saying which to give. prefix as T.FindEntry's.
	function T.FindTree(build, ref, prefix)
		local entries = { }
		for index, spec in ipairs(build.treeTab.specList) do
			t_insert(entries, { key = index, label = T.Title(spec) })
		end
		return T.FindEntry(entries, ref, "tree", "index", prefix)
	end

	--- The id of the item, skill or configuration set (kind "item", "skill" or "config") a client names,
	--- by id or title; fails saying which to give. prefix as T.FindEntry's.
	function T.FindSet(build, kind, ref, prefix)
		local setKind = T.SET_KINDS[kind]
		local tab = build[setKind.tab]
		return T.FindSetId(tab[setKind.order], function(id)
			return T.Title(tab[setKind.sets][id])
		end, ref, setKind.what, prefix)
	end

	--- The title for a copy of a set: the one given, or the source's with " (Copy)", as the tabs name a
	--- copy; fails if it is not one the set managers' name box would take.
	function T.CopyTitle(source, name)
		if name == nil then
			name = source .. " (Copy)"
			if #name > T.SET_TITLE_LIMIT then
				T.Fail("'%s' would be over %d bytes as a copy's title; give the copy a 'name'.", name, T.SET_TITLE_LIMIT)
			end
		end
		return T.CheckSetTitle(name)
	end

	--- Where a set is in the order list, and the set left active once it is deleted: the active one,
	--- or, when it is the one deleted, the one before it (the set services' Delete).
	function T.AfterDelete(order, id, activeId)
		local orderIndex = isValueInArray(order, id)
		if id ~= activeId then
			return orderIndex, activeId
		end
		local rest = copyTable(order, true)
		t_remove(rest, orderIndex)
		return orderIndex, rest[m_max(1, orderIndex - 1)]
	end

	--- The entry a client names: by its number (a position or an id) or by its label, ignoring
	--- case, colour codes and spaces at either end. Fails saying which to give.
	--- entries: list of { key = number, label = string }; what: "skill group";
	--- keyName: "position" or "id"; prefix: put before a failure message (optional).
	function T.FindEntry(entries, ref, what, keyName, prefix)
		prefix = prefix or ""
		local function plain(text)
			return StripEscapes(tostring(text)):lower():match("^%s*(.-)%s*$")
		end
		if type(ref) == "number" then
			for _, entry in ipairs(entries) do
				if entry.key == ref then
					return entry.key
				end
			end
		elseif ref ~= nil then
			local found = { }
			for _, entry in ipairs(entries) do
				if plain(entry.label) == plain(ref) then
					t_insert(found, entry.key)
				end
			end
			if #found == 1 then
				return found[1]
			elseif found[1] then
				T.Fail("%sSeveral %ss are called '%s' (%ss %s); give the %s of the one meant.", prefix, what, ref, keyName, t_concat(found, ", "), keyName)
			end
		end
		if not entries[1] then
			T.Fail("%sThere are no %ss.", prefix, what)
		end
		local names = { }
		for _, entry in ipairs(entries) do
			t_insert(names, s_format("%d '%s'", entry.key, StripEscapes(tostring(entry.label))))
		end
		T.Fail("%sNo %s is '%s'. The %ss are: %s.", prefix, what, tostring(ref), what, t_concat(names, ", "))
	end
	T.DIALOG_OPEN = DIALOG_OPEN
	--- The largest result a tool returns unless it sets its own maxBytes.
	T.DEFAULT_MAX_BYTES = M.DEFAULT_MAX_BYTES

	--- Tick or untick a check box as a click does; returns whether it changed.
	function T.Tick(control, state)
		if (control.state and true or false) == state then
			return false
		end
		control.state = state
		control.changeFunc(state)
		return true
	end

	--- Register a tool.
	--- def: name, title, description, input (properties), required (list),
	---   readOnly, destructive, idempotent, openWorld (annotations),
	---   needsBuild (default true), modifies (changes the open build),
	---   replacesBuild, usesDialog (opens one of PoB's dialogs while it runs),
	---   maxBytes (largest result), run(args, ctx) -> result | nil, message | T.Defer(...)
	function T.Tool(def)
		assert(registry.staging, "T.Tool is only available while a tool file loads")
		prepareTool(def)
		for _, other in ipairs(registry.staging) do
			assert(other.name ~= def.name, "duplicate MCP tool " .. def.name)
		end
		t_insert(registry.staging, def)
		return def
	end

	--- Stop the tool with a message for the client.
	function T.Fail(message, ...)
		if select("#", ...) > 0 then
			message = s_format(message, ...)
		end
		error({ mcpFailure = message }, 0)
	end

	--- The open build, or fail with a message saying what to do.
	function T.Build()
		local build = main.modes["BUILD"]
		if main.mode ~= "BUILD" or not build or not build.targetVersion or not build.spec then
			T.Fail("No build is open in Path of Building (it shows the build list). Open one first.")
		end
		return build
	end

	--- Fail unless text is a Path of Building (PoE2) build, before anything is replaced
	--- (a load that fails shows PoB's full-screen error instead).
	function T.CheckBuildXML(xml)
		local parsed = type(xml) == "string" and common.xml.ParseXML(xml)
		if not parsed or type(parsed[1]) ~= "table" or parsed[1].elem ~= "PathOfBuilding2" then
			T.Fail("That is not a Path of Building (PoE2) build (no PathOfBuilding2 root element).")
		end
		for _, node in ipairs(parsed[1]) do
			if type(node) == "table" and node.elem == "Build" then
				return xml
			end
		end
		T.Fail("That is not a Path of Building (PoE2) build (no Build section).")
	end

	--- Page through a list. Returns the slice and paging details for the result.
	function T.Page(list, args, defaultLimit, maxLimit)
		local limit = m_min(m_max(m_floor(args.limit or defaultLimit), 1), maxLimit or 200)
		local offset = m_max(m_floor(args.offset or 0), 0)
		local slice = { }
		for i = offset + 1, m_min(offset + limit, #list) do
			t_insert(slice, list[i])
		end
		local page = { total = #list, offset = offset, returned = #slice }
		if offset + limit < #list then
			page.next_offset = offset + limit
		end
		return McpProtocol.Array(slice), page
	end

	--- Schema for the paging arguments T.Page reads.
	function T.PageArgs(defaultLimit, maxLimit)
		return {
			limit = { type = "integer", minimum = 1, maximum = maxLimit or 200, description = s_format("How many entries to return (default %d).", defaultLimit) },
			offset = { type = "integer", minimum = 0, description = "How many entries to skip, for the next page (next_offset from the previous result)." },
		}
	end

	--- A tool result that arrives later, for example when a download PoB runs finishes.
	--- starter(resolve) must eventually call resolve(result) or resolve(nil, message);
	--- work done in a callback goes through T.Settle. starter may return work(), which then
	--- gets a turn every frame until the call is answered (a failure in it answers the call).
	function T.Defer(starter, timeoutSeconds)
		return { mcpDeferred = starter, timeout = timeoutSeconds or 60 }
	end

	--- Whether a deferred call has been answered (or timed out), by the resolve its starter got.
	function T.Answered(resolve)
		local entry = registry.pendingByResolver[resolve]
		return not entry or entry.done == true
	end

	--- Run fn(...) and pass its result, or its failure, to a deferred tool's resolve.
	--- Nothing runs once the call was answered (for example, it timed out), and a
	--- tool that changes the build does not run while the user has a dialog open.
	function T.Settle(resolve, fn, ...)
		local entry = registry.pendingByResolver[resolve]
		if entry and entry.done then
			return
		end
		if entry and changesBuild(entry.def) and main.popups[1] then
			return resolve(nil, DIALOG_OPEN)
		end
		local ok, result = runClosingDialogs(fn, ...)
		if ok then
			return resolve(result)
		end
		resolve(nil, failureMessage(result))
	end

	return T
end

function Registry:Now()
	return (self.deps.clock or GetTime)()
end

--- Run a tool with the shared guards and report through finish(result) or finish(nil, message).
function Registry:Call(def, args, finish)
	if def.needsBuild ~= false then
		local ok, err = pcall(self.T.Build)
		if not ok then
			return finish(nil, failureMessage(err))
		end
	end
	if (changesBuild(def) or def.usesDialog) and main.popups[1] then
		return finish(nil, DIALOG_OPEN)
	end
	local ctx = { changed = false }
	function ctx:Changed()
		self.changed = true
	end
	-- The output before a change, to report what the change did. It is copied:
	-- PoB may reuse the same table for the next calculation (GlobalCache).
	local build = main.modes["BUILD"]
	local outputBefore
	if def.modifies and main.mode == "BUILD" and build.calcsTab and build.calcsTab.mainOutput then
		local output = build.calcsTab.mainOutput
		outputBefore = copyTable(output, true)
		outputBefore.Minion = output.Minion and copyTable(output.Minion, true)
	end

	local function complete(ok, result, message)
		if ctx.changed and main.mode == "BUILD" and build.targetVersion then
			-- Edits made here bypass the controls that would set these flags.
			build.modFlag = true
			build.buildFlag = true
			build:ProcessBuildFlag()
			if not ok or result == nil then
				message = (ok and (message or "the tool returned no result") or failureMessage(result)) .. CHANGES_STAY
				return finish(nil, message)
			end
			if outputBefore and type(result) == "table" and result.statChanges == nil then
				result.statChanges = statChanges(build, outputBefore, build.calcsTab.mainOutput)
			end
		end
		if not ok then
			return finish(nil, failureMessage(result))
		elseif result == nil then
			return finish(nil, message or "the tool returned no result")
		end
		local size = #McpProtocol.Encode(result)
		local limit = def.maxBytes or M.DEFAULT_MAX_BYTES
		if size > limit then
			return finish(nil, s_format("The result is %d KB, over this tool's %d KB limit. Ask for less: narrow the request, or page with limit and offset where the tool offers them.",
				m_ceil(size / 1024), m_floor(limit / 1024)) .. (ctx.changed and CHANGES_STAY or ""))
		end
		return finish(result)
	end

	-- The tool runs, and a deferred tool's starter with it, inside one bracket that
	-- closes the dialogs they opened.
	local deferred = false
	local ok, result, message = runClosingDialogs(function()
		local value, err = def.run(args, ctx)
		if type(value) == "table" and value.mcpDeferred then
			deferred = true
			-- complete answers through finish; if it raises before finish ran, answer with the failure.
			local answered, answer = false, finish
			finish = function(...)
				answered = true
				return answer(...)
			end
			self:StartDeferred(def, value, complete, function(err)
				if not answered then
					finish(nil, failureMessage(err) .. (ctx.changed and CHANGES_STAY or ""))
				end
			end)
			return
		end
		return value, err
	end)
	if ok and deferred then
		return
	end
	return complete(ok, result, message)
end

-- Wait for a deferred tool's answer; it completes exactly once, or fails on timeout.
-- fail(err) answers the call when complete itself raises.
function Registry:StartDeferred(def, deferred, complete, fail)
	local entry = { def = def, deadline = self:Now() + deferred.timeout * 1000, timeout = deferred.timeout }
	entry.resolve = function(value, err)
		if entry.done then
			return
		end
		entry.done = true
		for i, other in ipairs(self.pending) do
			if other == entry then
				t_remove(self.pending, i)
				break
			end
		end
		local completed, completeErr = pcall(complete, true, value, err)
		if not completed then
			ConPrintf("MCP server: %s", tostring(completeErr))
			local failed, failErr = pcall(fail or function() end, completeErr)
			if not failed then
				ConPrintf("MCP server: %s", tostring(failErr))
			end
		end
	end
	local resolver = function(value, err)
		entry.resolve(value, err)
	end
	self.pendingByResolver[resolver] = entry
	t_insert(self.pending, entry)
	local started, workOrError = pcall(deferred.mcpDeferred, resolver)
	if not started then
		entry.resolve(nil, failureMessage(workOrError))
	elseif type(workOrError) == "function" then
		entry.work = workOrError
	end
end

--- Called every frame by the server: gives deferred calls' work its turn, and fails
--- deferred calls that took too long.
function Registry:OnFrame()
	for i = #self.pending, 1, -1 do
		local entry = self.pending[i]
		if entry and entry.work and not entry.done then
			local ok, err = runClosingDialogs(entry.work)
			if not ok then
				entry.resolve(nil, failureMessage(err))
			end
		end
	end
	local now = self:Now()
	for i = #self.pending, 1, -1 do
		local entry = self.pending[i]
		if entry and now > entry.deadline then
			entry.resolve(nil, s_format("No answer within %d seconds; try again later.", entry.timeout))
		end
	end
end

--- Whether a deferred tool is still waiting for its answer.
function Registry:HasPending()
	return self.pending[1] ~= nil
end

--- Answer every deferred call still waiting with a failure, for example when the server stops.
function Registry:FailPending(message)
	for i = #self.pending, 1, -1 do
		local entry = self.pending[i]
		if entry then
			entry.resolve(nil, message)
		end
	end
end

-- The tool files, one per area of the window (Modules/McpTools/<name>.lua).
-- Each one loads on its own: a file that fails does not take the others down.
local TOOL_FILES = { "Build", "Config", "Skills", "Items", "Tree",
	"Compare",
	"Import",
	"Calcs",
	"Trade",
	"Loadouts",
	"Party",
	"Crafting",
}

--- A registry with every tool file loaded, as the server uses.
function M.Default()
	local registry = M.New()
	for _, name in ipairs(TOOL_FILES) do
		registry:Load(name, function(T)
			LoadModule("Modules/McpTools/" .. name, T)
		end)
	end
	return registry
end

return M

-- Path of Building
--
-- Module: MCP Tools - Party
-- The Party tab (other party members' auras, curses, warcries, link skills, stats and enemy
-- modifiers added to the open build) and the Import/Export tab's Export Support.
--
local T = ...

local t_insert = table.insert
local t_concat = table.concat
local t_sort = table.sort
local s_format = string.format

-- Builds from codes, links and the builds folder, read as build_open reads them (the Build tools load first).
local sources = assert(T.BuildSources, "the Party tools need the Build tools")

-- partyDestinations in PartyTab, without "All": each one's text box, the section of an exported
-- build it takes (PartyTab:Save's ExportedBuffs names) and the list of the party actor it fills.
local DESTINATIONS = {
	{ name = "Party Member Stats", box = "editPartyMemberStats", section = "PartyMemberStats" },
	{ name = "Aura", box = "editAuras", section = "Aura", actor = "Aura" },
	{ name = "Curse", box = "editCurses", section = "Curse", actor = "Curse" },
	{ name = "Warcry Skills", box = "editWarcries", section = "Warcry Skills", actor = "Warcry" },
	{ name = "Link Skills", box = "editLinks", section = "Link Skills", actor = "Link" },
	{ name = "EnemyConditions", box = "enemyCond", section = "EnemyConditions" },
	{ name = "EnemyMods", box = "enemyMods", section = "EnemyMods" },
}
local DESTINATION_NAMES = { "All" }
local BOX_NAMES = { }
local destinationByName = { }
for _, destination in ipairs(DESTINATIONS) do
	t_insert(DESTINATION_NAMES, destination.name)
	t_insert(BOX_NAMES, destination.name)
	destinationByName[destination.name] = destination
end

-- What PartyTab:Save exports when Export Support is on: the buffExports entry each section reads.
local EXPORTS = { { "PlayerMods", "PartyMemberStats" }, { "Aura", "Aura" }, { "Curse", "Curse" }, { "Warcry", "Warcry Skills" },
	{ "Link", "Link Skills" }, { "EnemyConditions", "EnemyConditions" }, { "EnemyMods", "EnemyMods" } }

local NO_EXPORT = "That build exports nothing for the Party tab: it was not saved with 'Export Support' on (Import/Export "
	.. "tab). Turn it on in that build (party_set exportSupport: true while it is open), then share or save it again."

local function lineCount(text)
	if text == "" then
		return 0
	end
	return select(2, text:gsub("\n", "\n")) + 1
end

-- The effects of one of the party actor's lists as PartyTab:ParseBuffs fills it: entries keyed by
-- kind (Aura, AuraDebuff, Curse, Warcry, Link, extraAura, otherEffects...) and then by name, Vaal
-- skills in a nested "Vaal" list; effect is the percentage the support's export gave.
local function actorEffects(list)
	local out = { }
	local function add(kind, name, entry)
		t_insert(out, {
			name = name,
			kind = kind,
			effect = kind ~= "extraAura" and tonumber(entry.effectMult) or nil,
			mark = entry.isMark or nil,
			mods = entry.modList and #entry.modList or 0,
		})
	end
	for kind, entries in pairs(list or { }) do
		if type(entries) == "table" then
			for name, entry in pairs(entries) do
				if type(entry) == "table" and entry.modList then
					add(kind, name, entry)
				elseif name == "Vaal" and type(entry) == "table" then
					for vaalName, vaalEntry in pairs(entry) do
						if type(vaalEntry) == "table" and vaalEntry.modList then
							add(kind, vaalName, vaalEntry)
						end
					end
				end
			end
		end
	end
	t_sort(out, function(a, b)
		if a.kind ~= b.kind then
			return a.kind < b.kind
		end
		return a.name < b.name
	end)
	return T.Array(out)
end

-- A mod's value as a result can carry it.
local function plainValue(value)
	local kind = type(value)
	if kind == "number" or kind == "boolean" or kind == "string" then
		return value
	end
	return nil
end

-- One destination as the tab holds it: its box's lines, what is in effect, and its text when asked.
local function destinationInfo(partyTab, destination, withText)
	local text = partyTab.controls[destination.box].buf
	local info = { name = destination.name, lines = lineCount(text) }
	local actor = partyTab.actor
	if destination.actor then
		local list = actor[destination.actor] or { }
		info.effects = actorEffects(list)
		if destination.actor == "Curse" then
			info.curseLimit = list.limit
		end
		info.active = next(list) ~= nil
	elseif destination.name == "Party Member Stats" then
		local stats = { }
		for key, value in pairs(actor.output or { }) do
			if type(value) == "number" then
				stats[key] = value
			elseif type(value) == "table" then
				for subKey, subValue in pairs(value) do
					if type(subValue) == "number" then
						stats[key .. "." .. subKey] = subValue
					end
				end
			end
		end
		local flags = { }
		for name in pairs(actor.modDB and actor.modDB.mods or { }) do
			t_insert(flags, name)
		end
		t_sort(flags)
		info.stats = T.Object(stats)
		info.flags = T.Array(flags)
		info.active = next(stats) ~= nil or flags[1] ~= nil
	else
		-- Both enemy boxes fill the same list; conditions are the flags ParseBuffs names Condition:Party:<name>.
		local conditions, mods = { }, { }
		for _, mod in ipairs(partyTab.enemyModList) do
			local condition = mod.name:match("^Condition:Party:(.+)$")
			if condition then
				t_insert(conditions, condition)
			elseif tostring(mod.source):match("^Party") then
				t_insert(mods, { name = mod.name, type = mod.type, value = plainValue(mod.value) })
			end
		end
		t_sort(conditions)
		if destination.name == "EnemyConditions" then
			info.conditions = T.Array(conditions)
			info.active = conditions[1] ~= nil
		else
			info.mods = T.Array(mods)
			info.active = mods[1] ~= nil
		end
	end
	if withText then
		info.text = text
	end
	return info
end

-- The sections the open build exports for other builds' Party tabs, as PartyTab:Save writes them, with their lines.
local function openBuildExports(build)
	local partyTab = build.partyTab
	if not partyTab.enableExportBuffs then
		return nil
	end
	build:ProcessBuildFlag()
	local exports = { }
	for _, pair in ipairs(EXPORTS) do
		local text = partyTab:exportBuffs(pair[1])
		if text ~= "" then
			t_insert(exports, { section = pair[2], lines = lineCount(text) })
		end
	end
	return T.Array(exports)
end

-- The Party tab as party_get reports it. text: a destination's name or "All" for the boxes' text;
-- withExports: list what the open build exports (which needs its calculation up to date).
local function partySummary(build, text, withExports)
	local partyTab = build.partyTab
	local result = {
		exportSupport = partyTab.enableExportBuffs == true,
		exports = withExports and openBuildExports(build) or nil,
		destinations = { },
	}
	local inactive, emptyBox = { }, { }
	-- Whether anything from the tab is in the calculation: false after 'Disable Party Effects' (until 'Rebuild All'),
	-- or when nothing was imported or every box is empty.
	result.effectsOn = false
	for _, destination in ipairs(DESTINATIONS) do
		local info = destinationInfo(partyTab, destination, text == "All" or text == destination.name)
		t_insert(result.destinations, info)
		if info.lines > 0 and not info.active then
			t_insert(inactive, destination.name)
		elseif info.lines == 0 and info.active then
			t_insert(emptyBox, destination.name)
		end
		result.effectsOn = result.effectsOn or info.active
	end
	result.destinations = T.Array(result.destinations)
	if not result.exportSupport then
		result.exportNote = "This build exports nothing for other builds' Party tabs: 'Export Support' (Import/Export tab) is off."
	end
	if inactive[1] then
		result.inactiveNote = s_format("Not in effect although their box has text: %s (after 'Disable Party Effects', Clear or "
			.. "a box replaced since; 'Rebuild All', party_set effects: true, applies the boxes again).", t_concat(inactive, ", "))
	end
	if emptyBox[1] then
		-- As in the window: Clear empties the Party Member Stats box but keeps its stats, and a box emptied by
		-- pasting keeps what it held until the tab reads the boxes again.
		result.emptyBoxNote = s_format("Still in effect although their box is empty: %s. Press Rebuild All (effects: true) or "
			.. "Disable Party Effects (effects: false) to stop them, as in the window.", t_concat(emptyBox, ", "))
	end
	return result
end

-- What the Party tab and Export Support hold, to tell whether a call changed anything.
local function fingerprint(build)
	local partyTab = build.partyTab
	local parts = { tostring(partyTab.enableExportBuffs == true) }
	local function walk(value)
		if type(value) == "table" then
			local entries = { }
			for key, entry in pairs(value) do
				t_insert(entries, { tostring(key), entry })
			end
			t_sort(entries, function(a, b) return a[1] < b[1] end)
			for _, entry in ipairs(entries) do
				t_insert(parts, entry[1])
				walk(entry[2])
			end
		else
			t_insert(parts, tostring(value))
		end
	end
	for _, destination in ipairs(DESTINATIONS) do
		local info = destinationInfo(partyTab, destination, true)
		info.lines = nil
		walk(info)
	end
	return t_concat(parts, "\0")
end

-- The ExportedBuffs sections of a build's Party tab, in the first Party element as the tab's import reads them.
local function exportedSections(xml)
	local parsed = common.xml.ParseXML(xml)
	local sections, set = { }, { }
	for _, tabNode in ipairs(parsed and parsed[1] or { }) do
		if type(tabNode) == "table" and tabNode.elem == "Party" then
			for _, node in ipairs(tabNode) do
				if type(node) == "table" and node.elem == "ExportedBuffs" and node.attrib.name and not set[node.attrib.name] then
					set[node.attrib.name] = true
					t_insert(sections, node.attrib.name)
				end
			end
			break
		end
	end
	return sections, set
end

-- The destinations a build's export fills when imported into a destination; fails when it fills none.
local function importedDestinations(xml, destinationName)
	local sections, set = exportedSections(xml)
	if not sections[1] then
		T.Fail(NO_EXPORT)
	end
	local filled = { }
	for _, destination in ipairs(DESTINATIONS) do
		if set[destination.section] and (destinationName == "All" or destinationName == destination.name) then
			t_insert(filled, destination.name)
		end
	end
	if not filled[1] then
		local names = { }
		for _, destination in ipairs(DESTINATIONS) do
			if set[destination.section] then
				t_insert(names, destination.name)
			end
		end
		T.Fail("That build exports nothing for '%s'; it exports: %s. Import it into one of those, or All; nothing was changed.",
			destinationName, t_concat(names, ", "))
	end
	return filled
end

-- Run fn with the tab's destination list and Append box set, as the user sets them before pressing
-- Import or Clear; both are put back after (they are saved with the build).
local function withControls(partyTab, destinationName, append, fn)
	local controls = partyTab.controls
	local saved = { controls.importCodeDestination.selIndex, controls.appendNotReplace.state }
	controls.importCodeDestination:SelByValue(destinationName)
	if append ~= nil then
		controls.appendNotReplace.state = append
	end
	local ok, err = pcall(fn)
	controls.importCodeDestination.selIndex, controls.appendNotReplace.state = saved[1], saved[2]
	if not ok then
		error(err, 0)
	end
end

-- The tab's Import button once its code box holds a valid code (the state importCodeHandle leaves);
-- the code box's own state is put back after, so what the user typed there stays.
local function pressImport(partyTab, xml, destinationName, append)
	local fields = { "importCodeSite", "importCodeXML", "importCodeValid", "importCodeDetail" }
	local saved = { }
	for _, field in ipairs(fields) do
		saved[field] = partyTab[field]
	end
	partyTab.importCodeSite = nil
	partyTab.importCodeXML = xml
	partyTab.importCodeValid = true
	local ok, err = pcall(withControls, partyTab, destinationName, append, partyTab.controls.importCodeGo.onClick)
	for _, field in ipairs(fields) do
		partyTab[field] = saved[field]
	end
	if not ok then
		error(err, 0)
	end
end

-- Text for one of the tab's boxes, as pasting it does: carriage returns dropped, characters outside ASCII
-- become '?'; other control characters (the box refuses a paste with them) are refused.
local function boxText(text)
	text = text:gsub("\r", ""):gsub("[\128-\255]", "?")
	if text:match("[^%C\t\n]") then
		T.Fail("The text has control characters other than line breaks and tabs, which the box does not take; give it without them.")
	end
	return text
end

-- Replace a box's text as selecting all of it and pasting does, so Ctrl+Z in the tab undoes it.
local function replaceBoxText(control, text)
	control.caret = #control.buf + 1
	control.sel = 1
	control:ReplaceSel(text)
end

------------------------------------------------------------------------------

T.Tool {
	name = "party_get",
	title = "Read the Party tab",
	description = "Reads the Party tab, which adds other party members' auras, curses, warcries, link skills, stats and enemy "
		.. "conditions and modifiers to the open build's calculations, from builds exported with 'Export Support'. For each of "
		.. "the tab's destinations (Party Member Stats, Aura, Curse, Warcry Skills, Link Skills, EnemyConditions, EnemyMods) it "
		.. "gives the lines in its box and what is in effect: each aura, curse, warcry or link with its effect in percent "
		.. "(the support's own), the party member stats and flags, the enemy conditions and modifiers; 'effectsOn' says whether "
		.. "anything from the tab is in effect (false after 'Disable Party Effects' until 'Rebuild All'). A box with text but "
		.. "nothing in effect (after 'Disable Party Effects', Clear, or a box replaced since) is named in inactiveNote; one "
		.. "still in effect with its box empty (Clear keeps the party member stats) in emptyBoxNote. It also says "
		.. "whether the open build itself has 'Export Support' on (Import/Export tab) and which sections it then exports for "
		.. "other builds' Party tabs. 'text' adds a destination's box text, or every box's with All.",
	readOnly = true,
	idempotent = true,
	-- Measured with the export of a real build (Grim Pillars, a level 93 Blood Mage, in spec/System/fixtures:
	-- party member stats, 20 enemy conditions, 7 enemy modifiers) imported into a new build: 1.3 KB, 2.3 KB with
	-- every box's text. A support with many auras and curses has a few lines per mod in its boxes, so the limit
	-- leaves room for several times that.
	maxBytes = 64 * 1024,
	input = {
		text = { type = "string", enum = DESTINATION_NAMES, description = "Include this destination's box text, or All for every box." },
	},
	run = function(args)
		local build = T.Build()
		return partySummary(build, args.text, true)
	end,
}

T.Tool {
	name = "party_set",
	title = "Change the Party tab",
	description = "Changes the Party tab as its controls do, in this order: 'clear' empties a destination's box (the Clear "
		.. "button with that destination chosen; as in the window, it stops the auras, curses, warcries and links it empties "
		.. "and all enemy conditions and modifiers, whatever the destination, until 'Rebuild All', but keeps the party member "
		.. "stats in effect until 'Rebuild All' or 'Disable Party Effects'; the result's emptyBoxNote names them); 'import' imports a party member's build into a destination as the Import button does, from exactly "
		.. "one of a build code (or build XML), a build link (Path of Building downloads it) or a saved build in the builds "
		.. "folder, replacing the destination's boxes or, with append, adding to them (curses and link skills still replace, "
		.. "as in the window); 'text' replaces one box's text as pasting into it does (it takes effect with 'Rebuild All'); "
		.. "'effects' false presses 'Disable Party Effects' (the boxes keep their text), true presses 'Rebuild All' (reads "
		.. "every box again); 'exportSupport' ticks or unticks the Import/Export tab's 'Export Support', so the open build's "
		.. "own code, link or file carries its auras, curses and the rest for other builds' Party tabs (the result then lists "
		.. "the sections it exports). The build imported must have been saved with 'Export Support' on; one without, or "
		.. "without anything for the destination chosen, is refused. Everything is checked before anything changes; clear and import go in separate calls. The tab's own "
		.. "destination list, Append box and code box are left as they were. The result is the tab as party_get reports it, "
		.. "what was imported and the side bar stats that moved.",
	destructive = true,
	modifies = true,
	openWorld = true,
	-- Measured as party_get, without the boxes' text: 1.5 KB for the Grim Pillars export imported into a new build.
	maxBytes = 32 * 1024,
	input = {
		clear = { type = "string", enum = DESTINATION_NAMES, description = "Empty this destination's box, or every box with All." },
		import = {
			type = "object",
			description = "Import a party member's build, saved with 'Export Support' on. Give exactly one of code, link or path.",
			properties = {
				code = { type = "string", maxLength = 2000000, description = "A build share code, or build XML." },
				link = { type = "string", maxLength = 500, description = "A build link Path of Building downloads, for example https://pobb.in/abc123." },
				path = { type = "string", description = "A saved build inside the builds folder, as builds_list returns it." },
				destination = { type = "string", enum = DESTINATION_NAMES, description = "Where it goes, as the tab's destination list (default All)." },
				append = { type = "boolean", description = "Add to what the destination holds instead of replacing it, as the Append box (default false)." },
			},
			additionalProperties = false,
		},
		text = {
			type = "object",
			description = "Replace one box's text, as pasting over it; 'Rebuild All' (effects: true) puts it in effect.",
			properties = {
				destination = { type = "string", enum = BOX_NAMES, description = "The box, by its destination." },
				value = { type = "string", maxLength = 200000, description = "The new text; empty to empty the box." },
			},
			required = { "destination", "value" },
			additionalProperties = false,
		},
		effects = { type = "boolean", description = "false: 'Disable Party Effects'. true: 'Rebuild All'." },
		exportSupport = { type = "boolean", description = "The Import/Export tab's 'Export Support' for the open build." },
	},
	run = function(args, ctx)
		local build = T.Build()
		local partyTab = build.partyTab
		if args.clear == nil and args.import == nil and args.text == nil and args.effects == nil and args.exportSupport == nil then
			T.Fail("Give what to change: clear, import, text, effects or exportSupport.")
		end
		if args.clear ~= nil and args.import ~= nil then
			T.Fail("Give clear and import in separate calls; an import without append already replaces the destination.")
		end
		if partyTab.importCodeFetching then
			T.Fail("The Party tab is downloading a build for its own Import button; wait for it to finish, then try again.")
		end
		local text = args.text and boxText(args.text.value)
		local import, source = args.import, nil
		local destinationName = import and (import.destination or "All")
		if import then
			local count = (import.code and 1 or 0) + (import.link and 1 or 0) + (import.path and 1 or 0)
			if count ~= 1 then
				T.Fail("Give 'import' exactly one of code, link or path.")
			end
			if import.code then
				source = { xml = sources.DecodeCode(import.code) }
			elseif import.path then
				local relative, xml = sources.ReadSaved(import.path)
				source = { xml = T.CheckBuildXML(xml), path = relative }
			else
				local link, site = sources.CheckedLink(import.link)
				source = { link = link, site = site }
			end
		end

		local function apply(xml)
			local result = { }
			local imported
			if xml then
				xml = xml:gsub("\r\n", "\n")
				imported = importedDestinations(xml, destinationName)
			end
			local before = fingerprint(build)
			if args.clear then
				withControls(partyTab, args.clear, nil, partyTab.controls.clear.onClick)
			end
			if xml then
				pressImport(partyTab, xml, destinationName, import.append == true)
				result.imported = { destination = destinationName, append = import.append == true, filled = T.Array(imported), path = source.path }
			end
			if text then
				replaceBoxText(partyTab.controls[destinationByName[args.text.destination].box], text)
			end
			if args.effects == false then
				partyTab.controls.removeEffects.onClick()
			elseif args.effects == true then
				partyTab.controls.rebuild.onClick()
			end
			if args.exportSupport ~= nil then
				T.Tick(build.importTab.controls.enablePartyExportBuffs, args.exportSupport)
			end
			if fingerprint(build) ~= before then
				ctx:Changed()
			else
				result.unchanged = true
			end
			for key, value in pairs(partySummary(build, nil, args.exportSupport ~= nil)) do
				result[key] = value
			end
			return result
		end

		if source and source.link then
			return sources.Download(source.link, source.site, function(xml)
				-- The tab belongs to the build open when the call was made.
				if T.Build() ~= build or build.partyTab ~= partyTab then
					T.Fail("Another build was opened while the build downloaded; nothing was imported.")
				end
				if partyTab.importCodeFetching then
					T.Fail("The Party tab started downloading a build for its own Import button; nothing was imported. Try again once it finished.")
				end
				local result = apply(xml)
				result.source = source.site.label
				return result
			end)
		end
		return apply(source and source.xml)
	end,
}

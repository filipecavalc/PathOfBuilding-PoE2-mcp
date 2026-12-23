-- Path of Building
--
-- Module: MCP Tools - Compare
-- The Compare tab: builds compared with the open one, their differences, and copying from them.
--
local T = ...

local t_insert = table.insert
local s_format = string.format
local m_max = math.max

local tradeHelpers = LoadModule("Classes/TradeHelpers")
local calcsHelpers = LoadModule("Classes/CompareCalcsHelpers")

-- Builds from codes, links and the builds folder, read as build_open reads them (the Build tools load first).
local sources = assert(T.BuildSources, "the Compare tools need the Build tools")

-- Remove PoB colour codes from display text.
local function clean(text)
	return text and StripEscapes(tostring(text))
end

-- The number of the comparison the tab shows, or nil when there is none.
local function shownIndex(ct)
	return ct.activeCompareIndex > 0 and ct.activeCompareIndex or nil
end

-- Put back the open build's window title, which a comparison's tree takes over when it loads or switches
-- (TreeTab:SetActiveSpec), as the tab itself does after those.
local function restoreTitle(build)
	if build.spec then
		build.spec:SetWindowTitleWithBuildClass()
	end
end

-- The comparison a client names, by number or label; without one, the one the tab shows.
-- Returns the entry and its number.
local function findComparison(ct, ref, prefix)
	if ref == nil then
		local entry = ct:GetActiveCompare()
		if not entry then
			T.Fail("%sThere are no comparisons in the Compare tab; add one with compare_set 'add'.", prefix or "")
		end
		return entry, ct.activeCompareIndex
	end
	local entries = { }
	for i, entry in ipairs(ct.compareEntries) do
		t_insert(entries, { key = i, label = entry.label })
	end
	local index = T.FindEntry(entries, ref, "comparison", "number", prefix)
	return ct.compareEntries[index], index
end

-- A comparison's calculation brought up to date, as the tab does before drawing it.
local function rebuilt(entry)
	if entry.buildFlag then
		entry:Rebuild()
	end
	return entry
end

-- A tab's sets in their order (item, skill and configuration sets), with the active one marked.
local function setList(order, sets, activeId)
	local list = { }
	for _, id in ipairs(order) do
		t_insert(list, { id = id, title = clean(sets[id] and sets[id].title or "Default"), active = id == activeId or nil })
	end
	return T.Array(list)
end

local function treeList(treeTab)
	local list = { }
	for index, spec in ipairs(treeTab.specList) do
		t_insert(list, { index = index, title = clean(spec.title or "Default"), version = treeVersions[spec.treeVersion] and treeVersions[spec.treeVersion].display or spec.treeVersion, active = index == treeTab.activeSpec or nil })
	end
	return T.Array(list)
end

-- The main skill as the tab's skill lists show it for a comparison (CompareEntry:RefreshSkillSelectControls).
local function mainSkillInfo(entry)
	local groups = entry.skillsTab.socketGroupList
	local group = groups[entry.mainSocketGroup] or groups[1]
	if not group then
		return nil
	end
	local info = { group = isValueInArray(groups, group), groupLabel = clean(group.displayLabel) }
	local activeSkill = group.displaySkillList and (group.displaySkillList[group.mainActiveSkill or 1] or group.displaySkillList[1])
	local effect = activeSkill and activeSkill.activeEffect
	if effect then
		local granted = effect.grantedEffect
		local src = effect.srcInstance
		info.activeSkill = clean(entry.calcsTab.calcs.getActiveSkillDisplayName(activeSkill))
		if granted.statSets and granted.statSets[1] then
			local index = src.statSet and src.statSet[granted.id] or 1
			info.statSet = clean(granted.statSets[index] and granted.statSets[index].label)
		end
		if granted.parts and #granted.parts > 1 then
			local part = granted.parts[src.skillPart or 1]
			info.part = clean(part and part.name)
		end
	end
	return info
end

-- What a comparison is: its label, character, sets and main skill.
local function entryInfo(ct, entry, index)
	rebuilt(entry)
	local spec = entry.spec
	return {
		number = index,
		label = clean(entry.label),
		class = spec and spec.curClassName,
		ascendancy = spec and spec.curAscendClassId ~= 0 and spec.curAscendClassName or nil,
		level = entry.characterLevel,
		shown = ct.activeCompareIndex == index,
		treeSets = treeList(entry.treeTab),
		itemSets = setList(entry.itemsTab.itemSetOrderList, entry.itemsTab.itemSets, entry.itemsTab.activeItemSetId),
		skillSets = setList(entry.skillsTab.skillSetOrderList, entry.skillsTab.skillSets, entry.skillsTab.activeSkillSetId),
		configSets = setList(entry.configTab.configSetOrderList, entry.configTab.configSets, entry.configTab.activeConfigSetId),
		mainSkill = mainSkillInfo(entry),
	}
end

-- What the tab's set and skill lists change on a comparison, to put back when a later choice cannot be made.
local function saveSelection(entry)
	local saved = {
		spec = entry.treeTab.activeSpec, itemSet = entry.itemsTab.activeItemSetId, skillSet = entry.skillsTab.activeSkillSetId,
		configSet = entry.configTab.activeConfigSetId, mainSocketGroup = entry.mainSocketGroup, groups = { },
	}
	for _, skillSet in pairs(entry.skillsTab.skillSets) do
		for _, group in ipairs(skillSet.socketGroupList or { }) do
			local gems = { }
			for _, gem in ipairs(group.gemList or { }) do
				gems[gem] = { statSet = gem.statSet and copyTable(gem.statSet), skillPart = gem.skillPart }
			end
			saved.groups[group] = { mainActiveSkill = group.mainActiveSkill, gems = gems }
		end
	end
	return saved
end

local function restoreSelection(build, entry, saved)
	if entry.treeTab.activeSpec ~= saved.spec then
		entry.treeTab:SetActiveSpec(saved.spec)
	end
	if entry.itemsTab.activeItemSetId ~= saved.itemSet then
		entry.itemsTab:SetActiveItemSet(saved.itemSet)
	end
	if entry.skillsTab.activeSkillSetId ~= saved.skillSet then
		entry.skillsTab:SetActiveSkillSet(saved.skillSet)
	end
	if entry.configTab.activeConfigSetId ~= saved.configSet then
		entry.configTab:SetActiveConfigSet(saved.configSet)
	end
	entry.mainSocketGroup = saved.mainSocketGroup
	for group, groupSaved in pairs(saved.groups) do
		group.mainActiveSkill = groupSaved.mainActiveSkill
		for gem, gemSaved in pairs(groupSaved.gems) do
			gem.statSet, gem.skillPart = gemSaved.statSet, gemSaved.skillPart
		end
	end
	entry:Rebuild()
	restoreTitle(build)
end

local function isShown(control)
	if type(control.shown) == "function" then
		return control.shown()
	end
	return control.shown
end

-- The choices a list of the tab offers, for T.FindEntry; a placeholder such as "<No skills added yet>" is not one.
local function listChoices(control)
	local entries = { }
	if isShown(control) then
		for index, item in ipairs(control.list) do
			local label = type(item) == "table" and item.label or item
			if not StripEscapes(tostring(label)):match("^<.*>$") then
				t_insert(entries, { key = index, label = label })
			end
		end
	end
	return entries
end

-- The comparison's main skill lists, top to bottom, as the tab shows them (CompareTab:UpdateSetSelectors).
local MAIN_SKILL_LISTS = {
	{ field = "group", control = "cmpSocketGroup" },
	{ field = "activeSkill", control = "cmpMainSkill" },
	{ field = "statSet", control = "cmpStatSet" },
	{ field = "part", control = "cmpSkillPart" },
}

-- Choose the shown comparison's sets and main skill through the tab's lists, as picks in them do. Sets are
-- named before anything changes; the main skill lists depend on the choices above them, so if one is not
-- offered, everything is put back before failing.
local function chooseSets(build, ct, entry, args)
	local controls = ct.controls
	local picks = { }
	if args.treeSet ~= nil then
		local entries = { }
		for index, spec in ipairs(entry.treeTab.specList) do
			t_insert(entries, { key = index, label = spec.title or "Default" })
		end
		t_insert(picks, { control = controls.compareSpecSelect, index = T.FindEntry(entries, args.treeSet, "tree set", "index", "treeSet: ") })
	end
	local function pickSet(ref, tab, order, sets, control, what, field)
		if ref == nil then
			return
		end
		local id = T.FindSetId(tab[order], function(setId) return tab[sets][setId].title or "Default" end, ref, what, field .. ": ")
		t_insert(picks, { control = control, index = isValueInArray(tab[order], id) })
	end
	pickSet(args.itemSet, entry.itemsTab, "itemSetOrderList", "itemSets", controls.compareItemSetSelect, "item set", "itemSet")
	pickSet(args.skillSet, entry.skillsTab, "skillSetOrderList", "skillSets", controls.compareSkillSetSelect, "skill set", "skillSet")
	pickSet(args.configSet, entry.configTab, "configSetOrderList", "configSets", controls.compareConfigSetSelect, "configuration set", "configSet")
	if not picks[1] and not args.mainSkill then
		return
	end
	local saved = saveSelection(entry)
	local ok, err = pcall(function()
		for _, pick in ipairs(picks) do
			pick.control.selFunc(pick.index, pick.control.list[pick.index])
		end
		for _, list in ipairs(MAIN_SKILL_LISTS) do
			local ref = args.mainSkill and args.mainSkill[list.field]
			if ref ~= nil then
				rebuilt(entry)
				-- The refresh shows the stat set list only for a skill, but never hides it again.
				controls.cmpStatSet.shown = false
				ct:UpdateSetSelectors(entry)
				local control = controls[list.control]
				local index = T.FindEntry(listChoices(control), ref, list.field .. " choice", "position", "mainSkill." .. list.field .. ": ")
				control.selFunc(index, control.list[index])
			end
		end
		rebuilt(entry)
	end)
	if not ok then
		local restored, restoreErr = pcall(restoreSelection, build, entry, saved)
		if not restored then
			ConPrintf("MCP server: could not put a comparison's choices back: %s", tostring(restoreErr))
		end
		error(err, 0)
	end
end

local function comparisonList(ct)
	local list = { }
	for i, entry in ipairs(ct.compareEntries) do
		t_insert(list, entryInfo(ct, entry, i))
	end
	return T.Array(list)
end

-- Add a comparison from build XML through the tab's import (CompareTab:ImportBuild); it becomes the one shown.
local function addComparison(build, xml, label)
	local ct = build.compareTab
	if not ct:ImportBuild(xml, label) then
		-- ImportBuild puts the title back only when it adds the build.
		restoreTitle(build)
		T.Fail("Path of Building could not calculate that build, so it was not added.")
	end
	return #ct.compareEntries
end

local ADD_INPUT = {
	type = "object",
	description = "Add a comparison, as the tab's Import... does; it becomes the one the tab shows. Give exactly one of code, link, path or current.",
	properties = {
		code = { type = "string", maxLength = 2000000, description = "A build share code, or build XML." },
		link = { type = "string", maxLength = 500, description = "A build link Path of Building downloads, for example https://pobb.in/abc123." },
		path = { type = "string", description = "A saved build inside the builds folder, as builds_list returns it, for example 'Guides/Witch.xml'." },
		current = { type = "boolean", description = "A copy of the open build as it is now, unsaved changes included, to try changes against." },
		name = { type = "string", maxLength = 100, description = "The label the tab shows for it, at most 100 bytes as the import box takes (default as the window: 'Imported build', 'Imported from <site>', the saved build's name, 'Imported comparison' for a copy of the open build)." },
	},
	additionalProperties = false,
}

-- The source of an addition, its XML (or the link to download) and the label the window gives it.
local function addSource(build, add)
	local count = (add.code and 1 or 0) + (add.link and 1 or 0) + (add.path and 1 or 0) + (add.current and 1 or 0)
	if count ~= 1 then
		T.Fail("Give 'add' exactly one of code, link, path or current.")
	end
	if add.name ~= nil then
		T.CheckSetTitle(add.name)
	end
	if add.code then
		return { xml = sources.DecodeCode(add.code), label = add.name or "Imported build" }
	elseif add.path then
		local relative, xml = sources.ReadSaved(add.path)
		return { xml = T.CheckBuildXML(xml), label = add.name or relative:match("([^/]+)%.[xX][mM][lL]$") }
	elseif add.current then
		-- As the open build's own code imported with the Import tab's "Import as comparison".
		build:ProcessBuildFlag()
		return { xml = build:SaveDB("code"), label = add.name or "Imported comparison" }
	end
	local link, site = sources.CheckedLink(add.link)
	return { link = link, site = site, label = add.name or ("Imported from " .. site.label) }
end

T.Tool {
	name = "compare_set",
	title = "Change the Compare tab",
	description = "Changes the builds the Compare tab compares the open build with, as the tab's own controls do. 'add' loads "
		.. "another build from exactly one of a build code, a build link (Path of Building downloads it), a saved build in the "
		.. "builds folder, or 'current' (a copy of the open build as it is now, to try changes against); it becomes the one the "
		.. "tab shows. 'remove' (on its own) drops one, as the Remove button. 'comparison' picks the one the tab shows; "
		.. "'treeSet', 'itemSet', 'skillSet', 'configSet' and 'mainSkill' choose the shown comparison's sets and main skill, "
		.. "as the lists above the tab's views (the open build's own sets change with the other tools). Comparisons are kept "
		.. "only while the build is open: they are not saved with it and do not mark it unsaved. Every choice is checked "
		.. "before any is made. The result lists the comparisons as compare_get does.",
	destructive = true,
	openWorld = true,
	input = {
		add = ADD_INPUT,
		remove = { type = { "integer", "string" }, description = "Remove a comparison, by number or label (compare_get lists them), as the tab's Remove; on its own." },
		comparison = { type = { "integer", "string" }, description = "The comparison the tab shows, by number or label, as the 'Compare with' list; the sets and main skill given apply to it." },
		treeSet = { type = { "integer", "string" }, description = "The shown comparison's passive tree, by index or title (compare_get lists them)." },
		itemSet = { type = { "integer", "string" }, description = "The shown comparison's item set, by id or title." },
		skillSet = { type = { "integer", "string" }, description = "The shown comparison's skill set, by id or title." },
		configSet = { type = { "integer", "string" }, description = "The shown comparison's configuration set, by id or title." },
		mainSkill = {
			type = "object",
			description = "The shown comparison's main skill, as the tab's 'Skill:' lists choose it, each by position or the label shown; each list depends on the choices above it.",
			properties = {
				group = { type = { "integer", "string" }, description = "The skill group." },
				activeSkill = { type = { "integer", "string" }, description = "The group's active skill." },
				statSet = { type = { "integer", "string" }, description = "The skill's stat set." },
				part = { type = { "integer", "string" }, description = "The skill part, for skills that have parts." },
			},
			additionalProperties = false,
		},
	},
	run = function(args)
		local build = T.Build()
		local ct = build.compareTab
		if args.remove ~= nil then
			for name in pairs(args) do
				if name ~= "remove" then
					T.Fail("Remove a comparison on its own, then make other changes in another call.")
				end
			end
			local entry, index = findComparison(ct, args.remove)
			ct:RemoveBuild(index)
			return {
				removed = clean(entry.label),
				shown = shownIndex(ct),
				comparisons = comparisonList(ct),
			}
		end
		local choosing = args.treeSet ~= nil or args.itemSet ~= nil or args.skillSet ~= nil or args.configSet ~= nil or args.mainSkill ~= nil
		if args.add and (args.comparison ~= nil or choosing) then
			T.Fail("An added comparison becomes the one shown; choose its sets and main skill in another call.")
		end
		local showIndex
		if args.comparison ~= nil then
			showIndex = select(2, findComparison(ct, args.comparison))
		end
		if not args.add and showIndex == nil and not choosing then
			T.Fail("Give what to change: 'add', 'remove', 'comparison', the sets or 'mainSkill'.")
		end
		local function apply(xml, label)
			local result = { }
			if choosing then
				local entry = showIndex and ct.compareEntries[showIndex] or findComparison(ct, nil)
				local previous = ct.activeCompareIndex
				ct.activeCompareIndex = showIndex or previous
				local ok, err = pcall(chooseSets, build, ct, rebuilt(entry), args)
				if not ok then
					ct.activeCompareIndex = previous
					error(err, 0)
				end
			end
			if showIndex then
				-- As choosing it in the 'Compare with' list.
				ct.controls.compareBuildSelect.selFunc(showIndex, ct.controls.compareBuildSelect.list[showIndex])
			end
			if xml then
				result.added = addComparison(build, xml, label)
			end
			-- The lists show the choices made, as the next frame would.
			ct:UpdateBuildSelector()
			if ct:GetActiveCompare() then
				ct:UpdateSetSelectors(ct:GetActiveCompare())
			end
			result.shown = shownIndex(ct)
			result.comparisons = comparisonList(ct)
			return result
		end
		local source = args.add and addSource(build, args.add)
		if source and source.link then
			return sources.Download(source.link, source.site, function(xml)
				-- The tab belongs to the build open when the call was made.
				if T.Build() ~= build or build.compareTab ~= ct then
					T.Fail("Another build was opened while the build downloaded; nothing was added.")
				end
				local result = apply(xml, source.label)
				result.source = source.site.label
				return result
			end)
		end
		return apply(source and source.xml, source and source.label)
	end,
}

-- What fn draws with DrawString, as { x, y, text } in the order drawn: the tab's own text without drawing it.
local function drawnText(fn, ...)
	local drawn = { }
	local drawString = _G.DrawString
	_G.DrawString = function(x, y, align, height, font, text)
		t_insert(drawn, { x = x, y = y, text = clean(text) })
	end
	local ok, err = pcall(fn, ...)
	_G.DrawString = drawString
	if not ok then
		error(err, 0)
	end
	return drawn
end

-- What the Summary view reads for a build (CompareTab:DrawSummary): the minion's output and actor when the main skill is a
-- minion skill, else the build's output and its player. Returns the output, the actor and whether it is the minion.
local function summarySide(env, output)
	local player = env and env.player
	local minion = player and player.mainSkill and player.mainSkill.minion and env.minion
	if minion then
		return minion.output or output, minion, true
	end
	return output, player, false
end

-- The Summary view's stat rows, as CompareTab:DrawStatList writes them: it is run with a DrawString that
-- keeps the text instead of drawing it, so the rows, their order and their wording are the tab's own.
local function statRows(build, entry, onlyDifferences)
	local ct = build.compareTab
	local pOutput, pActor, pMinion = summarySide(build.calcsTab.mainEnv, build.calcsTab.mainOutput)
	local cOutput, cActor, cMinion = summarySide(entry.calcsTab.mainEnv, entry:GetOutput())
	if not pOutput or not cOutput then
		return T.Array({ })
	end
	local displayStats = (pMinion or cMinion) and build.minionDisplayStats or build.displayStats
	-- Drawn at x 1 to 4: the columns
	local columns = { "stat", "yours", "compared", "difference" }
	local byY, order = { }, { }
	for _, drawn in ipairs(drawnText(ct.DrawStatList, ct, 0, displayStats, pOutput, cOutput, pActor, cActor, 1, 4, 2, 3)) do
		local column = columns[drawn.x]
		if column then
			if not byY[drawn.y] then
				byY[drawn.y] = { }
				t_insert(order, drawn.y)
			end
			byY[drawn.y][column] = drawn.text
		end
	end
	local rows = { }
	for _, y in ipairs(order) do
		local row = byY[y]
		-- A label-only row (such as an immunity) shows "-" on the side that lacks it.
		local differs = row.difference ~= nil or row.yours ~= row.compared
		if differs or not onlyDifferences then
			row.stat = row.stat and row.stat:gsub(":$", "")
			t_insert(rows, row)
		end
	end
	return T.Array(rows)
end

------------------------------------------------------------------------------
-- The tab's views: Tree, Items, Skills, Calcs and Config
------------------------------------------------------------------------------

local function isStart(node)
	return node.type == "ClassStart" or node.type == "AscendClassStart"
end

-- Which list of the tree section a passive only one side has goes in; small passives are only counted.
local function passiveKind(node)
	if node.ascendancyName then
		return "ascendancy"
	elseif node.type == "Keystone" then
		return "keystones"
	elseif node.type == "Notable" then
		return "notables"
	elseif node.type == "Socket" then
		return "jewelSockets"
	end
end

local TREE_NODES_PAGE = 100
local TREE_NODES_MAX = 200

-- The Tree view's overlay as data: the passives only one side has allocated, those both have in other
-- weapon sets (0 is the main tree), and the attribute nodes both have with another attribute chosen.
local function compareTree(build, entry, args)
	local pSpec, cSpec = build.spec, entry.spec
	local function side()
		return { keystones = { }, notables = { }, ascendancy = { }, jewelSockets = { }, smallPassives = 0 }
	end
	local result = {
		yoursTree = clean(pSpec.title or "Default"),
		comparedTree = clean(cSpec.title or "Default"),
		onlyYours = side(),
		onlyCompared = side(),
		weaponSets = { },
		attributes = { },
	}
	local nodes = { }
	local function only(spec, other, list, sideName)
		local ids = { }
		for id, node in pairs(spec.allocNodes) do
			if not isStart(node) and not other.allocNodes[id] then
				t_insert(ids, id)
			end
		end
		table.sort(ids)
		for _, id in ipairs(ids) do
			local node = spec.allocNodes[id]
			local kind = passiveKind(node)
			if kind then
				t_insert(list[kind], { id = id, name = clean(node.dn) })
			else
				list.smallPassives = list.smallPassives + 1
			end
			if args.treeNodes then
				t_insert(nodes, { id = id, name = clean(node.dn), type = node.type, ascendancy = node.ascendancyName, side = sideName })
			end
		end
	end
	only(pSpec, cSpec, result.onlyYours, "yours")
	only(cSpec, pSpec, result.onlyCompared, "compared")
	local both = { }
	for id, node in pairs(pSpec.allocNodes) do
		if not isStart(node) and cSpec.allocNodes[id] then
			t_insert(both, id)
		end
	end
	table.sort(both)
	for _, id in ipairs(both) do
		local pNode, cNode = pSpec.allocNodes[id], cSpec.allocNodes[id]
		if (pNode.allocMode or 0) ~= (cNode.allocMode or 0) then
			t_insert(result.weaponSets, { id = id, name = clean(pNode.dn), yours = pNode.allocMode or 0, compared = cNode.allocMode or 0 })
		end
		local base = pSpec.tree.nodes[id]
		if base and base.isAttribute and clean(pNode.dn) ~= clean(cNode.dn) then
			t_insert(result.attributes, { id = id, yours = clean(pNode.dn), compared = clean(cNode.dn) })
		end
	end
	for _, name in ipairs({ "keystones", "notables", "ascendancy", "jewelSockets" }) do
		result.onlyYours[name] = T.Array(result.onlyYours[name])
		result.onlyCompared[name] = T.Array(result.onlyCompared[name])
	end
	result.weaponSets = T.Array(result.weaponSets)
	result.attributes = T.Array(result.attributes)
	result.inBoth = #both
	if args.treeNodes then
		result.nodes, result.page = T.Page(nodes, args.treeNodes, TREE_NODES_PAGE, TREE_NODES_MAX)
	end
	return result
end

-- The Items view's slots in its order (CompareTab:DrawItems), then the jewel sockets either side fills.
local BASE_SLOTS = { "Weapon 1", "Weapon 2", "Weapon 1 Swap", "Weapon 2 Swap", "Helmet", "Body Armour", "Gloves", "Boots", "Amulet", "Ring 1", "Ring 2", "Belt", "Flask 1", "Flask 2", "Charm 1", "Charm 2", "Charm 3" }

local function itemSlots(build, entry)
	local ct = build.compareTab
	local slots = { }
	local names = copyTable(BASE_SLOTS)
	-- Charm 4 and up to the larger charm limit of the two builds
	local primaryLimit = build.calcsTab.mainOutput.CharmLimit or 0
	local compareLimit = entry.calcsTab and entry.calcsTab.mainOutput and entry.calcsTab.mainOutput.CharmLimit or 0
	for index = 4, m_max(primaryLimit, compareLimit) do
		t_insert(names, "Charm " .. index)
	end
	local itemIdx = 12
	if ct:ShouldShowRing3(entry) then
		t_insert(names, itemIdx, "Ring 3")
		itemIdx = itemIdx + 1
	end
	if ct:ShouldShowProsperosCoins(entry) then
		t_insert(names, itemIdx, "Prospero's Coin 1")
		t_insert(names, itemIdx + 1, "Prospero's Coin 2")
	end
	-- Weapon Set 3's slots when either build has it
	for _, side in ipairs({ build, entry }) do
		if side.itemsTab and side.itemsTab:GetWeaponSetCount() == 3 then
			t_insert(names, 5, "Weapon 1 Set 3")
			t_insert(names, 6, "Weapon 2 Set 3")
			break
		end
	end
	local pEnv = build.calcsTab.mainEnv
	local primaryHasRing3 = pEnv and pEnv.modDB:Flag(nil, "AdditionalRingSlot")
	local function itemIn(tab, slotName)
		local slot = tab.slots[slotName]
		return slot and tab.items[slot.selItemId]
	end
	for _, name in ipairs(names) do
		t_insert(slots, {
			slot = name,
			pItem = itemIn(build.itemsTab, name),
			cItem = itemIn(entry.itemsTab, name),
			-- The tab shows "Missing slot" for Ring 3 when the open build has no third ring slot, and for a charm slot
			-- the open build does not show.
			notes = name == "Ring 3" and not primaryHasRing3 and { "The open build has no Ring 3 slot." }
				or name:match("^Charm") and not (build.itemsTab.slots[name] and build.itemsTab.slots[name]:IsShown()) and { "The open build has no " .. name .. " slot." }
				or nil,
		})
	end
	for _, jewel in ipairs(ct:GetJewelComparisonSlots(entry)) do
		local notes = { }
		if jewel.pItem and not jewel.pNodeAllocated then
			t_insert(notes, "Your tree does not allocate this socket.")
		end
		if jewel.cItem and not jewel.cNodeAllocated then
			t_insert(notes, "The comparison's tree does not allocate this socket.")
		end
		t_insert(slots, { slot = clean(jewel.label), nodeId = jewel.nodeId, pItem = jewel.pItem, cItem = jewel.cItem, notes = notes[1] and notes or nil })
	end
	return slots
end

-- The Items view as data: per slot the item on each side and the tab's difference mark; one slot's items
-- in full on request, with each mod line marked as the expanded mode marks it against the other side.
local function itemInfo(item)
	return item and { name = clean(item.name), base = clean(item.baseName), rarity = item.rarity }
end

-- The slot itemSlot names: a slot's name, a jewel socket's label, or "Jewel <node id>".
local function findItemSlot(slots, ref, argName)
	local found, names = { }, { }
	for _, slot in ipairs(slots) do
		t_insert(names, slot.nodeId and s_format("'%s' (Jewel %d)", slot.slot, slot.nodeId) or "'" .. slot.slot .. "'")
		if ref:lower() == slot.slot:lower() or (slot.nodeId and ref:lower() == ("jewel " .. slot.nodeId)) then
			t_insert(found, slot)
		end
	end
	if #found == 1 then
		return found[1]
	elseif found[1] then
		local ids = { }
		for _, slot in ipairs(found) do
			t_insert(ids, "Jewel " .. slot.nodeId)
		end
		T.Fail("%s: several jewel sockets are called '%s'; give one of %s.", argName, ref, table.concat(ids, ", "))
	end
	T.Fail("%s: no slot is '%s'. The slots are: %s.", argName, ref, table.concat(names, ", "))
end

local function compareItems(build, entry, onlyDifferences, listSlots, slotName)
	local ct = build.compareTab
	local slots = itemSlots(build, entry)
	local result = { }
	if slotName then
		local slot = findItemSlot(slots, slotName, "itemSlot")
		local function lines(item, other)
			local list = { }
			for _, drawn in ipairs(drawnText(ct.DrawItemExpanded, ct, item, 0, 0, 0, tradeHelpers.buildModMap(other))) do
				t_insert(list, drawn.text)
			end
			return T.Array(list)
		end
		result.slot = { slot = slot.slot, nodeId = slot.nodeId, yours = lines(slot.pItem, slot.cItem), compared = lines(slot.cItem, slot.pItem), notes = slot.notes }
	end
	if listSlots then
		local list = { }
		for _, slot in ipairs(slots) do
			local difference = clean(tradeHelpers.getSlotDiffLabel(slot.pItem, slot.cItem))
			if not onlyDifferences or (difference ~= "(match)" and difference ~= "(both empty)") then
				t_insert(list, {
					slot = slot.slot,
					nodeId = slot.nodeId,
					yours = itemInfo(slot.pItem),
					compared = itemInfo(slot.cItem),
					difference = difference,
					notes = slot.notes,
				})
			end
		end
		result.slots = T.Array(list)
	end
	return result
end

-- The Skills view as data (CompareTab:DrawSkills): groups paired by the gems they share, best pairs first,
-- and each pair's gems aligned as the view lines them up: shared gems, then '+' gems only that side has,
-- then '-' gems only the other side has.
local function gemName(gem)
	return gem.grantedEffect and gem.grantedEffect.name or gem.nameSpec
end

local function gemNameSet(group)
	local set = { }
	for _, gem in ipairs(group.gemList or { }) do
		local name = gemName(gem)
		if name then
			set[name] = true
		end
	end
	return set
end

local function similarity(a, b)
	local union, shared = 0, 0
	local all = { }
	for name in pairs(a) do all[name] = true end
	for name in pairs(b) do all[name] = true end
	for name in pairs(all) do
		union = union + 1
		if a[name] and b[name] then
			shared = shared + 1
		end
	end
	return union == 0 and 0 or shared / union
end

local function gemText(entry)
	if entry.status == "missing" then
		return "- " .. entry.name
	end
	local gem = entry.gem
	local granted = gem.grantedEffect or (gem.gemData and gem.gemData.grantedEffect)
	local isSupport = granted and granted.support
	local levelText = (not isSupport and gem.level) and (" " .. gem.level) or ""
	local qualityText = gem.quality and ((isSupport and " " or "/") .. gem.quality) or ""
	return clean((entry.status == "additional" and "+ " or "") .. (gemName(gem) or "?") .. levelText .. qualityText)
end

-- After the gems both groups have, a side's list goes on with the gems only that group has ('+'), then, when both sides
-- have a group, the names of those only the other has ('-'), by name.
local function addUnshared(list, group, set, otherGroup, otherSet)
	for _, gem in ipairs(group and group.gemList or { }) do
		local name = gemName(gem)
		if name and not otherSet[name] then
			t_insert(list, { gem = gem, name = name, status = "additional" })
		end
	end
	if not group or not otherGroup then
		return
	end
	local missing = { }
	for name in pairs(otherSet) do
		if not set[name] then
			t_insert(missing, name)
		end
	end
	table.sort(missing)
	for _, name in ipairs(missing) do
		t_insert(list, { name = name, status = "missing" })
	end
end

local function alignedGems(pGroup, cGroup, pSet, cSet)
	local pList, cList = { }, { }
	local cByName = { }
	for _, gem in ipairs(cGroup and cGroup.gemList or { }) do
		local name = gemName(gem)
		if name and pSet[name] and not cByName[name] then
			cByName[name] = gem
		end
	end
	local emitted = { }
	for _, gem in ipairs(pGroup and pGroup.gemList or { }) do
		local name = gemName(gem)
		if name and cSet[name] and not emitted[name] then
			emitted[name] = true
			t_insert(pList, { gem = gem, name = name, status = "common" })
			t_insert(cList, { gem = cByName[name], name = name, status = "common" })
		end
	end
	addUnshared(pList, pGroup, pSet, cGroup, cSet)
	addUnshared(cList, cGroup, cSet, pGroup, pSet)
	local function texts(list)
		local out = { }
		for _, item in ipairs(list) do
			t_insert(out, gemText(item))
		end
		return out
	end
	return texts(pList), texts(cList)
end

local function compareSkills(build, entry, onlyDifferences)
	local pGroups, cGroups = build.skillsTab.socketGroupList, entry.skillsTab.socketGroupList
	local pSets, cSets = { }, { }
	for i, group in ipairs(pGroups) do pSets[i] = gemNameSet(group) end
	for i, group in ipairs(cGroups) do cSets[i] = gemNameSet(group) end
	local scores = { }
	for pi = 1, #pGroups do
		for ci = 1, #cGroups do
			local score = similarity(pSets[pi], cSets[ci])
			if score > 0 then
				t_insert(scores, { p = pi, c = ci, score = score })
			end
		end
	end
	-- Best first; equal scores in group order, so that the answer is the same every time
	table.sort(scores, function(a, b)
		if a.score ~= b.score then
			return a.score > b.score
		end
		return a.p < b.p or (a.p == b.p and a.c < b.c)
	end)
	local matched, pMatched, cMatched = { }, { }, { }
	for _, score in ipairs(scores) do
		if not pMatched[score.p] and not cMatched[score.c] then
			t_insert(matched, { p = score.p, c = score.c })
			pMatched[score.p], cMatched[score.c] = true, true
		end
	end
	for i = 1, #pGroups do
		if not pMatched[i] then t_insert(matched, { p = i }) end
	end
	for i = 1, #cGroups do
		if not cMatched[i] then t_insert(matched, { c = i }) end
	end
	local function groupLabel(group, index)
		local label = group.displayLabel or group.label or ("Group " .. index)
		return clean(group.slot and (label .. " (" .. group.slot .. ")") or label)
	end
	local list = { }
	for _, pair in ipairs(matched) do
		local pGroup, cGroup = pair.p and pGroups[pair.p], pair.c and cGroups[pair.c]
		local pGems, cGems = alignedGems(pGroup, cGroup, pair.p and pSets[pair.p] or { }, pair.c and cSets[pair.c] or { })
		local differs = not pGroup or not cGroup or table.concat(pGems, "\n") ~= table.concat(cGems, "\n")
		if differs or not onlyDifferences then
			t_insert(list, {
				yours = pGroup and { group = pair.p, label = groupLabel(pGroup, pair.p), gems = T.Array(pGems) },
				compared = cGroup and { group = pair.c, label = groupLabel(cGroup, pair.c), gems = T.Array(cGems) },
			})
		end
	end
	return { groups = T.Array(list) }
end

-- Whether a Calcs row reads the same for both builds: its value, its modifiers and its breakdown
-- (CompareTab's calcRowMatchesBetweenBuilds, which decides what "Show only differences" hides).
local function calcRowMatches(build, entry, colData, pActor, cActor)
	if not colData or not colData.format then
		return false
	end
	local pOk, pValue = pcall(formatCalcStr, colData.format, pActor, colData)
	local cOk, cValue = pcall(formatCalcStr, colData.format, cActor, colData)
	if not pOk or not cOk or tostring(pValue or "") ~= tostring(cValue or "") then
		return false
	end
	for _, sectionData in ipairs(colData) do
		if sectionData.modName then
			local pRows = calcsHelpers.TabulateMods(sectionData, pActor)
			local cRows = calcsHelpers.TabulateMods(sectionData, cActor)
			if #pRows ~= #cRows then
				return false
			end
			local counts = { }
			for _, row in ipairs(pRows) do
				local key = calcsHelpers.ModRowKey(row) .. "|" .. tostring(row.value)
				counts[key] = (counts[key] or 0) + 1
			end
			for _, row in ipairs(cRows) do
				local key = calcsHelpers.ModRowKey(row) .. "|" .. tostring(row.value)
				if not counts[key] then
					return false
				end
				counts[key] = counts[key] > 1 and counts[key] - 1 or nil
			end
		end
		if sectionData.breakdown then
			local pLines = calcsHelpers.GetBreakdownLines(sectionData, build) or { }
			local cLines = calcsHelpers.GetBreakdownLines(sectionData, entry) or { }
			if #pLines ~= #cLines then
				return false
			end
			for i = 1, #pLines do
				if pLines[i] ~= cLines[i] then
					return false
				end
			end
		end
	end
	return true
end

local CALCS_PAGE = 50
local CALCS_MAX = 200

-- The subsections the Calcs view shows: those of the sections whose first one the open build's skill has.
local function shownSubSections(build, actor)
	local list = { }
	for _, section in ipairs(build.compareTab.calcSections) do
		local subSections = section[5]
		if build.calcsTab:CheckFlag(subSections[1].data, actor) then
			for _, subSection in ipairs(subSections) do
				t_insert(list, subSection)
			end
		end
	end
	return list
end

-- A Calcs value as the view writes it for an actor, colour codes and all, or nil when it cannot.
local function calcsText(format, actor, colData)
	local ok, text = pcall(formatCalcStr, format, actor, colData)
	return ok and tostring(text or "") or nil
end

-- A subsection's own line (such as "4521/5000") for both builds, or nil: "Show only differences" keeps it when it differs.
local function ownLine(subSection, pActor, cActor, onlyDifferences)
	local extra = subSection.data and subSection.data.extra
	if not extra then
		return nil
	end
	local pText, cText = calcsText(extra, pActor), calcsText(extra, cActor)
	if onlyDifferences and pText and pText == cText then
		return nil
	end
	return { section = clean(subSection.label), yours = clean(pText), compared = clean(cText) }
end

-- Whether the view lists a row: when it shows for either build, and with "Show only differences" not when it shows for
-- both and reads the same.
local function rowListed(build, entry, rowData, pActor, cActor, onlyDifferences)
	local pShown = build.calcsTab:CheckFlag(rowData, pActor)
	local cShown = build.calcsTab:CheckFlag(rowData, cActor)
	if onlyDifferences and pShown and cShown then
		return not calcRowMatches(build, entry, rowData[1], pActor, cActor)
	end
	return pShown or cShown
end

-- The Calcs view's rows (CompareTab:DrawCalcs), with each build's value as the view writes it; a filter
-- keeps the rows whose section or label contains it.
local function compareCalcs(build, entry, onlyDifferences, args)
	local function filtered(text)
		return not args.calcsFilter or text:lower():find(args.calcsFilter:lower(), 1, true)
	end
	local pEnv, cEnv = build.calcsTab.calcsEnv, entry.calcsTab.calcsEnv
	local rows = { }
	local pActor = pEnv and ((build.calcsTab.input.showMinion and pEnv.minion) or pEnv.player)
	local cActor = cEnv and ((entry.calcsTab.input.showMinion and cEnv.minion) or cEnv.player)
	for _, subSection in ipairs(pActor and cActor and shownSubSections(build, pActor) or { }) do
		local line = ownLine(subSection, pActor, cActor, onlyDifferences)
		if line and filtered(subSection.label) then
			t_insert(rows, line)
		end
		for _, rowData in ipairs(subSection.data) do
			local column, label = rowData[1], clean(rowData.label)
			if label and column and column.format and rowListed(build, entry, rowData, pActor, cActor, onlyDifferences)
				and filtered(subSection.label .. " " .. label) then
				t_insert(rows, { section = clean(subSection.label), label = label, yours = clean(calcsText(column.format, pActor, column)),
					compared = clean(calcsText(column.format, cActor, column)) })
			end
		end
	end
	local page, paging = T.Page(rows, args, CALCS_PAGE, CALCS_MAX)
	return { rows = page, page = paging }
end

-- Words that keep an option off the Config view unless it differs (CompareTab:RebuildConfigControls).
local CONFIG_HIDDEN_WORDS = { "recently", "in the last", "in the past", "in last", "in past", "pvp" }
local CONFIG_CONTROL_TYPES = { check = true, count = true, integer = true, countAllowZero = true, float = true, list = true }

-- Whether the Config view lists an option when both builds have the same value (CompareTab:RebuildConfigControls):
-- always when it has no condition and no word that hides it; with "Show All Configurations" also when it has
-- no condition on an option, a skill or a legacy setting.
local function configShown(varData, showAll)
	local label = (varData.label or ""):lower()
	for _, word in ipairs(CONFIG_HIDDEN_WORDS) do
		if label:find(word, 1, true) then
			return false
		end
	end
	if showAll then
		return not (varData.ifOption or varData.ifSkill or varData.ifSkillData or varData.ifSkillFlag or varData.legacy)
	end
	return not (varData.ifCond or varData.ifOption or varData.ifSkill or varData.ifSkillFlag or varData.ifSkillData
		or varData.ifSkillList or varData.ifNode or varData.ifMod or varData.ifMult or varData.ifEnemyStat
		or varData.ifEnemyCond or varData.legacy)
end

-- A Configuration option's value as the Config view's control shows it: a check box as Yes or No, a list
-- by its label (its first entry when not set), a number box as typed (blank when not set).
local function configValueShown(ct, varData, value)
	if varData.type == "check" then
		return clean(ct:FormatConfigValue(varData, value or false))
	elseif varData.type == "list" then
		return clean(ct:FormatConfigValue(varData, value == nil and varData.list[1] and varData.list[1].val or value))
	end
	return value == nil and "" or tostring(value)
end

-- The Config view's options that differ (CompareTab:LayoutConfigView), each section's differing options
-- first, with each build's value as its control shows it.
local function compareConfig(build, entry, onlyDifferences, showAll)
	local ct = build.compareTab
	local pInput, cInput = build.configTab.input or { }, entry.configTab.input or { }
	local options, differing, same = { }, { }, { }
	local section
	local function endSection()
		for _, list in ipairs({ differing, same }) do
			for _, option in ipairs(list) do
				t_insert(options, option)
			end
		end
		differing, same = { }, { }
	end
	for _, varData in ipairs(ct.configOptions) do
		if varData.section then
			endSection()
			section = varData.section ~= "Custom Modifiers" and varData.section or nil
		elseif section and varData.var and CONFIG_CONTROL_TYPES[varData.type] and (varData.type ~= "list" or varData.list) then
			local pValue, cValue = pInput[varData.var], cInput[varData.var]
			local pNormal, cNormal = ct:NormalizeConfigVals(varData, pValue, cValue)
			local differs = tostring(pNormal) ~= tostring(cNormal)
			if differs or (not onlyDifferences and configShown(varData, showAll)) then
				t_insert(differs and differing or same, {
					section = section,
					var = varData.var,
					label = clean(varData.label or varData.var),
					yours = configValueShown(ct, varData, pValue),
					compared = configValueShown(ct, varData, cValue),
				})
			end
		end
	end
	endSection()
	return { options = T.Array(options) }
end

local SECTIONS = { "tree", "items", "skills", "calcs", "config" }

T.Tool {
	name = "compare_get",
	title = "Read the Compare tab",
	description = "Reads the Compare tab: the builds compared with the open one (number, label, class, ascendancy, level, "
		.. "their tree, item, skill and configuration sets and their main skill, which one the tab shows), and the Summary "
		.. "view's stats for one of them, as the tab writes them (yours, the comparison's, the difference). 'sections' adds "
		.. "the tab's other views: 'tree' (keystones, notables, ascendancy passives and jewel sockets only one side has, "
		.. "small passives counted, passives both have in another weapon set (0 = main tree) or with another attribute; "
		.. "every differing passive in pages with treeNodes; jewels are under items), 'items' (each slot's item on both sides "
		.. "(name, base, rarity) and the tab's mark: (match) = same name, (different), (missing) = only the comparison has "
		.. "one, (extra) = only yours; jewel sockets by label and node id), 'skills' (skill groups paired as the tab pairs "
		.. "them, gems marked '+' only on that side and '-' only on the other), 'calcs' (the Calcs rows with both values, a "
		.. "subsection's own line without a label, filtered by calcsFilter, in pages) and 'config' (Configuration options with "
		.. "both values as their controls show them; configShowAll as 'Show All Configurations'). Everything lists only what "
		.. "differs unless onlyDifferences is false (the tree only counts the passives both have). 'itemSlot' gives "
		.. "one slot's items in full, mod lines marked as the expanded Items view marks them. The tab's own view is left as "
		.. "it is. Add comparisons with compare_set.",
	readOnly = true,
	idempotent = true,
	input = {
		comparison = { type = { "integer", "string" }, description = "The comparison to compare with, by number or label (default: the one the tab shows)." },
		onlyDifferences = { type = "boolean", description = "Only what differs (default true)." },
		sections = { type = "array", items = { type = "string", enum = SECTIONS }, maxItems = #SECTIONS, description = "The tab's other views to compare as well: 'tree', 'items', 'skills', 'calcs', 'config'." },
		treeNodes = {
			type = "object",
			description = "tree: also every passive only one side has, in pages; {} for the first page.",
			properties = T.PageArgs(TREE_NODES_PAGE, TREE_NODES_MAX),
			additionalProperties = false,
		},
		itemSlot = { type = "string", description = "One slot's items in full, each mod line marked as the expanded Items view marks it: '+' only this side, '>' higher, '<' lower. A slot name ('Helmet', 'Ring 1'), a jewel socket's label, or 'Jewel <node id>'." },
		calcsFilter = { type = "string", description = "calcs: only the rows whose section or label contains this text." },
		configShowAll = { type = "boolean", description = "config with onlyDifferences false: also the equal options 'Show All Configurations' adds." },
		limit = T.PageArgs(CALCS_PAGE, CALCS_MAX).limit,
		offset = T.PageArgs(CALCS_PAGE, CALCS_MAX).offset,
	},
	run = function(args)
		local build = T.Build()
		local ct = build.compareTab
		local result = {
			shown = shownIndex(ct),
			comparisons = comparisonList(ct),
		}
		if args.comparison ~= nil or ct:GetActiveCompare() then
			local entry, index = findComparison(ct, args.comparison)
			build:ProcessBuildFlag()
			rebuilt(entry)
			local onlyDifferences = args.onlyDifferences ~= false
			result.stats = { comparison = index, label = clean(entry.label), rows = statRows(build, entry, onlyDifferences) }
			local wanted = { }
			for _, name in ipairs(args.sections or { }) do
				wanted[name] = true
			end
			if wanted.tree then
				result.tree = compareTree(build, entry, args)
			end
			if wanted.items or args.itemSlot then
				result.items = compareItems(build, entry, onlyDifferences, wanted.items, args.itemSlot)
			end
			if wanted.skills then
				result.skills = compareSkills(build, entry, onlyDifferences)
			end
			if wanted.calcs then
				result.calcs = compareCalcs(build, entry, onlyDifferences, args)
			end
			if wanted.config then
				result.config = compareConfig(build, entry, onlyDifferences, args.configShowAll)
			end
		end
		return result
	end,
}

------------------------------------------------------------------------------
-- Copying from a comparison
------------------------------------------------------------------------------

-- Run fn with the comparison as the one the tab shows, as the tab's copy buttons act on that one, and the
-- tab showing what it showed before afterwards.
local function withShown(ct, index, fn)
	local previous = ct.activeCompareIndex
	ct.activeCompareIndex = index
	local ok, err = pcall(fn)
	ct.activeCompareIndex = previous
	if not ok then
		error(err, 0)
	end
end

local function copyTree(build, ct, index, use, ctx)
	local treeTab = build.treeTab
	local before = #treeTab.specList
	-- Marked first: a failure partway still leaves the build marked unsaved
	ctx:Changed()
	withShown(ct, index, function()
		ct:CopyCompareSpecToPrimary(use)
	end)
	if #treeTab.specList == before then
		T.Fail("Path of Building did not copy the tree.")
	end
	local spec = treeTab.specList[#treeTab.specList]
	local active = treeTab.specList[treeTab.activeSpec]
	return {
		tree = { index = #treeTab.specList, title = clean(spec.title), active = treeTab.activeSpec == #treeTab.specList },
		-- Switching to a tree syncs the loadouts, which pick the first tree of a title: a copy titled as
		-- an earlier one leaves that one active, as in the window.
		activeTree = { index = treeTab.activeSpec, title = clean(active.title or "Default") },
	}
end

-- Why an item cannot be equipped in a slot of the open build, or nil: the window does not show the slot, or
-- the slot does not take the item.
local function equipRefusal(tab, slotName, item)
	local slot = tab.slots[slotName]
	if not slot then
		return "the open build has no such slot"
	end
	-- As the tab's Equip, a weapon slot takes the item whichever weapon set the Items tab shows
	if not slot.weaponSet and not slot:IsShown() then
		return slot.nodeId and "the open build's tree does not allocate that socket"
			or "the window does not show that slot in the open build"
	end
	if not tab:IsItemValidForSlot(item, slotName) then
		return "that slot does not take the item"
	end
end

local function copyItem(build, ct, entry, slotRef, use, ctx)
	if not slotRef then
		T.Fail("Give the 'slot' of the comparison's item (compare_get with sections ['items'] lists them).")
	end
	local slot = findItemSlot(itemSlots(build, entry), slotRef, "slot")
	if not slot.cItem or not slot.cItem.raw then
		T.Fail("The comparison has no item in %s.", slot.slot)
	end
	local slotName = slot.nodeId and ("Jewel " .. slot.nodeId) or slot.slot
	local tab = build.itemsTab
	if use then
		-- What every frame does before drawing the Items tab: its tree sockets follow the allocated passives.
		tab:UpdateSockets()
		local item = new("Item"):Item(slot.cItem.raw)
		item:NormaliseQuality()
		local refusal = equipRefusal(tab, slotName, item)
		if refusal then
			T.Fail("Cannot equip it in %s: %s%s. Copy it without 'use' to add it to the item list only.", slotName, refusal,
				slot.notes and (" (" .. table.concat(slot.notes, " ") .. ")") or "")
		end
	end
	-- ItemsTab:AddItem takes the lowest free id: the new item is the one that was not there before.
	local before = { }
	for id in pairs(tab.items) do
		before[id] = true
	end
	ctx:Changed()
	ct:CopyCompareItemToPrimary(slotName, entry, use)
	local copied
	for id, item in pairs(tab.items) do
		if not before[id] then
			copied = item
		end
	end
	if not copied then
		T.Fail("Path of Building did not copy the item.")
	end
	return {
		item = { id = copied.id, name = clean(copied.name) },
		slot = slotName,
		equipped = tab.slots[slotName] ~= nil and tab.slots[slotName].selItemId == copied.id,
	}
end

-- The options the copy changed, as their controls show them before and after, in the Config view's order.
local function copyConfig(build, ct, entry, index, ctx)
	local input = build.configTab.input
	local before = copyTable(input, true)
	ctx:Changed()
	withShown(ct, index, function()
		ct:CopyCompareConfig()
	end)
	local changed = { }
	for _, varData in ipairs(ct.configOptions) do
		if varData.var and CONFIG_CONTROL_TYPES[varData.type] and (varData.type ~= "list" or varData.list) then
			local was, now = configValueShown(ct, varData, before[varData.var]), configValueShown(ct, varData, input[varData.var])
			if was ~= now then
				t_insert(changed, { var = varData.var, label = clean(varData.label or varData.var), before = was, after = now })
			end
		end
	end
	build:ProcessBuildFlag()
	return { config = { changed = T.Array(changed), stillDifferent = compareConfig(build, entry, true).options } }
end

T.Tool {
	name = "compare_copy",
	title = "Copy from a comparison",
	description = "Copies from a comparison (compare_set adds them) into the open build, as the Compare tab's buttons do. "
		.. "'tree' adds the comparison's active passive tree to the tree list as '<title> (Compared)', without its jewels "
		.. "(\"Copy tree\"); with 'use' it also becomes the active tree (\"Copy and use\"). 'item' adds the comparison's item in "
		.. "'slot' to the item list (\"Copy\"); with 'use' it is also equipped in that slot (\"Equip\"), refused when the open "
		.. "build does not show the slot (Ring 3 without the extra ring slot, a jewel socket its tree does not allocate) or it "
		.. "does not take the item; as the window's Equip, a weapon swap slot takes it whichever weapon set the Items tab "
		.. "shows. 'config' copies the comparison's Configuration options into the open build's active "
		.. "configuration set (\"Copy Config from Compare Build\"); as the button, options only the open build has are kept, "
		.. "and the result lists the options changed and those still different. The build is marked unsaved and statChanges "
		.. "lists what changed. An item copy can be undone with Ctrl+Z in the Items tab; as in the window, a tree or "
		.. "configuration copy adds no undo step of its own.",
	destructive = true,
	modifies = true,
	input = {
		what = { type = "string", enum = { "tree", "item", "config" }, description = "What to copy." },
		comparison = { type = { "integer", "string" }, description = "The comparison to copy from, by number or label (default: the one the tab shows)." },
		slot = { type = "string", description = "item: the comparison's slot, as compare_get's items list it ('Helmet', 'Ring 1', a jewel socket's label or 'Jewel <node id>')." },
		use = { type = "boolean", description = "tree: make the copy the active tree; item: equip it in the same slot." },
	},
	required = { "what" },
	run = function(args, ctx)
		local build = T.Build()
		local ct = build.compareTab
		local entry, index = findComparison(ct, args.comparison)
		rebuilt(entry)
		build:ProcessBuildFlag()
		if args.what ~= "item" and args.slot ~= nil then
			T.Fail("'slot' is for copying an item; leave it out for '%s'.", args.what)
		elseif args.what == "config" and args.use ~= nil then
			T.Fail("'use' is for a tree or an item; the configuration is copied into the active configuration set.")
		end
		local result
		if args.what == "tree" then
			result = copyTree(build, ct, index, args.use == true, ctx)
		elseif args.what == "item" then
			result = copyItem(build, ct, entry, args.slot, args.use == true, ctx)
		else
			result = copyConfig(build, ct, entry, index, ctx)
		end
		result.comparison = index
		result.label = clean(entry.label)
		return result
	end,
}

------------------------------------------------------------------------------
-- The Compare Power Report
------------------------------------------------------------------------------

local POWER_PAGE = 25
local POWER_MAX = 100
local POWER_TIMEOUT_SECONDS = 300
-- The report's check boxes in their order: the name a client gives and the builder's category key.
local POWER_CATEGORIES = {
	{ name = "tree", key = "treeNodes" }, { name = "items", key = "items" }, { name = "skillGems", key = "skillGems" },
	{ name = "supportGems", key = "supportGems" }, { name = "config", key = "config" },
}
-- The report list's sortable columns (ComparePowerReportListControl's colList): the name a client sorts by and its column.
local POWER_SORTS = { { name = "impact", column = 3 }, { name = "category", column = 1 }, { name = "points", column = 4 }, { name = "perPoint", column = 5 } }

local function names(list)
	local out = { }
	for _, entry in ipairs(list) do
		t_insert(out, entry.name)
	end
	return out
end

local function byName(list, name)
	for _, entry in ipairs(list) do
		if entry.name == name then
			return entry
		end
	end
end

-- What a change to the open build leaves behind: every change made in the window (or by another tool) adds an
-- undo state to its tab, and the sets, level, class and main skill are read as they are. The report's own trials
-- add none: it puts each back and only asks for a calculation, which also the tab's own report does meanwhile.
local function changeMarks(build)
	local mainGroup = build.skillsTab.socketGroupList[build.mainSocketGroup]
	return {
		build.spec, build.spec.undo[1], build.itemsTab.undo[1], build.skillsTab.undo[1], build.configTab.undo[1],
		build.treeTab.activeSpec, build.itemsTab.activeItemSetId, build.skillsTab.activeSkillSetId, build.configTab.activeConfigSetId,
		build.characterLevel, build.spec.curClassId, build.spec.curAscendClassId, build.mainSocketGroup,
		mainGroup or false, mainGroup and mainGroup.mainActiveSkill or false,
	}
end

local function sameMarks(a, b)
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end

-- The compare power report running, by its deferred call's resolve: one at a time.
local runningComparePower

-- The metric from the report's metric list (data.powerStatList without the entries it leaves out), by label or stat.
local function findMetric(ref)
	local wanted = clean(ref or "Full DPS"):lower()
	local labels = { }
	for _, stat in ipairs(data.powerStatList) do
		if stat.stat and not stat.ignoreForNodes then
			if stat.label:lower() == wanted or stat.stat:lower() == wanted then
				return stat
			end
			t_insert(labels, stat.label)
		end
	end
	T.Fail("The Compare Power Report has no metric '%s'. Its metrics: %s.", ref, table.concat(labels, ", "))
end

-- The report's rows as its list shows them, sorted as its columns sort.
local function powerRows(results, stat, sort)
	local list = new("ComparePowerReportListControl"):ComparePowerReportListControl(nil, { 0, 0, 750, 250 })
	list:SetReport(stat, results)
	list:ReSort(byName(POWER_SORTS, sort or "impact").column)
	local rows = { }
	for _, entry in ipairs(list.list) do
		t_insert(rows, {
			category = entry.category,
			name = clean(entry.name),
			impact = round(entry.impact, 2),
			impactText = clean(entry.combinedImpactStr or entry.impactStr),
			points = entry.pathDist,
			perPoint = entry.perPoint and round(entry.perPoint, 2),
			perPointText = entry.perPointStr and clean(entry.perPointStr) or nil,
			nodeId = entry.nodeId,
			slot = entry.slotName,
		})
	end
	return rows
end

T.Tool {
	name = "compare_power",
	title = "Compare Power Report",
	description = "Works out the Compare tab's Power Report for one metric: how much the open build's metric would change with "
		.. "each thing the comparison has and it lacks, one at a time: passives (with the points to reach them and the change "
		.. "per point), items in the same slot (jewels in the same socket, or the best of the open build's sockets), skill "
		.. "groups, support gems of the comparison's main skill group added to the open build's main group, and Configuration "
		.. "options set as the comparison has them. 'metric' is a label or stat from the report's metric list (Full DPS, Life, "
		.. "Effective Hit Pool, ...; default Full DPS); 'categories' as its check boxes (default all; [] measures nothing). Rows with no change are "
		.. "left out, as in the tab; percentages are scaled by 100 as the tab shows them. It calculates the open build once per "
		.. "row, a little every frame, so the window keeps responding, and stops if either build changes meanwhile. One runs "
		.. "at a time. The tab's own report, metric and check boxes are left as they are; both builds are left as they were.",
	readOnly = true,
	idempotent = true,
	input = {
		comparison = { type = { "integer", "string" }, description = "The comparison, by number or label (default: the one the tab shows)." },
		metric = { type = "string", maxLength = 50, description = "The metric, by label or stat, for example 'Full DPS', 'Life' or 'TotalEHP' (default Full DPS)." },
		categories = { type = "array", items = { type = "string", enum = names(POWER_CATEGORIES) }, maxItems = #POWER_CATEGORIES, description = "What to measure, as the report's check boxes (default all)." },
		sort = { type = "string", enum = names(POWER_SORTS), description = "As the report's columns (default impact, the largest first)." },
		limit = T.PageArgs(POWER_PAGE, POWER_MAX).limit,
		offset = T.PageArgs(POWER_PAGE, POWER_MAX).offset,
	},
	run = function(args)
		local build = T.Build()
		local ct = build.compareTab
		if runningComparePower and not T.Answered(runningComparePower) then
			T.Fail("A Compare Power Report is still running; wait for its answer, then try again.")
		end
		local entry, index = findComparison(ct, args.comparison)
		local stat = findMetric(args.metric)
		local categories = { }
		for _, name in ipairs(args.categories or names(POWER_CATEGORIES)) do
			categories[byName(POWER_CATEGORIES, name).key] = true
		end
		build:ProcessBuildFlag()
		rebuilt(entry)
		return T.Defer(function(resolve)
			runningComparePower = resolve
			-- PoB's own calculation (CompareTab:ComparePowerBuilder) on a stand-in for the tab, so that the results
			-- and progress it writes do not replace the tab's own report; everything else reads through to the tab.
			local standIn = setmetatable({ }, { __index = ct })
			local builder = coroutine.create(function()
				ct.ComparePowerBuilder(standIn, entry, stat, categories)
			end)
			local marks, entryRevision = changeMarks(build), entry.outputRevision
			return function()
				-- Another build, a change to either build, or the comparison removed: the numbers would not hold
				if main.mode ~= "BUILD" or build.compareTab ~= ct or not isValueInArray(ct.compareEntries, entry)
						or not sameMarks(marks, changeMarks(build)) or entry.buildFlag or entry.outputRevision ~= entryRevision then
					T.Fail("The open build or the comparison changed while the Compare Power Report was worked out; run it again.")
				end
				-- It stops by itself every 100 ms
				local resumed, err = coroutine.resume(builder)
				if not resumed then
					error(err, 0)
				end
				if coroutine.status(builder) ~= "dead" then
					return
				end
				-- Trying the comparison's skill groups on the open build calculates them there (CalcSetup writes on
				-- them); the comparison is calculated again before the tab or a tool reads it.
				entry.buildFlag = true
				T.Settle(resolve, function()
					local page, paging = T.Page(powerRows(rawget(standIn, "comparePowerResults") or { }, stat, args.sort), args, POWER_PAGE, POWER_MAX)
					return {
						comparison = index,
						label = clean(entry.label),
						metric = stat.stat,
						metricLabel = stat.label,
						sort = args.sort or "impact",
						rows = page,
						page = paging,
					}
				end)
			end
		end, POWER_TIMEOUT_SECONDS)
	end,
}

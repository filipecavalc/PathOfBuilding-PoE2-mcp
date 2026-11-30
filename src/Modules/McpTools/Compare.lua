-- Path of Building
--
-- Module: MCP Tools - Compare
-- The Compare tab: builds compared with the open one, their differences, and copying from them.
--
local T = ...

local t_insert = table.insert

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

-- The Summary view's stat rows, as CompareTab:DrawStatList writes them: it is run with a DrawString that
-- keeps the text instead of drawing it, so the rows, their order and their wording are the tab's own.
local function statRows(build, entry, onlyDifferences)
	local ct = build.compareTab
	-- The outputs and actors as CompareTab:DrawSummary picks them: a minion's when a main skill is a minion skill.
	local pEnv, cEnv = build.calcsTab.mainEnv, entry.calcsTab.mainEnv
	local pMinion = pEnv and pEnv.player and pEnv.player.mainSkill and pEnv.player.mainSkill.minion and pEnv.minion
	local cMinion = cEnv and cEnv.player and cEnv.player.mainSkill and cEnv.player.mainSkill.minion and cEnv.minion
	local pOutput = pMinion and pEnv.minion.output or build.calcsTab.mainOutput
	local cOutput = cMinion and cEnv.minion.output or entry:GetOutput()
	if not pOutput or not cOutput then
		return T.Array({ })
	end
	local displayStats = (pMinion or cMinion) and build.minionDisplayStats or build.displayStats
	local pActor = pMinion and pEnv.minion or pEnv.player
	local cActor = cMinion and cEnv.minion or cEnv.player
	local columns = { "stat", "yours", "compared", "difference" }
	local byY, order = { }, { }
	local drawString = _G.DrawString
	_G.DrawString = function(x, y, align, height, font, text)
		local column = columns[x]
		if column then
			if not byY[y] then
				byY[y] = { }
				t_insert(order, y)
			end
			byY[y][column] = clean(text)
		end
	end
	local ok, err = pcall(ct.DrawStatList, ct, 0, displayStats, pOutput, cOutput, pActor, cActor, 1, 4, 2, 3)
	_G.DrawString = drawString
	if not ok then
		error(err, 0)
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

T.Tool {
	name = "compare_get",
	title = "Read the Compare tab",
	description = "Reads the Compare tab: the builds compared with the open one (number, label, class, ascendancy, level, "
		.. "their tree, item, skill and configuration sets and their main skill, which one the tab shows), and the Summary "
		.. "view's stats for one of them, as the tab writes them (yours, the comparison's, the difference); only the stats "
		.. "that differ unless onlyDifferences is false. Add comparisons with compare_set.",
	readOnly = true,
	idempotent = true,
	input = {
		comparison = { type = { "integer", "string" }, description = "The comparison to compare with, by number or label (default: the one the tab shows)." },
		onlyDifferences = { type = "boolean", description = "Only what differs (default true)." },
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
			result.stats = { comparison = index, label = clean(entry.label), rows = statRows(build, rebuilt(entry), args.onlyDifferences ~= false) }
		end
		return result
	end,
}

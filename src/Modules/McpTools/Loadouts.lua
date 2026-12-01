-- Path of Building
--
-- Module: MCP Tools - Loadouts
-- The top bar's Loadouts dropdown and its Manage dialog. Path of Building does not store loadouts: it finds
-- them (buildMode:SyncLoadouts) among the trees whose title an item set, a skill set and a configuration set
-- share (a kind with only one set goes with every tree), or whose sets share a {tag}. Every change goes
-- through the dropdown and the Manage dialog's own controls, which call buildMode's loadout functions.
--
local T = ...

local t_insert = table.insert
local t_concat = table.concat
local s_format = string.format

-- The loadouts a result lists by default, and at most.
local PAGE_DEFAULT, PAGE_MAX = 25, 50

-- What the window calls a tree or set without a title.
local UNTITLED = "Default"

-- The dropdown's own entries (header, separator, Manage, Sync, Help) start with this, so no title matches them.
local OWN_ENTRY_PREFIX = "^7^7"
local SYNC_ENTRY = OWN_ENTRY_PREFIX .. "Sync"

local function isLoadoutEntry(value)
	return type(value) == "string" and value ~= "No Loadouts" and value:sub(1, #OWN_ENTRY_PREFIX) ~= OWN_ENTRY_PREFIX
end

local function titleOf(set)
	return set and (set.title or UNTITLED)
end

-- A tree as tree_get names it, and a set as the set tools name it.
local function treeRef(build, index)
	local spec = index and build.treeTab.specList[index]
	return spec and { index = index, title = titleOf(spec) } or nil
end

local function setRef(sets, id)
	return id and sets[id] and { id = id, title = titleOf(sets[id]) } or nil
end

-- The loadouts as the dropdown lists them, in its order. Each has its position (from 1), name, place in
-- the dropdown, its sets as choosing it finds them (buildMode:GetLoadoutByName), and, for those the Manage
-- dialog lists (all but the {tag} ones, which the dropdown lists after them), the dialog's row: its tree.
local function loadoutEntries(build)
	local entries = { }
	local rows = build.loadoutsList or { }
	for dropIndex, value in ipairs(build.controls.buildLoadouts.list) do
		if isLoadoutEntry(value) then
			local found, sets = pcall(build.GetLoadoutByName, build, value)
			local position = #entries + 1
			t_insert(entries, { position = position, name = value, dropIndex = dropIndex, row = rows[position],
				sets = found and sets or { } })
		end
	end
	return entries
end

local function holdsActiveSets(build, sets)
	return sets.specId == build.treeTab.activeSpec and sets.itemSetId == build.itemsTab.activeItemSetId
		and sets.skillSetId == build.skillsTab.activeSkillSetId and sets.configSetId == build.configTab.activeConfigSetId
end

-- The active loadout: the one whose tree and sets are the active ones (the one the dropdown shows when
-- several are), or nil.
local function activeEntry(build, entries)
	local shown = build.controls.buildLoadouts.selIndex
	local first
	for _, entry in ipairs(entries) do
		if holdsActiveSets(build, entry.sets) then
			if entry.dropIndex == shown then
				return entry
			end
			first = first or entry
		end
	end
	return first
end

local function describe(build, entry, active)
	local sets = entry.sets
	return {
		position = entry.position,
		name = entry.name,
		active = entry == active or nil,
		tagged = not entry.row or nil,
		tree = treeRef(build, sets.specId),
		itemSet = setRef(build.itemsTab.itemSets, sets.itemSetId),
		skillSet = setRef(build.skillsTab.skillSets, sets.skillSetId),
		configSet = setRef(build.configTab.configSets, sets.configSetId),
	}
end

-- How many trees, and sets of each kind, in no loadout a result lists.
local UNASSIGNED_LIMIT = 30

-- The trees and sets no loadout uses, at most UNASSIGNED_LIMIT of each kind; 'more' counts those left out.
local function unassigned(build, entries)
	local used = { tree = { }, item = { }, skill = { }, config = { } }
	for _, entry in ipairs(entries) do
		local sets = entry.sets
		for kind, id in pairs({ tree = sets.specId, item = sets.itemSetId, skill = sets.skillSetId, config = sets.configSetId }) do
			used[kind][id] = true
		end
	end
	local result, more = { }, { }
	local function add(field, ref)
		local list = result[field]
		if #list < UNASSIGNED_LIMIT then
			t_insert(list, ref)
		else
			more[field] = (more[field] or 0) + 1
			result.more = more
		end
	end
	local function unusedSets(field, order, sets, kind)
		result[field] = T.Array()
		for _, id in ipairs(order) do
			if not used[kind][id] then
				add(field, setRef(sets, id))
			end
		end
	end
	result.trees = T.Array()
	for index in ipairs(build.treeTab.specList) do
		if not used.tree[index] then
			add("trees", treeRef(build, index))
		end
	end
	unusedSets("itemSets", build.itemsTab.itemSetOrderList, build.itemsTab.itemSets, "item")
	unusedSets("skillSets", build.skillsTab.skillSetOrderList, build.skillsTab.skillSets, "skill")
	unusedSets("configSets", build.configTab.configSetOrderList, build.configTab.configSets, "config")
	return result
end

-- What loadouts_get returns, and loadouts_set after its change: a page of the loadouts, the active one and
-- the active tree and sets, and the trees and sets in no loadout.
local function overview(build, args)
	local entries = loadoutEntries(build)
	local active = activeEntry(build, entries)
	local list = { }
	for _, entry in ipairs(entries) do
		t_insert(list, describe(build, entry, active))
	end
	local loadouts, page = T.Page(list, args, PAGE_DEFAULT, PAGE_MAX)
	return {
		active = active and active.name or nil,
		activeSets = {
			tree = treeRef(build, build.treeTab.activeSpec),
			itemSet = setRef(build.itemsTab.itemSets, build.itemsTab.activeItemSetId),
			skillSet = setRef(build.skillsTab.skillSets, build.skillsTab.activeSkillSetId),
			configSet = setRef(build.configTab.configSets, build.configTab.activeConfigSetId),
		},
		loadouts = loadouts,
		page = page,
		unassigned = unassigned(build, entries),
	}
end

local LIST_DESCRIPTION = "Path of Building does not store loadouts: the dropdown lists each tree whose title an item set, a "
	.. "skill set and a configuration set share (a kind with only one set goes with every tree), and each {tag} (letters and "
	.. "digits in braces, commas between several) that a tree's and the sets' titles share, as 'title {tag}' (these are "
	.. "'tagged'; the Manage dialog does not list them)."

-- Measured headless: the Grim Pillars build (one loadout), 0.5 KB. 62 loadouts titled with about 45 characters,
-- and 20 trees and 60 sets in none: a 50-loadout page is 22.8 KB. With 100-byte titles (the most the name box
-- takes) a 25-loadout page and 30 trees and sets of each kind in none come to about 31 KB.
T.Tool {
	name = "loadouts_get",
	title = "Read the loadouts",
	description = "Reads the open build's loadouts as the top bar's Loadouts dropdown lists them. " .. LIST_DESCRIPTION .. " "
		.. "Each loadout has its position, name, and the tree (by index, as tree_get), item set, skill set and configuration set "
		.. "(by id) it switches to, with their titles. Also the active loadout (the one whose tree and sets are all active; "
		.. "none when they are not those of one loadout), the active tree and sets, and the trees and sets no loadout uses "
		.. s_format("(at most %d of each kind; 'more' counts the others).", UNASSIGNED_LIMIT),
	readOnly = true,
	idempotent = true,
	maxBytes = 48 * 1024,
	input = {
		limit = T.PageArgs(PAGE_DEFAULT, PAGE_MAX).limit,
		offset = T.PageArgs(PAGE_DEFAULT, PAGE_MAX).offset,
	},
	run = function(args)
		return overview(T.Build(), args)
	end,
}

------------------------------------------------------------------------------
-- loadouts_set
------------------------------------------------------------------------------

-- What each action takes besides 'action'.
local ACTION_FIELDS = {
	switch = { loadout = true },
	new = { name = true },
	copy = { loadout = true, name = true },
	custom = { name = true, tree = true, itemSet = true, skillSet = true, configSet = true },
	rename = { loadout = true, name = true },
	delete = { loadout = true },
	sync = { },
}

-- The loadout a client names, by position or name; the active one by default when allowed.
local function findLoadout(build, entries, ref, verb, activeByDefault)
	if ref == nil then
		local active = activeByDefault and activeEntry(build, entries)
		if active then
			return active
		end
		T.Fail("Say which loadout to %s ('loadout': its name or position; loadouts_get lists them).", verb)
	end
	local list = { }
	for _, entry in ipairs(entries) do
		t_insert(list, { key = entry.position, label = entry.name })
	end
	return entries[T.FindEntry(list, ref, "loadout", "position")]
end

-- A loadout the Manage dialog lists, as the rename, copy and delete buttons need.
local function managed(entry, verb)
	if not entry.row then
		T.Fail("'%s' is a tagged loadout, which the Manage dialog does not list, so it cannot %s it. Change its tree and "
			.. "sets with the Tree, Items, Skills and Configuration tools, or make a loadout from them with 'custom'.", entry.name, verb)
	end
	return entry
end

-- A loadout name as the Manage dialog's name box takes it: not blank, at most 100 bytes, and no tree's title
-- (its Save button stays disabled otherwise). copyOrCustom: no {tag} either.
local function checkName(build, name, copyOrCustom)
	if name == nil then
		T.Fail("Give the loadout a name ('name').")
	end
	T.CheckSetTitle(name)
	if new("BuildSetService"):BuildSetService(build):SpecNameLookup()[name] then
		T.Fail("A tree is already called '%s', and the Manage dialog takes only a name no tree has; give another.", name)
	end
	-- buildMode:CopyLoadout and CustomLoadout look the new loadout up before the list is synced, and fail on a
	-- {tag} the list does not know yet (a new or renamed loadout is synced first).
	if copyOrCustom and name:match("{[%w,]+}") then
		T.Fail("Path of Building fails on a copied or custom loadout named with a {tag}; give a name without one (a new "
			.. "loadout or a rename may have one).")
	end
	return name
end

-- The Manage dialog's list, with a loadout selected in it.
local function manageList(build, entry)
	local list = new("BuildSetListControl"):BuildSetListControl(nil, { 0, 50, 380, 200 }, build)
	if entry then
		list.selIndex = entry.position
		list.selValue = entry.row
	end
	return list
end

-- Fill in the name box of the dialog the Manage dialog opened and click its Save.
local function saveName(name)
	local controls = main.popups[1].controls
	controls.edit:SetText(name, true)
	if not controls.save.enabled then
		T.Fail("The Manage dialog does not take the name '%s'.", name)
	end
	controls.save.onClick()
end

-- The position in a set kind's dropdown in the Create Custom Loadout dialog ("New" first, then the sets in order).
local function customPosition(order, id)
	if id == nil then
		return 1
	end
	return isValueInArray(order, id) + 1
end

-- The custom loadout's tree and sets, each by index or id or title, nil for a new one.
local function customSources(build, args)
	local sources = { }
	if args.tree ~= nil then
		local entries = { }
		for index, spec in ipairs(build.treeTab.specList) do
			t_insert(entries, { key = index, label = titleOf(spec) })
		end
		sources.tree = T.FindEntry(entries, args.tree, "tree", "index", "tree: ")
	end
	local kinds = {
		{ arg = "itemSet", tab = build.itemsTab, order = "itemSetOrderList", sets = "itemSets", what = "item set" },
		{ arg = "skillSet", tab = build.skillsTab, order = "skillSetOrderList", sets = "skillSets", what = "skill set" },
		{ arg = "configSet", tab = build.configTab, order = "configSetOrderList", sets = "configSets", what = "configuration set" },
	}
	for _, kind in ipairs(kinds) do
		if args[kind.arg] ~= nil then
			sources[kind.arg] = T.FindSetId(kind.tab[kind.order], function(id)
				return titleOf(kind.tab[kind.sets][id])
			end, args[kind.arg], kind.what, kind.arg .. ": ")
		end
	end
	return sources
end

-- Check a request before anything changes. Returns run(), which acts as the dropdown and the Manage dialog
-- do and returns what was done and whether it changed the build, and the loadout it renames or deletes.
local function plan(build, args)
	local action = args.action
	for key in pairs(args) do
		if key ~= "action" and not ACTION_FIELDS[action][key] then
			T.Fail("'%s' is not used by the %s action.", key, action)
		end
	end
	local entries = loadoutEntries(build)
	if action == "switch" then
		local entry = findLoadout(build, entries, args.loadout, "switch to")
		return function()
			if holdsActiveSets(build, entry.sets) then
				return s_format("'%s' is already the active loadout; nothing changed.", entry.name), false
			end
			-- As choosing it in the dropdown
			local control = build.controls.buildLoadouts
			control.selIndex = entry.dropIndex
			control.selFunc(entry.dropIndex, entry.name)
			return s_format("'%s' is now the active loadout.", entry.name), true
		end
	elseif action == "new" then
		local name = checkName(build, args.name)
		return function()
			manageList(build).controls.new.onClick()
			saveName(name)
			return s_format("Created the loadout '%s': a new tree, item set, skill set and configuration set with that title. "
				.. "It is now the active loadout.", name), true
		end
	elseif action == "copy" then
		local entry = managed(findLoadout(build, entries, args.loadout, "copy", true), "copy")
		local name = checkName(build, args.name, true)
		return function()
			manageList(build, entry).controls.copy.onClick()
			saveName(name)
			return s_format("Copied the loadout '%s' to '%s': copies of its tree, item set, skill set and configuration set. "
				.. "The copy is now the active loadout.", entry.name, name), true
		end
	elseif action == "custom" then
		local name = checkName(build, args.name, true)
		local sources = customSources(build, args)
		return function()
			manageList(build).controls.custom.onClick()
			local controls = main.popups[1].controls
			controls.treeDropDown:SetSel(sources.tree and sources.tree + 1 or 1)
			controls.itemDropDown:SetSel(customPosition(build.itemsTab.itemSetOrderList, sources.itemSet))
			controls.skillDropDown:SetSel(customPosition(build.skillsTab.skillSetOrderList, sources.skillSet))
			controls.configDropDown:SetSel(customPosition(build.configTab.configSetOrderList, sources.configSet))
			saveName(name)
			return s_format("Created the loadout '%s' from copies of the chosen tree and sets (new ones where none was "
				.. "chosen), titled '%s'. It is now the active loadout.", name, name), true
		end
	elseif action == "rename" then
		local entry = managed(findLoadout(build, entries, args.loadout, "rename", true), "rename")
		if args.name == entry.name then
			return function()
				return s_format("The loadout is already called '%s'; nothing changed.", entry.name), false
			end
		end
		local name = checkName(build, args.name)
		return function()
			manageList(build, entry).controls.rename.onClick()
			saveName(name)
			return s_format("Renamed the loadout '%s' to '%s', with its tree and sets.", entry.name, name), true
		end, entry.name
	elseif action == "delete" then
		local entry = managed(findLoadout(build, entries, args.loadout, "delete"), "delete")
		local rows = build.loadoutsList
		if #rows < 2 then
			T.Fail("'%s' is the only loadout the Manage dialog lists, and it deletes one only when it lists others.", entry.name)
		end
		-- The loadout the Manage dialog switches to afterwards (BuildSetService:DeleteLoadout)
		local activeLoadout = build.activeLoadout
		local nextIndex = entry.position == activeLoadout and (entry.position > 1 and entry.position - 1 or entry.position + 1)
			or activeLoadout or 1
		if not rows[nextIndex] then
			T.Fail("Path of Building cannot delete a loadout while a tagged loadout is the one the dropdown shows; switch "
				.. "to another loadout first.")
		end
		return function()
			manageList(build, entry).controls.delete.onClick()
			-- Its confirmation's Delete
			main.popups[1].controls.confirm.onClick()
			-- buildMode:DeleteLoadout takes the tree out of the list before switching, and skips the tree when the
			-- next loadout's tree now has the deleted one's index (deleting the first loadout while it is active):
			-- the build would go on with the deleted tree. Make the listed one active, as the tree selector does.
			local treeTab = build.treeTab
			if build.spec ~= treeTab.specList[treeTab.activeSpec] then
				treeTab:SetActiveSpec(treeTab.activeSpec)
			end
			return s_format("Deleted the loadout '%s': its tree, and its item, skill and configuration sets except a kind's "
				.. "only set.", entry.name), true
		end, entry.name
	elseif action == "sync" then
		return function()
			-- As choosing Sync in the dropdown
			local control = build.controls.buildLoadouts
			local index = isValueInArray(control.list, SYNC_ENTRY)
			control.selIndex = index
			control.selFunc(index, SYNC_ENTRY)
			return "Synced the loadouts list with the trees' and sets' titles.", false
		end
	end
end

-- Measured headless: a new loadout in the Grim Pillars build, 2.0 KB, and switching back, 1.9 KB in 0.13 s; with 62
-- loadouts, 22.7 KB. The result lists the first page of loadouts as loadouts_get does.
T.Tool {
	name = "loadouts_set",
	title = "Change the loadouts",
	description = "Manages the open build's loadouts as the top bar's Loadouts dropdown and its Manage dialog do. " .. LIST_DESCRIPTION
		.. " 'switch' makes a loadout's tree and sets the active ones, as choosing it in the dropdown. 'new' creates a "
		.. "new empty tree, item set, skill set and configuration set titled 'name'; 'copy' copies a loadout's tree and sets "
		.. "to 'name'; 'custom' makes one titled 'name' from copies of a chosen tree ('tree', by index or title) and sets "
		.. "('itemSet', 'skillSet', 'configSet', by id or title; a new empty one for each not given), as the dialog's "
		.. "New/Copy Custom; the new loadout becomes the active one. 'rename' retitles a loadout's tree and sets (a kind's "
		.. "only set too). 'delete' removes a loadout's tree and sets (not a kind's only set), only when the dialog lists "
		.. "others, and switches to the loadout before it (the window's confirmation is answered, so only when the user "
		.. "asked). 'sync' rebuilds the list from the titles, as the dropdown's Sync. copy and rename default to the active "
		.. "loadout; rename, copy and delete only take the loadouts the Manage dialog lists (not tagged ones). Name a loadout "
		.. "by name or position (loadouts_get). Names as the dialog's box takes them: not blank, at most 100 bytes, no "
		.. "tree's title already; a {tag} in the name (as 'title {tag}') makes a tagged loadout, but not for copy and custom, "
		.. "where Path of Building fails on it. Everything is checked before anything changes. The result lists the "
		.. "loadouts afterwards as loadouts_get's first page, any loadouts the change took apart ('note'), and the side bar "
		.. "stats that moved. Loadout changes have no undo, as in "
		.. "the window; other set changes are made with the Tree, Items, Skills and Configuration tools.",
	destructive = true,
	modifies = true,
	usesDialog = true,
	maxBytes = 48 * 1024,
	required = { "action" },
	input = {
		action = { type = "string", enum = { "switch", "new", "copy", "custom", "rename", "delete", "sync" }, description = "What to do." },
		loadout = { type = { "integer", "string" }, description = "The loadout to act on, by name or position (loadouts_get lists them)." },
		name = { type = "string", description = "The name for a new, copied, custom or renamed loadout." },
		tree = { type = { "integer", "string" }, description = "custom: the tree to copy, by index or title (tree_get lists them); a new empty tree without it." },
		itemSet = { type = { "integer", "string" }, description = "custom: the item set to copy, by id or title (items_get lists them); a new empty one without it." },
		skillSet = { type = { "integer", "string" }, description = "custom: the skill set to copy, by id or title (skills_get lists them); a new empty one without it." },
		configSet = { type = { "integer", "string" }, description = "custom: the configuration set to copy, by id or title (config_get lists them); a new empty one without it." },
	},
	run = function(args, ctx)
		local build = T.Build()
		local run, subject = plan(build, args)
		local before = loadoutEntries(build)
		local done, changed = run()
		if changed then
			ctx:Changed()
		end
		local result = overview(build, { })
		result.done = done
		-- Loadouts the change took apart (a copy of a kind's only set makes it no longer go with every tree)
		local now = { }
		for _, entry in ipairs(loadoutEntries(build)) do
			now[entry.name] = true
		end
		local gone = { }
		for _, entry in ipairs(before) do
			if not now[entry.name] and entry.name ~= subject then
				t_insert(gone, entry.name)
			end
		end
		if gone[1] then
			result.note = s_format("No longer loadouts, as their tree's and sets' titles no longer match: %s.", t_concat(gone, ", "))
		end
		return result
	end,
}

-- Path of Building
--
-- Module: MCP Tools - Tree
-- The Tree tab: the passive tree, its weapon set passives and attribute nodes, and the tree list.
--
local T = ...

local t_insert = table.insert
local t_sort = table.sort
local t_concat = table.concat
local s_format = string.format

-- What the window calls a tree without a title.
local UNTITLED = "Default"

-- Allocated nodes come in pages of this many (at most NODES_MAX).
local NODES_PAGE = 100
local NODES_MAX = 200

-- Search results come in pages of this many (at most SEARCH_MAX).
local SEARCH_PAGE = 25
local SEARCH_MAX = 100

local function clean(text)
	return (StripEscapes(tostring(text)):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function statLines(node)
	local lines = { }
	for _, line in ipairs(node.sd or { }) do
		local text = clean(line)
		if text ~= "" then
			t_insert(lines, text)
		end
	end
	return T.Array(lines)
end

local function specTitle(spec)
	return spec.title or UNTITLED
end

local function isStart(node)
	return node.type == "ClassStart" or node.type == "AscendClassStart"
end

-- The weapon set an allocated node is in (1 to 3), or nil for the main tree.
local function weaponSetOf(node)
	local mode = node.allocMode or 0
	return mode ~= 0 and mode or nil
end

-- Whether a node takes an attribute of the user's choice (the "+5 to any Attribute" nodes).
local function isAttributeNode(spec, node)
	local base = spec.tree.nodes[node.id]
	return base and base.isAttribute and true or false
end

-- The choices a passive with choices offers (quest rewards such as Tattoo of Ngamahu, ascendancy passives such as
-- Lessons in War), as the window's dialog lists them (TreeTab:ModifyVariantPopup): by name, with the stats when
-- names repeat.
local function variantChoices(node)
	local nameCounts = { }
	for _, option in ipairs(node.options) do
		nameCounts[option.name] = (nameCounts[option.name] or 0) + 1
	end
	local labels = { }
	for _, option in ipairs(node.options) do
		t_insert(labels, nameCounts[option.name] > 1 and (option.name .. ": " .. t_concat(option.stats, "; ")) or option.name)
	end
	return labels
end

-- The choice made on a passive with choices, as the dialog shows it chosen, or nil.
local function chosenVariant(spec, node)
	local override = spec.hashOverrides[node.id]
	for index, option in ipairs(node.options) do
		if override and option.effectId == override.variantEffectId then
			return variantChoices(node)[index]
		end
	end
end

-- An allocated node's entry with the choice made on it, for a passive with choices: noChoice when it was
-- allocated without one (as a build without the choice saved loads it).
local function withChoice(spec, node, entry)
	if node.isMultipleChoiceVariant and node.alloc then
		entry.choice = chosenVariant(spec, node)
		entry.noChoice = not entry.choice or nil
	end
	return entry
end

local function ascendancyName(spec)
	return spec.curAscendClassId ~= 0 and spec.curAscendClassName or nil
end

-- The tree list as the selector shows it.
local function treeList(treeTab)
	local list = { }
	for index, spec in ipairs(treeTab.specList) do
		local used = spec:CountAllocNodes()
		t_insert(list, {
			index = index,
			title = specTitle(spec),
			class = spec.curClassName,
			ascendancy = ascendancyName(spec),
			points = used,
			version = spec.treeVersion,
			active = index == treeTab.activeSpec or nil,
		})
	end
	return list
end

-- The top bar's point counter (normal passives, each weapon set, ascendancy) and its tooltip. It shows
-- Weapon Set 3 only when the build has it.
local function pointCounter(build)
	local display = build.controls.pointDisplay
	local points = { }
	local pairsShown = { }
	for used, max in clean(display.str or ""):gmatch("(%d+)%s*/%s*(%d+)") do
		t_insert(pairsShown, { used = tonumber(used), max = tonumber(max) })
	end
	if #pairsShown >= 2 then
		points.passives = pairsShown[1]
		points.ascendancy = pairsShown[#pairsShown]
		for set = 1, #pairsShown - 2 do
			points["weaponSet" .. set] = pairsShown[set + 1]
		end
	end
	local req = clean(display.req or "")
	points.requiredLevel = tonumber(req:match("Required Level: (%d+)"))
	-- As the counter's tooltip shows it: "Act 3" or "Endgame"
	points.progress = req:match("Act: ([^\n]+)")
	points.extraPoints = tonumber(req:match("Extra Skillpoints: (%d+)"))
	return points
end

-- The warnings buildMode:EstimatePlayerProgress writes about the points spent in the tree.
local POINT_WARNINGS = {
	"^You have too many passive points allocated$",
	"^You have too many ascendancy points allocated$",
	"^You have too many secondary ascendancy points allocated$",
	"^You have allocated %d+ too many weapon set %d passives$",
	"^You have %d+ Weapon set %d passives available$",
}

local function pointWarnings(build)
	local list = { }
	for _, line in ipairs(build.controls.warnings.lines or { }) do
		local text = clean(line)
		for _, pattern in ipairs(POINT_WARNINGS) do
			if text:match(pattern) then
				t_insert(list, text)
				break
			end
		end
	end
	return T.Array(list)
end

-- The allocated nodes, by id, without the class and ascendancy starts.
local function allocatedIds(spec)
	local list = { }
	for id, node in pairs(spec.allocNodes) do
		if not isStart(node) then
			t_insert(list, id)
		end
	end
	t_sort(list)
	return list
end

local function describeNode(spec, node)
	return withChoice(spec, node, {
		id = node.id,
		name = clean(node.dn),
		type = node.type,
		weaponSet = weaponSetOf(node),
		ascendancy = node.ascendancyName,
		attribute = isAttributeNode(spec, node) or nil,
		questReward = node.isQuestReward,
		stats = statLines(node),
	})
end

-- The multiple choice node an allocated option was chosen on (as PassiveSpec:AllocNode finds it).
local function choiceOf(node)
	if not node.isMultipleChoiceOption then
		return nil
	end
	for _, other in ipairs(node.linked) do
		if other.isMultipleChoice and other.alloc then
			return { id = other.id, name = clean(other.dn) }
		end
	end
end

local function jewelSocket(build, node)
	local slot = build.itemsTab.sockets[node.id]
	local item = slot and build.itemsTab.items[slot.selItemId]
	return {
		id = node.id,
		name = clean(node.dn),
		socket = slot and slot.label or nil,
		jewel = item and { id = item.id, name = item.name } or nil,
	}
end

-- The passives items grant ("Allocates X": anoints, jewels), as the calculation adds them to the tree
-- (CalcSetup's GrantedPassive), with the item and slot that grant each. Only those the calculation added
-- count: an item in the weapon set it does not calculate with grants nothing. The copies of the amulet's
-- mods its bonus effect adds come later than the grants, so they grant nothing.
local function grantedByItems(build)
	local env = build.calcsTab.mainEnv
	local list = { }
	if not (env and env.grantedPassives and env.modDB) then
		return T.Array(list)
	end
	local slotOf = { }
	for slotName, item in pairs(env.player.itemList) do
		if type(item) == "table" and item.id and (not slotOf[item.id] or slotName < slotOf[item.id]) then
			slotOf[item.id] = slotName
		end
	end
	local seen = { }
	for _, entry in ipairs(env.modDB:Tabulate("LIST", nil, "GrantedPassive")) do
		local itemId = tonumber((entry.mod.source or ""):match("^Item:(%-?%d+):"))
		local item = itemId and build.itemsTab.items[itemId]
		for _, node in ipairs(itemId and env.spec:ResolveGrantedPassiveNodes(entry.value) or { }) do
			local key = node.id .. "|" .. itemId
			if env.grantedPassives[node.id] and not seen[key] then
				seen[key] = true
				t_insert(list, {
					id = node.id,
					name = clean(node.dn),
					type = node.type,
					item = item and { id = item.id, name = item.name } or nil,
					slot = slotOf[itemId],
					alsoAllocated = build.spec.allocNodes[node.id] and true or nil,
				})
			end
		end
	end
	t_sort(list, function(a, b)
		if a.id ~= b.id then
			return a.id < b.id
		end
		return (a.slot or "") < (b.slot or "")
	end)
	return T.Array(list)
end

-- Measured on 3 real builds (a level 80 Ranger, a level 93 Blood Mage and a level 94 Acolyte of Chayula with an
-- older tree): the summary 2.1 to 3.3 KB, a page of 200 nodes at most 16 KB. With the passives items grant, the
-- Blood Mage's summary is 3.4 KB: each granted passive adds about 130 bytes (an anoint on every item that takes
-- one and a jewel or two add under 2 KB).
T.Tool {
	name = "tree_get",
	title = "Read the passive tree",
	description = "Returns the active passive tree of the open build, as the Tree tab shows it: its title, class, ascendancy and tree "
		.. "version ('outdated' names the current version when it is older), the top bar's point counter (passives, Weapon Set 1, "
		.. "Weapon Set 2, Weapon Set 3 when the build has it, and ascendancy points, used and available, the required level and act), Path of Building's warnings about "
		.. "points, the allocated keystones, notables, ascendancy nodes and quest rewards ('questRewards': the counter leaves "
		.. "them out of the passives, but one in a weapon set counts in that set's points), the nodes allocated in each weapon "
		.. "set, the attribute nodes by the attribute chosen, the choice made on a passive with choices ('choice'; 'noChoice' when "
		.. "it has none, as a build planner file leaves it), the ascendancy options chosen on a multiple choice node ('optionOf'), the allocated "
		.. "jewel sockets with the Items tab's label ('Socket #n') and the jewel in them, the passives items grant ('grantedByItems': "
		.. "anoints and other 'Allocates' lines, as the calculation adds them, with the item and slot), and the tree list (index, "
		.. "title, class, points). Nodes come with their ids for tree_set. Pass detail 'nodes' to page through every allocated node with its "
		.. "type, weapon set and stats (then only the tree and the nodes come back). tree_search finds nodes that are not allocated.",
	readOnly = true,
	idempotent = true,
	maxBytes = 24 * 1024,
	input = {
		detail = { type = "string", enum = { "summary", "nodes" }, description = "summary (default), or nodes: every allocated node, in pages." },
		limit = T.PageArgs(NODES_PAGE, NODES_MAX).limit,
		offset = T.PageArgs(NODES_PAGE, NODES_MAX).offset,
	},
	run = function(args)
		local build = T.Build()
		build:ProcessBuildFlag()
		local spec = build.spec
		local treeTab = build.treeTab
		local result = {
			tree = { index = treeTab.activeSpec, title = specTitle(spec) },
			class = spec.curClassName,
			ascendancy = ascendancyName(spec),
			treeVersion = spec.treeVersion,
		}
		local ids = allocatedIds(spec)

		if args.detail == "nodes" then
			local nodes = { }
			for _, id in ipairs(ids) do
				t_insert(nodes, describeNode(spec, spec.allocNodes[id]))
			end
			result.nodes, result.page = T.Page(nodes, args, NODES_PAGE, NODES_MAX)
			return result
		end

		-- The version the Convert button converts to: always the latest one while the button shows
		result.outdated = treeTab.showConvert and latestTreeVersion or nil
		result.points = pointCounter(build)
		result.warnings = pointWarnings(build)
		result.trees = treeList(treeTab)

		-- What every frame does before drawing the Items tab: its tree sockets follow the allocated passives.
		build.itemsTab:UpdateSockets()
		local keystones, notables, ascendancyNodes, sockets, questRewards = { }, { }, { }, { }, { }
		local weaponSets = { { }, { }, { } }
		local attributes = { }
		for _, id in ipairs(ids) do
			local node = spec.allocNodes[id]
			local entry = { id = id, name = clean(node.dn) }
			if node.ascendancyName then
				t_insert(ascendancyNodes, withChoice(spec, node, { id = id, name = entry.name, optionOf = choiceOf(node) }))
			elseif node.isQuestReward then
				t_insert(questRewards, withChoice(spec, node, { id = id, name = entry.name }))
			elseif node.type == "Keystone" then
				t_insert(keystones, entry)
			elseif node.type == "Notable" then
				t_insert(notables, entry)
			end
			if node.type == "Socket" or node.containJewelSocket then
				t_insert(sockets, jewelSocket(build, node))
			end
			if weaponSets[node.allocMode or 0] then
				t_insert(weaponSets[node.allocMode], entry)
			end
			if isAttributeNode(spec, node) then
				local name = clean(node.dn)
				attributes[name] = attributes[name] or { }
				t_insert(attributes[name], id)
			end
		end
		result.keystones = T.Array(keystones)
		result.notables = T.Array(notables)
		result.ascendancyNodes = T.Array(ascendancyNodes)
		result.questRewards = T.Array(questRewards)
		result.weaponSet1 = T.Array(weaponSets[1])
		result.weaponSet2 = T.Array(weaponSets[2])
		if weaponSets[3][1] or build.itemsTab:GetWeaponSetCount() == 3 then
			result.weaponSet3 = T.Array(weaponSets[3])
		end
		result.attributes = attributes
		result.jewelSockets = T.Array(sockets)
		result.grantedByItems = grantedByItems(build)
		return result
	end,
}

------------------------------------------------------------------------------
-- Searching the tree
------------------------------------------------------------------------------

-- Node types a search can filter by. Ascendancy nodes are only 'ascendancy'; attribute nodes only 'attribute';
-- quest rewards only 'quest'.
local NODE_CATEGORIES = { "normal", "notable", "keystone", "socket", "attribute", "ascendancy", "quest" }

local function nodeCategory(spec, node)
	if node.ascendancyName then
		return "ascendancy"
	elseif node.isQuestReward then
		return "quest"
	elseif isAttributeNode(spec, node) then
		return "attribute"
	end
	return node.type:lower()
end

-- The words of a search, as the Tree tab's search box splits them (PassiveTreeView:Draw's prepSearch):
-- "quoted text" is one word, the rest is split on spaces.
local function searchWords(search)
	search = search:lower()
	local words = { }
	for phrase in search:gmatch('"([^"]*)"') do
		words[#words + 1] = phrase
		search = search:gsub('"' .. phrase:gsub("([%(%)])", "%%%1") .. '"', "")
	end
	for word in search:gmatch("(%S*)") do
		if word:match("%S") ~= nil then
			words[#words + 1] = word
		end
	end
	return words
end

-- The nodes a node's unlock constraint needs that are not allocated.
local function lockedBehind(spec, node)
	local needed = { }
	for _, nodeId in ipairs(node.unlockConstraint and node.unlockConstraint.nodes or { }) do
		if not spec.nodes[nodeId].alloc then
			t_insert(needed, spec.nodes[nodeId])
		end
	end
	return needed
end

-- Whether every node a node's unlock constraint needs is allocated, as PassiveTreeView:checkUnlockConstraints
-- finds it while the mouse is not on the node that reveals them (it then shows them all).
local function isUnlocked(spec, node)
	return lockedBehind(spec, node)[1] == nil
end

-- Whether the tree shows a node as a passive to pick: not a start, an image or a proxy, not hidden by the
-- choice made on a passive with choices (PassiveTreeView:Draw), and not locked behind an unallocated node.
local function isPickable(spec, node)
	if isStart(node) or node.type == "OnlyImage" or node.isProxy or (node.group and node.group.isProxy) then
		return false
	elseif node.variantRequirement and not spec:IsNodeVariantVisible(node) then
		return false
	end
	return isUnlocked(spec, node)
end

-- The attributes an attribute node offers, as the window's dialog lists them: some only once a passive that
-- unlocks them is allocated (PassiveSpec:GetUnlockedAttributeListForNodeId).
local function attributeChoices(spec, node)
	return T.Array(spec:GetUnlockedAttributeListForNodeId(node.id))
end

local function isAllocated(node)
	return node.alloc and true or false
end

local function searchEntry(build, node)
	local spec = build.spec
	local granted = not node.alloc and build.calcsTab.mainEnv.grantedPassives[node.id]
	local entry = {
		id = node.id,
		name = clean(node.dn),
		type = node.type,
		ascendancy = node.ascendancyName,
		allocated = isAllocated(node),
		-- Allocated by an item, as the window draws it; not something to spend points on
		grantedByItem = granted and true or nil,
		weaponSet = node.alloc and weaponSetOf(node) or nil,
		questReward = node.isQuestReward,
		choices = node.isMultipleChoiceVariant and T.Array(variantChoices(node)) or nil,
		stats = statLines(node),
	}
	withChoice(spec, node, entry)
	if not node.alloc and not granted then
		if node.path then
			entry.pointsNeeded = #node.path
		else
			entry.reachable = false
		end
	end
	if isAttributeNode(spec, node) then
		entry.attribute = true
		entry.attributeChoices = attributeChoices(spec, node)
	end
	return entry
end

-- Allocated first, then the nearest (unreachable last), then by name and id.
local function searchOrder(a, b)
	if isAllocated(a) ~= isAllocated(b) then
		return isAllocated(a)
	end
	local da, db = a.path and #a.path or math.huge, b.path and #b.path or math.huge
	if da ~= db then
		return da < db
	end
	if a.dn ~= b.dn then
		return a.dn < b.dn
	end
	return a.id < b.id
end

-- Measured on 3 real builds: a page of 100 nodes is at most 21.5 KB (any node, notables, ascendancy nodes or a word
-- matching 1400 nodes), a page of 25 under 5 KB.
T.Tool {
	name = "tree_search",
	title = "Search the passive tree",
	description = "Finds passive nodes with the Tree tab's own search: every word must appear in a node's name, stats, modifier "
		.. "names or type (\"quoted text\" is one word; Lua patterns work; start with 'oil:' for anoint recipes). The Tree tab's "
		.. "search box is left as it is. Filter by allocation, node type ('ascendancy' covers every ascendancy node, 'attribute' the "
		.. "nodes that take an attribute of your choice) and weapon set (0 the main tree, 1 to 3 the nodes allocated in that weapon "
		.. "set). Each node comes with its id, name, type, stats, whether it is allocated and in which weapon set, the points needed "
		.. "to reach it on the shortest path (reachable false when it cannot be reached; grantedByItem for nodes an item allocates), "
		.. "its ascendancy, for attribute nodes the attributes it offers, and for passives with choices the choices as the window's "
		.. "dialog lists them and the one made. Quest rewards ('questReward'; 'quest' in 'types' filters them, their own type stays "
		.. "as the tree's) stand on their own: 1 point away, as the window says; the counter leaves them out of the passives, but "
		.. "one in a weapon set counts in that set's points. Passives a choice hides, as the Master at Arms' Warband passives, are left "
		.. "out, as the window hides them. Allocated nodes come first, then the nearest. Without a query it lists every node passing the "
		.. "filters. Pass the ids to tree_set.",
	readOnly = true,
	idempotent = true,
	maxBytes = 32 * 1024,
	input = {
		query = { type = "string", maxLength = 100, description = "Search text, as typed in the Tree tab's search box, for example 'life regeneration' or '\"maximum life\"'." },
		allocated = { type = "string", enum = { "any", "allocated", "unallocated" }, description = "Which nodes to include (default any)." },
		types = { type = "array", items = { type = "string", enum = NODE_CATEGORIES }, maxItems = #NODE_CATEGORIES, description = "Node types to include (default all)." },
		weaponSet = { type = "integer", minimum = 0, maximum = 3, description = "Only nodes allocated in this weapon set: 0 the main tree, 1 to 3 a weapon set." },
		limit = T.PageArgs(SEARCH_PAGE, SEARCH_MAX).limit,
		offset = T.PageArgs(SEARCH_PAGE, SEARCH_MAX).offset,
	},
	run = function(args)
		local build = T.Build()
		build:ProcessBuildFlag()
		local spec = build.spec
		local viewer = build.treeTab.viewer
		local words = searchWords(args.query or "")
		-- The window's matching reads the words from the viewer; a stand-in keeps the user's search as it is,
		-- and checks unlock constraints whatever node the mouse is on.
		local searcher = setmetatable({
			searchParams = words,
			checkUnlockConstraints = function(_, _, node)
				return isUnlocked(spec, node)
			end,
		}, { __index = viewer })
		local types
		if args.types and args.types[1] then
			types = { }
			for _, name in ipairs(args.types) do
				types[name] = true
			end
		end
		local matches = { }
		for _, node in pairs(spec.nodes) do
			local include = node.dn and isPickable(spec, node)
			if include and args.allocated == "allocated" then
				include = node.alloc
			elseif include and args.allocated == "unallocated" then
				include = not node.alloc
			end
			if include and args.weaponSet then
				include = node.alloc and (weaponSetOf(node) or 0) == args.weaponSet
			end
			if include and types then
				include = types[nodeCategory(spec, node)]
			end
			if include and words[1] then
				include = viewer.DoesNodeMatchSearchParams(searcher, build, node)
			end
			if include then
				t_insert(matches, node)
			end
		end
		t_sort(matches, searchOrder)
		local nodes = { }
		for _, node in ipairs(matches) do
			t_insert(nodes, searchEntry(build, node))
		end
		local page, paging = T.Page(nodes, args, SEARCH_PAGE, SEARCH_MAX)
		return { query = args.query, words = T.Array(words), nodes = page, page = paging }
	end,
}

------------------------------------------------------------------------------
-- Changing the tree
------------------------------------------------------------------------------

-- At most this many nodes to remove and allocate in one call.
local MAX_NODES = 100

-- Keystones and jewel sockets: the window allocates them only from the main tree.
local function isGlobal(node)
	return node.type == "Keystone" or node.type == "Socket" or node.containJewelSocket
end

-- What the window's warnings call a global node.
local function globalKind(node)
	return node.type == "Keystone" and "keystones" or "jewel sockets"
end

local function weaponSetName(mode)
	return (mode or 0) == 0 and "the main tree" or s_format("weapon set %d", mode)
end

local function byId(a, b)
	return a.id < b.id
end

-- The nearest notable or keystone, within a few links, to tell same-named passives apart.
local function landmark(node)
	local depth = { [node] = 0 }
	local queue, head = { node }, 1
	while queue[head] do
		local current = queue[head]
		head = head + 1
		if current ~= node and (current.type == "Notable" or current.type == "Keystone") then
			return clean(current.dn)
		end
		if depth[current] < 4 then
			for _, other in ipairs(current.linked) do
				if not depth[other] then
					depth[other] = depth[current] + 1
					t_insert(queue, other)
				end
			end
		end
	end
end

local function describeCandidate(node)
	local where = node.alloc and "allocated" or node.path and s_format("%d points away", #node.path) or "not reachable"
	local near = landmark(node)
	return s_format("%d (%s%s)", node.id, where, near and (", near " .. near) or "")
end

-- Whether a node is called name (lowercase): as the window shows it, or a passive with choices by its own name
-- whatever was chosen.
local function isCalled(spec, node, name)
	return clean(node.dn):lower() == name or (node.isMultipleChoiceVariant and clean(spec.tree.nodes[node.id].dn):lower() == name)
end

-- The node a client names, by id or by its exact name (ignoring case); fails saying which to give.
local function findNode(spec, ref, prefix)
	if type(ref) == "number" then
		local node = spec.nodes[ref]
		if not node or node.type == "OnlyImage" then
			T.Fail("%sThe tree has no passive with id %d; tree_search finds passives and their ids.", prefix, ref)
		end
		return node
	end
	local wanted = clean(ref):lower()
	local found = { }
	for _, node in pairs(spec.nodes) do
		if node.dn and node.type ~= "OnlyImage" and isCalled(spec, node, wanted) then
			t_insert(found, node)
		end
	end
	if found[2] then
		t_sort(found, byId)
		local listed = { }
		for i = 1, math.min(#found, 10) do
			t_insert(listed, describeCandidate(found[i]))
		end
		T.Fail("%sSeveral passives are called '%s' (%d of them; ids %s%s); give the id of the one meant.", prefix, ref, #found,
			t_concat(listed, ", "), #found > 10 and ", ..." or "")
	elseif not found[1] then
		T.Fail("%sNo passive is called '%s'; tree_search finds passives by their name or stats.", prefix, ref)
	end
	return found[1]
end

-- Switch to the ascendancy a node belongs to, as a click on it does (PassiveTreeView:Draw): another
-- ascendancy of the class is chosen; another class's is refused. Returns the ascendancy switched to.
local function switchAscendancyFor(spec, node, prefix)
	local current = spec.curAscendClassId ~= 0 and (spec.curAscendClass.replace or spec.curAscendClassBaseName)
	if node.ascendancyName == current then
		return nil
	end
	if spec.curSecondaryAscendClass and node.ascendancyName == spec.curSecondaryAscendClass.id then
		return nil
	end
	for ascendClassId, ascendClass in pairs(spec.curClass.classes) do
		if ascendClass.id == node.ascendancyName then
			spec:SelectAscendClass(ascendClassId)
			return ascendClass.name
		end
	end
	for _, class in pairs(spec.tree.classes) do
		for _, ascendClass in pairs(class.classes) do
			if ascendClass.id == node.ascendancyName then
				T.Fail("%s%s is a passive of %s, an ascendancy of the %s; change the class and ascendancy with build_edit first.",
					prefix, clean(node.dn), ascendClass.name, class.name)
			end
		end
	end
	T.Fail("%s%s belongs to an ascendancy this tree does not offer.", prefix, clean(node.dn))
end

-- The index of an attribute among the ones an attribute node offers, or fail listing them.
local function attributeIndex(spec, node, attribute, prefix)
	local choices = attributeChoices(spec, node)
	for _, name in ipairs(choices) do
		if name:lower() == attribute:lower() then
			-- The node's own option index, as the dialog's Allocate takes it
			return spec:GetAttributeIndexForNodeId(node.id, name), name
		end
	end
	T.Fail("%s%s offers %s; '%s' is not one of them.", prefix, clean(node.dn), t_concat(choices, ", "), attribute)
end

-- The option a passive with choices offers, by its label in the window's dialog, and the label; or fail listing them.
local function variantOption(spec, node, choice, prefix)
	local choices = variantChoices(node)
	for index, label in ipairs(choices) do
		if label:lower() == choice:lower() then
			return node.options[index], label
		end
	end
	T.Fail("%s%s offers %s; '%s' is not one of them.", prefix, clean(spec.tree.nodes[node.id].dn), t_concat(choices, ", "), choice)
end

-- Remove a node with every node that depends on it, as a click on an allocated node does. takenOff holds
-- the nodes earlier removals of the call took off; naming one again changes nothing. Returns whether it changed.
local function removeNode(spec, ref, prefix, takenOff)
	local node = findNode(spec, ref, prefix)
	if takenOff[node.id] then
		return false
	end
	if isStart(node) then
		T.Fail("%s%s is where the class or ascendancy starts and cannot be removed.", prefix, clean(node.dn))
	end
	if not node.alloc then
		T.Fail("%s%s (%d) is not allocated.", prefix, clean(node.dn), node.id)
	end
	for _, depNode in ipairs(node.depends) do
		takenOff[depNode.id] = true
	end
	if isAttributeNode(spec, node) then
		-- A removed attribute node goes back to "+5 to any Attribute"
		spec.hashOverrides[node.id] = nil
	end
	spec:DeallocNode(node)
	return true
end

-- What a request asks for on a passive, checked against what the passive offers: its attribute (index, attribute) or its
-- choice (option, choice), and the weapon set. Refuses a passive where a class or ascendancy starts.
local function requestedPassive(spec, request, prefix)
	local node = findNode(spec, request.node, prefix)
	local name = clean(node.dn)
	local index, attribute
	if request.attribute then
		if not isAttributeNode(spec, node) then
			T.Fail("%s%s is not an attribute node; give 'attribute' only for nodes that offer one (tree_search lists their attributeChoices).", prefix, name)
		end
		index, attribute = attributeIndex(spec, node, request.attribute, prefix)
	end
	local option, choice
	if request.choice then
		if not node.isMultipleChoiceVariant then
			T.Fail("%s%s has no choices; give 'choice' only for passives that offer them (tree_search lists their choices).", prefix, name)
		end
		option, choice = variantOption(spec, node, request.choice, prefix)
	end
	if isStart(node) then
		T.Fail("%s%s is where a class or ascendancy starts; change the class or ascendancy with build_edit.", prefix, name)
	end
	return { node = node, name = name, index = index, attribute = attribute, option = option, choice = choice, weaponSet = request.weaponSet or 0 }
end

-- Make another choice on an allocated passive, as the choice dialog a right click on it opens does, whatever weapon set it
-- is in. Returns whether it changed.
local function changeChoice(spec, asked, record)
	local node, choice = asked.node, asked.choice
	local chosen = chosenVariant(spec, node)
	if chosen == choice then
		return false
	end
	spec:SwitchVariantNode(node.id, asked.option.effectId)
	spec:BuildAllDependsAndPaths()
	t_insert(record.choicesChanged, { id = node.id, from = chosen, to = choice })
	return true
end

-- Fail unless the window would let the passive be picked for the weapon set asked.
local function checkWeaponSet(spec, asked, prefix)
	local node, name, weaponSet = asked.node, asked.name, asked.weaponSet
	-- Alt+scroll reaches Weapon Set 3 only when the build has it
	if weaponSet == 3 and spec.build.itemsTab:GetWeaponSetCount() < 3 then
		T.Fail("%sThe build has no Weapon Set 3: Path of Building offers it only with 'Gain an additional Weapon Set'.", prefix)
	end
	if isGlobal(node) and weaponSet ~= 0 then
		T.Fail("%sCannot allocate %s while weapon set %d is selected (%s). Tip, as the window gives it: switch to the main tree, here by leaving out 'weaponSet'.",
			prefix, globalKind(node), weaponSet, name)
	end
	if node.isOnlyWeaponSet and weaponSet == 0 then
		T.Fail("%sThis node can only be allocated to a weapon set, but you are not in weapon set allocation mode (%s). Give 'weaponSet'.", prefix, name)
	end
end

-- Change an allocated passive's attribute, as an attribute hotkey on it does. Returns whether it changed; fails when the
-- passive is allocated in another weapon set than the one asked.
local function changeAllocated(spec, asked, prefix, record)
	local node, name, index, attribute = asked.node, asked.name, asked.index, asked.attribute
	-- Ascendancy passives go in the main tree whatever weapon set is chosen, but for those that go only in a weapon set
	-- (PassiveSpec:AllocNode)
	local mode = (node.ascendancyName and not node.isOnlyWeaponSet) and 0 or asked.weaponSet
	if (node.allocMode or 0) ~= mode then
		T.Fail("%s%s (%d) is allocated in %s; to have it in %s, remove it in the same call (removals run first).",
			prefix, name, node.id, weaponSetName(node.allocMode), weaponSetName(mode))
	end
	if index and node.dn ~= attribute then
		-- As an attribute hotkey on an allocated attribute node
		spec:SwitchAttributeNode(node.id, index)
		spec.attributeIndex = index
		spec:BuildAllDependsAndPaths()
		t_insert(record.attributesChanged, { id = node.id, from = name, to = attribute })
		return true
	end
	return false
end

-- Fail unless a click would allocate the passive now, or open the dialog the request answers.
local function checkAllocatable(spec, viewer, asked, prefix)
	local node, name = asked.node, asked.name
	local locked = { }
	for _, needed in ipairs(lockedBehind(spec, node)) do
		t_insert(locked, s_format("%s (%d)", clean(needed.dn), needed.id))
	end
	if locked[1] then
		T.Fail("%s%s is locked until %s is allocated.", prefix, name, t_concat(locked, " and "))
	end
	if not node.path then
		T.Fail("%s%s (%d) cannot be reached from the allocated tree.", prefix, name, node.id)
	end
	if isGlobal(node) and viewer:IsConnectedToWeaponSetNodes(node) then
		T.Fail("%sCannot allocate %s - connected to weapon set nodes (%s). Tip, as the window gives it: deallocate weapon set nodes in the connection path to allow allocation.",
			prefix, globalKind(node), name)
	end
	if isAttributeNode(spec, node) and not asked.index then
		T.Fail("%s%s is an attribute node: give 'attribute' (%s), as the window's dialog asks.", prefix, name, t_concat(attributeChoices(spec, node), ", "))
	end
	if node.isMultipleChoiceVariant and not asked.option then
		T.Fail("%s%s offers choices: give 'choice' (%s), as the window's dialog asks.", prefix, name, t_concat(variantChoices(node), ", "))
	end
end

-- Allocate the passive in the weapon set asked, with its attribute or choice, as a click and the dialogs' Allocate do; the
-- window's own weapon set mode is put back.
local function allocateIn(spec, asked, prefix)
	local node, name, weaponSet, index, option = asked.node, asked.name, asked.weaponSet, asked.index, asked.option
	local savedMode = spec.allocMode
	spec.allocMode = weaponSet
	local ok, err = pcall(function()
		if not spec:GetEffectiveAllocationPath(node) then
			T.Fail("%s%s (%d) cannot be reached in %s from passives it can path through.", prefix, name, node.id, weaponSetName(weaponSet))
		end
		if index then
			-- As the attribute dialog's Allocate
			spec:SwitchAttributeNode(node.id, index)
			spec.attributeIndex = index
		elseif option then
			-- As the choice dialog's Allocate
			spec:SwitchVariantNode(node.id, option.effectId)
		end
		spec:AllocNode(node)
	end)
	spec.allocMode = savedMode
	if not ok then
		error(err, 0)
	end
	if not node.alloc then
		T.Fail("%sPath of Building did not allocate %s (%d).", prefix, name, node.id)
	end
end

-- Allocate a node, or change an allocated attribute node's attribute or a passive's choice, as the Tree tab
-- does: the weapon set chosen with Alt+scroll, then a click (or the attribute or choice dialog's Allocate, an
-- attribute hotkey on an allocated node, or the choice dialog a right click on an allocated passive opens).
-- record notes what it did. Returns whether it changed.
local function allocateNode(spec, viewer, request, prefix, record)
	local asked = requestedPassive(spec, request, prefix)
	local node = asked.node
	if asked.option and node.alloc then
		return changeChoice(spec, asked, record)
	end
	checkWeaponSet(spec, asked, prefix)
	if node.alloc then
		return changeAllocated(spec, asked, prefix, record)
	end
	if node.ascendancyName then
		local switched = switchAscendancyFor(spec, node, prefix)
		if switched then
			record:AscendancySwitched(spec, switched)
		end
	end
	checkAllocatable(spec, viewer, asked, prefix)
	allocateIn(spec, asked, prefix)
	return true
end

-- Run every change on spec, removals first, each in the order given. Returns whether any changed the tree.
local function applyChanges(spec, viewer, args, record)
	local changed = false
	local takenOff = { }
	for i, ref in ipairs(args.remove or { }) do
		if removeNode(spec, ref, s_format("remove[%d]: ", i - 1), takenOff) then
			changed = true
			record:Changed(spec)
		end
	end
	for i, request in ipairs(args.allocate or { }) do
		if allocateNode(spec, viewer, request, s_format("allocate[%d]: ", i - 1), record) then
			changed = true
			record:Changed(spec)
		end
	end
	return changed
end

-- What planning on a copy records: nothing reaches the build or the window.
local function planningRecord()
	local record = { attributesChanged = { }, choicesChanged = { } }
	function record:Changed() end
	function record:AscendancySwitched(_, ascendancy)
		self.ascendancySwitched = ascendancy
	end
	return record
end

-- What the changes record on the build's tree: each one is a step to undo, as a click.
local function buildRecord(build, ctx)
	local record = { attributesChanged = { }, choicesChanged = { } }
	function record:Changed(spec)
		spec:AddUndoState()
		build.buildFlag = true
		ctx:Changed()
	end
	function record:AscendancySwitched(spec, ascendancy)
		self.ascendancySwitched = ascendancy
		spec:SetWindowTitleWithBuildClass()
		self:Changed(spec)
	end
	return record
end

-- A copy of a tree to plan changes on, as the tree list's Copy makes one, with the passives items
-- allocate as the calculation gives them to the tree; the window is left as it is. With version, the copy
-- is converted to it as TreeTab:ConvertToVersion converts a tree, which takes those passives as the tree's own.
local function planningCopy(build, spec, version)
	version = version or spec.treeVersion
	local copy = new("PassiveSpec"):PassiveSpec(build, version)
	copy.jewels = copyTable(spec.jewels)
	local state = spec:CreateUndoState()
	local classId, ascendClassId = state.classId, state.ascendClassId
	if version ~= spec.treeVersion then
		-- As RestoreUndoState finds the class and ascendancy in another tree version
		classId = copy.tree.classIntegerIdMap[state.classInternalId]
		local ascendancy = state.ascendancyInternalId ~= "" and copy.tree.internalAscendNameMap[state.ascendancyInternalId]
		ascendClassId = ascendancy and ascendancy.ascendClassId or 0
	end
	local own, granted = { }, { }
	for _, id in ipairs(state.hashList) do
		local node = spec.allocNodes[id]
		if node and node.isGrantedPassive and node.isFreeAllocate and version == spec.treeVersion then
			granted[id] = node
		else
			t_insert(own, id)
		end
	end
	-- RestoreUndoState's steps, without its new window title
	copy:ImportFromNodeList(nil, classId, ascendClassId, state.secondaryAscendClassId, own, state.weaponSets,
		state.hashOverrides, state.masteryEffects, version)
	copy:SetGrantedPassiveNodes(granted)
	copy:BuildClusterJewelGraphs()
	copy.attributeIndex = spec.attributeIndex
	copy.allocMode = spec.allocMode
	return copy
end

-- What the tree has allocated, by id: name and weapon set.
local function allocatedState(spec)
	local state = { }
	for id, node in pairs(spec.allocNodes) do
		if not isStart(node) then
			state[id] = { name = clean(node.dn), mode = node.allocMode or 0 }
		end
	end
	return state
end

-- What changed between two allocated states.
local function allocationChanges(spec, before, after)
	local added, removed, moved = { }, { }, { }
	for id, now in pairs(after) do
		local was = before[id]
		if not was then
			t_insert(added, {
				id = id,
				name = now.name,
				weaponSet = now.mode ~= 0 and now.mode or nil,
				attribute = isAttributeNode(spec, spec.nodes[id]) and now.name or nil,
				choice = spec.nodes[id].isMultipleChoiceVariant and chosenVariant(spec, spec.nodes[id]) or nil,
			})
		elseif was.mode ~= now.mode then
			t_insert(moved, { id = id, name = now.name, from = was.mode, to = now.mode })
		end
	end
	for id, was in pairs(before) do
		if not after[id] then
			t_insert(removed, { id = id, name = was.name, weaponSet = was.mode ~= 0 and was.mode or nil })
		end
	end
	t_sort(added, byId)
	t_sort(removed, byId)
	t_sort(moved, byId)
	return added, removed, moved
end

-- Jewels left in sockets this call removed: they stay there, doing nothing until the socket is allocated again.
local function jewelsLeft(build, removed)
	local list = { }
	for _, entry in ipairs(removed) do
		local slot = build.itemsTab.sockets[entry.id]
		local item = slot and build.itemsTab.items[slot.selItemId]
		if item then
			t_insert(list, { socket = entry.id, jewel = { id = item.id, name = item.name } })
		end
	end
	return list[1] and list or nil
end

-- At most MAX_NODES passives per call, removals and allocations together.
local function checkNodeCount(args)
	if #(args.remove or { }) + #(args.allocate or { }) > MAX_NODES then
		T.Fail("At most %d passives can be removed and allocated in one call; split the changes.", MAX_NODES)
	end
end

-- Make the passive changes on a copy of a tree (of version, when it is to be converted), as they would be
-- made on the build's: every one checked, so that one that cannot be made fails before the build changes.
-- The window is left as it is. Returns the copy, whether anything would change, and what record noted.
local function planOnCopy(build, spec, version, args)
	local viewer = build.treeTab.viewer
	local record = planningRecord()
	local searchStrCached = viewer.searchStrCached
	-- Jewel radii as the window sets them for the tree it shows (TreeTab:SetActiveSpec)
	data.setJewelRadiiGlobally(version)
	local planned, copyOrError, wouldChange = pcall(function()
		local copy = planningCopy(build, spec, version)
		return copy, applyChanges(copy, viewer, args, record)
	end)
	data.setJewelRadiiGlobally(build.spec.treeVersion)
	-- The copy's changes reset the search highlight as the build's would; it has not changed
	viewer.searchStrCached = searchStrCached
	if not planned then
		error(copyOrError, 0)
	end
	return copyOrError, wouldChange, record
end

-- What the passive changes did, from the tree's allocated state before them to spec as they left it, with
-- what record noted: as tree_set and simulate report them.
local function passiveChanges(build, spec, before, record)
	local added, removed, moved = allocationChanges(spec, before, allocatedState(spec))
	return {
		added = T.Array(added),
		removed = T.Array(removed),
		moved = moved[1] and moved or nil,
		attributesChanged = record.attributesChanged[1] and record.attributesChanged or nil,
		choicesChanged = record.choicesChanged[1] and record.choicesChanged or nil,
		ascendancySwitched = record.ascendancySwitched,
		jewelsLeft = jewelsLeft(build, removed),
	}
end

------------------------------------------------------------------------------
-- The tree list
------------------------------------------------------------------------------

-- The index of the tree a client names, by its index or title; the active one by default when allowed.
local function findTree(treeTab, ref, verb, activeByDefault)
	if ref == nil then
		if activeByDefault then
			return treeTab.activeSpec
		end
		T.Fail("tree: give the tree to %s with 'target' (its index or title; tree_get lists them).", verb)
	end
	local entries = { }
	for index, spec in ipairs(treeTab.specList) do
		t_insert(entries, { key = index, label = specTitle(spec) })
	end
	return T.FindEntry(entries, ref, "tree", "index", "tree: ")
end

-- The tree list's own control (the Manage trees dialog's list), with a tree selected in it.
local function specListControl(treeTab, index)
	local list = new("PassiveSpecListControl"):PassiveSpecListControl(nil, { 0, 0, 350, 200 }, treeTab)
	if index then
		list.selIndex = index
		list.selValue = treeTab.specList[index]
	end
	return list
end

-- Fill in and save the name dialog PassiveSpecListControl:RenameSpec opened.
local function saveTreeName(name)
	local popup = main.popups[1]
	popup.controls.edit:SetText(name, true)
	popup.controls.save.onClick()
end

-- The passives a tree had allocated that its conversion did not keep (gone, or another passive now).
local function lostInConversion(before, spec)
	local lost = { }
	for id, was in pairs(before) do
		local node = spec.allocNodes[id]
		if not node or clean(node.dn) ~= was.name then
			t_insert(lost, { id = id, name = was.name })
		end
	end
	t_sort(lost, byId)
	return lost
end

local function titleAt(treeTab, index)
	return specTitle(treeTab.specList[index])
end

-- The tree list's actions: what each takes besides 'action' (fields), and plan(build, treeTab, request), which checks the
-- request before anything changes. It returns the tree left active (spec), the tree version it will have (version, when
-- converted), and run(), which acts as the tree selector, the Manage trees dialog and the convert buttons do and returns
-- what was done, or nil when nothing changed; a conversion then also leaves the passives it did not keep in plan.lost.
local TREE_ACTIONS = {
	switch = {
		fields = { target = true },
		plan = function(build, treeTab, request)
			local index = findTree(treeTab, request.target, "switch to")
			return { spec = treeTab.specList[index], run = function()
				if index == treeTab.activeSpec then
					return nil
				end
				-- As choosing it in the tree selector
				treeTab.controls.specSelect.selFunc(index, treeTab.specList[index])
				return s_format("'%s' (index %d) is now the active tree.", titleAt(treeTab, index), index)
			end }
		end,
	},
	new = {
		fields = { name = true },
		plan = function(build, treeTab, request)
			local name = T.CheckSetTitle(request.name)
			return { spec = build.spec, run = function()
				specListControl(treeTab).controls.new.onClick()
				saveTreeName(name)
				return s_format("Created the tree '%s' (index %d), with the class and ascendancy of the active tree. As in the window, "
					.. "the active tree stays '%s'; switch to the new one with tree action 'switch'.", name, #treeTab.specList, titleAt(treeTab, treeTab.activeSpec))
			end }
		end,
	},
	copy = {
		fields = { target = true, name = true },
		plan = function(build, treeTab, request)
			local index = findTree(treeTab, request.target, "copy", true)
			local source = titleAt(treeTab, index)
			local name = T.CopyTitle(source, request.name)
			return { spec = build.spec, run = function()
				specListControl(treeTab, index).controls.copy.onClick()
				saveTreeName(name)
				return s_format("Copied the tree '%s' to '%s' (index %d). As in the window, the active tree stays '%s'.",
					source, name, #treeTab.specList, titleAt(treeTab, treeTab.activeSpec))
			end }
		end,
	},
	rename = {
		fields = { target = true, name = true },
		plan = function(build, treeTab, request)
			local index = findTree(treeTab, request.target, "rename", true)
			local old = titleAt(treeTab, index)
			local name = T.CheckSetTitle(request.name)
			return { spec = build.spec, run = function()
				if old == name then
					return nil
				end
				specListControl(treeTab, index).controls.rename.onClick()
				saveTreeName(name)
				return s_format("Renamed the tree '%s' to '%s'.", old, name)
			end }
		end,
	},
	delete = {
		fields = { target = true },
		plan = function(build, treeTab, request)
			local index = findTree(treeTab, request.target, "delete")
			local deleted = titleAt(treeTab, index)
			if #treeTab.specList == 1 then
				T.Fail("tree: '%s' is the only tree and a build always keeps one; create or copy another tree first.", deleted)
			end
			local order = { }
			for i = 1, #treeTab.specList do
				order[i] = i
			end
			-- The window makes the tree before a deleted active one active, as the set services do
			local _, nextActive = T.AfterDelete(order, index, treeTab.activeSpec)
			return { spec = treeTab.specList[nextActive], run = function()
				specListControl(treeTab, index).controls.delete.onClick()
				-- Its confirmation's Delete
				main.popups[1].controls.confirm.onClick()
				return s_format("Deleted the tree '%s'; '%s' is the active tree.", deleted, titleAt(treeTab, treeTab.activeSpec))
			end }
		end,
	},
	convert = {
		fields = { replaceOld = true },
		plan = function(build, treeTab, request)
			local spec = build.spec
			if not treeTab.showConvert then
				T.Fail("tree: the active tree '%s' is already of the current version (%s); only older trees can be converted.",
					specTitle(spec), spec.treeVersion)
			end
			local replaceOld = request.replaceOld == true
			local plan = { spec = spec, version = latestTreeVersion }
			function plan.run()
				local before = allocatedState(spec)
				local old = specTitle(spec)
				if replaceOld then
					-- The version list's Convert, which replaces the old tree
					treeTab:OpenVersionConvertPopup(latestTreeVersion)
					main.popups[1].controls.convert.onClick()
				else
					-- The Convert button above the tree, which keeps the old tree
					treeTab.controls.specConvert.onClick()
				end
				plan.lost = lostInConversion(before, build.spec)
				return s_format("Converted the tree '%s' from version %s to %s%s; %s", old, spec.treeVersion, latestTreeVersion,
					replaceOld and ", replacing it" or ", keeping the old one before it in the list",
					plan.lost[1] and s_format("%d passives were not kept (listed in 'lost').", #plan.lost) or "every passive was kept.")
			end
			return plan
		end,
	},
}

-- Check a tree list request before anything changes. Returns its plan (TREE_ACTIONS).
local function planTreeAction(build, request)
	local action = TREE_ACTIONS[request.action]
	for key in pairs(request) do
		if key ~= "action" and not action.fields[key] then
			T.Fail("tree (%s): '%s' is not used by this action.", request.action, key)
		end
	end
	return action.plan(build, build.treeTab, request)
end

local TREE_INPUT = {
	type = "object",
	description = "A tree list action, run first, so that the passive changes apply to the tree it leaves active.",
	properties = {
		action = { type = "string", enum = { "switch", "new", "copy", "rename", "delete", "convert" }, description = "What to do: as the tree selector, the Manage trees dialog, and the convert buttons of an older tree." },
		target = { type = { "integer", "string" }, description = "The tree, by index or title (tree_get lists them); copy and rename default to the active tree." },
		name = { type = "string", description = "The title for a new, copied or renamed tree; a copy without one is titled as the source with ' (Copy)'." },
		replaceOld = { type = "boolean", description = "convert: replace the old tree, as the version list's Convert does (default false: as the Convert button above an older tree, which keeps it in the list)." },
	},
	required = { "action" },
	additionalProperties = false,
}

local REMOVE_INPUT = { type = "array", items = { type = { "integer", "string" } }, maxItems = MAX_NODES, description = "Allocated passives to remove, by id or exact name; the passives that depend on them go too." }

local ALLOCATE_INPUT = {
	type = "object",
	properties = {
		node = { type = { "integer", "string" }, description = "The passive, by id (tree_get, tree_search) or exact name." },
		weaponSet = { type = "integer", minimum = 1, maximum = 3, description = "Allocate in Weapon Set 1, 2 or 3 (3 only with 'Gain an additional Weapon Set'), as Alt+scroll in the Tree tab chooses; without it, the main tree." },
		attribute = { type = "string", maxLength = 50, description = "For an attribute node: the attribute it gives, one of the node's attributeChoices (Strength, Dexterity, Intelligence, and others a passive such as Traveller's Wisdom unlocks). Required to allocate one directly; on an allocated one, changes it." },
		choice = { type = "string", maxLength = 300, description = "For a passive with choices (quest rewards such as Tattoo of Ngamahu, ascendancy passives such as Lessons in War): one of the node's choices as tree_search lists them, as the window's dialog offers them. Required to allocate one directly; on an allocated one, changes it, whatever weapon set it is in ('weaponSet' is then not used)." },
	},
	required = { "node" },
	additionalProperties = false,
}

local ALLOCATE_LIST_INPUT = { type = "array", items = ALLOCATE_INPUT, maxItems = MAX_NODES, description = "Passives to allocate, in order: [{node, weaponSet, attribute, choice}]." }

-- Measured on real builds: 30 passives allocated in one call on a level 93 Blood Mage, 2.1 KB and 0.4 s; a level 94
-- Acolyte of Chayula's tree converted from 0_1, 33 passives not kept, 2.4 KB and 0.2 s.
T.Tool {
	name = "tree_set",
	title = "Change the passive tree",
	description = "Changes the active passive tree the way clicks in the Tree tab do. 'remove' takes allocated passives off, with "
		.. "every passive that depends on them. 'allocate' takes passives with the shortest path to them, in the main tree or in "
		.. "Weapon Set 1, 2 or 3 ('weaponSet', as Alt+scroll; 3 only with 'Gain an additional Weapon Set'); keystones and jewel sockets only in the main tree and not through "
		.. "weapon set passives, and ascendancy passives in the main tree but for the Master at Arms ones that go only in a "
		.. "weapon set (they need 'weaponSet'; a second one linked to the same passive in the same weapon set takes the first off), as the "
		.. "window. Quest rewards are allocated on their own, without a path; the counter leaves them out of "
		.. "the passives, but one in a weapon set counts in that set's points. An attribute node allocated "
		.. "directly needs 'attribute' (as the window's dialog); the attribute nodes on a path get the last attribute chosen, "
		.. "Strength before any; giving 'attribute' for an allocated attribute node changes it. A passive with choices allocated "
		.. "directly needs 'choice' (as the window's dialog; those on a path get their first choice); giving 'choice' for an "
		.. "allocated one changes it, whatever weapon set it is in, as the dialog a right click opens. A passive of another ascendancy "
		.. "of the class switches to it, as a click does; class and ascendancy otherwise change with build_edit. To move a "
		.. "passive to another weapon set, remove it and allocate it again in one call. Removals run first, then allocations, "
		.. "in order; every change is checked before any is made, and one that cannot be made refuses the whole call. Passives "
		.. "by id or exact name (tree_get, tree_search; a passive with choices also by its own name). The result lists what was "
		.. "added (with weapon set, attribute and choice), removed and moved, the attributes and choices changed, the top bar's "
		.. "point counter and Path of Building's point warnings, and the side bar's changes. "
		.. "Each change can be undone with Ctrl+Z in the Tree tab. 'tree' runs first and manages the tree list as the window "
		.. "does: switch the active tree, create a new one or copy one (the active tree stays as it was, as in the window), "
		.. "rename, delete (the window's confirmation is answered, so only when the user asked), or convert the active tree "
		.. "when it is of an older version, keeping the old one as the button above it does unless 'replaceOld' (the result lists "
		.. "the passives the conversion did not keep); the passive changes then "
		.. "apply to the tree it leaves active. Tree list changes have no undo, as in the window.",
	destructive = true,
	modifies = true,
	usesDialog = true,
	maxBytes = 16 * 1024,
	input = {
		tree = TREE_INPUT,
		remove = REMOVE_INPUT,
		allocate = ALLOCATE_LIST_INPUT,
	},
	run = function(args, ctx)
		local build = T.Build()
		local treeTab = build.treeTab
		local viewer = treeTab.viewer
		checkNodeCount(args)
		build:ProcessBuildFlag()

		-- Every change checked first, the passive changes on a copy of the tree the tree action leaves
		-- active, so that one that cannot be made leaves the build as it was
		local plan = args.tree and planTreeAction(build, args.tree)
		local target = plan and plan.spec or build.spec
		local version = plan and plan.version or target.treeVersion
		local _, wouldChange = planOnCopy(build, target, version, args)

		local treeDone
		if plan then
			treeDone = plan.run()
			if treeDone then
				build.buildFlag = true
				ctx:Changed()
			end
		end
		local spec = build.spec
		local before = allocatedState(spec)
		local record = buildRecord(build, ctx)
		if wouldChange then
			applyChanges(spec, viewer, args, record)
		end
		build:ProcessBuildFlag()
		local result = passiveChanges(build, spec, before, record)
		result.tree = treeDone
		result.lost = plan and plan.lost and plan.lost[1] and plan.lost or nil
		result.activeTree = { index = treeTab.activeSpec, title = specTitle(spec) }
		result.trees = plan and treeList(treeTab) or nil
		result.ascendancy = ascendancyName(spec)
		result.points = pointCounter(build)
		result.warnings = pointWarnings(build)
		return result
	end,
}

------------------------------------------------------------------------------
-- Node power
------------------------------------------------------------------------------

-- The report comes in pages of this many (at most POWER_MAX).
local POWER_PAGE = 25
local POWER_MAX = 100
-- How long a node power calculation may run before the call gives up: 7 to 18 s of calculation for the whole
-- tree on real builds (see the measurement on the tool), several times that in the window's frames.
local POWER_TIMEOUT_SECONDS = 300

-- The Power Report's filter and its sortable columns (PowerReportListControl).
local POWER_FILTERS = { "unallocated", "unallocated_and_clusters", "allocated" }
local POWER_SORT_COLUMNS = { type = 1, power = 3, points = 4, perPoint = 5 }
local POWER_SORTS = { "power", "perPoint", "points", "type" }
local POWER_TYPES = { "normal", "notable", "keystone" }

-- The node power calculation running, by its deferred call's resolve: one at a time.
local runningPower

-- The stat to work out, from the Tree tab's node power list: by label or output key, or, without one,
-- the stat the Tree tab has chosen (Combined DPS when it has none or shows "Offence/Defence").
local function findPowerStat(build, ref)
	local list = build.treeTab.powerStatList
	if ref == nil then
		local current = build.calcsTab.powerStat
		if current and current.stat then
			return current
		end
		ref = "Combined DPS"
	end
	local wanted = clean(ref):lower()
	local labels = { }
	for _, stat in ipairs(list) do
		if stat.label:lower() == wanted or (stat.stat and stat.stat:lower() == wanted) then
			if not stat.stat then
				T.Fail("'%s' only colours the Tree tab's heat map and has no Power Report; give a single stat.", stat.label)
			end
			return stat
		end
		if stat.stat then
			t_insert(labels, stat.label)
		end
	end
	T.Fail("The Power Report has no stat '%s'. Its stats: %s.", ref, t_concat(labels, ", "))
end

-- Stand-ins for the build, its tree and its nodes, each node with a node power of its own: PoB's own
-- calculation and report run on them, so what the Tree tab shows (its heat map writes node.power) is
-- left alone. Everything else reads through to the build. realOf maps each stand-in to its node.
local function powerStandIns(build)
	local spec = build.spec
	local nodes, realOf = { }, { }
	local function standIn(node)
		local copy = setmetatable({ power = { } }, { __index = node })
		realOf[copy] = node
		return copy
	end
	for id, node in pairs(spec.nodes) do
		nodes[id] = standIn(node)
	end
	local clusters = { }
	for name, node in pairs(spec.tree.clusterNodeMap) do
		clusters[name] = standIn(node)
	end
	local standInSpec = setmetatable({
		nodes = nodes,
		tree = setmetatable({ clusterNodeMap = clusters }, { __index = spec.tree }),
	}, { __index = spec })
	-- No progress toast: that is the Tree tab's own run
	return setmetatable({ spec = standInSpec, powerBuilderProgressCallback = false }, { __index = build }), realOf
end

-- The build's calculator as PowerBuilder asks for it, given the build's own nodes for the stand-ins it
-- adds or removes: the calculation matches the nodes it removes by the node itself (CalcSetup).
local function realNodesCalculator(calcsTab, realOf)
	local calcFunc, calcBase = calcsTab:GetMiscCalculator()
	local function real(set)
		if not set then
			return nil
		end
		local out = { }
		for node, value in pairs(set) do
			out[realOf[node] or node] = value
		end
		return out
	end
	-- PowerBuilder may pass more than the override and useFullDPS (options that skip parts of the calculation)
	return function(override, ...)
		local translated = setmetatable({ addNodes = real(override.addNodes), removeNodes = real(override.removeNodes) }, { __index = override })
		return calcFunc(translated, ...)
	end, calcBase
end

-- The Power Report's rows as the window lists them, filtered and sorted as its list does.
local function powerReport(build, standInBuild, stat, args)
	-- The Tree tab itself, but reading the stand-ins
	local report = build.treeTab.BuildPowerReportList(setmetatable({ build = standInBuild }, { __index = build.treeTab }), stat)
	local list = new("PowerReportListControl"):PowerReportListControl(nil, { 0, 0, 700, 170 }, nil)
	list:SetReport(stat, report)
	list.showClusters = args.filter == "unallocated_and_clusters"
	list.allocated = args.filter == "allocated"
	list:ReList()
	list:ReSort(POWER_SORT_COLUMNS[args.sort or "power"])
	local types
	if args.types and args.types[1] then
		types = { }
		for _, name in ipairs(args.types) do
			types[name] = true
		end
	end
	local rows = { }
	for _, entry in ipairs(list.list) do
		if not types or types[tostring(entry.type):lower()] then
			t_insert(rows, {
				id = entry.id,
				name = clean(entry.name),
				type = entry.type,
				power = round(entry.power, 2),
				-- Cluster notables have no path, as the report's "--"
				perPoint = entry.pathDist ~= "Cluster" and round(entry.pathPower, 2) or nil,
				points = entry.pathDist == 1000 and "Anoint" or entry.pathDist,
				allocated = entry.allocated and true or false,
				stats = statLines(entry),
			})
		end
	end
	return rows
end

-- Measured on 3 real builds (a level 80 Ranger, a level 93 Blood Mage, a level 94 Acolyte of Chayula): 7 to 18 s of
-- calculation for the whole tree, as the window's heat map takes; a page of 100 passives at most 21 KB.
T.Tool {
	name = "tree_node_power",
	title = "Node power report",
	description = "Works out the Tree tab's Power Report for one stat, as 'Show Node Power' and 'Show Power Report' do: for "
		.. "every passive, how much the stat changes by allocating it alone ('power'), the change per point spent on the path to it "
		.. "('perPoint') and the points needed ('points'); with filter 'allocated', the change from removing each allocated passive "
		.. "(negative: the largest loss first). As the report, unallocated passives that would not raise the stat are left out, and "
		.. "percentages are scaled by 100 as it shows them. 'stat' is a label or output key from the Tree tab's node power list "
		.. "(Full DPS, Combined DPS, Life, Energy Shield, Total EHP...; default the one the Tree tab has chosen, or Combined DPS); "
		.. "'current' is the build's value as calculated, unscaled. 'maxDepth' limits it to passives within that many points, as the "
		.. "window's depth list (0 for All; default the Tree tab's choice). It calculates the build once per passive, a little every "
		.. "frame, so the window keeps responding; on real builds the whole tree takes 7 to 18 seconds of calculation, longer in "
		.. "the window (less with 'maxDepth'), and it stops if the build changes "
		.. "meanwhile. One runs at a time. The Tree tab's own node power and heat map are left as they are. The passives come in "
		.. "pages, with their ids for tree_set.",
	readOnly = true,
	idempotent = true,
	maxBytes = 32 * 1024,
	input = {
		stat = { type = "string", maxLength = 50, description = "The stat, by label or output key from the Tree tab's node power list, for example 'Full DPS', 'Life' or 'TotalEHP'." },
		filter = { type = "string", enum = POWER_FILTERS, description = "As the report's filter: unallocated (default), unallocated_and_clusters, or allocated (the loss from removing each)." },
		sort = { type = "string", enum = POWER_SORTS, description = "As the report's columns (default power)." },
		types = { type = "array", items = { type = "string", enum = POWER_TYPES }, maxItems = #POWER_TYPES, description = "Node types to include (default all)." },
		maxDepth = { type = "integer", minimum = 0, maximum = 100, description = "Only passives within this many points, as the window's depth list; 0 for All (default: the Tree tab's choice)." },
		limit = T.PageArgs(POWER_PAGE, POWER_MAX).limit,
		offset = T.PageArgs(POWER_PAGE, POWER_MAX).offset,
	},
	run = function(args)
		local build = T.Build()
		build:ProcessBuildFlag()
		if runningPower and not T.Answered(runningPower) then
			T.Fail("A node power calculation is still running; wait for its answer, then try again.")
		end
		local stat = findPowerStat(build, args.stat)
		local calcsTab = build.calcsTab
		local maxDepth = calcsTab.nodePowerMaxDepth
		if args.maxDepth then
			-- 0 is the depth list's All
			maxDepth = args.maxDepth > 0 and args.maxDepth or nil
		end
		return T.Defer(function(resolve)
			runningPower = resolve
			local spec, revision = build.spec, build.outputRevision
			local standInBuild, realOf = powerStandIns(build)
			-- PoB's own calculation (CalcsTab:PowerBuilder), with this stat and depth, on the stand-ins
			local standInCalcs = setmetatable({
				build = standInBuild,
				powerStat = stat,
				-- false, not nil, so that All does not read through to the Tree tab's depth
				nodePowerMaxDepth = maxDepth or false,
				GetMiscCalculator = function()
					return realNodesCalculator(calcsTab, realOf)
				end,
			}, { __index = calcsTab })
			local builder = coroutine.create(calcsTab.PowerBuilder)
			local pathsQueued
			return function()
				-- Another build or tree, or a change waiting for the next frame's calculation: the numbers would not hold
				if main.mode ~= "BUILD" or build.spec ~= spec or build.buildFlag or build.outputRevision ~= revision then
					T.Fail("The build changed while the node power was worked out; run it again.")
				end
				-- It stops by itself after a few milliseconds
				local resumed, err = coroutine.resume(builder, standInCalcs)
				if not resumed then
					error(err, 0)
				end
				if coroutine.status(builder) ~= "dead" then
					return
				end
				-- PoB may leave each whole path's power for a second pass (CalcsTab:PathPowerBuilder), which the
				-- Tree tab runs only while its report is shown; the report's per point column needs it.
				-- rawget: the stand-in's own queue, never the Tree tab's
				if not pathsQueued and rawget(standInCalcs, "pathPowerQueue") then
					pathsQueued = true
					builder = coroutine.create(calcsTab.PathPowerBuilder)
					return
				end
				T.Settle(resolve, function()
					local rows = powerReport(build, standInBuild, stat, args)
					local displayStat
					for _, entry in ipairs(build.displayStats) do
						if entry.stat == stat.stat then
							displayStat = entry
							break
						end
					end
					local _, calcBase = calcsTab:GetMiscCalculator()
					local page, paging = T.Page(rows, args, POWER_PAGE, POWER_MAX)
					return {
						stat = stat.stat,
						label = stat.label,
						current = data.powerStatList.GetFromOutput(calcBase, stat),
						percentScaled = displayStat and (displayStat.pc or displayStat.mod) and true or nil,
						lowerIsBetter = displayStat and displayStat.lowerIsBetter or nil,
						filter = args.filter or "unallocated",
						sort = args.sort or "power",
						maxDepth = maxDepth,
						nodes = page,
						page = paging,
					}
				end)
			end
		end, POWER_TIMEOUT_SECONDS)
	end,
}

------------------------------------------------------------------------------
-- simulate
------------------------------------------------------------------------------

-- simulate's arguments for the passive tree, as tree_set takes them.
T.SIMULATE_TREE_INPUT = {
	remove = REMOVE_INPUT,
	allocate = ALLOCATE_LIST_INPUT,
}

--- simulate's passive tree changes: tree_set's removals and allocations, checked and made as tree_set
--- plans them, on a copy of the active tree, so the build's own tree is left as it is. Returns spec (the copy,
--- for Path of Building's calculator, as the tree selector's tooltip works out another tree), simulated
--- (what the result says was simulated), notes, and points(output), the top bar's point counter as it would
--- show the copy once calculated as output.
function T.SimulatePassives(build, request)
	checkNodeCount(request)
	local copy, _, record = planOnCopy(build, build.spec, build.spec.treeVersion, request)
	local simulated = passiveChanges(build, copy, allocatedState(build.spec), record)
	local notes = { }
	if build.characterLevelAutoMode then
		t_insert(notes, "The character level is automatic, so Path of Building would change it with the points used; "
			.. "as its tooltips do, this works the change out at the level the build has now.")
	end
	-- As buildMode:EstimatePlayerProgress counts them for the top bar
	local function points(output)
		local used, ascendancyUsed, _, _, weaponSet1Used, weaponSet2Used, weaponSet3Used = copy:CountAllocNodes()
		local setUsed = { weaponSet1Used, weaponSet2Used, weaponSet3Used }
		local setCount = math.max(build.itemsTab:GetWeaponSetCount(), weaponSet3Used > 0 and 3 or 2)
		-- A weapon set point is spent once for a node in every set, so only the most used set costs points
		local shared = -math.max(weaponSet1Used, weaponSet2Used, weaponSet3Used)
		for set = 1, setCount do
			shared = shared + setUsed[set]
		end
		local weaponSetMax = build.maxWeaponSets + (output.PassivePointsToWeaponSetPoints or 0)
		local result = {
			passives = { used = used - shared, max = 99 + build.maxWeaponSets + (output.ExtraPoints or 0) },
			ascendancy = { used = ascendancyUsed, max = 8 },
		}
		for set = 1, setCount do
			result["weaponSet" .. set] = { used = setUsed[set], max = weaponSetMax }
		end
		return result
	end
	return { spec = copy, simulated = simulated, notes = notes, points = points }
end

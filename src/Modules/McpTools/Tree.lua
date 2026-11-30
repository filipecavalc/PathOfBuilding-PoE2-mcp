-- Path of Building
--
-- Module: MCP Tools - Tree
-- The Tree tab: the passive tree, its weapon set passives and attribute nodes, and the tree list.
--
local T = ...

local t_insert = table.insert
local t_sort = table.sort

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

-- The weapon set an allocated node is in (1 or 2), or nil for the main tree.
local function weaponSetOf(node)
	local mode = node.allocMode or 0
	return mode ~= 0 and mode or nil
end

-- Whether a node takes an attribute of the user's choice (the "+5 to any Attribute" nodes).
local function isAttributeNode(spec, node)
	local base = spec.tree.nodes[node.id]
	return base and base.isAttribute and true or false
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

-- The top bar's point counter (normal passives, Weapon Set 1, Weapon Set 2, ascendancy) and its tooltip.
local function pointCounter(build)
	local display = build.controls.pointDisplay
	local points = { }
	local names = { "passives", "weaponSet1", "weaponSet2", "ascendancy" }
	local index = 1
	for used, max in clean(display.str or ""):gmatch("(%d+)%s*/%s*(%d+)") do
		if names[index] then
			points[names[index]] = { used = tonumber(used), max = tonumber(max) }
		end
		index = index + 1
	end
	local req = clean(display.req or "")
	points.requiredLevel = tonumber(req:match("Required Level: (%d+)"))
	points.progress = build.Act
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
	return {
		id = node.id,
		name = clean(node.dn),
		type = node.type,
		weaponSet = weaponSetOf(node),
		ascendancy = node.ascendancyName,
		attribute = isAttributeNode(spec, node) or nil,
		stats = statLines(node),
	}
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

-- Measured on 3 real builds (a level 80 Ranger, a level 93 Blood Mage and a level 94 Acolyte of Chayula with an
-- older tree): the summary 2.1 to 3.3 KB, a page of 200 nodes at most 16 KB.
T.Tool {
	name = "tree_get",
	title = "Read the passive tree",
	description = "Returns the active passive tree of the open build, as the Tree tab shows it: its title, class, ascendancy and tree "
		.. "version ('outdated' names the current version when it is older), the top bar's point counter (passives, Weapon Set 1, "
		.. "Weapon Set 2 and ascendancy points, used and available, the required level and act), Path of Building's warnings about "
		.. "points, the allocated keystones, notables and ascendancy nodes, the nodes allocated in each weapon set, the attribute "
		.. "nodes by the attribute chosen, the ascendancy options chosen on a multiple choice node ('optionOf'), the allocated "
		.. "jewel sockets with the Items tab's label ('Socket #n') and the jewel in them, and the tree list (index, title, class, "
		.. "points). Nodes come with their ids for tree_set. Pass detail 'nodes' to page through every allocated node with its "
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
		local keystones, notables, ascendancyNodes, sockets = { }, { }, { }, { }
		local weaponSets = { { }, { } }
		local attributes = { }
		for _, id in ipairs(ids) do
			local node = spec.allocNodes[id]
			local entry = { id = id, name = clean(node.dn) }
			if node.ascendancyName then
				t_insert(ascendancyNodes, { id = id, name = entry.name, optionOf = choiceOf(node) })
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
		result.weaponSet1 = T.Array(weaponSets[1])
		result.weaponSet2 = T.Array(weaponSets[2])
		result.attributes = attributes
		result.jewelSockets = T.Array(sockets)
		return result
	end,
}

------------------------------------------------------------------------------
-- Searching the tree
------------------------------------------------------------------------------

-- Node types a search can filter by. Ascendancy nodes are only 'ascendancy'; attribute nodes only 'attribute'.
local NODE_CATEGORIES = { "normal", "notable", "keystone", "socket", "attribute", "ascendancy" }

local function nodeCategory(spec, node)
	if node.ascendancyName then
		return "ascendancy"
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

-- Whether every node a node's unlock constraint needs is allocated, as PassiveTreeView:checkUnlockConstraints
-- finds it while the mouse is not on the node that reveals them (it then shows them all).
local function isUnlocked(build, node)
	for _, nodeId in ipairs(node.unlockConstraint and node.unlockConstraint.nodes or { }) do
		if not build.spec.nodes[nodeId].alloc then
			return false
		end
	end
	return true
end

-- Whether the tree shows a node as a passive to pick: not a start, an image or a proxy, and not
-- locked behind an unallocated node.
local function isPickable(build, node)
	if isStart(node) or node.type == "OnlyImage" or node.isProxy or (node.group and node.group.isProxy) then
		return false
	end
	return isUnlocked(build, node)
end

-- The attributes an attribute node offers, in the window's order.
local function attributeChoices(spec, node)
	local choices = { }
	for _, option in ipairs(spec.tree.nodes[node.id].options or { }) do
		t_insert(choices, option.dn)
	end
	return T.Array(choices)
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
		stats = statLines(node),
	}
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
		.. "nodes that take an attribute of your choice) and weapon set (0 the main tree, 1 or 2 the nodes allocated in that weapon "
		.. "set). Each node comes with its id, name, type, stats, whether it is allocated and in which weapon set, the points needed "
		.. "to reach it on the shortest path (reachable false when it cannot be reached; grantedByItem for nodes an item allocates), "
		.. "its ascendancy, and for attribute nodes the attributes it offers. Allocated nodes come first, then the nearest. Without a query it lists every node passing the "
		.. "filters. Pass the ids to tree_set.",
	readOnly = true,
	idempotent = true,
	maxBytes = 32 * 1024,
	input = {
		query = { type = "string", maxLength = 100, description = "Search text, as typed in the Tree tab's search box, for example 'life regeneration' or '\"maximum life\"'." },
		allocated = { type = "string", enum = { "any", "allocated", "unallocated" }, description = "Which nodes to include (default any)." },
		types = { type = "array", items = { type = "string", enum = NODE_CATEGORIES }, maxItems = #NODE_CATEGORIES, description = "Node types to include (default all)." },
		weaponSet = { type = "integer", minimum = 0, maximum = 2, description = "Only nodes allocated in this weapon set: 0 the main tree, 1 or 2 a weapon set." },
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
				return isUnlocked(build, node)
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
			local include = node.dn and isPickable(build, node)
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

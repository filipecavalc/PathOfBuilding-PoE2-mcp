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
		weaponSet = (node.allocMode or 0) ~= 0 and node.allocMode or nil,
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

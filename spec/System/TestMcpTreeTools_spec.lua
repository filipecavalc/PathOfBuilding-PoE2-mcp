local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")

local registry

-- Path of Building's own side bar comparison. TestItemsTab_spec replaces it on the build, a table every
-- spec shares, and leaves it replaced; the tree's changes report what it writes.
local addStatComparesToTooltip = LoadModule("Modules/Build").AddStatComparesToTooltip

-- The passive tree of a real PoE2 build (a level 93 Blood Mage): six nodes in each weapon set, forty
-- attribute nodes, six jewel sockets (their jewels are not part of this copy).
local GRIM_PILLARS = [[<?xml version="1.0" encoding="UTF-8"?>
<PathOfBuilding2>
	<Build ascendClassName="Blood Mage" characterLevelAutoMode="false" className="Witch" level="93" mainSocketGroup="1" targetVersion="0_1" viewMode="TREE"/>
	<Tree activeSpec="1">
		<Spec ascendClassId="2" ascendancyInternalId="Witch2" classId="1" classInternalId="1" masteryEffects="" nodes="94,535,722,1433,1755,2335,2672,2732,3165,3251,3472,3567,4140,4346,4519,4623,4739,4828,5284,5314,5501,7777,7960,8415,8616,10131,10159,10398,11672,11741,13407,13724,13823,14267,14446,15618,15775,16705,16790,18845,19044,19955,20677,21245,21984,22290,23040,23382,25026,26135,26196,26282,26383,26682,26739,28267,29009,29240,29502,29959,30117,30808,31223,31238,31765,31977,32054,32745,32763,33722,34621,36302,36379,38493,38537,38541,39037,39131,41669,41965,41972,43893,44455,45319,45569,45702,45885,45918,46088,46197,46554,46742,46819,47168,47931,47976,48524,48530,48552,48773,48821,50104,50192,51184,51741,52241,54447,54521,55596,55621,55947,56162,56265,57178,57513,57710,57821,58115,58183,59093,59362,59538,59822,60362,60515,61179,61333,61403,61419,61601,61834,62388,62677,65393" secondaryAscendClassId="nil" treeVersion="0_5">
			<WeaponSet1 nodes="94,7777,26739,43893,52241,58115"/>
			<WeaponSet2 nodes="19955,32054,41669,41972,44455,60515"/>
			<Overrides>
				<AttributeOverride dexNodes="30808" intNodes="1433,3251,4140,5314,8616,10131,11672,11741,14267,14446,15775,16705,23382,29009,29240,31238,33722,39037,39131,46554,46819,47931,48552,50104,57710,59093,59538,61403" strNodes="722,31765,45885,47168,47976,48773,51741,54521,57821,59362,62677"/>
			</Overrides>
		</Spec>
	</Tree>
</PathOfBuilding2>]]
local GRIM_PILLARS_WS1 = { 94, 7777, 26739, 43893, 52241, 58115 }
local GRIM_PILLARS_WS2 = { 19955, 32054, 41669, 41972, 44455, 60515 }
local GRIM_PILLARS_SOCKETS = { 7960, 21984, 26196, 32763, 61419, 61834 }
local GRIM_PILLARS_KEYSTONES = { 45918, 46742, 57513 }

-- Call a tool the way the protocol does; returns result, message.
local function call(name, args)
	local def = registry.tools.find(name)
	assert.is_truthy(def, "no tool " .. name)
	local invalid = McpProtocol.ValidateArguments(def.inputSchema, args or McpProtocol.Object())
	assert.is_nil(invalid)
	local answers = { }
	registry.tools.call(def, args or { }, function(result, message)
		table.insert(answers, { result = result, message = message })
	end)
	assert.are.equals(1, #answers, "expected one answer from " .. name)
	return answers[1].result, answers[1].message
end

local function ok(name, args)
	local result, message = call(name, args)
	assert.is_truthy(result, tostring(message))
	return result
end

-- Let the build recalculate as a frame does.
local function frame()
	build.buildFlag = true
	runCallback("OnFrame")
end

local function loadGrimPillars()
	loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
	build.AddStatComparesToTooltip = addStatComparesToTooltip
	frame()
end

-- Add an item from its text and put it in a slot, as choosing it in the slot's list does.
local function equip(text, slotName)
	local item = new("Item"):Item(text)
	build.itemsTab:AddItem(item, true)
	build.itemsTab.slots[slotName]:SetSelItemId(item.id)
	build.itemsTab:PopulateSlots()
	frame()
	return item
end

local function ids(list)
	local out = { }
	for _, entry in ipairs(list) do
		table.insert(out, entry.id)
	end
	table.sort(out)
	return out
end

local function contains(list, value)
	for _, entry in ipairs(list) do
		if entry == value then
			return true
		end
	end
	return false
end

local function sorted(list)
	local copy = { }
	for i, value in ipairs(list) do
		copy[i] = value
	end
	table.sort(copy)
	return copy
end

describe("MCP tree tools", function()
	before_each(function()
		if build then
			build.abortSave = true
		end
		while main.popups[1] do
			main:ClosePopup()
		end
		newBuild()
		build.AddStatComparesToTooltip = addStatComparesToTooltip
		registry = McpTools.New({ })
		assert.is_true(registry:Load("Tree", function(T)
			LoadModule("Modules/McpTools/Tree", T)
		end))
	end)

	after_each(function()
		build.abortSave = true
		while main.popups[1] do
			main:ClosePopup()
		end
	end)

	describe("tree_get", function()
		it("reads a new build's tree: class, version, the top bar's counter and the tree list", function()
			local result = ok("tree_get")
			assert.are.equals("Ranger", result.class)
			assert.is_nil(result.ascendancy)
			assert.are.equals("0_5", result.treeVersion)
			assert.is_nil(result.outdated)
			assert.are.same({ used = 0, max = 123 }, result.points.passives)
			assert.are.same({ used = 0, max = 24 }, result.points.weaponSet1)
			assert.are.same({ used = 0, max = 24 }, result.points.weaponSet2)
			assert.are.same({ used = 0, max = 8 }, result.points.ascendancy)
			assert.are.equals(1, result.points.requiredLevel)
			assert.are.same({ { index = 1, title = "Default", class = "Ranger", points = 0, version = "0_5", active = true } }, result.trees)
			assert.are.equals(0, #result.keystones)
			assert.are.equals(0, #result.notables)
			assert.are.equals(0, #result.jewelSockets)
		end)

		it("reads a real build's tree: weapon set nodes, attribute nodes by attribute, notables and the counter", function()
			loadGrimPillars()
			local result = ok("tree_get")
			assert.are.equals("Witch", result.class)
			assert.are.equals("Blood Mage", result.ascendancy)
			assert.are.same(GRIM_PILLARS_WS1, ids(result.weaponSet1))
			assert.are.same(GRIM_PILLARS_WS2, ids(result.weaponSet2))
			assert.are.equals(6, result.points.weaponSet1.used)
			assert.are.equals(6, result.points.weaponSet2.used)
			assert.are.same({ 30808 }, result.attributes.Dexterity)
			assert.are.equals(28, #result.attributes.Intelligence)
			assert.are.same(sorted({ 722, 31765, 45885, 47168, 47976, 48773, 51741, 54521, 57821, 59362, 62677 }), result.attributes.Strength)
			-- The counter as the top bar shows it: weapon set points a node in both sets takes are paid once
			local used = build.spec:CountAllocNodes()
			assert.are.equals(used - 6, result.points.passives.used)
			assert.is_true(#result.notables > 0)
			for _, notable in ipairs(result.notables) do
				assert.are.equals("Notable", build.spec.nodes[notable.id].type)
				assert.is_nil(build.spec.nodes[notable.id].ascendancyName)
				assert.are.equals(build.spec.nodes[notable.id].dn, notable.name)
			end
			assert.is_true(#result.ascendancyNodes > 0)
			for _, node in ipairs(result.ascendancyNodes) do
				assert.are.equals("Blood Mage", build.spec.nodes[node.id].ascendancyName)
			end
			assert.are.same(GRIM_PILLARS_SOCKETS, ids(result.jewelSockets))
		end)

		it("gives each allocated jewel socket the Items tab's label and the jewel in it", function()
			loadGrimPillars()
			local ruby = equip("New Item\nRuby", "Jewel 7960")
			local result = ok("tree_get")
			local socket
			for _, entry in ipairs(result.jewelSockets) do
				if entry.id == 7960 then
					socket = entry
				end
			end
			assert.are.equals(build.itemsTab.sockets[7960].label, socket.socket)
			assert.is_truthy(socket.socket:match("^Socket #%d+$"))
			assert.are.same({ id = ruby.id, name = ruby.name }, socket.jewel)
		end)

		it("gives Path of Building's point warnings", function()
			loadGrimPillars()
			-- One weapon set node fewer in set 2 leaves a point to spend there, as the window warns
			build.spec:DeallocNode(build.spec.nodes[60515])
			frame()
			local result = ok("tree_get")
			local found = false
			for _, line in ipairs(result.warnings) do
				if line:match("Weapon set %d passives available") then
					found = true
				end
			end
			assert.is_true(found, table.concat(result.warnings, " / "))
		end)

		it("gives the warning about too many weapon set passives", function()
			loadGrimPillars()
			-- As a build with fewer weapon set points than it has allocated
			build.maxWeaponSets = 4
			frame()
			local result = ok("tree_get")
			assert.are.same({ used = 6, max = 4 }, result.points.weaponSet1)
			assert.is_true(contains(result.warnings, "You have allocated 2 too many weapon set 1 passives"), table.concat(result.warnings, " / "))
			assert.is_true(contains(result.warnings, "You have allocated 2 too many weapon set 2 passives"), table.concat(result.warnings, " / "))
		end)

		it("says which multiple choice node an ascendancy option was chosen on", function()
			local spec = build.spec
			for id, ascendClass in pairs(spec.curClass.classes) do
				if ascendClass.name == "Pathfinder" then
					spec:SelectAscendClass(id)
				end
			end
			local option
			for _, node in pairs(spec.nodes) do
				if node.isMultipleChoiceOption and node.path and (not option or node.id < option.id) then
					option = node
				end
			end
			spec:AllocNode(option)
			frame()
			local parent
			for _, node in ipairs(option.linked) do
				if node.isMultipleChoice then
					parent = node
				end
			end
			local result = ok("tree_get")
			assert.are.equals("Pathfinder", result.ascendancy)
			local found
			for _, entry in ipairs(result.ascendancyNodes) do
				if entry.id == option.id then
					found = entry
				end
			end
			assert.are.same({ id = parent.id, name = parent.dn }, found.optionOf)
		end)

		it("says when the tree is an older version, and lists every tree with its class and points", function()
			loadGrimPillars()
			local old = new("PassiveSpec"):PassiveSpec(build, "0_1")
			old.title = "Old"
			table.insert(build.treeTab.specList, old)
			build.treeTab:SetActiveSpec(2)
			frame()
			local result = ok("tree_get")
			assert.are.same({ index = 2, title = "Old" }, result.tree)
			assert.are.equals("0_1", result.treeVersion)
			assert.are.equals("0_5", result.outdated)
			assert.are.equals(2, #result.trees)
			assert.are.equals("Default", result.trees[1].title)
			assert.are.equals("Witch", result.trees[1].class)
			assert.are.equals("Blood Mage", result.trees[1].ascendancy)
			assert.are.equals(build.treeTab.specList[1]:CountAllocNodes(), result.trees[1].points)
			assert.is_nil(result.trees[1].active)
			assert.is_true(result.trees[2].active)
			assert.are.equals("0_1", result.trees[2].version)
		end)

		it("pages every allocated node with its type, weapon set, ascendancy and stats", function()
			loadGrimPillars()
			local result = ok("tree_get", { detail = "nodes", limit = 50 })
			-- Every allocated node but the class and ascendancy starts, free ones and chosen options included
			local allocated = 0
			for _, node in pairs(build.spec.allocNodes) do
				if node.type ~= "ClassStart" and node.type ~= "AscendClassStart" then
					allocated = allocated + 1
				end
			end
			assert.are.equals(allocated, result.page.total)
			assert.are.equals(50, #result.nodes)
			assert.are.equals(50, result.page.next_offset)
			-- Pages carry the tree and its nodes, not the summary again
			assert.are.same({ index = 1, title = "Default" }, result.tree)
			assert.is_nil(result.points)
			assert.is_nil(result.trees)
			local all = { }
			local offset = 0
			while offset do
				local page = ok("tree_get", { detail = "nodes", limit = 100, offset = offset })
				for _, node in ipairs(page.nodes) do
					table.insert(all, node)
				end
				offset = page.page.next_offset
			end
			assert.are.equals(allocated, #all)
			local byId = { }
			for _, node in ipairs(all) do
				byId[node.id] = node
				assert.is_nil(node.type == "ClassStart" or node.type == "AscendClassStart" or nil)
			end
			assert.are.equals(1, byId[94].weaponSet)
			assert.are.equals(2, byId[60515].weaponSet)
			assert.are.equals("Strength", byId[722].name)
			assert.are.same({ "+5 to Strength" }, byId[722].stats)
			assert.is_true(byId[722].attribute)
			assert.is_nil(byId[535].weaponSet)
		end)

		it("keeps the summary of a real build small", function()
			loadGrimPillars()
			local def = registry.tools.find("tree_get")
			local size = #McpProtocol.Encode(ok("tree_get"))
			assert.is_true(size < 6000, "summary is " .. size .. " bytes")
			size = #McpProtocol.Encode(ok("tree_get", { detail = "nodes", limit = 200 }))
			assert.is_true(size < (def.maxBytes or 48 * 1024), "all nodes are " .. size .. " bytes")
		end)
	end)

	describe("tree_search", function()
		local function search(args)
			args.limit = args.limit or 100
			local all = { }
			local offset = 0
			local result
			while offset do
				args.offset = offset
				result = ok("tree_search", args)
				for _, node in ipairs(result.nodes) do
					table.insert(all, node)
				end
				offset = result.page.next_offset
			end
			return all, result
		end
		local function byId(list)
			local map = { }
			for _, node in ipairs(list) do
				map[node.id] = node
			end
			return map
		end

		it("finds nodes as the Tree tab's search box does, with the points needed to reach each", function()
			loadGrimPillars()
			local viewer = build.treeTab.viewer
			local nodes = search({ query = "life regeneration" })
			assert.is_true(#nodes > 0)
			-- The window's own matching: every word in the name, stats, modifier names or type
			local proxy = setmetatable({ searchParams = { "life", "regeneration" } }, { __index = viewer })
			local expected = 0
			for _, node in pairs(build.spec.nodes) do
				if node.type ~= "AscendClassStart" and not node.isProxy and not (node.group and node.group.isProxy)
					and viewer.DoesNodeMatchSearchParams(proxy, build, node) then
					expected = expected + 1
				end
			end
			assert.are.equals(expected, #nodes)
			for _, node in ipairs(nodes) do
				local real = build.spec.nodes[node.id]
				assert.are.equals(real.dn, node.name)
				assert.are.equals(real.alloc and true or false, node.allocated)
				if not real.alloc and real.path then
					assert.are.equals(#real.path, node.pointsNeeded)
				end
			end
			-- Allocated first, then the nearest
			local seenUnallocated, last = false, 0
			for _, node in ipairs(nodes) do
				if not node.allocated then
					seenUnallocated = true
					if node.pointsNeeded then
						assert.is_true(node.pointsNeeded >= last)
						last = node.pointsNeeded
					end
				else
					assert.is_false(seenUnallocated)
				end
			end
		end)

		it("takes a quoted phrase as one word", function()
			loadGrimPillars()
			local phrase = search({ query = "\"maximum life\"" })
			local words = search({ query = "maximum life" })
			assert.is_true(#phrase > 0)
			assert.is_true(#phrase <= #words)
			for _, node in ipairs(phrase) do
				local text = (node.name .. " " .. table.concat(node.stats, " ")):lower()
				assert.is_truthy(text:find("maximum life", 1, true) or build.spec.nodes[node.id].type == "Socket", node.name)
			end
		end)

		it("filters by allocation, node type and weapon set", function()
			loadGrimPillars()
			local keystones = search({ types = { "keystone" } })
			assert.is_true(#keystones > 10)
			for _, node in ipairs(keystones) do
				assert.are.equals("Keystone", node.type)
				assert.is_nil(node.ascendancy)
			end
			local allocatedKeystones = search({ types = { "keystone" }, allocated = "allocated" })
			assert.are.same(GRIM_PILLARS_KEYSTONES, ids(allocatedKeystones))
			local ascendancy = search({ types = { "ascendancy" }, allocated = "allocated" })
			for _, node in ipairs(ascendancy) do
				assert.are.equals("Blood Mage", node.ascendancy)
			end
			assert.are.same(GRIM_PILLARS_WS1, ids(search({ weaponSet = 1 })))
			assert.are.same(GRIM_PILLARS_WS2, ids(search({ weaponSet = 2 })))
			local main = search({ weaponSet = 0, types = { "keystone" } })
			assert.are.same(GRIM_PILLARS_KEYSTONES, ids(main))
			for _, node in ipairs(search({ weaponSet = 1 })) do
				assert.are.equals(1, node.weaponSet)
				assert.is_true(node.allocated)
			end
		end)

		it("lists an attribute node's choices, and the one chosen when allocated", function()
			loadGrimPillars()
			local nodes = byId(search({ types = { "attribute" } }))
			assert.is_true(nodes[722].attribute)
			assert.are.same({ "Strength", "Dexterity", "Intelligence" }, nodes[722].attributeChoices)
			assert.are.equals("Strength", nodes[722].name)
			assert.is_true(nodes[722].allocated)
			local unallocated
			for _, node in pairs(nodes) do
				if not node.allocated then
					unallocated = node
					break
				end
			end
			assert.are.equals("Attribute", unallocated.name)
			assert.are.same({ "Strength", "Dexterity", "Intelligence" }, unallocated.attributeChoices)
			for _, node in pairs(nodes) do
				assert.is_true(build.spec.tree.nodes[node.id].isAttribute)
			end
		end)

		it("says when a node cannot be reached from the allocated tree", function()
			-- Every passive of the main tree can be reached from the class start; another ascendancy's cannot
			local nodes = search({ types = { "ascendancy" } })
			local unreachable = 0
			for _, node in ipairs(nodes) do
				if not build.spec.nodes[node.id].path then
					unreachable = unreachable + 1
					assert.is_nil(node.pointsNeeded)
					assert.is_false(node.reachable)
				else
					assert.is_nil(node.reachable)
				end
			end
			assert.is_true(unreachable > 0)
		end)

		it("marks the nodes an item allocates, as the window draws them", function()
			local notable = build.spec.tree.notableMap["heartbreaking"]
			equip("Rarity: RARE\nGrim Charm\nCrimson Amulet\nImplicits: 0\nAllocates Heartbreaking", "Amulet")
			assert.is_truthy(build.calcsTab.mainEnv.grantedPassives[notable.id])
			local found = byId(search({ query = "\"heartbreaking\"" }))[notable.id]
			assert.is_true(found.grantedByItem)
			assert.is_false(found.allocated)
			assert.is_nil(found.pointsNeeded)
			assert.is_nil(found.reachable)
		end)

		it("lists every node passing the filters without a query, in pages", function()
			local result = ok("tree_search", { types = { "notable" }, limit = 10 })
			assert.are.equals(10, #result.nodes)
			assert.are.equals(10, result.page.next_offset)
			assert.is_true(result.page.total > 500)
			local second = ok("tree_search", { types = { "notable" }, limit = 10, offset = 10 })
			assert.are.not_equal(result.nodes[1].id, second.nodes[1].id)
			-- Starts and image-only nodes are not passives to pick
			for _, node in ipairs(search({ })) do
				local real = build.spec.nodes[node.id]
				assert.is_true(real.type ~= "ClassStart" and real.type ~= "AscendClassStart" and real.type ~= "OnlyImage", node.name)
			end
			local def = registry.tools.find("tree_search")
			local size = #McpProtocol.Encode(ok("tree_search", { types = { "notable" }, limit = 100 }))
			assert.is_true(size < (def.maxBytes or 48 * 1024), "100 notables are " .. size .. " bytes")
		end)
	end)
end)

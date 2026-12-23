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

local function fails(name, args)
	local result, message = call(name, args)
	assert.is_nil(result)
	assert.is_string(message)
	return message
end

-- Clear the unsaved flags, as saving the build does.
local function markSaved()
	build.modFlag = false
	build.treeTab.modFlag = false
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

-- The unallocated node of the main tree nearest the allocated one that passes wanted(node), with the
-- lowest id among the nearest: the tests' stand-in for a passive a user picks.
local function nearest(wanted, minPoints)
	local best
	for _, node in pairs(build.spec.nodes) do
		local points = node.path and #node.path
		if not node.alloc and points and points >= (minPoints or 1) and not node.ascendancyName and node.type ~= "OnlyImage"
			and not node.unlockConstraint and wanted(node) then
			if not best or points < #best.path or (points == #best.path and node.id < best.id) then
				best = node
			end
		end
	end
	assert.is_truthy(best, "no such node")
	return best
end

local function isAttribute(node)
	return build.spec.tree.nodes[node.id].isAttribute and true or false
end

local function ofType(nodeType)
	return function(node)
		return node.type == nodeType and not isAttribute(node)
	end
end

-- A notable whose shortest path goes through an attribute node.
local function notableThroughAttribute()
	return nearest(function(node)
		if node.type ~= "Notable" then
			return false
		end
		for _, pathNode in ipairs(node.path) do
			if pathNode ~= node and isAttribute(pathNode) then
				return true
			end
		end
		return false
	end)
end

local function sorted(list)
	local copy = { }
	for i, value in ipairs(list) do
		copy[i] = value
	end
	table.sort(copy)
	return copy
end

-- The quest reward passive with the lowest id, with choices or without.
local function questReward(withChoices)
	local best
	for _, node in pairs(build.spec.nodes) do
		if node.isQuestReward and (node.isMultipleChoiceVariant or false) == withChoices and (not best or node.id < best.id) then
			best = node
		end
	end
	assert.is_truthy(best, "no such quest reward")
	return best
end

-- The choices of a passive with choices, as the window's dialog lists them.
local function dialogChoices(node)
	build.treeTab:ModifyVariantPopup(node)
	local list = copyTable(main.popups[1].controls.variantSelect.list)
	main:ClosePopup()
	return list
end

-- A Duelist with the Master at Arms ascendancy.
local function masterAtArms()
	build.spec:SelectClass(build.spec.tree.classNameMap.Duelist)
	build.spec:SelectAscendClass(build.spec.tree.ascendNameMap["Master at Arms"].ascendClassId)
	frame()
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
			assert.are.equals(latestTreeVersion, result.treeVersion)
			assert.is_nil(result.outdated)
			assert.are.same({ used = 0, max = 123 }, result.points.passives)
			assert.are.same({ used = 0, max = 24 }, result.points.weaponSet1)
			assert.are.same({ used = 0, max = 24 }, result.points.weaponSet2)
			assert.are.same({ used = 0, max = 8 }, result.points.ascendancy)
			assert.are.equals(1, result.points.requiredLevel)
			assert.are.equals("Act 1", result.points.progress)
			assert.are.same({ { index = 1, title = "Default", class = "Ranger", points = 0, version = latestTreeVersion, active = true } }, result.trees)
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
			-- The first ascendancy with options, whichever class it belongs to: each tree version has its own
			local spec = build.spec
			local option
			for _, node in pairs(spec.nodes) do
				if node.isMultipleChoiceOption and node.ascendancyName and (not option or node.id < option.id) then
					option = node
				end
			end
			local ascendancy = option.ascendancyName
			for classId, class in pairs(spec.tree.classes) do
				for ascendId, ascendClass in pairs(class.classes) do
					if ascendClass.name == ascendancy then
						spec:SelectClass(classId)
						spec:SelectAscendClass(ascendId)
					end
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
			assert.are.equals(ascendancy, result.ascendancy)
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
			assert.are.equals(latestTreeVersion, result.outdated)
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

		it("lists the quest rewards allocated, with the choice made, which the counter leaves out of the passives", function()
			local plain, withChoices = questReward(false), questReward(true)
			build.spec:AllocNode(plain)
			-- As the window's dialog chooses
			build.spec:SwitchVariantNode(withChoices.id, withChoices.options[2].effectId)
			build.spec:AllocNode(withChoices)
			frame()
			local result = ok("tree_get")
			local byId = { }
			for _, entry in ipairs(result.questRewards) do
				byId[entry.id] = entry
			end
			assert.are.equals(2, #result.questRewards)
			assert.are.same({ id = plain.id, name = plain.dn }, byId[plain.id])
			assert.are.same({ id = withChoices.id, name = withChoices.options[2].dn, choice = dialogChoices(withChoices)[2] }, byId[withChoices.id])
			assert.are.same({ used = 0, max = 123 }, result.points.passives)
			local nodes = ok("tree_get", { detail = "nodes" }).nodes
			for _, node in ipairs(nodes) do
				assert.is_true(node.questReward)
			end
			assert.are.equals(2, #nodes)
		end)

		it("reads the choice a saved build made, and says when a passive with choices has none", function()
			local reward = questReward(true)
			build.spec:SwitchVariantNode(reward.id, reward.options[2].effectId)
			build.spec:AllocNode(reward)
			local xml = build:SaveDB("code")
			loadBuildFromXML(xml, "Saved")
			assert.are.equals(dialogChoices(build.spec.nodes[reward.id])[2], ok("tree_get").questRewards[1].choice)
			-- Saved without the choice, as a build planner file leaves it
			loadBuildFromXML((xml:gsub("<VariantOverride[^>]*/>", "")), "Without")
			local entry = ok("tree_get").questRewards[1]
			assert.are.equals(reward.id, entry.id)
			assert.is_nil(entry.choice)
			assert.is_true(entry.noChoice)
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
			-- The tree has more options, which Traveller's Wisdom unlocks; the window's dialog lists only these
			assert.is_true(#build.spec.tree.nodes[722].options > 3)
			local message = fails("tree_set", { allocate = { { node = 722, attribute = build.spec.tree.nodes[722].options[4].dn } } })
			assert.is_truthy(message:find("offers Strength, Dexterity, Intelligence;", 1, true), message)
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

		it("offers the attributes Traveller's Wisdom unlocks once it is allocated", function()
			-- A 0.5 tree, where the option and the passive that unlocks it are
			local old = new("PassiveSpec"):PassiveSpec(build, "0_5")
			table.insert(build.treeTab.specList, old)
			build.treeTab:SetActiveSpec(2)
			local spec = build.spec
			local option = spec.tree.nodes[722].options[4]
			local unlock = option.unlockedBy[1]
			for id, ascendClass in pairs(spec.curClass.classes) do
				if ascendClass.name == spec.nodes[unlock].ascendancyName then
					spec:SelectAscendClass(id)
				end
			end
			frame()
			local message = fails("tree_set", { allocate = { { node = 722, attribute = option.dn } } })
			assert.is_truthy(message:find("is not one of them", 1, true), message)
			ok("tree_set", { allocate = { { node = unlock } } })
			ok("tree_set", { allocate = { { node = 722, attribute = option.dn } } })
			assert.are.equals(option.dn, build.spec.nodes[722].dn)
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
			local notable = build.spec.tree.notableMap["barbaric strength"]
			equip("Rarity: RARE\nGrim Charm\nCrimson Amulet\nImplicits: 0\nAllocates Barbaric Strength", "Amulet")
			assert.is_truthy(build.calcsTab.mainEnv.grantedPassives[notable.id])
			local found = byId(search({ query = "\"barbaric strength\"" }))[notable.id]
			assert.is_true(found.grantedByItem)
			assert.is_false(found.allocated)
			assert.is_nil(found.pointsNeeded)
			assert.is_nil(found.reachable)
		end)

		it("finds the quest rewards with the 'quest' type: on their own, one point away as the window says", function()
			local expected = 0
			for _, node in pairs(build.spec.nodes) do
				if node.isQuestReward then
					expected = expected + 1
				end
			end
			local nodes = search({ types = { "quest" } })
			assert.are.equals(expected, #nodes)
			for _, entry in ipairs(nodes) do
				assert.is_true(entry.questReward)
				assert.are.equals(1, entry.pointsNeeded)
			end
		end)

		it("lists the choices of every passive with choices as the window's dialog does, and the one chosen", function()
			local seen = 0
			for _, entry in ipairs(search({ types = { "quest", "ascendancy" } })) do
				local node = build.spec.nodes[entry.id]
				if node.isMultipleChoiceVariant then
					seen = seen + 1
					assert.are.same(dialogChoices(node), entry.choices)
					assert.is_nil(entry.choice)
				else
					assert.is_nil(entry.choices)
				end
			end
			assert.is_true(seen > 7, seen)
			local reward = questReward(true)
			local choice = dialogChoices(reward)[2]
			ok("tree_set", { allocate = { { node = reward.id, choice = choice } } })
			local entry = byId(search({ types = { "quest" }, allocated = "allocated" }))[reward.id]
			assert.are.equals(choice, entry.choice)
			assert.are.same(dialogChoices(reward), entry.choices)
		end)

		it("leaves out the passives a choice hides, as the window does", function()
			masterAtArms()
			local spec = build.spec
			local function hidden()
				local list = { }
				for _, node in pairs(spec.nodes) do
					if node.variantRequirement and not spec:IsNodeVariantVisible(node) then
						list[node.id] = true
					end
				end
				return list
			end
			local function listed()
				return byId(search({ types = { "ascendancy" } }))
			end
			local hiddenNow = hidden()
			assert.is_truthy(next(hiddenNow))
			for id in pairs(listed()) do
				assert.is_nil(hiddenNow[id], spec.nodes[id].dn)
			end
			-- A passive one choice shows, and the choice that shows it
			local shown
			for _, node in pairs(spec.nodes) do
				if node.variantRequirement and node.variantRequirement.effectId and (not shown or node.id < shown.id) then
					shown = node
				end
			end
			local parent = spec.nodes[shown.variantRequirement.nodeId]
			local choice
			for index, option in ipairs(parent.options) do
				if option.effectId == shown.variantRequirement.effectId then
					choice = dialogChoices(parent)[index]
				end
			end
			assert.is_nil(listed()[shown.id])
			ok("tree_set", { allocate = { { node = parent.id, choice = choice } } })
			assert.is_truthy(listed()[shown.id])
			hiddenNow = hidden()
			for id in pairs(listed()) do
				assert.is_nil(hiddenNow[id], spec.nodes[id].dn)
			end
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

	describe("tree_set nodes", function()
		local function allocated()
			local list = { }
			for id, node in pairs(build.spec.allocNodes) do
				if node.type ~= "ClassStart" and node.type ~= "AscendClassStart" then
					table.insert(list, id .. ":" .. (node.allocMode or 0) .. ":" .. node.dn)
				end
			end
			table.sort(list)
			return table.concat(list, ",")
		end
		local function entryWithId(list, id)
			for _, entry in ipairs(list or { }) do
				if entry.id == id then
					return entry
				end
			end
		end
		local function sortedIds(nodes)
			local list = { }
			for _, node in ipairs(nodes) do
				table.insert(list, node.id)
			end
			table.sort(list)
			return list
		end
		local function ascendancyNode(name)
			local best
			for _, node in pairs(build.spec.nodes) do
				if node.ascendancyName == name and node.type == "Notable" and not node.isMultipleChoiceOption and (not best or node.id < best.id) then
					best = node
				end
			end
			return best
		end

		it("allocates a node with the shortest path to it, as a click does", function()
			local notable = nearest(ofType("Notable"), 3)
			local path = sortedIds(notable.path)
			build.spec:ResetUndo()
			markSaved()
			local result = ok("tree_set", { allocate = { { node = notable.id } } })
			assert.is_true(notable.alloc)
			assert.are.same(path, ids(result.added))
			assert.are.equals(0, #result.removed)
			assert.are.equals(#path, result.points.passives.used)
			assert.is_true(build.modFlag)
			assert.is_table(result.statChanges)
			-- One step to undo in the Tree tab, as a click
			build.spec:Undo()
			assert.is_false(build.spec.nodes[notable.id].alloc)
		end)

		it("allocates by exact name, and refuses an ambiguous or unknown name listing the ids to give", function()
			local notable = nearest(ofType("Notable"), 3)
			ok("tree_set", { allocate = { { node = notable.dn:upper() } } })
			assert.is_true(notable.alloc)
			local message = fails("tree_set", { allocate = { { node = "Attribute" } } })
			assert.is_truthy(message:find("Several", 1, true), message)
			assert.is_truthy(message:find("allocate[0]", 1, true), message)
			assert.is_truthy(message:match("%d%d+ %(%d+ points away"), message)
			message = fails("tree_set", { allocate = { { node = "No Such Passive" } } })
			assert.is_truthy(message:find("tree_search", 1, true), message)
			message = fails("tree_set", { allocate = { { node = 99999999 } } })
			assert.is_truthy(message:find("99999999", 1, true), message)
		end)

		it("allocates in a weapon set as Alt+scroll and a click do, leaving the window's mode as it was", function()
			local first = nearest(ofType("Notable"), 3)
			local points = #first.path
			local result = ok("tree_set", { allocate = { { node = first.id, weaponSet = 1 } } })
			assert.are.equals(1, build.spec.nodes[first.id].allocMode)
			assert.are.equals(points, result.points.weaponSet1.used)
			for _, node in ipairs(result.added) do
				assert.are.equals(1, node.weaponSet)
			end
			assert.are.equals(0, build.spec.allocMode)
			local second = nearest(function(node)
				return node.type == "Notable" and node.id ~= first.id and not isAttribute(node)
			end, 3)
			result = ok("tree_set", { allocate = { { node = second.id, weaponSet = 2 } } })
			assert.are.equals(2, build.spec.nodes[second.id].allocMode)
			assert.is_true(result.points.weaponSet2.used > 0)
		end)

		it("allocates in Weapon Set 3 only when the build has it, and counts its points", function()
			local notable = nearest(function(node)
				return node.type == "Notable" and not isAttribute(node)
			end, 3)
			local points = #notable.path
			local message = fails("tree_set", { allocate = { { node = notable.id, weaponSet = 3 } } })
			assert.is_truthy(message:find("no Weapon Set 3", 1, true), message)
			assert.is_nil(ok("tree_get").points.weaponSet3)
			build.configTab.input.customMods = "Gain an additional Weapon Set"
			build.configTab:BuildModList()
			frame()
			local result = ok("tree_set", { allocate = { { node = notable.id, weaponSet = 3 } } })
			assert.are.equals(3, build.spec.nodes[notable.id].allocMode)
			assert.are.equals(points, result.points.weaponSet3.used)
			assert.are.equals(0, result.points.weaponSet1.used)
			assert.is_true(contains(ids(ok("tree_get").weaponSet3), notable.id))
		end)

		it("refuses a keystone in a weapon set, or through weapon set passives, with the window's tip", function()
			local keystone = nearest(ofType("Keystone"))
			local before = allocated()
			local message = fails("tree_set", { allocate = { { node = keystone.id, weaponSet = 1 } } })
			assert.is_truthy(message:find("Cannot allocate keystones while weapon set 1 is selected", 1, true), message)
			assert.are.equals(before, allocated())
			-- Its path taken in a weapon set first
			local onPath = keystone.path[2]
			ok("tree_set", { allocate = { { node = onPath.id, weaponSet = 1, attribute = isAttribute(onPath) and "Strength" or nil } } })
			message = fails("tree_set", { allocate = { { node = keystone.id } } })
			assert.is_truthy(message:find("connected to weapon set nodes", 1, true), message)
		end)

		it("removes a node with every node that depends on it, and lists them with their weapon set", function()
			local notable = nearest(ofType("Notable"), 4)
			local first = notable.path[#notable.path]
			ok("tree_set", { allocate = { { node = notable.id, weaponSet = 2 } } })
			local dependents = sortedIds(first.depends)
			local result = ok("tree_set", { remove = { first.id } })
			assert.are.same(dependents, ids(result.removed))
			assert.are.equals(2, entryWithId(result.removed, notable.id).weaponSet)
			assert.is_false(notable.alloc)
			assert.are.equals(0, result.points.weaponSet2.used)
			local message = fails("tree_set", { remove = { first.id } })
			assert.is_truthy(message:find("not allocated", 1, true), message)
		end)

		it("takes a node an earlier removal of the call took off as removed", function()
			local notable = nearest(ofType("Notable"), 4)
			local first = notable.path[#notable.path]
			ok("tree_set", { allocate = { { node = notable.id } } })
			local result = ok("tree_set", { remove = { first.id, notable.id } })
			assert.is_truthy(entryWithId(result.removed, notable.id))
			assert.are.equals(0, result.points.passives.used)
		end)

		it("moves a node to the other weapon set by removing and allocating it in one call", function()
			local notable = nearest(ofType("Notable"), 3)
			local first = notable.path[#notable.path]
			ok("tree_set", { allocate = { { node = notable.id, weaponSet = 1 } } })
			local message = fails("tree_set", { allocate = { { node = notable.id, weaponSet = 2 } } })
			assert.is_truthy(message:find("remove", 1, true), message)
			-- Without a weapon set means the main tree
			message = fails("tree_set", { allocate = { { node = notable.id } } })
			assert.is_truthy(message:find("the main tree", 1, true), message)
			local result = ok("tree_set", { remove = { first.id }, allocate = { { node = notable.id, weaponSet = 2 } } })
			assert.are.equals(2, build.spec.nodes[notable.id].allocMode)
			assert.are.same({ id = notable.id, name = notable.dn, from = 1, to = 2 }, entryWithId(result.moved, notable.id))
			for _, node in pairs(build.spec.allocNodes) do
				assert.are_not.equal(1, node.allocMode)
			end
		end)

		it("asks for the attribute of an attribute node allocated directly, and chooses it as the window's dialog does", function()
			local attribute = nearest(isAttribute)
			local message = fails("tree_set", { allocate = { { node = attribute.id } } })
			assert.is_truthy(message:find("attribute", 1, true), message)
			assert.is_truthy(message:find("Dexterity", 1, true), message)
			local result = ok("tree_set", { allocate = { { node = attribute.id, attribute = "Dexterity" } } })
			assert.are.equals("Dexterity", build.spec.nodes[attribute.id].dn)
			assert.are.equals("Dexterity", entryWithId(result.added, attribute.id).attribute)
			message = fails("tree_set", { allocate = { { node = nearest(ofType("Notable")).id, attribute = "Strength" } } })
			assert.is_truthy(message:find("not an attribute node", 1, true), message)
		end)

		it("gives the attribute nodes on the path the last attribute chosen, Strength before any, and says so", function()
			local notable = notableThroughAttribute()
			local result = ok("tree_set", { allocate = { { node = notable.id } } })
			local found = false
			for _, node in ipairs(result.added) do
				if isAttribute(build.spec.nodes[node.id]) then
					found = true
					assert.are.equals("Strength", node.attribute)
				end
			end
			assert.is_true(found)
			-- After a choice, the next path takes it
			ok("tree_set", { allocate = { { node = nearest(isAttribute).id, attribute = "Intelligence" } } })
			local nextNotable = notableThroughAttribute()
			result = ok("tree_set", { allocate = { { node = nextNotable.id } } })
			for _, node in ipairs(result.added) do
				if isAttribute(build.spec.nodes[node.id]) then
					assert.are.equals("Intelligence", node.attribute)
				end
			end
		end)

		it("changes an allocated attribute node's attribute, as the hotkeys do", function()
			loadGrimPillars()
			assert.are.equals("Strength", build.spec.nodes[722].dn)
			markSaved()
			local result = ok("tree_set", { allocate = { { node = 722, attribute = "Dexterity" } } })
			assert.are.equals("Dexterity", build.spec.nodes[722].dn)
			assert.are.same({ { id = 722, from = "Strength", to = "Dexterity" } }, result.attributesChanged)
			assert.are.equals(0, #result.added)
			assert.is_true(build.modFlag)
			assert.is_truthy(build.spec.hashOverrides[722])
		end)

		it("switches to another ascendancy of the class as a click on its node does, one step to undo each", function()
			build.spec:ResetUndo()
			local deadeye = ascendancyNode("Deadeye")
			local result = ok("tree_set", { allocate = { { node = deadeye.id } } })
			assert.are.equals("Deadeye", build.spec.curAscendClassName)
			assert.are.equals("Deadeye", result.ascendancySwitched)
			assert.is_true(build.spec.nodes[deadeye.id].alloc)
			build.spec:Undo()
			assert.is_false(build.spec.nodes[deadeye.id].alloc)
			assert.are.equals("Deadeye", build.spec.curAscendClassName)
			build.spec:Undo()
			assert.are.equals(0, build.spec.curAscendClassId)
		end)

		it("refuses another class's ascendancy, pointing to build_edit", function()
			local message = fails("tree_set", { allocate = { { node = ascendancyNode("Blood Mage").id } } })
			assert.is_truthy(message:find("build_edit", 1, true), message)
		end)

		it("refuses a passive that no path leads to", function()
			-- One that only the game gives, not the tree
			local message = fails("tree_set", { allocate = { { node = 11184 } } })
			assert.are.equals("allocate[0]: Zarokh's Gift (11184) cannot be reached from the allocated tree.", message)
		end)

		it("allocates an ascendancy passive in the main tree whatever weapon set is asked, as the window does", function()
			local pathfinder = ascendancyNode("Pathfinder")
			local result = ok("tree_set", { allocate = { { node = pathfinder.id, weaponSet = 1 } } })
			assert.are.equals(0, build.spec.nodes[pathfinder.id].allocMode)
			assert.is_nil(entryWithId(result.added, pathfinder.id).weaponSet)
		end)

		it("allocates a Master at Arms weapon mastery only in a weapon set, as the window does", function()
			build.spec:SelectClass(build.spec.tree.classNameMap.Duelist)
			build.spec:SelectAscendClass(build.spec.tree.ascendNameMap["Master at Arms"].ascendClassId)
			for _, node in pairs(build.spec.nodes) do
				if node.isOnlyWeaponSet then
					local message = fails("tree_set", { allocate = { { node = node.id } } })
					assert.is_truthy(message:find("can only be allocated to a weapon set", 1, true), message)
					ok("tree_set", { allocate = { { node = node.id, weaponSet = 1 } } })
					assert.are.equals(1, build.spec.nodes[node.id].allocMode)
					-- Asked again in the same weapon set: already there, nothing to do
					ok("tree_set", { allocate = { { node = node.id, weaponSet = 1 } } })
					return
				end
			end
			error("no weapon-set-only passive in the tree")
		end)

		it("takes off the other Master at Arms weapon mastery of the same passive in that weapon set, as the window does", function()
			masterAtArms()
			-- Two weapon-set-only passives linked to the same passive
			local first, second
			for _, node in pairs(build.spec.nodes) do
				for _, parent in ipairs(node.isOnlyWeaponSet and node.linked or { }) do
					for _, other in ipairs(parent.isOnlyWeaponSet and { } or parent.linked) do
						if other.isOnlyWeaponSet and other ~= node and (not first or node.id < first.id) then
							first, second = node, other
						end
					end
				end
			end
			ok("tree_set", { allocate = { { node = first.id, weaponSet = 1 } } })
			local result = ok("tree_set", { allocate = { { node = second.id, weaponSet = 1 } } })
			assert.is_truthy(entryWithId(result.removed, first.id))
			assert.is_false(build.spec.nodes[first.id].alloc)
			-- In the other weapon set it stays
			ok("tree_set", { allocate = { { node = first.id, weaponSet = 2 } } })
			assert.are.equals(1, build.spec.nodes[second.id].allocMode)
			assert.are.equals(2, build.spec.nodes[first.id].allocMode)
		end)

		it("allocates a quest reward on its own, without a path or a passive point, and removes it", function()
			local reward = questReward(false)
			local result = ok("tree_set", { allocate = { { node = reward.id } } })
			assert.are.same({ { id = reward.id, name = reward.dn } }, result.added)
			assert.are.equals(0, result.points.passives.used)
			result = ok("tree_set", { remove = { reward.id } })
			assert.are.same({ reward.id }, ids(result.removed))
			assert.is_false(build.spec.nodes[reward.id].alloc)
		end)

		it("allocates a quest reward in a weapon set as a click does, counted in that set's points", function()
			local reward = questReward(false)
			local result = ok("tree_set", { allocate = { { node = reward.id, weaponSet = 1 } } })
			assert.are.equals(1, build.spec.nodes[reward.id].allocMode)
			assert.are.equals(1, result.points.weaponSet1.used)
			assert.are.equals(0, result.points.passives.used)
		end)

		it("asks for the choice of a passive with choices allocated directly, and makes it as the window's dialog does", function()
			local reward = questReward(true)
			local choices = dialogChoices(reward)
			local message = fails("tree_set", { allocate = { { node = reward.id } } })
			assert.is_truthy(message:find("'choice'", 1, true), message)
			assert.is_truthy(message:find(choices[2], 1, true), message)
			message = fails("tree_set", { allocate = { { node = reward.id, choice = "Nothing of the sort" } } })
			assert.is_truthy(message:find("is not one of them", 1, true), message)
			message = fails("tree_set", { allocate = { { node = questReward(false).id, choice = choices[1] } } })
			assert.is_truthy(message:find("has no choices", 1, true), message)
			build.spec:ResetUndo()
			local result = ok("tree_set", { allocate = { { node = reward.id, choice = choices[2]:upper() } } })
			assert.are.same({ { id = reward.id, name = reward.options[2].dn, choice = choices[2] } }, result.added)
			assert.are.equals(reward.options[2].effectId, build.spec.hashOverrides[reward.id].variantEffectId)
			-- The same as the dialog's Allocate
			local byTool = allocated()
			build.spec:Undo()
			assert.is_false(build.spec.nodes[reward.id].alloc)
			build.treeTab:ModifyVariantPopup(build.spec.nodes[reward.id])
			main.popups[1].controls.variantSelect:SetSel(2)
			main.popups[1].controls.save.onClick()
			assert.are.equals(byTool, allocated())
		end)

		it("changes an allocated passive's choice as the dialog a right click opens does, one step to undo", function()
			local reward = questReward(true)
			local choices = dialogChoices(reward)
			ok("tree_set", { allocate = { { node = reward.id, choice = choices[1] } } })
			build.spec:ResetUndo()
			markSaved()
			local result = ok("tree_set", { allocate = { { node = reward.id, choice = choices[2] } } })
			assert.are.same({ { id = reward.id, from = choices[1], to = choices[2] } }, result.choicesChanged)
			assert.are.equals(0, #result.added)
			assert.are.equals(reward.options[2].effectId, build.spec.hashOverrides[reward.id].variantEffectId)
			assert.is_true(build.modFlag)
			markSaved()
			result = ok("tree_set", { allocate = { { node = reward.id, choice = choices[2] } } })
			assert.is_nil(result.choicesChanged)
			assert.is_false(build.modFlag)
			build.spec:Undo()
			assert.are.equals(reward.options[1].effectId, build.spec.hashOverrides[reward.id].variantEffectId)
		end)

		it("changes the choice of a passive in a weapon set whatever weapon set is given, as the right click's dialog does", function()
			local reward = questReward(true)
			local choices = dialogChoices(reward)
			ok("tree_set", { allocate = { { node = reward.id, choice = choices[1], weaponSet = 1 } } })
			local result = ok("tree_set", { allocate = { { node = reward.id, choice = choices[2] } } })
			assert.are.same({ { id = reward.id, from = choices[1], to = choices[2] } }, result.choicesChanged)
			assert.are.equals(1, build.spec.nodes[reward.id].allocMode)
			result = ok("tree_set", { allocate = { { node = reward.id, choice = choices[1], weaponSet = 2 } } })
			assert.are.same({ { id = reward.id, from = choices[2], to = choices[1] } }, result.choicesChanged)
			assert.are.equals(1, build.spec.nodes[reward.id].allocMode)
		end)

		it("finds a passive with choices by its own name, whatever was chosen", function()
			local reward = questReward(true)
			local name = build.spec.tree.nodes[reward.id].dn
			ok("tree_set", { allocate = { { node = name, choice = dialogChoices(reward)[2] } } })
			assert.are_not.equal(name, build.spec.nodes[reward.id].dn)
			local result = ok("tree_set", { remove = { name } })
			assert.are.same({ reward.id }, ids(result.removed))
			-- As a click takes it off, the choice goes with it
			assert.is_nil(build.spec.hashOverrides[reward.id])
		end)

		it("plans with the jewel sockets an item allocates, and leaves them allocated", function()
			loadGrimPillars()
			equip("Rarity: UNIQUE\nVoices\nSapphire\nLimited to: 1\nAllocates 3 Sinister Jewel sockets", "Jewel 7960")
			local granted = { }
			for id, node in pairs(build.spec.allocNodes) do
				if node.isGrantedPassive then
					table.insert(granted, id)
				end
			end
			table.sort(granted)
			assert.are.equals(3, #granted)
			local neighbour = nearest(ofType("Normal"))
			local result = ok("tree_set", { allocate = { { node = neighbour.id } } })
			assert.are.same({ neighbour.id }, ids(result.added))
			assert.are.equals(0, #result.removed)
			result = ok("tree_set", { remove = { neighbour.id } })
			assert.are.same({ neighbour.id }, ids(result.removed))
			for _, id in ipairs(granted) do
				assert.is_true(build.spec.allocNodes[id] ~= nil and build.spec.allocNodes[id].isGrantedPassive)
			end
		end)

		it("refuses where the class starts, and a passive locked behind others, naming them", function()
			local start
			for _, node in pairs(build.spec.allocNodes) do
				if node.type == "ClassStart" then
					start = node
				end
			end
			local message = fails("tree_set", { allocate = { { node = start.id } } })
			assert.is_truthy(message:find("is where a class or ascendancy starts", 1, true), message)
			local locked
			for _, node in pairs(build.spec.nodes) do
				if node.unlockConstraint and node.dn and not node.ascendancyName and (not locked or node.id < locked.id) then
					locked = node
				end
			end
			local needed = build.spec.nodes[locked.unlockConstraint.nodes[1]]
			message = fails("tree_set", { allocate = { { node = locked.id } } })
			assert.is_truthy(message:find("is locked until " .. StripEscapes(needed.dn) .. " (" .. needed.id .. ")", 1, true), message)
		end)

		it("leaves an allocated ascendancy passive as it is whatever weapon set is asked", function()
			local pathfinder = ascendancyNode("Pathfinder")
			ok("tree_set", { allocate = { { node = pathfinder.id } } })
			markSaved()
			assert.are.equals(0, #ok("tree_set", { allocate = { { node = pathfinder.id, weaponSet = 1 } } }).added)
			assert.is_false(build.modFlag)
		end)

		it("gives the attribute nodes on a path the attribute an allocated one was changed to", function()
			local attribute = nearest(isAttribute)
			ok("tree_set", { allocate = { { node = attribute.id, attribute = "Strength" } } })
			ok("tree_set", { allocate = { { node = attribute.id, attribute = "Intelligence" } } })
			local notable = notableThroughAttribute()
			local found = false
			for _, node in ipairs(ok("tree_set", { allocate = { { node = notable.id } } }).added) do
				if isAttribute(build.spec.nodes[node.id]) then
					found = true
					assert.are.equals("Intelligence", node.attribute)
				end
			end
			assert.is_true(found)
		end)

		it("refuses a passive that weapon set cannot reach but through the other one's passives, changing nothing", function()
			ok("tree_set", { allocate = { { node = nearest(ofType("Notable"), 4).id, weaponSet = 2 } } })
			local beyond
			for _, node in pairs(build.spec.nodes) do
				if not node.alloc and node.path and #node.path == 1 and node.type == "Normal" and not isAttribute(node) and not node.ascendancyName then
					local other = false
					for _, link in ipairs(node.linked) do
						other = other or (link.alloc and link.allocMode ~= 2)
					end
					if not other and (not beyond or node.id < beyond.id) then
						beyond = node
					end
				end
			end
			assert.is_truthy(beyond, "no passive behind weapon set 2's")
			markSaved()
			local before = allocated()
			local message = fails("tree_set", { allocate = { { node = beyond.id, weaponSet = 1 } } })
			assert.is_truthy(message:find("cannot be reached in weapon set 1 from passives it can path through", 1, true), message)
			assert.are.equals(before, allocated())
			assert.is_false(build.modFlag)
		end)

		it("allocates in the same call a passive that a changed choice brings out", function()
			masterAtArms()
			local spec = build.spec
			local shown
			for _, node in pairs(spec.nodes) do
				if node.variantRequirement and node.variantRequirement.effectId and (not shown or node.id < shown.id) then
					shown = node
				end
			end
			local parent = spec.nodes[shown.variantRequirement.nodeId]
			local choices = dialogChoices(parent)
			local right, wrong
			for index, option in ipairs(parent.options) do
				if option.effectId == shown.variantRequirement.effectId then
					right = choices[index]
				else
					wrong = choices[index]
				end
			end
			ok("tree_set", { allocate = { { node = parent.id, choice = wrong } } })
			local result = ok("tree_set", { allocate = { { node = parent.id, choice = right }, { node = shown.id } } })
			assert.are.same({ { id = parent.id, from = wrong, to = right } }, result.choicesChanged)
			assert.is_true(contains(ids(result.added), shown.id))
		end)

		it("allocates a passive named twice in one call once", function()
			local notable = nearest(ofType("Notable"), 3)
			local points = #notable.path
			local result = ok("tree_set", { allocate = { { node = notable.id }, { node = notable.dn } } })
			assert.are.equals(points, #result.added)
			assert.is_true(build.spec.nodes[notable.id].alloc)
		end)

		it("checks every change first: one that fails leaves the build and the window as they were", function()
			loadGrimPillars()
			markSaved()
			local before = allocated()
			local attributeIndex = build.spec.attributeIndex
			local message = fails("tree_set", {
				remove = { 535 },
				allocate = { { node = 722, attribute = "Intelligence" }, { node = "No Such Passive" } },
			})
			assert.is_truthy(message:find("allocate[1]", 1, true), message)
			assert.are.equals(before, allocated())
			assert.are.equals("Strength", build.spec.nodes[722].dn)
			assert.are.equals(attributeIndex, build.spec.attributeIndex)
			assert.is_false(build.modFlag)
		end)

		it("leaves the build saved when nothing changes", function()
			loadGrimPillars()
			markSaved()
			local result = ok("tree_set", { allocate = { { node = 722, attribute = "Strength" }, { node = 94, weaponSet = 1 } } })
			assert.are.equals(0, #result.added)
			assert.is_false(build.modFlag)
		end)

		it("refuses while a dialog is open", function()
			loadGrimPillars()
			main:OpenMessagePopup("Test", "A dialog")
			local message = fails("tree_set", { remove = { 535 } })
			assert.is_truthy(message:find("dialog", 1, true), message)
			assert.is_true(build.spec.nodes[535].alloc)
		end)
	end)

	describe("tree_set tree list", function()
		local function titles()
			local list = { }
			for _, spec in ipairs(build.treeTab.specList) do
				table.insert(list, spec.title or "Default")
			end
			return list
		end
		-- A second tree, as the tree list's Copy makes one
		local function addTree(title)
			build.treeTab:CopyTree(build.treeTab.activeSpec, title)
			frame()
		end

		it("switches the active tree as the tree selector does, and applies the passive changes to it", function()
			loadGrimPillars()
			local used = build.spec:CountAllocNodes()
			local empty = new("PassiveSpec"):PassiveSpec(build, latestTreeVersion)
			empty.title = "Empty"
			table.insert(build.treeTab.specList, empty)
			markSaved()
			local notable = nearest(ofType("Notable"))
			local result = ok("tree_set", { tree = { action = "switch", target = "Empty" } })
			assert.are.equals(2, build.treeTab.activeSpec)
			assert.are.same({ index = 2, title = "Empty" }, result.activeTree)
			assert.is_truthy(result.tree:find("active tree", 1, true), result.tree)
			assert.is_true(build.modFlag)
			-- The passives of the call go in the tree it leaves active
			result = ok("tree_set", { tree = { action = "switch", target = 1 }, allocate = { { node = notable.id } } })
			assert.are.equals(1, build.treeTab.activeSpec)
			assert.is_true(build.spec.nodes[notable.id].alloc)
			assert.are.equals(used + #result.added, build.spec:CountAllocNodes())
			assert.is_falsy(build.treeTab.specList[2].nodes[notable.id].alloc)
		end)

		it("keeps each tree's jewels as switching in the window does", function()
			loadGrimPillars()
			local ruby = equip("New Item\nRuby", "Jewel 7960")
			local empty = new("PassiveSpec"):PassiveSpec(build, latestTreeVersion)
			empty.title = "Empty"
			table.insert(build.treeTab.specList, empty)
			ok("tree_set", { tree = { action = "switch", target = 2 } })
			assert.are.equals(0, build.itemsTab.sockets[7960].selItemId)
			local result = ok("tree_set", { tree = { action = "switch", target = 1 } })
			assert.are.equals(ruby.id, build.itemsTab.sockets[7960].selItemId)
			assert.are.equals(1, result.activeTree.index)
		end)

		it("creates a new tree with the active tree's class and ascendancy, leaving the active tree as the window does", function()
			loadGrimPillars()
			local result = ok("tree_set", { tree = { action = "new", name = "Leveling" } })
			assert.are.same({ "Default", "Leveling" }, titles())
			assert.are.equals(1, build.treeTab.activeSpec)
			local tree = build.treeTab.specList[2]
			assert.are.equals("Witch", tree.curClassName)
			assert.are.equals("Blood Mage", tree.curAscendClassName)
			assert.are.equals(0, tree:CountAllocNodes())
			assert.are.equals(2, #result.trees)
			-- The Items tab's tree list follows, as the dialog updates it
			assert.are.same({ "Default", "Leveling" }, build.itemsTab.controls.specSelect.list)
		end)

		it("copies a tree, titled as the source with ' (Copy)' unless named", function()
			loadGrimPillars()
			ok("tree_set", { tree = { action = "copy" } })
			assert.are.same({ "Default", "Default (Copy)" }, titles())
			assert.are.equals(build.treeTab.specList[1]:CountAllocNodes(), build.treeTab.specList[2]:CountAllocNodes())
			assert.are.equals(1, build.treeTab.specList[2].nodes[94].allocMode)
			ok("tree_set", { tree = { action = "copy", target = 2, name = "Swap" } })
			assert.are.same({ "Default", "Default (Copy)", "Swap" }, titles())
		end)

		it("follows a loadout link in a tree's title, as the window's Save does", function()
			loadGrimPillars()
			ok("tree_set", { tree = { action = "rename", name = "Mapping {1}" } })
			assert.are.equals(1, build.treeListSpecialLinks["1"].setId)
			assert.are.equals("Mapping", build.treeListSpecialLinks["1"].setName)
		end)

		it("renames a tree, and leaves the build saved when the name is the same", function()
			loadGrimPillars()
			markSaved()
			ok("tree_set", { tree = { action = "rename", name = "Default" } })
			assert.is_false(build.modFlag)
			local result = ok("tree_set", { tree = { action = "rename", name = "Endgame" } })
			assert.are.same({ "Endgame" }, titles())
			assert.is_truthy(result.tree:find("Endgame", 1, true))
			assert.is_true(build.modFlag)
		end)

		it("deletes a tree as the dialog's Delete and its confirmation do; the last tree stays", function()
			loadGrimPillars()
			addTree("Second")
			addTree("Third")
			build.treeTab:SetActiveSpec(2)
			frame()
			local notable = nearest(ofType("Notable"))
			local result = ok("tree_set", { tree = { action = "delete", target = "Second" }, allocate = { { node = notable.id } } })
			assert.are.same({ "Default", "Third" }, titles())
			-- The passives of the call go in the tree left active
			assert.is_true(build.treeTab.specList[1].nodes[notable.id].alloc)
			-- The tree before a deleted active one becomes active
			assert.are.equals(1, build.treeTab.activeSpec)
			assert.are.same({ index = 1, title = "Default" }, result.activeTree)
			assert.is_nil(main.popups[1])
			ok("tree_set", { tree = { action = "delete", target = 1 } })
			assert.are.same({ "Third" }, titles())
			local message = fails("tree_set", { tree = { action = "delete", target = 1 } })
			assert.is_truthy(message:find("only tree", 1, true), message)
		end)

		it("converts an older tree, keeping it as the button above it does or replacing it, and lists the passives it did not keep", function()
			loadBuildFromXML((GRIM_PILLARS:gsub('treeVersion="0_5"', 'treeVersion="0_4"')), "Grim Pillars 0.4")
			build.AddStatComparesToTooltip = addStatComparesToTooltip
			frame()
			assert.are.equals("0_4", build.spec.treeVersion)
			local notable = nearest(ofType("Notable"))
			local result = ok("tree_set", { tree = { action = "convert" }, allocate = { { node = notable.id } } })
			assert.are.equals(2, #build.treeTab.specList)
			assert.are.equals("0_4", build.treeTab.specList[1].treeVersion)
			assert.are.equals(latestTreeVersion, build.spec.treeVersion)
			assert.are.equals(2, build.treeTab.activeSpec)
			assert.is_truthy(result.tree:find("keeping the old one", 1, true), result.tree)
			assert.is_nil(main.popups[1])
			-- The passives of the call go in the converted tree
			assert.is_true(build.spec.nodes[notable.id].alloc)
			assert.is_falsy(build.treeTab.specList[1].nodes[notable.id].alloc)
			if result.lost then
				assert.is_truthy(result.tree:find(#result.lost .. " passives were not kept", 1, true), result.tree)
				for _, entry in ipairs(result.lost) do
					local node = build.spec.allocNodes[entry.id]
					assert.is_true(node == nil or node.dn ~= entry.name)
				end
			else
				assert.is_truthy(result.tree:find("every passive was kept", 1, true), result.tree)
			end
			local message = fails("tree_set", { tree = { action = "convert" } })
			assert.is_truthy(message:find("already of the current version", 1, true), message)

			build.treeTab:SetActiveSpec(1)
			frame()
			result = ok("tree_set", { tree = { action = "convert", replaceOld = true } })
			assert.are.equals(2, #build.treeTab.specList)
			assert.are.equals(latestTreeVersion, build.treeTab.specList[1].treeVersion)
			assert.is_truthy(result.tree:find("replacing it", 1, true), result.tree)
		end)

		it("leaves the build saved when the tree to switch to is the active one", function()
			loadGrimPillars()
			addTree("Second")
			markSaved()
			local result = ok("tree_set", { tree = { action = "switch", target = 1 } })
			assert.is_nil(result.tree)
			assert.are.same({ index = 1, title = "Default" }, result.activeTree)
			assert.is_false(build.modFlag)
		end)

		it("plans the passives of a call that deletes the active tree on the tree that is left", function()
			loadGrimPillars()
			addTree("Second")
			build.treeTab:SetActiveSpec(2)
			frame()
			-- Allocated in the tree to delete only
			local notable = nearest(ofType("Notable"))
			ok("tree_set", { allocate = { { node = notable.id } } })
			local result = ok("tree_set", { tree = { action = "delete", target = "Second" }, allocate = { { node = notable.id } } })
			assert.is_true(contains(ids(result.added), notable.id))
			assert.is_true(build.spec.nodes[notable.id].alloc)
		end)

		it("lists the passives a conversion did not keep, by id with their old name", function()
			loadBuildFromXML((GRIM_PILLARS:gsub('treeVersion="0_5"', 'treeVersion="0_4"')), "Grim Pillars 0.4")
			frame()
			-- A passive of the old tree that is another one in the current tree
			local gone
			for _, node in pairs(build.spec.allocNodes) do
				if node.type == "Notable" and (not gone or node.id < gone.id) then
					gone = node
				end
			end
			gone.dn = "Gone Since"
			local result = ok("tree_set", { tree = { action = "convert" } })
			local names = { }
			for i, entry in ipairs(result.lost) do
				names[entry.id] = entry.name
				assert.is_true(i == 1 or entry.id > result.lost[i - 1].id)
			end
			assert.are.equals("Gone Since", names[gone.id])
			assert.is_truthy(result.tree:find(#result.lost .. " passives were not kept (listed in 'lost').", 1, true), result.tree)
		end)

		it("plans the passive changes on the tree as the conversion makes it", function()
			loadBuildFromXML((GRIM_PILLARS:gsub('treeVersion="0_5"', 'treeVersion="0_4"')), "Grim Pillars 0.4")
			frame()
			markSaved()
			local message = fails("tree_set", { tree = { action = "convert" }, remove = { 99999999 } })
			assert.is_truthy(message:find("remove[0]", 1, true), message)
			assert.are.equals(1, #build.treeTab.specList)
			assert.are.equals("0_4", build.spec.treeVersion)
			assert.is_false(build.modFlag)
		end)

		it("checks the tree action and the passive changes first: one that fails changes nothing", function()
			loadGrimPillars()
			addTree("Second")
			markSaved()
			local message = fails("tree_set", { tree = { action = "switch", target = "Nowhere" } })
			assert.is_truthy(message:find("Second", 1, true), message)
			message = fails("tree_set", { tree = { action = "new" } })
			assert.is_truthy(message:find("name", 1, true), message)
			message = fails("tree_set", { tree = { action = "new", name = string.rep("x", 101) } })
			assert.is_truthy(message:find("101 bytes", 1, true), message)
			message = fails("tree_set", { tree = { action = "delete", target = 2, name = "x" } })
			assert.is_truthy(message:find("'name' is not used", 1, true), message)
			message = fails("tree_set", { tree = { action = "switch", target = 2 }, allocate = { { node = "No Such Passive" } } })
			assert.is_truthy(message:find("allocate[0]", 1, true), message)
			assert.are.equals(1, build.treeTab.activeSpec)
			assert.are.same({ "Default", "Second" }, titles())
			assert.is_false(build.modFlag)
		end)
	end)

	describe("tree_node_power", function()
		-- Call the node power as the client does, and let frames pass until it answers.
		local function power(args, beforeFrame)
			local def = registry.tools.find("tree_node_power")
			local input = McpProtocol.Object(args or { })
			assert.is_nil(McpProtocol.ValidateArguments(def.inputSchema, input))
			local answer
			registry.tools.call(def, input, function(result, message)
				answer = { result = result, message = message }
			end)
			local frames = 0
			while not answer and frames < 20000 do
				if beforeFrame then
					beforeFrame(frames)
				end
				registry:OnFrame()
				frames = frames + 1
			end
			assert.is_truthy(answer, "no answer after " .. frames .. " frames")
			return answer.result, answer.message, frames
		end

		local function powered(args, beforeFrame)
			local result, message, frames = power(args, beforeFrame)
			assert.is_truthy(result, tostring(message))
			return result, frames
		end

		-- A clock that moves 60 ms on every reading, so the calculation stops after a node or two.
		local function slowClock()
			local realGetTime = _G.GetTime
			local now = 0
			finally(function()
				_G.GetTime = realGetTime
			end)
			_G.GetTime = function()
				now = now + 60
				return now
			end
		end

		it("reports what each passive would give, as the Tree tab's Power Report works it out", function()
			loadGrimPillars()
			local result = powered({ stat = "Life", limit = 100 })
			assert.are.same({ key = "Life", label = "Life" }, { key = result.stat, label = result.label })
			assert.are.equals(build.calcsTab.mainOutput.Life, result.current)
			assert.is_true(#result.nodes > 0)
			for i, node in ipairs(result.nodes) do
				assert.is_true(node.power > 0)
				assert.is_false(node.allocated)
				if i > 1 then
					assert.is_true(result.nodes[i - 1].power >= node.power)
				end
			end
			-- The gain is what PoB's own calculator gives for the passive alone
			local best = build.spec.nodes[result.nodes[1].id]
			local calcFunc, calcBase = build.calcsTab:GetMiscCalculator()
			local output = calcFunc({ addNodes = { [best] = true } })
			assert.is_true(math.abs((output.Life - calcBase.Life) - result.nodes[1].power) < 0.01)
			assert.are.equals(best.dn, result.nodes[1].name)
			assert.is_table(result.nodes[1].stats)
		end)

		it("leaves the build, the Tree tab's own node power and heat map as they were", function()
			loadGrimPillars()
			markSaved()
			local calcsTab = build.calcsTab
			calcsTab.powerStat = data.powerStatList[1]
			calcsTab.nodePowerMaxDepth = 10
			local node = build.spec.nodes[535]
			node.power.singleStat = 12345
			local xml = build:SaveDB("code")
			powered({ stat = "Life", maxDepth = 4 })
			assert.are.equals(data.powerStatList[1], calcsTab.powerStat)
			assert.are.equals(10, calcsTab.nodePowerMaxDepth)
			assert.are.equals(12345, node.power.singleStat)
			assert.are.equals(xml, build:SaveDB("code"))
			assert.is_false(build.modFlag)
		end)

		it("spreads the calculation over frames", function()
			loadGrimPillars()
			slowClock()
			local result, frames = powered({ stat = "Life", maxDepth = 3 })
			assert.is_true(frames > 3, "answered in " .. frames .. " frames")
			assert.is_true(#result.nodes > 0)
		end)

		it("reports the loss of each allocated passive with the allocated filter, the largest loss first", function()
			loadGrimPillars()
			local result = powered({ stat = "Life", filter = "allocated", maxDepth = 5, limit = 100 })
			assert.is_true(#result.nodes > 0)
			-- The loss is what PoB's own calculator gives without the passive alone
			local worst = build.spec.nodes[result.nodes[1].id]
			local calcFunc, calcBase = build.calcsTab:GetMiscCalculator()
			local output = calcFunc({ removeNodes = { [worst] = true } })
			assert.is_true(result.nodes[1].power < 0)
			assert.is_true(math.abs((output.Life - calcBase.Life) - result.nodes[1].power) < 0.01)
			for i, node in ipairs(result.nodes) do
				assert.is_true(node.allocated)
				assert.is_true(build.spec.nodes[node.id].alloc)
				if i > 1 then
					assert.is_true(result.nodes[i - 1].power <= node.power)
				end
			end
		end)

		it("filters by node type and limits the depth as the window's dropdown does", function()
			loadGrimPillars()
			local notables = powered({ stat = "Life", types = { "notable" }, maxDepth = 6, limit = 100 })
			for _, node in ipairs(notables.nodes) do
				assert.are.equals("Notable", node.type)
			end
			-- The depth list's All, whatever the Tree tab has chosen
			build.calcsTab.nodePowerMaxDepth = 2
			local all = powered({ stat = "Life", maxDepth = 0, limit = 100 })
			assert.is_nil(all.maxDepth)
			local deepest = 0
			for _, node in ipairs(all.nodes) do
				deepest = math.max(deepest, tonumber(node.points) or 0)
			end
			assert.is_true(deepest > 2, "deepest " .. deepest)
			local near = powered({ stat = "Life", maxDepth = 2, sort = "points", limit = 100 })
			assert.are.equals(2, near.maxDepth)
			for i, node in ipairs(near.nodes) do
				assert.is_true(node.points <= 2, node.name .. " " .. tostring(node.points))
				if i > 1 then
					assert.is_true(near.nodes[i - 1].points <= node.points)
				end
			end
			local perPoint = powered({ stat = "Life", sort = "perPoint", maxDepth = 6, limit = 100 })
			for i = 2, #perPoint.nodes do
				assert.is_true(perPoint.nodes[i - 1].perPoint >= perPoint.nodes[i].perPoint)
			end
		end)

		it("pages the report", function()
			loadGrimPillars()
			local first = powered({ stat = "Life", maxDepth = 6, limit = 5 })
			assert.are.equals(5, #first.nodes)
			assert.are.equals(5, first.page.next_offset)
			local second = powered({ stat = "Life", maxDepth = 6, limit = 5, offset = 5 })
			assert.are_not.equal(first.nodes[1].id, second.nodes[1].id)
			assert.is_true(first.nodes[5].power >= second.nodes[1].power)
		end)

		it("refuses a stat the Power Report cannot give, listing the stats", function()
			local result, message = power({ stat = "Nope" })
			assert.is_nil(result)
			assert.is_truthy(message:find("Full DPS", 1, true), message)
			result, message = power({ stat = "Offence/Defence" })
			assert.is_nil(result)
			assert.is_truthy(message:find("heat map", 1, true), message)
		end)

		it("stops when the build changes meanwhile", function()
			loadGrimPillars()
			slowClock()
			local result, message = power({ stat = "Life" }, function(frame)
				if frame == 2 then
					build.buildFlag = true
				end
			end)
			assert.is_nil(result)
			assert.is_truthy(message:find("changed", 1, true), message)
		end)

		it("runs one at a time", function()
			loadGrimPillars()
			local second
			local result = powered({ stat = "Life", maxDepth = 3 }, function(frame)
				if frame == 0 then
					second = { call("tree_node_power", { stat = "Life" }) }
				end
			end)
			assert.is_true(#result.nodes > 0)
			assert.is_nil(second[1])
			assert.is_truthy(second[2]:find("still running", 1, true), second[2])
		end)
	end)
end)

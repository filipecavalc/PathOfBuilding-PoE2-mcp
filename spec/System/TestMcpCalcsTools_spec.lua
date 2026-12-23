local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")

local registry

-- Path of Building's own side bar comparison. TestItemsTab_spec replaces it on the build, a table every
-- spec shares, and leaves it replaced; the results here report what it writes.
local addStatComparesToTooltip = LoadModule("Modules/Build").AddStatComparesToTooltip

-- Items from real PoE2 builds.
local HELMET = [[Rarity: RARE
Onslaught Glance
Ancestral Tiara
Energy Shield: 349
Item Level: 81
Quality: 20
Sockets: S
Rune: Idol of Eeshta
LevelReq: 80
Implicits: 2
{enchant}{rune}15% increased Cost Efficiency
{enchant}{rune}Bonded: Meta Skills have 15% increased Reservation Efficiency
{desecrated}+61 to maximum Energy Shield
71% increased Energy Shield
+37 to maximum Life
+32 to maximum Mana
32% increased Critical Hit Chance
+35 to Intelligence
+23% to Lightning Resistance]]
local BELT = [[Rarity: RARE
Hypnotic Trap
Linen Belt
Charm Slots: 1
Item Level: 80
LevelReq: 0
Implicits: 2
25% increased Mana Recovery from Flasks
Has 1 Charm Slot
+110 to maximum Life]]
local RING = [[Rarity: RARE
Gale Loop
Ruby Ring
Item Level: 80
LevelReq: 0
Implicits: 1
+25% to Fire Resistance
+80 to maximum Life
+30% to Cold Resistance]]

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

-- Let the build recalculate as a frame does.
local function frame()
	build.buildFlag = true
	runCallback("OnFrame")
end

-- Add an item from its text and put it in a slot, as choosing it in the slot's list does.
local function equip(text, slotName)
	local item = new("Item"):Item(text)
	build.itemsTab:AddItem(item, true)
	if slotName then
		build.itemsTab.slots[slotName]:SetSelItemId(item.id)
	end
	build.itemsTab:PopulateSlots()
	frame()
	return item
end

-- Clear the unsaved flags, as saving the build does.
local function markSaved()
	build.modFlag = false
	build.itemsTab.modFlag = false
end

-- What a simulation must leave as it was: the build's items, slots and flags, and its numbers.
local function snapshot()
	local slots = { }
	for _, slot in ipairs(build.itemsTab.orderedSlots) do
		slots[slot.slotName] = { slot.selItemId, slot.active and true or false }
	end
	local items = { }
	for id, item in pairs(build.itemsTab.items) do
		items[id] = item.raw
	end
	return {
		slots = slots,
		items = items,
		order = copyTable(build.itemsTab.itemOrderList),
		modFlag = build.modFlag or false,
		itemsModFlag = build.itemsTab.modFlag or false,
		buildFlag = build.buildFlag or false,
		life = build.calcsTab.mainOutput.Life,
		es = build.calcsTab.mainOutput.EnergyShield,
	}
end

local function contains(list, value)
	for _, entry in ipairs(list or { }) do
		if entry == value then
			return true
		end
	end
	return false
end

-- Whether some line contains the text.
local function anyLine(lines, text)
	for _, line in ipairs(lines or { }) do
		if line:find(text, 1, true) then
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

local function ascendancyNode(name)
	local best
	for _, node in pairs(build.spec.nodes) do
		if node.ascendancyName == name and node.type == "Notable" and not node.isMultipleChoiceOption and (not best or node.id < best.id) then
			best = node
		end
	end
	return best
end

-- What a simulation must leave as it was on the tree: the allocated passives with their weapon set and
-- attribute, the ascendancy, the undo steps, the search highlight.
local function treeSnapshot()
	local spec = build.spec
	local allocated = { }
	for id, node in pairs(spec.allocNodes) do
		allocated[id] = { node.allocMode or 0, node.dn }
	end
	return {
		allocated = allocated,
		ascendancy = spec.curAscendClassId,
		undo = #spec.undo,
		searchStrCached = build.treeTab.viewer.searchStrCached,
		modFlag = build.modFlag or false,
	}
end

-- The output fields compared with what the real change gives.
local TREE_FIELDS = { "Life", "Mana", "EnergyShield", "Str", "Dex", "Int", "Evasion", "Armour", "FireResist", "Spirit", "TotalEHP" }

-- After the same change was made for real: the simulation gave its numbers and what it added and removed.
local function sameAsTreeSet(simulated, done)
	for _, field in ipairs(TREE_FIELDS) do
		assert.are.equals(build.calcsTab.mainOutput[field], simulated.values[field] and simulated.values[field].after, field)
	end
	assert.are.same(done.statChanges, simulated.statChanges)
	local passives = simulated.simulated.passives
	assert.are.same(done.added, passives.added)
	assert.are.same(done.removed, passives.removed)
	assert.are.same(done.jewelsLeft, passives.jewelsLeft)
	assert.are.same(done.ascendancySwitched, passives.ascendancySwitched)
	-- The top bar's counter as the window shows it once the change is made
	for _, name in ipairs({ "passives", "weaponSet1", "weaponSet2", "ascendancy" }) do
		assert.are.same(done.points[name], passives.points[name], name)
	end
end

describe("MCP calcs tools", function()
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
		for _, name in ipairs({ "Items", "Tree", "Config", "Calcs" }) do
			assert.is_true(registry:Load(name, function(T)
				LoadModule("Modules/McpTools/" .. name, T)
			end))
		end
	end)

	after_each(function()
		build.abortSave = true
		while main.popups[1] do
			main:ClosePopup()
		end
	end)

	describe("simulate", function()
		it("works out what a new item in a slot would change, as equipping it then calculates, leaving the build as it was", function()
			frame()
			markSaved()
			local before = snapshot()
			local result = ok("simulate", { equip = { text = HELMET, slot = "Helmet" }, fields = { "Life", "EnergyShield" } })
			assert.are.same(before, snapshot())
			assert.are.equals("Helmet", result.simulated.equip.slot)
			assert.are.equals("Onslaught Glance, Ancestral Tiara", result.simulated.equip.name)
			assert.is_nil(result.simulated.equip.replaced)
			assert.is_true(anyLine(result.statChanges, "Life"))
			assert.is_true(anyLine(result.statChanges, "Energy Shield"))
			assert.are.equals(before.life, result.values.Life.before)
			assert.are.equals(before.es, result.values.EnergyShield.before)

			-- Equipping it for real gives the numbers the simulation gave
			equip(HELMET, "Helmet")
			assert.are.equals(build.calcsTab.mainOutput.Life, result.values.Life.after)
			assert.are.equals(build.calcsTab.mainOutput.EnergyShield, result.values.EnergyShield.after)
		end)

		it("simulates a build item in place of the one in the slot, naming the one it replaces", function()
			local equipped = equip(RING, "Ring 1")
			local spare = equip(RING:gsub("%+80 to maximum Life", "+20 to maximum Life"), nil)
			frame()
			local before = snapshot()
			local result = ok("simulate", { equip = { item = spare.id, slot = "Ring 1" }, fields = { "Life" } })
			assert.are.same(before, snapshot())
			assert.are.same({ slot = "Ring 1", id = spare.id, name = spare.name, replaced = { id = equipped.id, name = equipped.name } }, result.simulated.equip)
			assert.is_true(result.values.Life.after < before.life)
			build.itemsTab.slots["Ring 1"]:SetSelItemId(spare.id)
			frame()
			assert.are.equals(build.calcsTab.mainOutput.Life, result.values.Life.after)
		end)

		it("simulates a unique with its variants chosen, as items_set would equip it", function()
			frame()
			-- The user's item open in the editor, and the database's entry, stay as they were
			local open = new("Item"):Item(HELMET)
			build.itemsTab:SetDisplayItem(open)
			local anvil
			for name, item in pairs(main.uniqueDB.list) do
				if name:match("^The Anvil") then
					anvil = item
				end
			end
			local anvilRaw = anvil.raw
			local fields = { "Life", "Mana", "Str", "Dex", "Int", "FireResist", "ColdResist", "LightningResist", "ChaosResist" }
			local request = { unique = "The Anvil", variants = { { dropdown = 1, choice = "Pre 0.2.0" } } }
			local result = ok("simulate", { equip = request, fields = fields })
			assert.are.equals("Amulet", result.simulated.equip.slot)
			assert.are.equals(0, #build.itemsTab.itemOrderList)
			assert.are.equals(open, build.itemsTab.displayItem)
			assert.are.equals(anvilRaw, anvil.raw)
			build.itemsTab:SetDisplayItem()
			request.action = "equip"
			ok("items_set", { changes = { request } })
			frame()
			for _, field in ipairs(fields) do
				assert.are.equals(build.calcsTab.mainOutput[field], result.values[field] and result.values[field].after, field)
			end
		end)

		it("simulates taking an item out of its slot", function()
			local helmet = equip(HELMET, "Helmet")
			local before = snapshot()
			local result = ok("simulate", { unequip = "helmet", fields = { "EnergyShield" } })
			assert.are.same(before, snapshot())
			assert.are.same({ slot = "Helmet", id = helmet.id, name = helmet.name }, result.simulated.unequip)
			build.itemsTab.slots["Helmet"]:SetSelItemId(0)
			frame()
			assert.are.equals(build.calcsTab.mainOutput.EnergyShield, result.values.EnergyShield.after)
			local message = fails("simulate", { unequip = "Helmet" })
			assert.is_truthy(message:find("no item in Helmet", 1, true), message)
		end)

		it("puts an item without a slot in the first empty slot that takes it, as items_set does", function()
			equip(RING, "Ring 1")
			local result = ok("simulate", { equip = { text = RING } })
			assert.are.equals("Ring 2", result.simulated.equip.slot)
			equip(RING, "Ring 2")
			local message = fails("simulate", { equip = { text = RING } })
			assert.is_truthy(message:find("Ring 1, Ring 2", 1, true), message)
		end)

		it("refuses a slot that does not take the item, naming the slots it goes in", function()
			local message = fails("simulate", { equip = { text = HELMET, slot = "Ring 1" } })
			assert.is_truthy(message:find("does not go in Ring 1", 1, true), message)
			assert.is_truthy(message:find("It goes in: Helmet", 1, true), message)
		end)

		it("simulates one change of slot per call", function()
			equip(HELMET, "Helmet")
			local message = fails("simulate", { equip = { text = RING }, unequip = "Helmet" })
			assert.is_truthy(message:find("one slot at a time", 1, true), message)
			message = fails("simulate", { fields = { "Life" } })
			assert.is_truthy(message:find("Nothing to simulate", 1, true), message)
		end)

		-- Runes on the character count once its own modifiers say so. An amulet that says it is not enough: the window shows
		-- the slots, and the calculator leaves the runes out.
		local function tattooRunes()
			build.configTab.input.customMods = "Can tattoo Runes onto your body, gaining"
			build.configTab:BuildModList()
			frame()
		end

		it("simulates a character rune, as choosing it in the slot's list then calculates", function()
			tattooRunes()
			local control = build.itemsTab.runeSlots["Helmet Rune #1"]
			control:SelByValue("Body Rune", "name")
			local index = control.selIndex
			local rune = control.list[index]
			control:SetSel(1)
			frame()
			local fields = { "Life", "Mana", "EnergyShield", "Str", "Dex", "Int", "FireResist", "ColdResist", "LightningResist", "ChaosResist", "Armour", "Evasion", "Spirit" }
			local before = snapshot()
			local result = ok("simulate", { characterRune = { slot = "Helmet Rune #1", rune = rune.name }, fields = fields })
			assert.are.same(before, snapshot())
			-- An empty rune slot holds "None": nothing is replaced
			assert.are.same({ slot = "Helmet Rune #1", rune = rune.name }, result.simulated.characterRune)
			control:SetSel(index)
			frame()
			for _, field in ipairs(fields) do
				assert.are.equals(build.calcsTab.mainOutput[field], result.values[field] and result.values[field].after, field)
			end
			assert.are_not.equals(result.values.Life.before, result.values.Life.after)
		end)

		it("turns flasks and charms on or off for the calculation, as their check boxes then calculate", function()
			equip(BELT, "Belt")
			equip("New Item\nLesser Life Flask", "Flask 1")
			equip("New Item\nRuby Charm", "Charm 1")
			local before = snapshot()
			local result = ok("simulate", { toggle = { "Flask 1", "charm 1" }, fields = { "FireResist" } })
			assert.are.same(before, snapshot())
			assert.are.same({ { slot = "Flask 1", name = "New Item, Lesser Life Flask", active = true }, { slot = "Charm 1", name = "New Item, Ruby Charm", active = true } },
				result.simulated.toggle)
			build.itemsTab.slots["Flask 1"].controls.activate.changeFunc(true)
			build.itemsTab.slots["Charm 1"].controls.activate.changeFunc(true)
			frame()
			assert.are.equals(build.calcsTab.mainOutput.FireResist, result.values.FireResist.after)
			assert.are_not.equals(result.values.FireResist.before, result.values.FireResist.after)
			-- Now on: turning it off
			result = ok("simulate", { toggle = { "Charm 1" } })
			assert.is_false(result.simulated.toggle[1].active)
			assert.is_truthy(fails("simulate", { toggle = { "Flask 2" } }):find("no item", 1, true))
			assert.is_truthy(fails("simulate", { toggle = { "Helmet" } }):find("flask or charm", 1, true))
			assert.is_truthy(fails("simulate", { toggle = { "Charm 1", "Charm 1" } }):find("twice", 1, true))
		end)

		it("says when the belt has no room for a charm turned on", function()
			equip(BELT, "Belt")
			equip("New Item\nRuby Charm", "Charm 1")
			equip("New Item\nSapphire Charm", "Charm 2")
			build.itemsTab.slots["Charm 1"].controls.activate.changeFunc(true)
			frame()
			local result = ok("simulate", { toggle = { "Charm 2" } })
			assert.is_true(anyLine(result.notes, "leaves out the one in Charm 2"))
		end)

		it("says when the belt has no room for a new charm turned on in its slot", function()
			equip(BELT, "Belt")
			equip("New Item\nRuby Charm", "Charm 1")
			build.itemsTab.slots["Charm 1"].controls.activate.changeFunc(true)
			frame()
			local result = ok("simulate", { equip = { text = "New Item\nSapphire Charm", slot = "Charm 2" }, toggle = { "Charm 2" } })
			assert.is_true(anyLine(result.notes, "leaves out the one in Charm 2"))
		end)

		it("turns on the item given for a flask or charm slot when the slot is toggled", function()
			equip(BELT, "Belt")
			local result = ok("simulate", { equip = { text = "New Item\nRuby Charm", slot = "Charm 1" }, toggle = { "Charm 1" }, fields = { "FireResist" } })
			assert.are.equals("New Item, Ruby Charm", result.simulated.toggle[1].name)
			assert.is_true(result.simulated.toggle[1].active)
			equip("New Item\nRuby Charm", "Charm 1")
			build.itemsTab.slots["Charm 1"].controls.activate.changeFunc(true)
			frame()
			assert.are.equals(build.calcsTab.mainOutput.FireResist, result.values.FireResist.after)
		end)

		it("lists the side bar's requirement warnings after the change, and the fields it does not have", function()
			local result = ok("simulate", { equip = { text = "Rarity: NORMAL\nExpert Dualstring Bow\nLevelReq: 78" }, fields = { "Life", "NoSuchField" } })
			assert.is_true(anyLine(result.unmetRequirements, "Dexterity requirement"))
			assert.are.same({ "NoSuchField" }, result.missing)
		end)

		it("says when the item goes in the weapon set Path of Building does not calculate with", function()
			-- The main skill in Weapon Set I only, the window showing Weapon Set II
			build.skillsTab:PasteSocketGroup("Fireball 20/0  1")
			local group = build.skillsTab.socketGroupList[1]
			group.set1, group.set2 = true, false
			build.mainSocketGroup = 1
			build.itemsTab.activeItemSet.weaponSet = 2
			frame()
			assert.are.equals(1, build.calcsTab.mainEnv.weaponSet)
			local result = ok("simulate", { equip = { text = "New Item\nCrude Bow", slot = "Weapon 1 Swap" } })
			assert.is_true(anyLine(result.notes, "calculates with weapon set 1"))
			assert.are.same({ }, result.statChanges)
		end)

		it("says that equipping the item already in the slot changes nothing", function()
			local ring = equip(RING, "Ring 1")
			local result = ok("simulate", { equip = { item = ring.id, slot = "Ring 1" } })
			assert.are.same({ slot = "Ring 1", id = ring.id, name = ring.name }, result.simulated.equip)
			assert.are.same({ "'" .. ring.name .. "' is already in Ring 1, so equipping it changes nothing." }, result.notes)
			assert.are.same({ }, result.statChanges)
		end)

		it("says what a new item takes over from the item in its slot, as items_set does", function()
			equip(HELMET, "Helmet")
			local plain = "Rarity: RARE\nGrim Visage\nAncestral Tiara\nSockets: S\nImplicits: 0\n+20 to maximum Life"
			local result = ok("simulate", { equip = { text = plain, slot = "Helmet" } })
			assert.are.same({ runes = { "Idol of Eeshta" } }, result.simulated.equip.copied)
			result = ok("simulate", { equip = { text = plain, slot = "Helmet", copyAugments = false } })
			assert.is_nil(result.simulated.equip.copied)
		end)

		it("names the character rune another one replaces, and says that choosing the one already there changes nothing", function()
			tattooRunes()
			local control = build.itemsTab.runeSlots["Helmet Rune #1"]
			local first, second = control.list[2].name, control.list[3].name
			control:SetSel(2)
			frame()
			local result = ok("simulate", { characterRune = { slot = "Helmet Rune #1", rune = second } })
			assert.are.same({ slot = "Helmet Rune #1", rune = second, replaced = first }, result.simulated.characterRune)
			assert.is_nil(result.notes)
			result = ok("simulate", { characterRune = { slot = "Helmet Rune #1", rune = first } })
			assert.are.same({ slot = "Helmet Rune #1", rune = first }, result.simulated.characterRune)
			assert.are.same({ "Helmet Rune #1 already has " .. first .. ", so choosing it changes nothing." }, result.notes)
		end)

		it("puts the check boxes of flasks and charms back when the calculation fails, and passes the failure on", function()
			equip(BELT, "Belt")
			equip("New Item\nRuby Charm", "Charm 1")
			equip("New Item\nLesser Life Flask", "Flask 1")
			build.itemsTab.slots["Charm 1"].controls.activate.changeFunc(true)
			frame()
			local calcsTab, slots = build.calcsTab, build.itemsTab.slots
			local before = snapshot()
			local during
			calcsTab.GetMiscCalculator = function()
				return function()
					during = { slots["Charm 1"].active, slots["Flask 1"].active }
					error("the calculation broke")
				end, calcsTab.mainOutput
			end
			finally(function()
				calcsTab.GetMiscCalculator = nil
			end)
			local message = fails("simulate", { toggle = { "Charm 1", "Flask 1" } })
			assert.is_truthy(message:find("the calculation broke", 1, true), message)
			assert.are.same({ false, true }, during)
			assert.are.same(before, snapshot())
		end)

		it("does not hold the old belt's room against a charm when the belt changes in the same call", function()
			equip(BELT, "Belt")
			equip("New Item\nRuby Charm", "Charm 1")
			equip("New Item\nSapphire Charm", "Charm 2")
			build.itemsTab.slots["Charm 1"].controls.activate.changeFunc(true)
			frame()
			local belt = BELT:gsub("Hypnotic", "Another")
			assert.is_nil(ok("simulate", { equip = { text = belt, slot = "Belt" }, toggle = { "Charm 2" } }).notes)
		end)

		it("refuses to turn on a flask or charm the same call takes out", function()
			equip(BELT, "Belt")
			equip("New Item\nRuby Charm", "Charm 1")
			local message = fails("simulate", { unequip = "Charm 1", toggle = { "Charm 1" } })
			assert.is_truthy(message:find("no item in Charm 1", 1, true), message)
		end)

		it("says so too for a weapon taken out of that weapon set, and a jewel put in one of its weapons", function()
			build.skillsTab:PasteSocketGroup("Fireball 20/0  1")
			local group = build.skillsTab.socketGroupList[1]
			group.set1, group.set2 = true, false
			build.mainSocketGroup = 1
			build.itemsTab.activeItemSet.weaponSet = 2
			frame()
			equip("New Item\nCrude Bow\nSockets: J", "Weapon 1 Swap")
			local result = ok("simulate", { unequip = "Weapon 1 Swap" })
			assert.is_true(anyLine(result.notes, "calculates with weapon set 1"))
			result = ok("simulate", { equip = { text = "Rarity: NORMAL\nEmerald", slot = "Weapon 1 Swap Jewel Socket 1" } })
			assert.is_true(anyLine(result.notes, "so Weapon 1 Swap Jewel Socket 1 changes nothing there"))
		end)

		it("answers while the user has a dialog open, the dialog left open", function()
			main:OpenMessagePopup("Title", "A dialog of the user's")
			local popup = main.popups[1]
			ok("simulate", { equip = { text = HELMET, slot = "Helmet" } })
			assert.are.equals(popup, main.popups[1])
		end)
	end)

	describe("simulate with passives", function()
		before_each(function()
			-- A level set by hand, as real builds have: the automatic level follows the points used
			build.characterLevelAutoMode = false
			frame()
			build.spec:ResetUndo()
			markSaved()
		end)

		it("works out a notable with its path as tree_set would allocate it, leaving the tree as it was", function()
			local notable = nearest(ofType("Notable"), 3)
			local before = treeSnapshot()
			local result = ok("simulate", { allocate = { { node = notable.id } }, fields = TREE_FIELDS })
			assert.are.same(before, treeSnapshot())
			assert.is_falsy(notable.alloc)
			assert.is_nil(result.notes)
			assert.are.equals(#notable.path, #result.simulated.passives.added)
			assert.are.equals(#notable.path, result.simulated.passives.points.passives.used)
			sameAsTreeSet(result, ok("tree_set", { allocate = { { node = notable.id } } }))
		end)

		it("works out a passive in a weapon set and an attribute node with its attribute", function()
			local small = nearest(ofType("Normal"), 2)
			local attribute = nearest(isAttribute, 1)
			local request = { { node = small.id, weaponSet = 2 }, { node = attribute.id, attribute = "Dexterity" } }
			local result = ok("simulate", { allocate = request, fields = TREE_FIELDS })
			local passives = result.simulated.passives
			assert.is_true(passives.points.weaponSet2.used > 0)
			local found
			for _, entry in ipairs(passives.added) do
				if entry.id == attribute.id then
					found = entry
				end
			end
			assert.are.equals("Dexterity", found.attribute)
			assert.is_nil(build.spec.hashOverrides[attribute.id])
			sameAsTreeSet(result, ok("tree_set", { allocate = request }))
		end)

		it("works out a quest reward with its choice, and a choice changed, as tree_set would make them", function()
			local reward
			for _, node in pairs(build.spec.nodes) do
				if node.isQuestReward and node.isMultipleChoiceVariant and (not reward or node.id < reward.id) then
					reward = node
				end
			end
			build.treeTab:ModifyVariantPopup(reward)
			local choices = copyTable(main.popups[1].controls.variantSelect.list)
			main:ClosePopup()
			local request = { { node = reward.id, choice = choices[2] } }
			local before = treeSnapshot()
			local result = ok("simulate", { allocate = request, fields = TREE_FIELDS })
			assert.are.same(before, treeSnapshot())
			assert.are.equals(choices[2], result.simulated.passives.added[1].choice)
			sameAsTreeSet(result, ok("tree_set", { allocate = request }))
			frame()
			request = { { node = reward.id, choice = choices[1] } }
			result = ok("simulate", { allocate = request, fields = TREE_FIELDS })
			local done = ok("tree_set", { allocate = request })
			assert.are.same({ { id = reward.id, from = choices[2], to = choices[1] } }, result.simulated.passives.choicesChanged)
			assert.are.same(done.choicesChanged, result.simulated.passives.choicesChanged)
			sameAsTreeSet(result, done)
		end)

		it("works out a removal with the passives that depend on it", function()
			local notable = nearest(ofType("Notable"), 3)
			ok("tree_set", { allocate = { { node = notable.id } } })
			frame()
			build.spec:ResetUndo()
			-- The allocated passive the most others depend on
			local first
			for _, node in pairs(build.spec.allocNodes) do
				if node.type ~= "ClassStart" and (not first or #node.depends > #first.depends) then
					first = node
				end
			end
			local before = treeSnapshot()
			local result = ok("simulate", { remove = { first.id }, fields = TREE_FIELDS })
			assert.are.same(before, treeSnapshot())
			assert.is_true(#result.simulated.passives.removed > 1)
			sameAsTreeSet(result, ok("tree_set", { remove = { first.id } }))
		end)

		it("switches to another ascendancy of the class for the calculation only, as a click would", function()
			local deadeye = ascendancyNode("Deadeye")
			local before = treeSnapshot()
			local result = ok("simulate", { allocate = { { node = deadeye.id } }, fields = TREE_FIELDS })
			assert.are.same(before, treeSnapshot())
			assert.are.equals("Deadeye", result.simulated.passives.ascendancySwitched)
			assert.are.equals(0, build.spec.curAscendClassId)
			assert.is_true(result.simulated.passives.points.ascendancy.used > 0)
			sameAsTreeSet(result, ok("tree_set", { allocate = { { node = deadeye.id } } }))
		end)

		it("works out an item and passives together", function()
			local notable = nearest(ofType("Notable"), 3)
			local result = ok("simulate", { equip = { text = HELMET, slot = "Helmet" }, allocate = { { node = notable.id } }, fields = TREE_FIELDS })
			assert.are.equals("Helmet", result.simulated.equip.slot)
			assert.are.equals(#notable.path, #result.simulated.passives.added)
			equip(HELMET, "Helmet")
			ok("tree_set", { allocate = { { node = notable.id } } })
			for _, field in ipairs(TREE_FIELDS) do
				assert.are.equals(build.calcsTab.mainOutput[field], result.values[field] and result.values[field].after, field)
			end
		end)

		it("checks a jewel against the sockets the passives allocate or take off in the same call", function()
			local socket = nearest(function(node)
				return node.type == "Socket"
			end)
			local slotName = "Jewel " .. socket.id
			local request = { allocate = { { node = socket.id } }, equip = { text = "New Item\nRuby", slot = slotName }, fields = TREE_FIELDS }
			local result = ok("simulate", request)
			assert.are.equals(slotName, result.simulated.equip.slot)
			-- Without the passives the window hides the socket
			local message = fails("simulate", { equip = { text = "New Item\nRuby", slot = slotName } })
			assert.is_truthy(message:find("not allocated", 1, true), message)
			-- A jewel in a socket taken off is left there, doing nothing, as tree_set says
			ok("tree_set", { allocate = { { node = socket.id } } })
			local ruby = equip("New Item\nRuby", slotName)
			result = ok("simulate", { remove = { socket.id }, fields = TREE_FIELDS })
			assert.are.same({ { socket = socket.id, jewel = { id = ruby.id, name = ruby.name } } }, result.simulated.passives.jewelsLeft)
			sameAsTreeSet(result, ok("tree_set", { remove = { socket.id } }))
		end)

		it("says the automatic level is kept as it is, as Path of Building's tooltips keep it", function()
			build.characterLevelAutoMode = true
			frame()
			local result = ok("simulate", { allocate = { { node = nearest(ofType("Notable"), 3).id } } })
			assert.is_true(anyLine(result.notes, "automatic"))
		end)

		it("refuses the whole call when one passive cannot be allocated, as tree_set does", function()
			local notable = nearest(ofType("Notable"), 3)
			local before = treeSnapshot()
			local message = fails("simulate", { allocate = { { node = notable.id }, { node = ascendancyNode("Blood Mage").id } } })
			assert.is_truthy(message:find("build_edit", 1, true), message)
			message = fails("simulate", { remove = { notable.id } })
			assert.is_truthy(message:find("is not allocated", 1, true), message)
			assert.are.same(before, treeSnapshot())
		end)
	end)

	describe("simulate with Configuration options", function()
		local RESIST_FIELDS = { "FireResist", "ColdResist", "LightningResist", "ChaosResist", "Life", "EnergyShield" }

		-- What a simulation must leave as it was in the Configuration tab.
		local function configSnapshot()
			local tab = build.configTab
			return {
				input = copyTable(tab.configSets[tab.activeConfigSetId].input),
				placeholder = copyTable(tab.configSets[tab.activeConfigSetId].placeholder),
				enemyLevel = tab.enemyLevel,
				bossChoice = tab.varControls.enemyIsBoss.selIndex,
				undo = #tab.undo,
				modFlag = tab.modFlag or false,
				buildFlag = build.buildFlag or false,
				fireResist = build.calcsTab.mainOutput.FireResist,
			}
		end

		before_each(function()
			frame()
			build.configTab:ResetUndo()
			markSaved()
		end)

		it("works out a list option for the calculation only, as config_set would set it", function()
			local before = configSnapshot()
			local result = ok("simulate", { config = McpProtocol.Object({ resistancePenalty = "Act 2 (-10%)" }), fields = RESIST_FIELDS })
			assert.are.same(before, configSnapshot())
			local option = result.simulated.config[1]
			assert.are.equals("resistancePenalty", option.var)
			assert.are.equals("Act 2 (-10%)", option.value)
			assert.are_not.equals(option.value, option.previous)
			assert.are_not.equals(result.values.FireResist.before, result.values.FireResist.after)
			local done = ok("config_set", { options = McpProtocol.Object({ resistancePenalty = "Act 2 (-10%)" }) })
			assert.are.same(done.statChanges, result.statChanges)
			for _, field in ipairs(RESIST_FIELDS) do
				assert.are.equals(build.calcsTab.mainOutput[field], result.values[field].after, field)
			end
		end)

		it("works out check boxes and numbers, as config_set would set them", function()
			local options = { buffOnslaught = true, enemyFireResist = 40, conditionLowLife = true }
			local before = configSnapshot()
			local result = ok("simulate", { config = McpProtocol.Object(options), fields = { "Life", "LifeUnreserved" } })
			assert.are.same(before, configSnapshot())
			assert.are.equals(3, #result.simulated.config)
			local done = ok("config_set", { options = McpProtocol.Object(options) })
			assert.are.same(done.statChanges, result.statChanges)
		end)

		it("puts back what an option makes Path of Building fill in by itself, as the enemy's level and resistances", function()
			local tab = build.configTab
			local before = configSnapshot()
			local options = McpProtocol.Object({ enemyIsBoss = "Uber", enemyLevel = 90 })
			local result = ok("simulate", { config = options })
			assert.are.same(before, configSnapshot())
			assert.are.equals(2, #result.simulated.config)
			local done = ok("config_set", { options = options })
			assert.are.same(done.statChanges, result.statChanges)
			assert.are_not.equals(before.enemyLevel, tab.enemyLevel)
		end)

		it("refuses a value the window would not take, with the reason", function()
			local before = configSnapshot()
			local message = fails("simulate", { config = McpProtocol.Object({ resistancePenalty = "Act 9", buffOnslaught = 1 }) })
			assert.is_truthy(message:find("'resistancePenalty': is not one of the choices", 1, true), message)
			assert.is_truthy(message:find("'buffOnslaught': needs true or false", 1, true), message)
			assert.are.same(before, configSnapshot())
		end)

		it("says which options already have the value, and works out the others", function()
			local message = fails("simulate", { config = McpProtocol.Object({ buffOnslaught = false }) })
			assert.is_truthy(message:find("Nothing to simulate", 1, true), message)
			assert.is_truthy(message:find("Already so, so not simulated: buffOnslaught", 1, true), message)
			local result = ok("simulate", { config = McpProtocol.Object({ buffOnslaught = false, conditionLowLife = true }) })
			assert.are.equals(1, #result.simulated.config)
			assert.is_true(anyLine(result.notes, "Already so, so not simulated: buffOnslaught"))
		end)

		it("works out an item and options together", function()
			local options = McpProtocol.Object({ resistancePenalty = "Act 2 (-10%)" })
			local result = ok("simulate", { equip = { text = HELMET, slot = "Helmet" }, config = options, fields = RESIST_FIELDS })
			equip(HELMET, "Helmet")
			ok("config_set", { options = options })
			for _, field in ipairs(RESIST_FIELDS) do
				assert.are.equals(build.calcsTab.mainOutput[field], result.values[field].after, field)
			end
		end)
	end)
	describe("calcs_breakdown", function()
		-- The "...Calcs" choices an object holds, as the build saves them (not the skill lists shown).
		local function calcsFields(object)
			local fields = { }
			for key, value in pairs(object) do
				if type(key) == "string" and key:match("Calcs$") and key ~= "displaySkillListCalcs" then
					fields[key] = type(value) == "table" and copyTable(value) or value
				end
			end
			return fields
		end

		-- The Calcs tab's selection and the choices on the skill groups and gems, as saved with the build, and
		-- the tab's numbers.
		local function calcsSnapshot()
			local groups = { }
			for i, group in ipairs(build.skillsTab.socketGroupList) do
				local gems = { }
				for j, gem in ipairs(group.gemList) do
					gems[j] = calcsFields(gem)
				end
				groups[i] = { group = calcsFields(group), gems = gems }
			end
			return {
				input = copyTable(build.calcsTab.input),
				groups = groups,
				life = build.calcsTab.calcsOutput.Life,
				modFlag = build.modFlag or false,
				buildFlag = build.buildFlag or false,
			}
		end

		-- A cell by its output name among a result's cells.
		local function cellFor(cells, output)
			for _, cell in ipairs(cells) do
				if cell.output == output then
					return cell
				end
			end
		end

		-- A number as the tab writes it (thousands separators).
		local function number(text)
			return tonumber((tostring(text):gsub(",", "")))
		end

		-- The values the Calcs tab shows now, as listed without choosing a view.
		local function shownValues(filter)
			local values = { }
			for _, cell in ipairs(ok("calcs_breakdown", { filter = filter, limit = 200 }).cells) do
				values[cell.id] = cell.value
			end
			return values
		end

		local function valuesOf(cells)
			local values = { }
			for _, cell in ipairs(cells) do
				values[cell.id] = cell.value
			end
			return values
		end

		before_each(function()
			build.skillsTab:PasteSocketGroup("Fireball 20/0  1")
			equip(HELMET, "Helmet")
			frame()
			markSaved()
		end)

		it("lists the cells the tab shows, with the value it shows, in pages", function()
			local before = calcsSnapshot()
			local result = ok("calcs_breakdown", { filter = "life" })
			assert.are.same(before, calcsSnapshot())
			local life = cellFor(result.cells, "Life")
			assert.is_truthy(life, "no Life cell")
			assert.are.equals("Life", life.section)
			assert.is_true(life.hasBreakdown)
			assert.are.equals(math.floor(build.calcsTab.calcsOutput.Life + 0.5), number(life.value))
			assert.is_true(contains(result.sections, "Life"))
			assert.are.equals("EFFECTIVE", result.view.mode)
			assert.are.equals("player", result.view.actor)
			assert.are.equals("Fireball", result.view.activeSkill)
			-- A subsection's title shows a value too: Life's unreserved and total
			local title = result.cells[1]
			assert.are.equals("Life/1/title", title.id)
			assert.is_nil(title.row)
			assert.is_truthy(title.value:find(tostring(math.floor(build.calcsTab.calcsOutput.Life + 0.5)), 1, true), title.value)

			local all = ok("calcs_breakdown", { })
			assert.are.equals(50, #all.cells)
			assert.are.equals(50, all.page.next_offset)
			local nextPage = ok("calcs_breakdown", { offset = 50 })
			assert.are_not.equals(all.cells[1].id, nextPage.cells[1].id)
		end)

		it("narrows the cells to a section, and lists the hidden ones on request, without a value", function()
			local result = ok("calcs_breakdown", { section = "resist", limit = 200 })
			assert.is_true(#result.cells > 0)
			for _, cell in ipairs(result.cells) do
				assert.are.equals("Resist", cell.section)
			end
			local shown = ok("calcs_breakdown", { limit = 200 }).page.total
			local hidden, offset, total = 0, 0, nil
			repeat
				local everything = ok("calcs_breakdown", { includeHidden = true, limit = 200, offset = offset })
				total = everything.page.total
				for _, cell in ipairs(everything.cells) do
					if cell.shown == false then
						hidden = hidden + 1
						assert.is_nil(cell.value)
					end
				end
				offset = everything.page.next_offset
			until not offset
			assert.are.equals(total - shown, hidden)
			assert.is_true(hidden > 0)
		end)

		it("shows another calculation mode for the call, as choosing it in the tab would, putting the tab's back", function()
			local before = calcsSnapshot()
			local result = ok("calcs_breakdown", { mode = "UNBUFFED", limit = 200 })
			assert.are.equals("UNBUFFED", result.view.mode)
			assert.are.same(before, calcsSnapshot())
			-- Chosen in the tab for real, it shows the same
			local control = build.calcsTab.sectionList[1].controls.mode
			control:SelByValue("UNBUFFED", "buffMode")
			control.selFunc(control.selIndex, control.list[control.selIndex])
			frame()
			assert.are.same(shownValues(nil), valuesOf(result.cells))
		end)

		it("shows another skill group and its stat set for the call, as the tab's dropdowns would", function()
			build.skillsTab:PasteSocketGroup("Raise Zombie 20/0  1")
			frame()
			local before = calcsSnapshot()
			local result = ok("calcs_breakdown", { group = 2, limit = 200 })
			assert.are.equals(2, result.view.group)
			assert.are.same({ "Fireball", "Raise Zombie" }, result.view.groups)
			-- Calculating the zombies fills in their choices; the build keeps the ones it had
			assert.are.same(before, calcsSnapshot())
			assert.is_true(result.view.hasMinion)
			local minion = ok("calcs_breakdown", { group = 2, minion = true, limit = 200 })
			assert.are.equals("minion", minion.view.actor)
			-- Chosen in the tab for real, it shows the same
			local controls = build.calcsTab.sectionList[1].controls
			build.calcsTab.sectionList[1]:updateFunc()
			controls.mainSocketGroup.selFunc(2, controls.mainSocketGroup.list[2])
			frame()
			assert.are.same(shownValues(nil), valuesOf(result.cells))
			build.calcsTab.input.showMinion = true
			frame()
			assert.are.same(shownValues(nil), valuesOf(minion.cells))
		end)

		it("shows another stat set of the skill, as the Stat Set list would", function()
			local fireball = ok("calcs_breakdown", { limit = 1 }).view
			assert.are.same({ "Projectile", "Explosion", "Firebolts" }, fireball.statSets)
			assert.are.equals("Projectile", fireball.statSet)
			local before = calcsSnapshot()
			local result = ok("calcs_breakdown", { statSet = "explosion", limit = 200 })
			assert.are.equals("Explosion", result.view.statSet)
			assert.are.same(before, calcsSnapshot())
			-- Chosen in the tab for real, it shows the same
			local controls = build.calcsTab.sectionList[1].controls
			build.calcsTab.sectionList[1]:updateFunc()
			controls.statSet.selFunc(2, controls.statSet.list[2])
			frame()
			assert.are.same(shownValues(nil), valuesOf(result.cells))
		end)

		it("leaves the breakdown the user pinned in the tab as it is", function()
			local tab = build.calcsTab
			local life
			for _, section in ipairs(tab.sectionList) do
				if section.id == "Life" then
					life = section.subSection[1].data[1][1]
				end
			end
			tab:SetDisplayStat(life, true)
			build.skillsTab:PasteSocketGroup("Raise Zombie 20/0  1")
			frame()
			ok("calcs_breakdown", { group = 2, mode = "UNBUFFED" })
			assert.are.equals(life, tab.displayData)
			assert.is_true(tab.displayPinned)
			assert.is_true(#tab.controls.breakdown.sectionList > 0)
		end)

		-- The first row of a breakdown's tables in which some value holds text, and its table.
		local function rowWith(breakdown, text)
			for _, section in ipairs(breakdown) do
				for _, row in ipairs(section.rows or { }) do
					for _, value in ipairs(row) do
						if value:find(text, 1, true) then
							return row, section
						end
					end
				end
			end
		end

		it("breaks a cell down as hovering it does: the lines, and the modifiers with their source", function()
			-- Increased Life, so the Life total has a formula to show
			ok("config_set", { modifiers = { { action = "add", text = "10% increased maximum Life" } } })
			local tab = build.calcsTab
			local before = calcsSnapshot()
			local pinned = #(tab.controls.breakdown.sectionList or { })
			-- The Life total: its formula's lines
			local total = ok("calcs_breakdown", { stat = "Life" })
			assert.are.same(before, calcsSnapshot())
			assert.are.equals(pinned, #(tab.controls.breakdown.sectionList or { }))
			assert.are.equals("Total", total.cell.row)
			assert.are.equals("lines", total.breakdown[1].type)
			assert.is_truthy(total.breakdown[1].lines[#total.breakdown[1].lines]:find(total.cell.value, 1, true))
			-- Its base: the modifiers, with their source
			local result = ok("calcs_breakdown", { stat = "Life Total Base" })
			assert.are.equals("Total Base", result.cell.row)
			local row, section = rowWith(result.breakdown, "Onslaught Glance")
			assert.is_truthy(row, "no row for the helmet")
			assert.is_true(contains(section.columns, "Source Name"))
			assert.is_true(contains(row, "37"))
			-- By id, the same cell
			assert.are.equals(result.cell.id, ok("calcs_breakdown", { stat = result.cell.id }).cell.id)
		end)

		it("breaks a cell down into its lines, then its modifiers, as hovering it shows them", function()
			local result = ok("calcs_breakdown", { stat = "Lightning Resist" })
			assert.are.equals("Resist", result.cell.section)
			assert.are.equals("lines", result.breakdown[1].type)
			local row = rowWith(result.breakdown, "Onslaught Glance")
			assert.is_truthy(row, "no row for the helmet's resistance")
			assert.are.equals("+23 base", row[1])
			-- A subsection's title, by its name; an output name means the row that shows it
			assert.are.equals("Resist/1/title", ok("calcs_breakdown", { stat = "resists" }).cell.id)
			assert.are.equals("Total", ok("calcs_breakdown", { stat = "energy shield" }).cell.row)
		end)

		it("leaves the order of a slots table pinned in the tab as it is", function()
			local tab = build.calcsTab
			local armours
			for _, section in ipairs(tab.sectionList) do
				if section.id == "EnergyShield" then
					for _, rowData in ipairs(section.subSection[1].data) do
						if rowData.label == "Total" then
							armours = rowData[1]
						end
					end
				end
			end
			equip(BELT, "Belt")
			equip("Rarity: NORMAL\nVile Robe", "Body Armour")
			tab:SetDisplayStat(armours, true)
			local slots = tab.calcsEnv.player.breakdown.EnergyShield.slots
			assert.is_true(#slots > 1)
			-- An order and labels the breakdown pane would not leave: the smallest base first, marked rows
			table.sort(slots, function(a, b)
				return a.base < b.base
			end)
			local order = { }
			for i, row in ipairs(slots) do
				row.sourceLabel = "pinned " .. i
				order[i] = { row, row.sourceLabel }
			end
			ok("calcs_breakdown", { stat = "EnergyShield" })
			for i, row in ipairs(slots) do
				assert.are.equals(order[i][1], row)
				assert.are.equals(order[i][2], row.sourceLabel)
			end
		end)

		it("breaks a total down by the items it comes from", function()
			local message = fails("calcs_breakdown", { stat = "Base from Armours" })
			assert.is_truthy(message:find("EnergyShield/1/1/1", 1, true), message)
			local result = ok("calcs_breakdown", { stat = "Base from Armours", section = "energy shield" })
			local row, section = rowWith(result.breakdown, "Onslaught Glance")
			assert.is_truthy(row, "no row for the helmet")
			assert.are.same({ "Value", "Source", "Name" }, section.columns)
			assert.are.equals("Helmet", row[2])
		end)

		it("says when the tab hides a cell for the skill or shows no breakdown for it", function()
			local hidden
			for _, cell in ipairs(ok("calcs_breakdown", { includeHidden = true, section = "Bleed", limit = 200 }).cells) do
				if cell.shown == false and cell.row then
					hidden = cell
					break
				end
			end
			assert.is_truthy(hidden, "no hidden cell")
			local result = ok("calcs_breakdown", { stat = hidden.id })
			assert.are.same({ }, result.breakdown)
			assert.is_truthy(result.note:find("does not show this cell", 1, true), result.note)
			result = ok("calcs_breakdown", { stat = "Life/1/title" })
			assert.is_truthy(result.note:find("no breakdown", 1, true), result.note)
		end)

		it("refuses a name several cells or none answer to, with their ids", function()
			-- A row label several sections share
			local byRow, shared = { }, nil
			for _, cell in ipairs(ok("calcs_breakdown", { limit = 200 }).cells) do
				if cell.row and not cell.column then
					if byRow[cell.row] and byRow[cell.row] ~= cell.section then
						shared = cell.row
						break
					end
					byRow[cell.row] = cell.section
				end
			end
			assert.is_truthy(shared, "no shared row label")
			local message = fails("calcs_breakdown", { stat = shared })
			assert.is_truthy(message:find("is several Calcs tab cells", 1, true), message)
			message = fails("calcs_breakdown", { stat = "Nothing Like This" })
			assert.is_truthy(message:find("No Calcs tab cell is 'Nothing Like This'", 1, true), message)
			message = fails("calcs_breakdown", { stat = "Life", limit = 10 })
			assert.is_truthy(message:find("'limit' is for listing cells", 1, true), message)
		end)

		it("cuts a long table, saying how many rows were left out", function()
			local lines = { }
			for i = 1, 120 do
				lines[i] = "+1 to maximum Life"
			end
			build.configTab.configSets[build.configTab.activeConfigSetId].customModsList[1] = { title = "Many", text = table.concat(lines, "\n"), enabled = true }
			build.configTab:BuildModList()
			frame()
			local result = ok("calcs_breakdown", { stat = "Life Total Base" })
			local _, section = rowWith(result.breakdown, "Custom")
			assert.is_truthy(section, "no row for the custom modifiers")
			assert.are.equals(100, #section.rows)
			assert.is_true(section.rowsLeftOut >= 20)
		end)

		it("breaks the minion's stats down", function()
			build.skillsTab:PasteSocketGroup("Raise Zombie 20/0  1")
			frame()
			local result = ok("calcs_breakdown", { group = 2, minion = true, stat = "Life Total Base" })
			assert.are.equals("minion", result.view.actor)
			-- The minion's own modifiers: a table, without the player's helmet
			assert.are.equals("table", result.breakdown[1].type)
			assert.is_true(#result.breakdown[1].rows > 0)
			assert.is_nil(rowWith(result.breakdown, "Onslaught Glance"))
			-- The minion's Life total has no breakdown in the tab
			result = ok("calcs_breakdown", { group = 2, minion = true, stat = "Life" })
			assert.are.same({ }, result.breakdown)
			assert.is_truthy(result.note:find("no breakdown", 1, true), result.note)
		end)

		it("refuses a skill group, skill or minion the tab does not offer, with the choices", function()
			local message = fails("calcs_breakdown", { group = 5 })
			assert.is_truthy(message:find("group: No skill group is '5'", 1, true), message)
			assert.is_truthy(message:find("Fireball", 1, true), message)
			message = fails("calcs_breakdown", { activeSkill = "Frostbolt" })
			assert.is_truthy(message:find("activeSkill: No active skill is 'Frostbolt'", 1, true), message)
			message = fails("calcs_breakdown", { minion = true })
			assert.is_truthy(message:find("no minion", 1, true), message)
		end)
	end)
end)

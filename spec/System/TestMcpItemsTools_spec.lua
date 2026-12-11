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

-- A unique from Path of Building's database, by name.
local function uniqueText(name)
	for _, list in pairs(data.uniques) do
		for _, raw in ipairs(list) do
			if raw:sub(1, #name + 1) == name .. "\n" then
				return raw
			end
		end
	end
end

-- The longest unique in Path of Building's database, with every variant: Megalomaniac while its
-- tree lists the notables it can allocate (0.5 does, 1.0's first export does not).
local function longestUnique()
	local longest = ""
	for _, list in pairs(data.uniques) do
		for _, raw in ipairs(list) do
			if #raw > #longest then
				longest = raw
			end
		end
	end
	return longest
end

-- Clear the unsaved flags, as saving the build does.
local function markSaved()
	build.modFlag = false
	build.itemsTab.modFlag = false
end

local function slotNames(list)
	local names = { }
	for _, entry in ipairs(list) do
		table.insert(names, type(entry) == "table" and entry.slot or entry)
	end
	return names
end

local function find(list, slotName)
	for _, entry in ipairs(list) do
		if entry.slot == slotName then
			return entry
		end
	end
end

local function contains(list, value)
	for _, entry in ipairs(list) do
		if entry == value then
			return true
		end
	end
	return false
end

describe("MCP items tools", function()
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
		assert.is_true(registry:Load("Items", function(T)
			LoadModule("Modules/McpTools/Items", T)
		end))
	end)

	after_each(function()
		build.abortSave = true
		while main.popups[1] do
			main:ClosePopup()
		end
	end)

	describe("items_get", function()
		it("lists the empty slots the window shows for a new build, with its item set and weapon set", function()
			local result = ok("items_get")
			assert.are.equals(0, #result.equipped)
			assert.are.same({ id = 1, title = "Default" }, result.itemSet)
			assert.are.same({ { id = 1, title = "Default", active = true } }, result.itemSets)
			assert.are.equals(1, result.weaponSet)
			local empty = result.emptySlots
			for _, name in ipairs({ "Weapon 1", "Weapon 2", "Helmet", "Body Armour", "Gloves", "Boots", "Amulet", "Ring 1", "Ring 2", "Belt",
				"Charm 1", "Charm 2", "Charm 3", "Flask 1", "Flask 2", "Arm 1", "Arm 2", "Leg 1", "Leg 2" }) do
				assert.is_true(contains(empty, name), name)
			end
			-- Hidden in the window: the third ring without the extra ring slot, the second weapon set, item jewel sockets
			assert.is_false(contains(empty, "Ring 3"))
			assert.is_false(contains(empty, "Weapon 1 Swap"))
			assert.is_false(contains(empty, "Helmet Jewel Socket 1"))
			assert.are.equals(0, #result.otherItems)
		end)

		it("describes each equipped item as its tooltip shows it: sockets, runes and mod lines", function()
			local helmet = equip(HELMET, "Helmet")
			local result = ok("items_get")
			assert.are.equals(1, #result.equipped)
			local described = result.equipped[1]
			assert.are.same({
				slot = "Helmet",
				id = helmet.id,
				name = "Onslaught Glance, Ancestral Tiara",
				rarity = "RARE",
				base = "Ancestral Tiara",
				quality = 20,
				runeSockets = 1,
				runes = { "Idol of Eeshta" },
				runeMods = { "15% increased Cost Efficiency", "Bonded: Meta Skills have 15% increased Reservation Efficiency" },
				explicitMods = { "+61 to maximum Energy Shield", "71% increased Energy Shield", "+37 to maximum Life", "+32 to maximum Mana",
					"32% increased Critical Hit Chance", "+35 to Intelligence", "+23% to Lightning Resistance" },
			}, described)
			assert.is_false(contains(result.emptySlots, "Helmet"))
		end)

		it("lists both weapon sets' items, marking those of the set the window does not show", function()
			local bow = equip("New Item\nCrude Bow", "Weapon 1")
			local staff = equip("New Item\nRazor Quarterstaff", "Weapon 1 Swap")
			local result = ok("items_get")
			assert.are.equals(1, result.weaponSet)
			assert.are.equals(bow.id, find(result.equipped, "Weapon 1").id)
			assert.is_nil(find(result.equipped, "Weapon 1").otherWeaponSet)
			local swap = find(result.equipped, "Weapon 1 Swap")
			assert.are.equals(staff.id, swap.id)
			assert.are.equals("Weapon 1", swap.label)
			assert.is_true(swap.otherWeaponSet)
			-- Empty slots of the set shown; the other set's apart
			assert.is_false(contains(result.emptySlots, "Weapon 2 Swap"))
			assert.are.same({ "Weapon 2 Swap" }, result.otherWeaponSetEmptySlots)

			build.itemsTab.controls.weaponSwap2.onClick()
			result = ok("items_get")
			assert.are.equals(2, result.weaponSet)
			assert.is_true(find(result.equipped, "Weapon 1").otherWeaponSet)
			assert.is_nil(find(result.equipped, "Weapon 1 Swap").otherWeaponSet)
			assert.is_true(contains(result.emptySlots, "Weapon 2 Swap"))
			assert.is_false(contains(result.emptySlots, "Weapon 2"))
			assert.are.same({ "Weapon 2" }, result.otherWeaponSetEmptySlots)
		end)

		it("shows the third ring slot only with the extra ring slot, and says when its ring does nothing", function()
			equip("New Item\nIron Ring", "Ring 3")
			local ring = find(ok("items_get").equipped, "Ring 3")
			assert.is_true(ring.hidden)
			equip("New Item\nCrimson Amulet\nImplicits: 0\n+1 Ring Slot", "Amulet")
			ring = find(ok("items_get").equipped, "Ring 3")
			assert.is_nil(ring.hidden)
			build.itemsTab.slots["Ring 3"]:SetSelItemId(0)
			frame()
			assert.is_true(contains(ok("items_get").emptySlots, "Ring 3"))
		end)

		it("shows an item's jewel sockets, and jewels in allocated passive tree sockets", function()
			equip("New Item\nIron Ring\nSockets: J J", "Ring 1")
			local result = ok("items_get")
			assert.are.equals(2, find(result.equipped, "Ring 1").jewelSockets)
			assert.is_true(contains(result.emptySlots, "Ring 1 Jewel Socket 1"))
			assert.is_true(contains(result.emptySlots, "Ring 1 Jewel Socket 2"))
			assert.is_false(contains(result.emptySlots, "Ring 1 Jewel Socket 3"))
			-- Item sockets take only jewels that are not unique (an item without a rarity line is unique)
			local emerald = equip("Rarity: NORMAL\nEmerald", "Ring 1 Jewel Socket 2")
			assert.are.equals(emerald.id, find(ok("items_get").equipped, "Ring 1 Jewel Socket 2").id)
			assert.are.equals("Jewel #2", find(ok("items_get").equipped, "Ring 1 Jewel Socket 2").label)

			assert.is_false(contains(ok("items_get").emptySlots, "Jewel 60735"))
			build.spec:AllocNode(build.spec.nodes[60735])
			frame()
			assert.is_true(contains(ok("items_get").emptySlots, "Jewel 60735"))
			local ruby = equip("New Item\nRuby", "Jewel 60735")
			local socket = find(ok("items_get").equipped, "Jewel 60735")
			assert.are.equals(ruby.id, socket.id)
			assert.is_truthy(socket.label:match("^Socket #%d+$"), socket.label)
			assert.is_nil(socket.hidden)

			-- A jewel stays in a socket the window hides: the passive taken back, the ring swapped for one with fewer sockets
			build.spec:DeallocNode(build.spec.nodes[60735])
			frame()
			equip("New Item\nIron Ring\nSockets: J", "Ring 1")
			result = ok("items_get")
			socket = find(result.equipped, "Jewel 60735")
			assert.are.equals(ruby.id, socket.id)
			assert.is_true(socket.hidden)
			local itemSocket = find(result.equipped, "Ring 1 Jewel Socket 2")
			assert.are.equals(emerald.id, itemSocket.id)
			assert.is_true(itemSocket.hidden)
			assert.is_true(contains(result.emptySlots, "Ring 1 Jewel Socket 1"))
			for _, other in ipairs(result.otherItems) do
				assert.is_true(other.id ~= ruby.id and other.id ~= emerald.id)
			end
		end)

		it("marks the mod lines Path of Building leaves out, and gives a flask's or charm's effect", function()
			local helmet = new("Item"):Item("Rarity: RARE\nTest Crown\nAncestral Tiara\nImplicits: 0\n{disabled}+37 to maximum Life\nSome mod no one parses\n+32 to maximum Mana")
			build.itemsTab:AddItem(helmet, true)
			local described = ok("items_get").otherItems[1]
			assert.are.same({ "+37 to maximum Life (disabled)", "Some mod no one parses (not supported by Path of Building)", "+32 to maximum Mana" },
				described.explicitMods)
			equip("New Item\nSilver Charm", "Charm 1")
			assert.are.same({ "Your speed is unaffected by Slows" }, find(ok("items_get").equipped, "Charm 1").effectMods)
		end)

		it("says whether each flask and charm is on, and which charms the belt has no room for", function()
			equip("New Item\nLesser Life Flask", "Flask 1")
			equip("New Item\nSilver Charm", "Charm 1")
			equip("New Item\nSilver Charm", "Charm 2")
			build.itemsTab.slots["Flask 1"].controls.activate.changeFunc(true)
			build.itemsTab.slots["Charm 1"].controls.activate.changeFunc(true)
			build.itemsTab.slots["Charm 2"].controls.activate.changeFunc(true)
			frame()
			local result = ok("items_get")
			assert.is_true(find(result.equipped, "Flask 1").active)
			assert.are.equals(0, result.charmLimit)
			assert.is_true(find(result.equipped, "Charm 1").charmNotCounted)
			assert.is_true(find(result.equipped, "Charm 2").charmNotCounted)

			equip(BELT, "Belt")
			result = ok("items_get")
			assert.are.equals(1, result.charmLimit)
			assert.is_nil(find(result.equipped, "Charm 1").charmNotCounted)
			assert.is_true(find(result.equipped, "Charm 2").charmNotCounted)
			build.itemsTab.slots["Charm 1"].controls.activate.changeFunc(false)
			frame()
			result = ok("items_get")
			assert.is_false(find(result.equipped, "Charm 1").active)
			assert.is_nil(find(result.equipped, "Charm 1").charmNotCounted)
			assert.is_nil(find(result.equipped, "Charm 2").charmNotCounted)
		end)

		it("lists the character's rune slots only when the build can tattoo runes, with the rune in each", function()
			assert.is_nil(ok("items_get").characterRunes)
			equip("New Item\nCrimson Amulet\nImplicits: 0\nCan tattoo Runes onto your body, gaining", "Amulet")
			local runes = ok("items_get").characterRunes
			assert.are.same({ "Helmet Rune #1", "Body Armour Rune #1", "Body Armour Rune #2", "Gloves Rune #1", "Boots Rune #1" }, slotNames(runes))
			assert.are.equals("None", runes[1].rune)
			local helmetRunes = build.itemsTab.runeSlots["Helmet Rune #1"]
			helmetRunes:SetSel(2)
			frame()
			assert.are.equals(helmetRunes.list[2].name, ok("items_get").characterRunes[1].rune)
		end)

		it("lists every item set and reads the active one", function()
			equip(HELMET, "Helmet")
			build.itemsTab:NewItemSet(nil, "Swap gear")
			local setId = build.itemsTab.itemSetOrderList[2]
			build.itemsTab:SetActiveItemSet(setId)
			frame()
			local result = ok("items_get")
			assert.are.same({ id = setId, title = "Swap gear" }, result.itemSet)
			assert.are.same({ { id = 1, title = "Default", active = false }, { id = setId, title = "Swap gear", active = true } }, result.itemSets)
			assert.are.equals(0, #result.equipped)
		end)

		it("pages the build's other items, saying where else each is used", function()
			local helmet = equip(HELMET, "Helmet")
			build.itemsTab:NewItemSet(nil, "Swap gear")
			build.itemsTab:SetActiveItemSet(build.itemsTab.itemSetOrderList[2])
			local spare = equip("New Item\nIron Ring")
			for _ = 1, 3 do
				equip("New Item\nEmerald")
			end
			local result = ok("items_get", { limit = 2 })
			assert.are.same({ total = 5, offset = 0, returned = 2, next_offset = 2 }, result.otherItemsPage)
			assert.are.equals(helmet.id, result.otherItems[1].id)
			assert.are.same({ "Helmet in item set 'Default'" }, result.otherItems[1].usedIn)
			assert.are.equals(spare.id, result.otherItems[2].id)
			assert.is_nil(result.otherItems[2].usedIn)
			result = ok("items_get", { limit = 2, offset = 4 })
			assert.are.same({ total = 5, offset = 4, returned = 1 }, result.otherItemsPage)
		end)

		it("gives one item's text as copying it from the item list does, by id or name", function()
			local helmet = equip(HELMET, "Helmet")
			local text = ok("items_get", { text = helmet.id }).text
			assert.are.equals(helmet.id, text.id)
			assert.are.equals(helmet:BuildRaw(), text.text)
			assert.are.equals(helmet.id, ok("items_get", { text = "onslaught glance, ancestral tiara" }).text.id)
			local message = fails("items_get", { text = "Nothing" })
			assert.is_truthy(message:find("Onslaught Glance", 1, true), message)
			-- The longest text: a unique with every variant, which items_set takes back
			local raw = longestUnique()
			local jewel = equip(raw)
			local long = ok("items_get", { text = jewel.id }).text.text
			assert.are.equals(jewel:BuildRaw(), long)
			assert.is_true(#long > 10000)
			local name, base = raw:match("^([^\n]+)\n([^\n]+)")
			assert.are.equals(name .. ", " .. base, ok("items_set", { changes = { { action = "add", text = long } } }).changes[1].name)
		end)

		it("shows the note of a slot", function()
			equip(HELMET, "Helmet")
			local slot = build.itemsTab.slots["Helmet"]
			slot.note = "Swap for a resistance helmet"
			build.itemsTab:PopulateSlots()
			assert.are.equals("Swap for a resistance helmet", find(ok("items_get").equipped, "Helmet").note)
		end)
	end)

	describe("items_set", function()
		local function change(...)
			return { changes = { ... } }
		end

		it("adds an item from its text without equipping it, and Ctrl+Z takes it back", function()
			markSaved()
			-- As loading a build does
			build.itemsTab:ResetUndo()
			local result = ok("items_set", change({ action = "add", text = HELMET }))
			local added = result.changes[1]
			assert.are.equals("Onslaught Glance, Ancestral Tiara", added.name)
			assert.is_nil(added.slot)
			assert.are.equals(0, #result.equipped)
			assert.are.equals(added.id, result.otherItems[1].id)
			assert.is_true(build.modFlag)
			build.itemsTab:Undo()
			assert.is_nil(build.itemsTab.items[added.id])
		end)

		it("equips new text into a slot, saying what it replaced, and into the first empty slot that fits", function()
			local old = equip("New Item\nIron Ring", "Ring 1")
			local result = ok("items_set", change(
				{ action = "equip", text = "New Item\nIron Ring", slot = "Ring 1" },
				{ action = "equip", text = "New Item\nIron Ring" }))
			assert.are.equals("Ring 1", result.changes[1].slot)
			assert.are.same({ id = old.id, name = old.name }, result.changes[1].replaced)
			assert.are.equals("Ring 2", result.changes[2].slot)
			assert.are.equals(result.changes[1].id, find(result.equipped, "Ring 1").id)
			assert.are.equals(result.changes[2].id, find(result.equipped, "Ring 2").id)
			-- The replaced ring stays in the build
			assert.are.equals(old.id, result.otherItems[1].id)
		end)

		it("equips a build item by id or name, saying when it is in another slot too", function()
			local ring = equip("New Item\nIron Ring", "Ring 1")
			local result = ok("items_set", change({ action = "equip", item = ring.id, slot = "Ring 2" }))
			assert.are.equals(ring.id, find(result.equipped, "Ring 2").id)
			assert.are.same({ "Ring 1" }, result.changes[1].alsoIn)
			local helmet = equip(HELMET)
			result = ok("items_set", change({ action = "equip", item = "onslaught glance, ancestral tiara" }))
			assert.are.equals("Helmet", result.changes[1].slot)
			assert.are.equals(helmet.id, find(result.equipped, "Helmet").id)
		end)

		it("equips a charm without a slot into the first charm slot", function()
			local result = ok("items_set", change({ action = "equip", text = "New Item\nSilver Charm" }))
			assert.are.equals("Charm 1", result.changes[1].slot)
		end)

		it("refuses a slot that does not take the item, or that the window hides, naming where it goes", function()
			local message = fails("items_set", change({ action = "equip", text = "New Item\nIron Ring", slot = "Helmet" }))
			assert.is_truthy(message:find("does not go in Helmet", 1, true), message)
			assert.is_truthy(message:find("Ring 1, Ring 2", 1, true), message)
			message = fails("items_set", change({ action = "equip", text = "New Item\nIron Ring", slot = "Ring 3" }))
			assert.is_truthy(message:find("extra ring slot", 1, true), message)
			assert.is_truthy(message:find("second call", 1, true), message)
			message = fails("items_set", change({ action = "equip", text = "New Item\nRazor Quarterstaff", slot = "Weapon 1 Swap" }))
			assert.is_truthy(message:find("weapon set 2", 1, true), message)
			message = fails("items_set", change({ action = "equip", text = "Rarity: NORMAL\nEmerald", slot = "Jewel 60735" }))
			assert.is_truthy(message:find("not allocated", 1, true), message)
			message = fails("items_set", change({ action = "equip", text = "New Item\nNo Such Base" }))
			assert.is_truthy(message:find("base type", 1, true), message)
			message = fails("items_set", change({ action = "equip", text = "New Item\nIron Ring", slot = "Nowhere" }))
			assert.is_truthy(message:find("Ring 2", 1, true), message)
		end)

		it("checks each change against the ones before it, and one wrong change leaves the build as it was", function()
			local staff = equip("New Item\nRazor Quarterstaff", "Weapon 1")
			-- An item's jewel sockets follow the item planned before them
			local result = ok("items_set", change(
				{ action = "equip", text = "New Item\nIron Ring\nSockets: J", slot = "Ring 1" },
				{ action = "equip", text = "Rarity: NORMAL\nEmerald", slot = "Ring 1 Jewel Socket 1" }))
			assert.are.equals(result.changes[2].id, find(result.equipped, "Ring 1 Jewel Socket 1").id)
			markSaved()
			local before = McpProtocol.Encode(ok("items_get"))
			local message = fails("items_set", change(
				{ action = "equip", text = "New Item\nIron Ring", slot = "Ring 1" },
				{ action = "unequip", slot = "Weapon 1" },
				{ action = "equip", text = "New Item\nIron Ring", slot = "Amulet" }))
			assert.is_truthy(message:find("changes[2]", 1, true), message)
			assert.are.equals(before, McpProtocol.Encode(ok("items_get")))
			assert.is_false(build.modFlag)
			assert.are.equals(staff.id, build.itemsTab.slots["Weapon 1"].selItemId)
		end)

		it("unequips a slot, keeping the item in the build", function()
			local ring = equip("New Item\nIron Ring", "Ring 1")
			local result = ok("items_set", change({ action = "unequip", slot = "Ring 1" }))
			assert.are.same({ action = "unequip", slot = "Ring 1", id = ring.id, name = ring.name }, result.changes[1])
			assert.is_true(contains(result.emptySlots, "Ring 1"))
			assert.are.equals(ring.id, result.otherItems[1].id)
		end)

		it("copies the anoint and runes of the item in the slot as pasting does, says so, and can keep the text's own", function()
			equip(HELMET, "Helmet")
			local plain = "Rarity: RARE\nGrim Visage\nAncestral Tiara\nSockets: S\nImplicits: 0\n+20 to maximum Life"
			local result = ok("items_set", change({ action = "equip", text = plain, slot = "Helmet" }))
			assert.are.same({ runes = { "Idol of Eeshta" } }, result.changes[1].copied)
			assert.are.same({ "Idol of Eeshta" }, find(result.equipped, "Helmet").runes)
			result = ok("items_set", change({ action = "equip", text = plain, slot = "Helmet", copyAugments = false }))
			assert.is_nil(result.changes[1].copied)
			assert.is_nil(find(result.equipped, "Helmet").runes)
			equip("Rarity: RARE\nTest Pendant\nCrimson Amulet\nImplicits: 1\n{enchant}+5 to Strength\n+10 to maximum Life", "Amulet")
			-- Without a slot, from the one Path of Building picks by the item's type, as Ctrl+V does
			result = ok("items_set", change({ action = "add", text = "Rarity: RARE\nOther Pendant\nCrimson Amulet\nImplicits: 0\n+20 to maximum Life" }))
			assert.are.same({ anoint = { "+5 to Strength" } }, result.changes[1].copied)
			local added = result.otherItems[#result.otherItems]
			assert.are.equals(result.changes[1].id, added.id)
			assert.are.same({ "+5 to Strength" }, added.enchantMods)
		end)

		it("says which requirements the build does not meet, and what Path of Building took out on its own", function()
			equip("New Item\nTwig Focus", "Weapon 2")
			local result = ok("items_set", change({ action = "equip", text = "New Item\nRazor Quarterstaff\nLevelReq: 90", slot = "Weapon 1" }))
			assert.is_truthy(result.changes[1].unmetRequirements[1]:find("Level 90", 1, true), result.changes[1].unmetRequirements[1])
			assert.is_truthy(result.notes[1]:find("out of Weapon 2", 1, true), result.notes[1])
			assert.is_nil(find(result.equipped, "Weapon 2"))
		end)

		it("deletes an item from the build as the item list's Delete does, saying where it was used", function()
			local ring = equip("New Item\nIron Ring", "Ring 1")
			build.itemsTab:CopyItemSet(1, "Spare")
			build.spec:AllocNode(build.spec.nodes[60735])
			frame()
			local ruby = equip("New Item\nRuby", "Jewel 60735")
			local spare = build.treeTab:CopyTree(1, "Spare tree")
			local result = ok("items_set", change({ action = "delete", item = ring.id }, { action = "delete", item = ruby.id }))
			assert.is_nil(build.itemsTab.items[ring.id])
			assert.is_nil(build.itemsTab.items[ruby.id])
			assert.are.same({ "Ring 1", "Ring 1 in item set 'Spare'" }, result.changes[1].wasIn)
			assert.are.same({ "Jewel 60735", "socket 60735 of passive tree 'Spare tree'" }, result.changes[2].wasIn)
			-- The window takes back the socket the jewel was in in the other passive tree, not in the active one
			assert.are.equals("Path of Building took back socket 60735 of passive tree 'Spare tree', which held the jewel, as deleting it in the window does.",
				result.changes[2].note)
			assert.is_nil(spare.allocNodes[60735])
			assert.is_truthy(build.spec.allocNodes[60735])
			assert.is_true(contains(result.emptySlots, "Jewel 60735"))
			assert.is_nil(main.popups[1])
			assert.is_truthy(fails("items_set", change({ action = "delete", item = ring.id })):find("There are no items", 1, true))
		end)

		it("turns flasks and charms on and off with their check box", function()
			equip("New Item\nLesser Life Flask", "Flask 1")
			equip("New Item\nSilver Charm", "Charm 1")
			local result = ok("items_set", change({ action = "activate", slot = "Flask 1", active = true }, { action = "activate", slot = "Charm 1", active = true }))
			assert.is_true(find(result.equipped, "Flask 1").active)
			assert.is_true(find(result.equipped, "Charm 1").active)
			assert.is_true(build.itemsTab.slots["Flask 1"].controls.activate.state)
			result = ok("items_set", change({ action = "activate", slot = "Flask 1", active = false }))
			assert.is_false(find(result.equipped, "Flask 1").active)
			assert.is_truthy(fails("items_set", change({ action = "activate", slot = "Flask 2", active = true })):find("no item", 1, true))
			assert.is_truthy(fails("items_set", change({ action = "activate", slot = "Helmet", active = true })):find("flask or charm", 1, true))
		end)

		it("chooses a rune in the character's rune slots, among those the slot's list offers", function()
			local tattoo = "New Item\nCrimson Amulet\nImplicits: 0\nCan tattoo Runes onto your body, gaining"
			assert.is_truthy(fails("items_set", change({ action = "character_rune", slot = "Helmet Rune #1", rune = "None" })):find("tattoo", 1, true))
			equip(tattoo, "Amulet")
			local control = build.itemsTab.runeSlots["Helmet Rune #1"]
			local rune = control.list[2].name
			local result = ok("items_set", change({ action = "character_rune", slot = "helmet rune #1", rune = rune:lower() }))
			assert.are.equals(rune, result.characterRunes[1].rune)
			assert.are.equals(rune, build.itemsTab.activeItemSet["Helmet Rune #1"].runeName)
			local message = fails("items_set", change({ action = "character_rune", slot = "Helmet Rune #1", rune = "Rune of Nothing" }))
			assert.is_truthy(message:find("Rune of Nothing", 1, true), message)
		end)

		it("leaves the item open in the editor as it was", function()
			local open = new("Item"):Item(HELMET)
			build.itemsTab:SetDisplayItem(open)
			ok("items_set", change({ action = "equip", text = "New Item\nIron Ring" }, { action = "add", text = BELT }))
			assert.are.equals(open, build.itemsTab.displayItem)
		end)

		it("uses an item an earlier change in the call adds", function()
			local result = ok("items_set", change(
				{ action = "add", text = "New Item\nLesser Life Flask" },
				{ action = "equip", item = "New Item, Lesser Life Flask", slot = "Flask 1" },
				{ action = "activate", slot = "Flask 1", active = true },
				{ action = "add", text = "New Item\nIron Ring" },
				{ action = "delete", item = "New Item, Iron Ring" }))
			assert.are.equals(result.changes[1].id, find(result.equipped, "Flask 1").id)
			assert.is_true(find(result.equipped, "Flask 1").active)
			assert.are.equals(0, #result.otherItems)
		end)

		it("leaves Ring 3 and the character's rune slots to a second call when an earlier change in the call changes the items", function()
			local amulet = "New Item\nCrimson Amulet\nImplicits: 0\n+1 Ring Slot\nCan tattoo Runes onto your body, gaining"
			equip(amulet, "Amulet")
			assert.is_truthy(find(ok("items_set", change({ action = "equip", text = "New Item\nIron Ring", slot = "Ring 3" })).equipped, "Ring 3"))
			local message = fails("items_set", change({ action = "unequip", slot = "Amulet" }, { action = "equip", text = "New Item\nIron Ring", slot = "Ring 3" }))
			assert.is_truthy(message:find("second call", 1, true), message)
			message = fails("items_set", change({ action = "unequip", slot = "Amulet" }, { action = "character_rune", slot = "Helmet Rune #1", rune = "None" }))
			assert.is_truthy(message:find("second call", 1, true), message)
			-- Without a slot, the first empty one that fits leaves Ring 3 out too
			equip("New Item\nIron Ring", "Ring 1")
			equip("New Item\nIron Ring", "Ring 2")
			message = fails("items_set", change({ action = "unequip", slot = "Ring 3" }, { action = "equip", text = "New Item\nIron Ring" }))
			assert.is_truthy(message:find("no empty slot", 1, true), message)
		end)

		it("leaves the build saved when nothing changes", function()
			local ring = equip("New Item\nIron Ring", "Ring 1")
			markSaved()
			ok("items_set", change({ action = "equip", item = ring.id, slot = "Ring 1" }, { action = "unequip", slot = "Ring 2" }))
			assert.is_false(build.modFlag)
		end)
	end)

	describe("items_set edit", function()
		local function change(...)
			return { changes = { ... } }
		end

		it("puts runes and soul cores in an item's sockets with the editor's controls, adding sockets, and Ctrl+Z takes it back", function()
			local helmet = equip(HELMET, "Helmet")
			build.itemsTab:ResetUndo()
			local result = ok("items_set", change({ action = "edit", item = helmet.id, runeSockets = 2, runes = { "Iron Rune", "Soul Core of Tacati" } }))
			assert.are.same({ action = "edit", id = helmet.id, name = helmet.name, usedIn = { "Helmet" } }, result.changes[1])
			local described = find(result.equipped, "Helmet")
			assert.are.equals(2, described.runeSockets)
			assert.are.same({ "Iron Rune", "Soul Core of Tacati" }, described.runes)
			build.itemsTab:Undo()
			assert.are.same({ "Idol of Eeshta" }, find(ok("items_get").equipped, "Helmet").runes)
		end)

		it("refuses a rune the item's sockets do not take, and what the editor does not offer for the item", function()
			local helmet = equip(HELMET, "Helmet")
			local message = fails("items_set", change({ action = "edit", item = helmet.id, runes = { "Topotante's Soul Core of Dampening" } }))
			assert.is_truthy(message:find("Soul Core of Tacati", 1, true), message)
			message = fails("items_set", change({ action = "edit", item = helmet.id, runes = { "None", "Iron Rune" } }))
			assert.is_truthy(message:find("1 rune socket", 1, true), message)
			local ring = equip("New Item\nIron Ring", "Ring 1")
			message = fails("items_set", change({ action = "edit", item = ring.id, variants = { { dropdown = 1, choice = "Current" } } }))
			assert.is_truthy(message:find("no variant", 1, true), message)
			assert.are.same({ "Idol of Eeshta" }, find(ok("items_get").equipped, "Helmet").runes)
		end)

		it("changes jewel sockets and quality, checking the changes after them against the edited item", function()
			local helmet = equip(HELMET, "Helmet")
			local result = ok("items_set", change(
				{ action = "edit", item = helmet.id, jewelSockets = 1, quality = 10 },
				{ action = "equip", text = "Rarity: NORMAL\nEmerald", slot = "Helmet Jewel Socket 1" }))
			local described = find(result.equipped, "Helmet")
			assert.are.equals(1, described.jewelSockets)
			assert.are.equals(10, described.quality)
			assert.are.equals(result.changes[2].id, find(result.equipped, "Helmet Jewel Socket 1").id)
		end)

		it("lists a unique's variant dropdowns, and chooses in them as the editor does", function()
			local anvil = equip(uniqueText("The Anvil"), "Amulet")
			local variants = ok("items_get", { variants = anvil.id }).variants
			assert.are.equals(anvil.id, variants.id)
			assert.are.same({ dropdown = 1, kind = "variant", choice = "Current", choices = { "Pre 0.2.0", "Pre 0.4.0", "Current" } }, variants.dropdowns[1])
			ok("items_set", change({ action = "edit", item = anvil.id, variants = { { dropdown = 1, choice = "pre 0.2.0" } } }))
			assert.are.equals("Pre 0.2.0", ok("items_get", { variants = anvil.id }).variants.dropdowns[1].choice)
			assert.is_truthy(contains(find(ok("items_get").equipped, "Amulet").explicitMods, "20% increased Block chance"))
			local message = fails("items_set", change({ action = "edit", item = anvil.id, variants = { { dropdown = 1, choice = "Future" } } }))
			assert.is_truthy(message:find("Pre 0.4.0", 1, true), message)
		end)

		it("chooses in the dropdowns of a unique with variant groups", function()
			local splendour = equip(uniqueText("Atziri's Splendour"), "Body Armour")
			local dropdowns = ok("items_get", { variants = splendour.id }).variants.dropdowns
			assert.is_true(#dropdowns >= 2)
			assert.is_true(contains(dropdowns[1].choices, "Gloves"))
			ok("items_set", change({ action = "edit", item = splendour.id, variants = { { dropdown = 1, choice = "Gloves" } } }))
			assert.are.equals("Gloves", ok("items_get", { variants = splendour.id }).variants.dropdowns[1].choice)
			assert.is_truthy(contains(find(ok("items_get").equipped, "Body Armour").explicitMods, "This item gains bonuses from Socketed Soul Cores as though it was also Gloves"))
		end)

		it("sets a catalyst and its quality where the editor offers one", function()
			local anvil = equip(uniqueText("The Anvil"), "Amulet")
			ok("items_set", change({ action = "edit", item = anvil.id, catalyst = "Flesh (Life)", catalystQuality = 10 }))
			assert.are.equals(1, build.itemsTab.items[anvil.id].catalyst)
			assert.are.equals(10, build.itemsTab.items[anvil.id].catalystQuality)
			local helmet = equip(HELMET, "Helmet")
			assert.is_truthy(fails("items_set", change({ action = "edit", item = helmet.id, catalyst = "Flesh (Life)" })):find("no catalyst", 1, true))
		end)

		it("replaces an item with a whole new text as the Edit dialog's Save does, keeping its id and slot", function()
			local helmet = equip(HELMET, "Helmet")
			local text = "Rarity: RARE\nGrim Visage\nAncestral Tiara\nImplicits: 0\n+20 to maximum Life"
			local result = ok("items_set", change({ action = "edit", item = helmet.id, text = text, copyAugments = false }))
			local described = find(result.equipped, "Helmet")
			assert.are.equals(helmet.id, described.id)
			assert.are.equals("Grim Visage, Ancestral Tiara", described.name)
			assert.are.equals(helmet.id, result.changes[1].id)
			assert.is_truthy(fails("items_set", change({ action = "edit", item = helmet.id, text = text, quality = 5 })):find("text", 1, true))
		end)

		it("changes the item in every item set that uses it, and names them", function()
			local helmet = equip(HELMET, "Helmet")
			build.itemsTab:CopyItemSet(1, "Spare")
			local result = ok("items_set", change({ action = "edit", item = helmet.id, quality = 5 }))
			assert.are.same({ "Helmet", "Helmet in item set 'Spare'" }, result.changes[1].usedIn)
		end)

		it("edits a corrupted item's sockets, runes and quality, as the editor lets it", function()
			local helmet = equip(HELMET .. "\nCorrupted", "Helmet")
			assert.is_true(helmet.corrupted)
			ok("items_set", change({ action = "edit", item = helmet.id, runeSockets = 2, runes = { "Iron Rune", "Iron Rune" }, quality = 5 }))
			local described = find(ok("items_get").equipped, "Helmet")
			assert.are.same({ "Iron Rune", "Iron Rune" }, described.runes)
			assert.are.equals(5, described.quality)
		end)

		it("takes Ctrl+Z one edit at a time", function()
			local helmet = equip(HELMET, "Helmet")
			build.itemsTab:ResetUndo()
			ok("items_set", change({ action = "edit", item = helmet.id, quality = 5 }, { action = "edit", item = helmet.id, runes = { "Iron Rune" } }))
			build.itemsTab:Undo()
			local described = find(ok("items_get").equipped, "Helmet")
			assert.are.same({ "Idol of Eeshta" }, described.runes)
			assert.are.equals(5, described.quality)
			build.itemsTab:Undo()
			assert.are.equals(20, find(ok("items_get").equipped, "Helmet").quality)
		end)

		it("copies the slot's runes into a whole new text as pasting does, and says when the new item no longer fits its slot", function()
			local helmet = equip(HELMET, "Helmet")
			local result = ok("items_set", change({ action = "edit", item = helmet.id, text = "Rarity: RARE\nGrim Visage\nAncestral Tiara\nSockets: S\nImplicits: 0\n+20 to maximum Life" }))
			assert.are.same({ runes = { "Idol of Eeshta" } }, result.changes[1].copied)
			-- The slot left empty is checked as such by the changes after
			result = ok("items_set", change(
				{ action = "edit", item = helmet.id, text = "Rarity: NORMAL\nIron Ring" },
				{ action = "equip", text = HELMET }))
			assert.are.equals("Path of Building took it out of Helmet: it no longer fits there.", result.changes[1].note)
			assert.are.equals("Helmet", result.changes[2].slot)
			assert.is_nil(result.notes)
		end)

		it("leaves Ring 3 and the character's rune slots to a second call after an edit", function()
			local amulet = equip("New Item\nCrimson Amulet\nImplicits: 0\n+1 Ring Slot\nCan tattoo Runes onto your body, gaining", "Amulet")
			local message = fails("items_set", change({ action = "edit", item = amulet.id, text = "New Item\nCrimson Amulet" },
				{ action = "equip", text = "New Item\nIron Ring", slot = "Ring 3" }))
			assert.is_truthy(message:find("second call", 1, true), message)
			message = fails("items_set", change({ action = "edit", item = amulet.id, text = amulet:BuildRaw() },
				{ action = "character_rune", slot = "Helmet Rune #1", rune = "None" }))
			assert.is_truthy(message:find("second call", 1, true), message)
		end)

		it("refuses to edit the item the user has open in the editor", function()
			local helmet = equip(HELMET, "Helmet")
			local open = new("Item"):Item(helmet:BuildRaw())
			open.id = helmet.id
			build.itemsTab:SetDisplayItem(open)
			local message = fails("items_set", change({ action = "edit", item = helmet.id, quality = 5 }))
			assert.is_truthy(message:find("open in the editor", 1, true), message)
			assert.are.equals(open, build.itemsTab.displayItem)
		end)

		it("refuses a rune not offered with the whole list the socket offers", function()
			local helmet = equip(HELMET, "Helmet")
			local message = fails("items_set", change({ action = "edit", item = helmet.id, runes = { "Nothing at all" } }))
			assert.is_truthy(message:find("Iron Rune", 1, true), message)
			assert.is_truthy(message:find("Soul Core of Tacati", 1, true), message)
			assert.is_nil(message:find("in all", 1, true))
		end)

		it("puts back the item open in the editor, and leaves the build saved when nothing changes", function()
			local helmet = equip(HELMET, "Helmet")
			local open = new("Item"):Item(BELT)
			build.itemsTab:SetDisplayItem(open)
			markSaved()
			ok("items_set", change({ action = "edit", item = helmet.id, quality = 20, runes = { "Idol of Eeshta" } }))
			assert.is_false(build.modFlag)
			-- Choosing what a dropdown already shows is no change either
			local anvil = equip(uniqueText("The Anvil"), "Amulet")
			markSaved()
			ok("items_set", change({ action = "edit", item = anvil.id, catalyst = "None", variants = { { dropdown = 1, choice = "Current" } } }))
			assert.is_false(build.modFlag)
			assert.are.equals(open, build.itemsTab.displayItem)
			ok("items_set", change({ action = "edit", item = helmet.id, quality = 5 }))
			assert.are.equals(open, build.itemsTab.displayItem)
			fails("items_set", change({ action = "edit", item = helmet.id, runes = { "Nothing" } }))
			assert.are.equals(open, build.itemsTab.displayItem)
		end)
	end)

	describe("items_set sets", function()
		local function titles()
			local list = { }
			for _, set in ipairs(ok("items_get").itemSets) do
				table.insert(list, set.title)
			end
			return list
		end

		it("switches the active item set as its selector does, and Ctrl+Z takes it back", function()
			local helmet = equip(HELMET, "Helmet")
			build.itemsTab:NewItemSet(nil, "Swap gear")
			build.itemsTab:ResetUndo()
			local result = ok("items_set", { set = { action = "switch", target = "swap gear" } })
			assert.are.equals("'Swap gear' is now the active item set.", result.setChange)
			assert.are.equals("Swap gear", result.itemSet.title)
			assert.is_nil(find(result.equipped, "Helmet"))
			build.itemsTab:Undo()
			assert.are.equals(helmet.id, find(ok("items_get").equipped, "Helmet").id)
		end)

		it("creates an empty set, makes it active, and equips into it in the same call", function()
			local helmet = equip(HELMET, "Helmet")
			local result = ok("items_set", { set = { action = "new", name = "Leveling" }, changes = { { action = "equip", text = "New Item\nIron Ring", slot = "Ring 1" } } })
			assert.is_truthy(result.setChange:find("now the active set", 1, true), result.setChange)
			assert.are.same({ "Default", "Leveling" }, titles())
			assert.are.equals("Leveling", result.itemSet.title)
			assert.is_nil(find(result.equipped, "Helmet"))
			assert.are.equals(result.changes[1].id, find(result.equipped, "Ring 1").id)
			-- The set left is as it was
			assert.are.equals(helmet.id, build.itemsTab.itemSets[1]["Helmet"].selItemId)
			assert.are.equals(0, build.itemsTab.itemSets[1]["Ring 1"].selItemId)
		end)

		it("copies a set with its items, by default under the source's title and ' (Copy)'", function()
			local helmet = equip(HELMET, "Helmet")
			local result = ok("items_set", { set = { action = "copy" } })
			assert.are.same({ "Default", "Default (Copy)" }, titles())
			assert.are.equals(helmet.id, find(result.equipped, "Helmet").id)
			assert.are.equals(build.itemsTab.itemSetOrderList[2], result.itemSet.id)
			result = ok("items_set", { set = { action = "copy", target = 1, name = "Default" } })
			assert.are.equals("Default", result.itemSet.title)
			-- Two sets now share a title: they go by id
			local message = fails("items_set", { set = { action = "switch", target = "Default" } })
			assert.is_truthy(message:find("give the id", 1, true), message)
			ok("items_set", { set = { action = "rename", target = 1, name = string.rep("x", 95) } })
			message = fails("items_set", { set = { action = "copy", target = 1 } })
			assert.is_truthy(message:find("give the copy a 'name'", 1, true), message)
		end)

		it("refuses what a set action does not use, and leaves the build saved when it changes nothing", function()
			assert.is_truthy(fails("items_set", { set = { action = "new", name = "A", target = 1 } }):find("'target'", 1, true))
			assert.is_truthy(fails("items_set", { set = { action = "switch", target = 1, name = "A" } }):find("'name'", 1, true))
			markSaved()
			ok("items_set", { set = { action = "switch", target = 1 } })
			ok("items_set", { set = { action = "rename", name = "Default" } })
			build.itemsTab.itemSets[1].title = nil
			ok("items_set", { set = { action = "rename", name = "Default" } })
			assert.is_false(build.modFlag)
		end)

		it("makes the changes after deleting the active set in the set left active", function()
			ok("items_set", { set = { action = "new", name = "Two" } })
			local result = ok("items_set", { set = { action = "delete", target = "Two" }, changes = { { action = "equip", text = "New Item\nIron Ring", slot = "Ring 1" } } })
			assert.are.equals(1, result.itemSet.id)
			assert.are.equals(result.changes[1].id, build.itemsTab.itemSets[1]["Ring 1"].selItemId)
		end)

		it("switches the set and the weapon set in one call, and the side bar shows what the weapon set changes", function()
			-- The calculation uses the main skill's weapon set; a skill in both follows the window's
			build.skillsTab:PasteSocketGroup("Fireball 20/0  1")
			build.mainSocketGroup = #build.skillsTab.socketGroupList
			equip("Rarity: RARE\nTest Staff\nRazor Quarterstaff\nImplicits: 0\n+100 to maximum Life", "Weapon 1")
			local lifeBefore = build.calcsTab.mainOutput.Life
			local result = ok("items_set", { weaponSet = 2 })
			-- The staff in Weapon Set I no longer counts
			assert.is_true(build.calcsTab.mainOutput.Life < lifeBefore)
			local moved = table.concat(result.statChanges, "\n")
			assert.is_truthy(moved:find("Life", 1, true), moved)
			ok("items_set", { set = { action = "new", name = "Spare" } })
			build.itemsTab.activeItemSet.weaponSet = 2
			result = ok("items_set", { set = { action = "switch", target = 1 }, weaponSet = 1,
				changes = { { action = "equip", text = "New Item\nCrude Bow", slot = "Weapon 1" } } })
			assert.are.equals(1, result.weaponSet)
			assert.are.equals("Default", result.itemSet.title)
			assert.are.equals(result.changes[1].id, find(result.equipped, "Weapon 1").id)
		end)

		it("renames and deletes sets, never the last, and checks the names", function()
			ok("items_set", { set = { action = "rename", name = "Main" } })
			assert.are.same({ "Main" }, titles())
			assert.is_truthy(fails("items_set", { set = { action = "delete", target = "Main" } }):find("last item set", 1, true))
			assert.is_truthy(fails("items_set", { set = { action = "new", name = "  " } }):find("blank", 1, true))
			assert.is_truthy(fails("items_set", { set = { action = "new", name = string.rep("x", 101) } }):find("100", 1, true))
			ok("items_set", { set = { action = "new", name = "Second" } })
			local result = ok("items_set", { set = { action = "delete", target = "Second" } })
			assert.are.equals("Deleted item set 'Second'; 'Main' is the active set.", result.setChange)
			assert.are.same({ "Main" }, titles())
		end)

		it("copies a set after another was deleted without taking a used id", function()
			ok("items_set", { set = { action = "new", name = "Two" } })
			ok("items_set", { set = { action = "new", name = "Three" } })
			ok("items_set", { set = { action = "delete", target = "Two" } })
			local result = ok("items_set", { set = { action = "copy", target = "Three", name = "Four" } })
			assert.are.same({ "Default", "Three", "Four" }, titles())
			assert.are.equals("Four", build.itemsTab.itemSets[result.itemSet.id].title)
		end)

		it("shows Weapon Set III only when the build has it, as the window shows its button", function()
			assert.is_truthy(fails("items_set", { weaponSet = 3 }):find("no Weapon Set III", 1, true))
			build.configTab.input.customMods = "Gain an additional Weapon Set"
			build.configTab:BuildModList()
			frame()
			local result = ok("items_set", { weaponSet = 3, changes = { { action = "equip", text = "New Item\nRazor Quarterstaff", slot = "Weapon 1 Set 3" } } })
			assert.are.equals(3, result.weaponSet)
			assert.are.equals(3, build.itemsTab.activeItemSet.weaponSet)
			assert.are.equals(result.changes[1].id, find(result.equipped, "Weapon 1 Set 3").id)
			result = ok("items_set", { weaponSet = 1 })
			assert.is_true(find(result.equipped, "Weapon 1 Set 3").otherWeaponSet)
		end)

		it("shows Weapon Set II as its button does, and equips into it in the same call", function()
			local result = ok("items_set", { weaponSet = 2, changes = { { action = "equip", text = "New Item\nRazor Quarterstaff", slot = "Weapon 1 Swap" } } })
			assert.are.equals(2, result.weaponSet)
			assert.are.equals(2, build.itemsTab.activeItemSet.weaponSet)
			assert.are.equals(result.changes[1].id, find(result.equipped, "Weapon 1 Swap").id)
			assert.is_nil(find(result.equipped, "Weapon 1 Swap").otherWeaponSet)
			markSaved()
			ok("items_set", { weaponSet = 2 })
			assert.is_false(build.modFlag)
			assert.is_truthy(fails("items_set", { }):find("Give the changes", 1, true))
		end)

		it("leaves Ring 3 and the character's rune slots to a second call when the set action changes the active set", function()
			equip("New Item\nCrimson Amulet\nImplicits: 0\n+1 Ring Slot", "Amulet")
			local message = fails("items_set", { set = { action = "copy", name = "Copy" }, changes = { { action = "equip", text = "New Item\nIron Ring", slot = "Ring 3" } } })
			assert.is_truthy(message:find("the set action changes the active set", 1, true), message)
			assert.is_truthy(message:find("second call", 1, true), message)
			assert.are.same({ "Default" }, titles())
			message = fails("items_set", { weaponSet = 2, changes = { { action = "equip", text = "New Item\nIron Ring", slot = "Ring 3" } } })
			assert.is_truthy(message:find("the weapon set", 1, true), message)
			message = fails("items_set", { set = { action = "copy", name = "Copy" }, changes = { { action = "character_rune", slot = "Helmet Rune #1", rune = "None" } } })
			assert.is_truthy(message:find("second call", 1, true), message)
		end)
	end)
	describe("items_db_search", function()
		-- A search that may answer later (a stat sort): run frames until it answers.
		local function search(args, beforeFrame)
			local def = registry.tools.find("items_db_search")
			local input = McpProtocol.Object(args or { })
			assert.is_nil(McpProtocol.ValidateArguments(def.inputSchema, input))
			local answer
			registry.tools.call(def, input, function(result, message)
				answer = { result = result, message = message }
			end)
			local frames = 0
			while not answer and frames < 5000 do
				if beforeFrame then
					beforeFrame(frames)
				end
				registry:OnFrame()
				frames = frames + 1
			end
			assert.is_truthy(answer, "no answer after " .. frames .. " frames")
			return answer.result, answer.message
		end

		local function found(args)
			local result, message = search(args)
			assert.is_truthy(result, tostring(message))
			return result
		end

		-- A clock that moves 60 ms on every reading, so the list's sort stops after each item.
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

		local function names(result)
			local list = { }
			for _, item in ipairs(result.items) do
				table.insert(list, item.name)
			end
			return list
		end

		-- The window's own list over the same database, with the same filters set on its controls.
		local function windowList(dbType, set)
			local control = new("ItemDBControl"):ItemDBControl(nil, { 0, 0, 0, 0 }, build.itemsTab, dbType == "RARE" and main.rareDB or main.uniqueDB, dbType)
			control:LoadLeaguesAndTypes()
			set(control)
			local builder = coroutine.create(control.ListBuilder)
			while coroutine.status(builder) ~= "dead" do
				assert(coroutine.resume(builder, control))
			end
			local list = { }
			for _, item in ipairs(control.list) do
				table.insert(list, item.name)
			end
			return list
		end

		it("searches the unique database with the window's filters, in pages of 25", function()
			local result = found({ slot = "Ring" })
			assert.are.equals(25, #result.items)
			for _, item in ipairs(result.items) do
				assert.are.equals("Ring", item.type)
			end
			local all = windowList("UNIQUE", function(control)
				control.controls.slot:SelByValue("Ring")
			end)
			assert.are.equals(#all, result.page.total)
			assert.are.same({ unpack(all, 1, 25) }, names(result))
			assert.are.equals(all[26], found({ slot = "Ring", offset = 25 }).items[1].name)
			local anvil = found({ search = "The Anvil", searchMode = "Names" }).items[1]
			assert.are.same({ name = "The Anvil, Bloodstone Amulet", base = "Bloodstone Amulet", type = "Amulet", variants = 3, levelReq = 18 }, {
				name = anvil.name, base = anvil.base, type = anvil.type, variants = anvil.variants, levelReq = anvil.levelReq })
		end)

		it("takes every filter by the label its dropdown shows, and refuses one it does not list", function()
			for _, item in ipairs(found({ type = "Jewellery", limit = 50 }).items) do
				assert.is_true(item.type == "Amulet" or item.type == "Ring" or item.type == "Belt", item.type)
			end
			for _, item in ipairs(found({ requirement = "Current level", limit = 50 }).items) do
				assert.is_true((item.levelReq or 0) <= build.characterLevel, item.name)
			end
			local unobtainable = names(found({ source = "Unobtainable", limit = 50 }))
			assert.is_true(#unobtainable > 0)
			assert.are.same({ unpack(windowList("UNIQUE", function(control)
				control.controls.obtainable:SelByValue("Unobtainable")
			end), 1, #unobtainable) }, unobtainable)
			local league = found({ league = "No league" })
			for _, item in ipairs(league.items) do
				assert.is_nil(item.league)
			end
			local message = select(2, search({ slot = "Hat" }))
			assert.is_truthy(message:find("Helmet", 1, true), message)
			message = select(2, search({ database = "rare", league = "No league" }))
			assert.is_truthy(message:find("league", 1, true), message)
		end)

		it("searches names, modifiers or both, as the search mode says", function()
			local byName = found({ search = "anvil", searchMode = "Names" })
			assert.are.same({ "The Anvil, Bloodstone Amulet" }, names(byName))
			local byMods = found({ search = "maximum block chance", searchMode = "Modifiers", limit = 50 })
			assert.is_true(byMods.page.total > 0)
			assert.are.same(windowList("UNIQUE", function(control)
				control.controls.search:SetText("maximum block chance")
				control.controls.searchMode:SelByValue("Modifiers")
			end), names(byMods))
			assert.are.equals(0, found({ search = "maximum block chance", searchMode = "Names" }).page.total)
		end)

		it("sorts by a stat as the list's sort dropdown does, a few items per frame, and leaves the database as it was", function()
			equip("New Item\nRazor Quarterstaff", "Weapon 1")
			-- The window's own list writes its values on the database's items
			local window = windowList("UNIQUE", function(control)
				control.controls.slot:SelByValue("Ring")
				control:SetSortMode("Life")
			end)
			local before = { }
			for name, item in pairs(main.uniqueDB.list) do
				before[name] = item.measuredPower
			end
			slowClock()
			local frames = 0
			local result, message = search({ slot = "Ring", sort = "Life" }, function()
				frames = frames + 1
			end)
			assert.is_truthy(result, tostring(message))
			assert.is_true(frames > 1)
			assert.are.equals("Sort by Life", result.sort)
			for i = 2, #result.items do
				assert.is_true(result.items[i - 1].value >= result.items[i].value)
			end
			assert.are.same(window, names(found({ slot = "Ring", sort = "sort by life", limit = 50 })))
			for name, item in pairs(main.uniqueDB.list) do
				assert.are.equals(before[name], item.measuredPower, name)
			end
			assert.is_truthy(select(2, search({ database = "rare", sort = "Life" })):find("unique", 1, true))
		end)

		it("stops the sort when the build changes, and says to run it again", function()
			slowClock()
			local result, message = search({ slot = "Ring", sort = "Life" }, function(frame)
				if frame == 1 then
					build.buildFlag = true
				end
			end)
			assert.is_nil(result)
			assert.is_truthy(message:find("run it again", 1, true), message)
			-- Another build opened in the same window
			result, message = search({ slot = "Ring", sort = "Life" }, function(frame)
				if frame == 1 then
					newBuild()
				end
			end)
			assert.is_nil(result)
			assert.is_truthy(message:find("run it again", 1, true), message)
		end)

		it("runs one stat sort at a time", function()
			slowClock()
			local def = registry.tools.find("items_db_search")
			local first
			registry.tools.call(def, { slot = "Ring", sort = "Life" }, function(result, message)
				first = { result = result, message = message }
			end)
			local result, message = search({ slot = "Amulet", sort = "Life" })
			assert.is_nil(result)
			assert.is_truthy(message:find("still running", 1, true), message)
			-- A search without a stat does not wait
			assert.is_truthy(found({ slot = "Amulet" }))
			while not first do
				registry:OnFrame()
			end
			assert.is_truthy(first.result, tostring(first.message))
			assert.is_truthy(found({ slot = "Amulet", sort = "Life" }))
		end)

		it("lists a database item's variant dropdowns, for items_set", function()
			local variants = found({ variants = "The Anvil" }).variants
			assert.are.equals("The Anvil, Bloodstone Amulet", variants.name)
			assert.are.same({ "Pre 0.2.0", "Pre 0.4.0", "Current" }, variants.dropdowns[1].choices)
		end)

		it("gives one item's text from the database on request", function()
			local result = found({ search = "The Anvil", searchMode = "Names", text = "the anvil" })
			assert.are.equals(main.uniqueDB.list["The Anvil, Bloodstone Amulet"].raw, result.text.text)
			assert.is_truthy(select(2, search({ text = "No Such Unique" })):find("No item", 1, true))
		end)

		it("refuses while Path of Building is still loading the database", function()
			main.uniqueDB.loading = true
			finally(function()
				main.uniqueDB.loading = nil
			end)
			assert.is_truthy(select(2, search({ })):find("still loading", 1, true))
		end)
	end)

	describe("items_set from the database", function()
		it("adds a unique with a variant, and equips a rare template, as a double click in the list does", function()
			local result = ok("items_set", { changes = {
				{ action = "add", unique = "the anvil", variants = { { dropdown = 1, choice = "Pre 0.2.0" } } },
			} })
			local id = result.changes[1].id
			assert.are.equals("The Anvil, Bloodstone Amulet", result.changes[1].name)
			assert.are.equals(1, build.itemsTab.items[id].variant)
			local rareName
			for name, item in pairs(main.rareDB.list) do
				if item.type == "Ring" then
					rareName = name
					break
				end
			end
			result = ok("items_set", { changes = { { action = "equip", rare = rareName } } })
			assert.are.equals("Ring 1", result.changes[1].slot)
			local message = select(2, call("items_set", { changes = { { action = "add", unique = "Anvill" } } }))
			assert.is_truthy(message:find("The Anvil", 1, true), message)
			-- A short word of a name does not bring every name with it
			message = select(2, call("items_set", { changes = { { action = "add", unique = "The Anvill" } } }))
			assert.is_truthy(message:find("The Anvil, Bloodstone Amulet", 1, true), message)
			assert.is_nil(message:find("Leather", 1, true), message)
			message = select(2, call("items_set", { changes = { { action = "add", unique = "The Anvil", text = HELMET } } }))
			assert.is_truthy(message:find("one of", 1, true), message)
		end)
	end)
	describe("items_get tooltip", function()
		local function tooltip(request)
			return ok("items_get", { tooltip = request }).tooltip
		end

		local function headers(tip)
			local list = { }
			for _, comparison in ipairs(tip.comparisons) do
				table.insert(list, comparison.header)
			end
			return list
		end

		local function hasLine(tip, wanted)
			for _, line in ipairs(tip.lines) do
				if line == wanted then
					return true
				end
			end
			return false
		end

		it("gives a build item's tooltip as the window shows it, with what taking it out of its slot changes", function()
			local helmet = equip(HELMET, "Helmet")
			local tip = tooltip({ item = helmet.id })
			assert.are.equals(helmet.name, tip.name)
			assert.is_true(hasLine(tip, "Onslaught Glance"))
			assert.is_true(hasLine(tip, "+37 to maximum Life"))
			assert.are.same({ "Removing this item from Helmet will give you:" }, headers(tip))
			assert.is_true(tip.comparisons[1].changes > 0)
			assert.is_true(hasLine(tip, "Removing this item from Helmet will give you:"))
		end)

		it("compares a pasted item with what is in each slot it fits, an empty one too, without adding it", function()
			local old = equip("Rarity: RARE\nOld Band\nIron Ring\nImplicits: 0\n+10 to maximum Life", "Ring 1")
			local text = "Rarity: RARE\nNew Band\nIron Ring\nImplicits: 0\n+50 to maximum Life"
			local tip = tooltip({ text = text })
			local list = headers(tip)
			assert.is_true(contains(list, "Equipping this item in Ring 2 will give you:"), table.concat(list, " | "))
			assert.is_true(contains(list, "Equipping this item in Ring 1 will give you:\n(replacing " .. old.name .. ")"), table.concat(list, " | "))
			assert.are.equals(1, #build.itemsTab.itemOrderList)
			-- Each comparison names its slot and the item it replaces
			for _, comparison in ipairs(tip.comparisons) do
				if comparison.slot == "Ring 1" then
					assert.are.equals(old.name, comparison.replacing)
				else
					assert.are.equals("Ring 2", comparison.slot)
					assert.is_nil(comparison.replacing)
				end
			end
			-- One slot only, as hovering it with "show tooltips only for affected slots"
			assert.are.same({ "Equipping this item in Ring 2 will give you:" }, headers(tooltip({ text = text, slot = "Ring 2" })))
			assert.is_truthy(select(2, call("items_get", { tooltip = { text = text, item = old.id } })):find("one of", 1, true))
			-- Only a slot the window shows and that takes the item
			local message = select(2, call("items_get", { tooltip = { text = HELMET, slot = "Ring 1" } }))
			assert.is_truthy(message:find("does not go in Ring 1", 1, true), message)
			assert.is_truthy(message:find("Helmet", 1, true), message)
			message = select(2, call("items_get", { tooltip = { text = text, slot = "Ring 3" } }))
			assert.is_truthy(message:find("hides Ring 3", 1, true), message)
		end)

		it("says what turning a flask or charm on or off changes", function()
			local tip = tooltip({ text = "New Item\nLesser Life Flask" })
			assert.are.same({ "Activating this flask will give you:" }, headers(tip))
			assert.is_nil(tip.comparisons[1].slot)
			local flask = equip("New Item\nLesser Life Flask", "Flask 1")
			build.itemsTab.slots["Flask 1"].controls.activate.changeFunc(true)
			frame()
			assert.are.same({ "Deactivating this flask will give you:" }, headers(tooltip({ item = flask.id })))
			tip = tooltip({ text = "New Item\nSilver Charm" })
			assert.are.same({ "Activating this charm will give you:" }, headers(tip))
		end)

		it("gives a database item's tooltip, with its variant chosen", function()
			local tip = tooltip({ unique = "The Anvil", variants = { { dropdown = 1, choice = "Pre 0.2.0" } } })
			assert.are.equals("The Anvil, Bloodstone Amulet", tip.name)
			assert.is_true(hasLine(tip, "20% increased Block chance"))
			assert.is_true(contains(headers(tip), "Equipping this item in Amulet will give you:"))
			local rareName
			for name, item in pairs(main.rareDB.list) do
				if item.type == "Belt" then
					rareName = name
					break
				end
			end
			tip = tooltip({ rare = rareName })
			assert.are.equals(rareName, tip.name)
			assert.are.same({ "Belt" }, (function()
				local slots = { }
				for _, comparison in ipairs(tip.comparisons) do
					table.insert(slots, comparison.slot)
				end
				return slots
			end)())
		end)

		it("leaves the build, the editor and the stat differences option as they were", function()
			local helmet = equip(HELMET, "Helmet")
			local open = new("Item"):Item(BELT)
			build.itemsTab:SetDisplayItem(open)
			build.itemsTab.showStatDifferences = false
			markSaved()
			local before = build:SaveDB("code")
			local tip = tooltip({ text = "Rarity: RARE\nGrim Visage\nAncestral Tiara\nImplicits: 0\n+20 to maximum Life", slot = "Helmet" })
			assert.is_true(tip.statDifferencesOff)
			assert.is_true(#tip.comparisons > 0)
			-- The window's tip for stat differences that are on would say the opposite of what it shows
			for _, line in ipairs(tip.lines) do
				assert.is_nil(line:find("Ctrl+D", 1, true), line)
			end
			assert.are.equals(before, build:SaveDB("code"))
			assert.is_false(build.modFlag)
			assert.are.equals(open, build.itemsTab.displayItem)
			assert.is_false(build.itemsTab.showStatDifferences)
			assert.are.equals(helmet.id, build.itemsTab.slots["Helmet"].selItemId)
		end)
	end)
end)

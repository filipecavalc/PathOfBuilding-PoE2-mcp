local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")

local registry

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
		end)

		it("shows the note of a slot", function()
			equip(HELMET, "Helmet")
			local slot = build.itemsTab.slots["Helmet"]
			slot.note = "Swap for a resistance helmet"
			build.itemsTab:PopulateSlots()
			assert.are.equals("Swap for a resistance helmet", find(ok("items_get").equipped, "Helmet").note)
		end)
	end)
end)

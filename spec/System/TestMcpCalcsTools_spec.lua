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

		it("simulates a character rune, as choosing it in the slot's list then calculates", function()
			equip("New Item\nCrimson Amulet\nImplicits: 0\nCan tattoo Runes onto your body, gaining", "Amulet")
			local control = build.itemsTab.runeSlots["Helmet Rune #1"]
			local rune = control.list[2]
			local fields = { "Life", "Mana", "EnergyShield", "Str", "Dex", "Int", "FireResist", "ColdResist", "LightningResist", "ChaosResist", "Armour", "Evasion", "Spirit" }
			local before = snapshot()
			local result = ok("simulate", { characterRune = { slot = "Helmet Rune #1", rune = rune.name }, fields = fields })
			assert.are.same(before, snapshot())
			-- An empty rune slot holds "None": nothing is replaced
			assert.are.same({ slot = "Helmet Rune #1", rune = rune.name }, result.simulated.characterRune)
			control:SetSel(2)
			frame()
			for _, field in ipairs(fields) do
				assert.are.equals(build.calcsTab.mainOutput[field], result.values[field] and result.values[field].after, field)
			end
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
			build.itemsTab.activeItemSet.useSecondWeaponSet = true
			frame()
			assert.are.equals(1, build.calcsTab.mainEnv.weaponSet)
			local result = ok("simulate", { equip = { text = "New Item\nCrude Bow", slot = "Weapon 1 Swap" } })
			assert.is_true(anyLine(result.notes, "calculates with weapon set 1"))
			assert.are.same({ }, result.statChanges)
		end)

		it("answers while the user has a dialog open, the dialog left open", function()
			main:OpenMessagePopup("Title", "A dialog of the user's")
			local popup = main.popups[1]
			ok("simulate", { equip = { text = HELMET, slot = "Helmet" } })
			assert.are.equals(popup, main.popups[1])
		end)
	end)
end)

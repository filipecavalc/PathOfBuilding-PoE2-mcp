local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")
local addStatComparesToTooltip = LoadModule("Modules/Build").AddStatComparesToTooltip

local registry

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
	local input = McpProtocol.Object(args or { })
	assert.is_nil(McpProtocol.ValidateArguments(def.inputSchema, input))
	local answers = { }
	registry.tools.call(def, input, function(result, message)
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

local function frame()
	build.buildFlag = true
	runCallback("OnFrame")
end

-- Equip an item in the active item set, as the Items tab does.
local function equip(text, slotName)
	local item = new("Item"):Item(text)
	build.itemsTab:AddItem(item, true)
	build.itemsTab.slots[slotName]:SetSelItemId(item.id)
	build.itemsTab:PopulateSlots()
	frame()
	return item
end

local function markSaved()
	build.modFlag = false
end

-- The loadouts the window's dropdown lists, without its own entries.
local function dropdownLoadouts()
	local names = { }
	for _, value in ipairs(build.controls.buildLoadouts.list) do
		if value ~= "No Loadouts" and not value:match("^%^7%^7") then
			table.insert(names, value)
		end
	end
	return names
end

local function names(result)
	local list = { }
	for _, loadout in ipairs(result.loadouts) do
		table.insert(list, loadout.name)
	end
	return list
end

local function byName(result)
	local found = { }
	for _, loadout in ipairs(result.loadouts) do
		found[loadout.name] = loadout
	end
	return found
end

local function titles(order, sets)
	local list = { }
	for _, id in ipairs(order) do
		table.insert(list, sets[id].title or "Default")
	end
	return list
end

local function treeTitles()
	return build.treeTab:GetSpecList()
end

-- A snapshot of what loadout changes touch, to check that a refused call changed nothing.
local function state()
	return {
		trees = treeTitles(),
		items = titles(build.itemsTab.itemSetOrderList, build.itemsTab.itemSets),
		skills = titles(build.skillsTab.skillSetOrderList, build.skillsTab.skillSets),
		configs = titles(build.configTab.configSetOrderList, build.configTab.configSets),
		active = { build.treeTab.activeSpec, build.itemsTab.activeItemSetId, build.skillsTab.activeSkillSetId, build.configTab.activeConfigSetId },
		dropdown = dropdownLoadouts(),
		modFlag = build.modFlag,
	}
end

local function anyLine(lines, text)
	for _, line in ipairs(lines or { }) do
		if line:find(text, 1, true) then
			return true
		end
	end
	return false
end

-- A loadout tagged {b}: a tree, an item set, a skill set and a configuration set with other titles that share the tag.
local function addTagged()
	build.treeTab:CopyTree(1, "Bossing {b}")
	build.itemsTab:NewItemSet(#build.itemsTab.itemSets + 1, "Boss gear {b}")
	build.skillsTab:NewSkillSet(#build.skillsTab.skillSets + 1, "Boss skills {b}")
	build.configTab:NewConfigSet(#build.configTab.configSets + 1, "Boss config {b}")
	build:SyncLoadouts()
end

describe("MCP loadouts tools", function()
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
		assert.is_true(registry:Load("Loadouts", function(T)
			LoadModule("Modules/McpTools/Loadouts", T)
		end))
	end)

	after_each(function()
		build.abortSave = true
		while main.popups[1] do
			main:ClosePopup()
		end
	end)

	describe("loadouts_get", function()
		it("lists a new build's one loadout, active, with its tree and sets", function()
			local result = ok("loadouts_get")
			assert.are.equals("Default", result.active)
			assert.are.same({ { position = 1, name = "Default", active = true, tree = { index = 1, title = "Default" },
				itemSet = { id = 1, title = "Default" }, skillSet = { id = 1, title = "Default" }, configSet = { id = 1, title = "Default" } } },
				result.loadouts)
			assert.are.same({ trees = { }, itemSets = { }, skillSets = { }, configSets = { } }, result.unassigned)
			assert.are.same({ tree = { index = 1, title = "Default" }, itemSet = { id = 1, title = "Default" },
				skillSet = { id = 1, title = "Default" }, configSet = { id = 1, title = "Default" } }, result.activeSets)
			assert.are.same({ total = 1, offset = 0, returned = 1 }, result.page)
		end)

		it("lists what the window's dropdown lists, tagged loadouts included, and the sets in none", function()
			build:NewLoadout("Mapping")
			addTagged()
			build.itemsTab:NewItemSet(#build.itemsTab.itemSets + 1, "Spare")
			build:SyncLoadouts()
			local result = ok("loadouts_get")
			assert.are.same(dropdownLoadouts(), names(result))
			assert.are.same({ "Default", "Mapping", "Bossing {b}" }, names(result))
			local tagged = byName(result)["Bossing {b}"]
			assert.is_true(tagged.tagged)
			assert.are.equals("Boss gear {b}", tagged.itemSet.title)
			assert.are.equals("Boss skills {b}", tagged.skillSet.title)
			assert.is_nil(byName(result).Mapping.tagged)
			assert.are.equals("Mapping", result.active)
			assert.are.same({ { id = 4, title = "Spare" } }, result.unassigned.itemSets)
		end)

		it("lists at most 30 trees and sets of each kind in no loadout, counting the others", function()
			for i = 1, 32 do
				build.itemsTab:NewItemSet(#build.itemsTab.itemSets + 1, "Spare " .. i)
			end
			build:SyncLoadouts()
			local result = ok("loadouts_get")
			assert.are.equals(30, #result.unassigned.itemSets)
			assert.are.same({ itemSets = 2 }, result.unassigned.more)
		end)

		it("pages the loadouts", function()
			build:NewLoadout("Mapping")
			build:NewLoadout("Bossing")
			local result = ok("loadouts_get", { limit = 2 })
			assert.are.same({ "Default", "Mapping" }, names(result))
			assert.are.same({ total = 3, offset = 0, returned = 2, next_offset = 2 }, result.page)
			assert.are.same({ "Bossing" }, names(ok("loadouts_get", { offset = 2 })))
		end)

		it("has no active loadout when the active sets are not one loadout's", function()
			build:NewLoadout("Mapping")
			build.itemsTab:SetActiveItemSet(1)
			build:SyncLoadouts()
			local result = ok("loadouts_get")
			assert.is_nil(result.active)
			assert.are.equals("Mapping", result.activeSets.tree.title)
			assert.are.equals("Default", result.activeSets.itemSet.title)
		end)
	end)

	describe("loadouts_set", function()
		it("creates a loadout as the Manage dialog's New, and makes it active", function()
			markSaved()
			local result = ok("loadouts_set", { action = "new", name = "Mapping" })
			assert.is_string(result.done)
			assert.are.same({ "Default", "Mapping" }, treeTitles())
			assert.are.same({ "Default", "Mapping" }, titles(build.itemsTab.itemSetOrderList, build.itemsTab.itemSets))
			assert.are.same({ "Default", "Mapping" }, titles(build.skillsTab.skillSetOrderList, build.skillsTab.skillSets))
			assert.are.same({ "Default", "Mapping" }, titles(build.configTab.configSetOrderList, build.configTab.configSets))
			assert.are.equals("Mapping", result.active)
			assert.are.same(dropdownLoadouts(), names(result))
			assert.are.equals(2, build.treeTab.activeSpec)
			assert.is_true(build.modFlag)
			assert.is_nil(main.popups[1])
		end)

		it("refuses names the Manage dialog does not take, changing nothing", function()
			local before = state()
			assert.is_truthy(fails("loadouts_set", { action = "new", name = "Default" }):find("already called", 1, true))
			assert.is_truthy(fails("loadouts_set", { action = "new", name = "  " }):find("blank", 1, true))
			assert.is_truthy(fails("loadouts_set", { action = "new", name = string.rep("x", 101) }):find("101 bytes", 1, true))
			assert.is_truthy(fails("loadouts_set", { action = "copy", name = "Boss {b}" }):find("{tag}", 1, true))
			assert.is_truthy(fails("loadouts_set", { action = "custom", name = "Boss {b}" }):find("{tag}", 1, true))
			assert.is_truthy(fails("loadouts_set", { action = "new" }):find("'name'", 1, true))
			assert.is_truthy(fails("loadouts_set", { action = "copy", loadout = "Default", name = "Default" }):find("already called", 1, true))
			assert.is_truthy(fails("loadouts_set", { action = "new", name = "X", loadout = "Default" }):find("'loadout' is not used", 1, true))
			assert.are.same(before, state())
			assert.is_nil(main.popups[1])
		end)

		it("creates a tagged loadout when the name has a {tag}, as the window does", function()
			local result = ok("loadouts_set", { action = "new", name = "Boss {b}" })
			assert.are.same({ "Default", "Boss {b}" }, names(result))
			assert.is_true(byName(result)["Boss {b}"].tagged)
			assert.are.equals("Boss {b}", result.active)
		end)

		it("switches loadouts as the dropdown does, with the stats that moved", function()
			equip(BELT, "Belt")
			build:NewLoadout("Bare")
			frame()
			markSaved()
			local result = ok("loadouts_set", { action = "switch", loadout = "Default" })
			assert.are.equals("Default", result.active)
			assert.are.same({ 1, 1, 1, 1 }, { build.treeTab.activeSpec, build.itemsTab.activeItemSetId, build.skillsTab.activeSkillSetId, build.configTab.activeConfigSetId })
			assert.is_true(anyLine(result.statChanges, "Life"))
			assert.are.equals(build.controls.buildLoadouts.list[build.controls.buildLoadouts.selIndex], "Default")
			assert.is_true(build.modFlag)
			result = ok("loadouts_set", { action = "switch", loadout = 2 })
			assert.are.equals("Bare", result.active)
		end)

		it("leaves the build as it was when switching to the active loadout", function()
			build:NewLoadout("Mapping")
			markSaved()
			local result = ok("loadouts_set", { action = "switch", loadout = "mapping" })
			assert.is_truthy(result.done:find("already", 1, true))
			assert.is_nil(result.statChanges)
			assert.is_false(build.modFlag)
		end)

		it("refuses an unknown loadout, saying which there are, changing nothing", function()
			build:NewLoadout("Mapping")
			local before = state()
			local message = fails("loadouts_set", { action = "switch", loadout = "Bossing" })
			assert.is_truthy(message:find("No loadout is 'Bossing'", 1, true))
			assert.is_truthy(message:find("1 'Default', 2 'Mapping'", 1, true))
			assert.is_truthy(fails("loadouts_set", { action = "delete", loadout = 5 }):find("No loadout", 1, true))
			assert.is_truthy(fails("loadouts_set", { action = "switch" }):find("'loadout'", 1, true))
			assert.are.same(before, state())
		end)

		it("copies a loadout with its tree and sets, and makes the copy active", function()
			equip(BELT, "Belt")
			local result = ok("loadouts_set", { action = "copy", loadout = "Default", name = "Mapping" })
			assert.are.equals("Mapping", result.active)
			assert.are.same({ "Default", "Mapping" }, treeTitles())
			local copy = byName(result).Mapping
			assert.are.equals("Mapping", copy.itemSet.title)
			assert.is_truthy(build.itemsTab.itemSets[copy.itemSet.id].Belt.selItemId ~= 0)
			assert.is_nil(result.note)
		end)

		it("copies the active loadout by default and says which loadouts a copy took apart", function()
			build.itemsTab:RenameItemSet(1, "Gear")
			build:SyncLoadouts()
			assert.are.same({ "Default" }, dropdownLoadouts())
			local result = ok("loadouts_set", { action = "copy", name = "Mapping" })
			assert.are.same({ "Mapping" }, names(result))
			assert.is_truthy(result.note:find("Default", 1, true))
		end)

		it("makes a custom loadout from chosen sets, as New/Copy Custom does", function()
			equip(BELT, "Belt")
			build:NewLoadout("Bare")
			frame()
			markSaved()
			local result = ok("loadouts_set", { action = "custom", name = "Mixed", tree = "Bare", itemSet = 1, configSet = "default" })
			assert.are.equals("Mixed", result.active)
			local mixed = byName(result).Mixed
			assert.are.same({ index = 3, title = "Mixed" }, mixed.tree)
			assert.are.same({ id = 3, title = "Mixed" }, mixed.itemSet)
			assert.is_truthy(build.itemsTab.itemSets[3].Belt.selItemId ~= 0)
			assert.are.same({ id = 3, title = "Mixed" }, mixed.skillSet)
			assert.are.same({ id = 3, title = "Mixed" }, mixed.configSet)
			assert.are.same({ "Default", "Bare", "Mixed" }, titles(build.skillsTab.skillSetOrderList, build.skillsTab.skillSets))
			assert.is_true(anyLine(result.statChanges, "Life"))
		end)

		it("refuses a custom loadout from a set that does not exist, changing nothing", function()
			local before = state()
			assert.is_truthy(fails("loadouts_set", { action = "custom", name = "Mixed", itemSet = 7 }):find("No item set is '7'", 1, true))
			assert.is_truthy(fails("loadouts_set", { action = "custom", name = "Mixed", tree = "Nope" }):find("No tree is 'Nope'", 1, true))
			assert.are.same(before, state())
		end)

		it("renames a loadout's tree and sets", function()
			build:NewLoadout("Mapping")
			local result = ok("loadouts_set", { action = "rename", loadout = "Mapping", name = "Bossing" })
			assert.are.same({ "Default", "Bossing" }, names(result))
			assert.are.same({ "Default", "Bossing" }, treeTitles())
			assert.are.same({ "Default", "Bossing" }, titles(build.configTab.configSetOrderList, build.configTab.configSets))
			assert.are.equals("Bossing", result.active)
			assert.is_nil(result.note)
			markSaved()
			assert.is_truthy(ok("loadouts_set", { action = "rename", name = "Bossing" }).done:find("already called", 1, true))
			assert.is_false(build.modFlag)
		end)

		it("deletes a loadout's tree and sets and switches to the one before", function()
			equip(BELT, "Belt")
			build:NewLoadout("Bare")
			frame()
			markSaved()
			local result = ok("loadouts_set", { action = "delete", loadout = "Bare" })
			assert.are.same({ "Default" }, names(result))
			assert.are.same({ "Default" }, treeTitles())
			assert.are.same({ "Default" }, titles(build.itemsTab.itemSetOrderList, build.itemsTab.itemSets))
			assert.are.equals("Default", result.active)
			assert.is_true(build.treeTab.specList[1] == build.spec)
			assert.is_true(anyLine(result.statChanges, "Life"))
			assert.is_nil(result.note)
			assert.is_nil(main.popups[1])
		end)

		it("deletes the first loadout while it is active, leaving the next one's tree active", function()
			build:NewLoadout("Mapping")
			ok("loadouts_set", { action = "switch", loadout = "Default" })
			local result = ok("loadouts_set", { action = "delete", loadout = "Default" })
			assert.are.same({ "Mapping" }, names(result))
			assert.are.equals("Mapping", result.active)
			assert.is_true(build.treeTab.specList[build.treeTab.activeSpec] == build.spec, "the active tree is not the build's spec")
		end)

		it("refuses to delete the only loadout or one without a loadout named, changing nothing", function()
			local before = state()
			assert.is_truthy(fails("loadouts_set", { action = "delete", loadout = "Default" }):find("only loadout", 1, true))
			assert.is_truthy(fails("loadouts_set", { action = "delete" }):find("'loadout'", 1, true))
			assert.are.same(before, state())
		end)

		it("switches to a tagged loadout, and refuses to rename, copy or delete one", function()
			addTagged()
			local result = ok("loadouts_set", { action = "switch", loadout = "Bossing {b}" })
			assert.are.equals("Bossing {b}", result.active)
			assert.are.equals("Boss gear {b}", build.itemsTab.itemSets[build.itemsTab.activeItemSetId].title)
			local before = state()
			for _, action in ipairs({ "rename", "copy", "delete" }) do
				local args = { action = action, loadout = "Bossing {b}", name = action ~= "delete" and "Other" or nil }
				assert.is_truthy(fails("loadouts_set", args):find("tagged loadout", 1, true))
			end
			assert.are.same(before, state())
		end)

		it("refuses to delete while the dropdown shows a tagged loadout, where Path of Building fails", function()
			build:NewLoadout("Mapping")
			addTagged()
			ok("loadouts_set", { action = "switch", loadout = "Bossing {b}" })
			local before = state()
			assert.is_truthy(fails("loadouts_set", { action = "delete", loadout = "Mapping" }):find("switch to another loadout first", 1, true))
			assert.are.same(before, state())
		end)

		it("syncs the list with titles changed without it", function()
			build:NewLoadout("Mapping")
			build.treeTab.specList[2].title = "Bossing"
			build.itemsTab.itemSets[2].title = "Bossing"
			build.skillsTab.skillSets[2].title = "Bossing"
			build.configTab.configSets[2].title = "Bossing"
			markSaved()
			local result = ok("loadouts_set", { action = "sync" })
			assert.are.same({ "Default", "Bossing" }, names(result))
			assert.are.same(dropdownLoadouts(), names(result))
			assert.is_false(build.modFlag)
		end)

		it("refuses while the user has a dialog open", function()
			build:NewLoadout("Mapping")
			main:OpenMessagePopup("Busy", "A dialog of the user's")
			local before = state()
			assert.is_truthy(fails("loadouts_set", { action = "switch", loadout = "Default" }):find("dialog is open", 1, true))
			assert.are.same(before, state())
			assert.are.equals(1, #main.popups)
		end)
	end)
end)

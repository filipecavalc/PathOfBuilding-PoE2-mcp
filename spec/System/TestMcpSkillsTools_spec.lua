local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")

local registry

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
	build.skillsTab.modFlag = false
end

-- Add a group the way the Skills tab's paste does, and let the build recalculate as a frame does.
local function paste(text)
	build.skillsTab:PasteSocketGroup(text)
	build.buildFlag = true
	runCallback("OnFrame")
end

describe("MCP skills tools", function()
	before_each(function()
		if build then
			build.abortSave = true
		end
		while main.popups[1] do
			main:ClosePopup()
		end
		newBuild()
		registry = McpTools.New({ })
		assert.is_true(registry:Load("Skills", function(T)
			LoadModule("Modules/McpTools/Skills", T)
		end))
	end)

	after_each(function()
		build.abortSave = true
		while main.popups[1] do
			main:ClosePopup()
		end
	end)

	describe("skills_get", function()
		it("lists no groups for a new build, with its skill set", function()
			local result = ok("skills_get")
			assert.are.equals(0, #result.groups)
			assert.are.same({ id = 1, title = "Default" }, result.skillSet)
			assert.are.same({ { id = 1, title = "Default", active = true } }, result.skillSets)
			assert.is_nil(result.mainSkill)
		end)

		it("lists each group and its gems as the window shows them, with the gems that do nothing and why", function()
			paste("Fireball 20/0  1\nMagnified Area I 1/0  1\nPierce I 1/0 DISABLED 1\nMagnified Area 1/0  1")
			local group = ok("skills_get").groups[1]
			assert.are.equals(1, group.index)
			assert.are.equals("Fireball", group.label)
			assert.is_true(group.enabled)
			assert.is_true(group.main)
			assert.are.same({ 1, 2 }, group.weaponSets)
			assert.are.same({ index = 1, name = "Fireball", level = 20, quality = 0, enabled = true, count = 1 }, group.gems[1])
			assert.are.same({ index = 2, name = "Magnified Area I", level = 1, quality = 0, enabled = true, count = 1, support = true }, group.gems[2])
			assert.is_true(group.gems[3].inactive)
			assert.are.equals("Disabled", group.gems[3].inactiveReason)
			assert.is_false(group.gems[3].enabled)
			-- A name PoB cannot place: its own message
			assert.is_truthy(group.gems[4].error:find("Ambiguous gem name 'Magnified Area'", 1, true))
			assert.are.equals("Unsupported", group.gems[4].inactiveReason)
		end)

		it("says why a support does nothing as the group's tooltip does, and nothing where the tooltip gives no reason", function()
			paste("Fireball 20/0  1\nMagnified Area I 1/0  1\nMagnified Area II 1/0  1")
			local gems = ok("skills_get").groups[1].gems
			assert.is_true(gems[2].inactive)
			assert.are.equals("Superseded", gems[2].inactiveReason)
			assert.is_nil(gems[3].inactive)
			-- In a disabled group that is not the main one, the tooltip lists the gems without a reason
			paste("Spark 20/0  1\nMagnified Area I 1/0  1")
			build.skillsTab.controls.groupEnabled.changeFunc(false)
			build.buildFlag = true
			runCallback("OnFrame")
			local spark = ok("skills_get").groups[2]
			assert.is_false(spark.enabled)
			assert.is_true(spark.gems[2].inactive)
			assert.is_nil(spark.gems[2].inactiveReason)
		end)

		it("says when the main group counts although it is disabled, as the group list does", function()
			paste("Fireball 20/0  1")
			build.skillsTab.controls.groupEnabled.changeFunc(false)
			build.buildFlag = true
			runCallback("OnFrame")
			local group = ok("skills_get").groups[1]
			assert.is_false(group.enabled)
			assert.is_true(group.forcedActive)
		end)

		it("answers right after a change the next frame has not calculated yet", function()
			paste("Fireball 20/0  1")
			paste("Spark 20/0  1")
			build.mainSocketGroup = 2
			build.skillsTab.socketGroupList[2] = nil
			build.buildFlag = true
			local result = ok("skills_get")
			assert.are.equals(1, #result.groups)
			assert.are.equals("Fireball", result.mainSkill.groupLabel)
		end)

		it("says which groups Path of Building adds itself, and which weapon sets each group is in", function()
			local staff = new("Item"):Item("New Item\nRazor Quarterstaff\nGrants Skill: Level 1 Fireball")
			build.itemsTab:AddItem(staff, true)
			build.itemsTab.slots["Weapon 1"]:SetSelItemId(staff.id)
			paste("Spark 20/0  1")
			build.skillsTab.controls.set2Enabled.changeFunc(false)
			build.buildFlag = true
			runCallback("OnFrame")
			local groups = ok("skills_get").groups
			local granted, spark
			for _, group in ipairs(groups) do
				if group.grantedBy then
					granted = granted or group
				elseif group.label == "Spark" then
					spark = group
				end
			end
			assert.are.equals("item", granted.grantedBy.kind)
			assert.is_truthy(granted.grantedBy.name:find("Razor Quarterstaff", 1, true), granted.grantedBy.name)
			assert.is_true(granted.weaponSetsLocked)
			assert.are.same({ 1 }, spark.weaponSets)
			assert.is_nil(spark.grantedBy)
			assert.is_nil(spark.weaponSetsLocked)
		end)

		it("says which group is the default attack of a weapon", function()
			local bow = new("Item"):Item("New Item\nCrude Bow")
			build.itemsTab:AddItem(bow, true)
			build.itemsTab.slots["Weapon 1"]:SetSelItemId(bow.id)
			build.buildFlag = true
			runCallback("OnFrame")
			local group = ok("skills_get").groups[1]
			assert.are.same({ kind = "default attack" }, group.grantedBy)
			assert.is_true(group.weaponSetsLocked)
		end)

		it("reports the limits Path of Building only warns about", function()
			assert.is_nil(ok("skills_get").warnings)
			paste("Fireball 20/0  1\nAdhesive Grenades I 1/0  1\nAftershock I 1/0  1\nAlignment I 1/0  1\nAmmo Conservation I 1/0  1\nAncestral Call I 1/0  1\nArmour Break II 1/0  1")
			for _ = 1, 10 do
				paste("Spark 1/0  1")
			end
			local warnings = ok("skills_get").warnings
			assert.are.same({ "Fireball" }, warnings.tooManySupports)
			assert.are.same({ allowed = 9, groups = 11 }, warnings.tooManyGroups)
		end)

		it("reports lineage supports past the limit", function()
			paste("Fireball 20/0  1\nAhn's Citadel 1/0  1")
			paste("Spark 20/0  1\nAhn's Citadel 1/0  1")
			local lineage = ok("skills_get").warnings.tooManyLineageSupports
			assert.are.equals(1, #lineage)
			assert.are.equals(1, lineage[1].allowed)
			assert.is_truthy(lineage[1].gem:find("Ahn's Citadel", 1, true), lineage[1].gem)
		end)

		it("reads the main skill as the side bar shows it, with the choices each list offers", function()
			paste("Fireball 20/0  1")
			paste("Skeletal Sniper 20/0  1")
			local main = ok("skills_get").mainSkill
			assert.are.equals(1, main.group)
			assert.are.equals("Fireball", main.groupLabel)
			assert.are.equals("Fireball", main.activeSkill)
			assert.are.equals("Projectile", main.statSet)
			assert.are.equals(3, #main.choices.statSet)
			assert.is_nil(main.choices.activeSkill)
			assert.is_nil(main.minion)
			build.controls.mainSocketGroup.selFunc(2)
			build.buildFlag = true
			runCallback("OnFrame")
			main = ok("skills_get").mainSkill
			assert.are.equals(2, main.group)
			assert.are.equals("Skeletal Sniper", main.minion)
			assert.is_string(main.minionSkill)
			assert.are.equals(2, #main.choices.minionSkill)
			assert.is_true(ok("skills_get").groups[2].main)
		end)

		it("lists every skill set and reads the active one", function()
			paste("Fireball 20/0  1")
			local tab = build.skillsTab
			local bossing = tab:NewSkillSet(nil, "Bossing")
			tab:SetActiveSkillSet(bossing.id)
			build.buildFlag = true
			runCallback("OnFrame")
			local result = ok("skills_get")
			assert.are.same({ id = bossing.id, title = "Bossing" }, result.skillSet)
			assert.are.same({ { id = 1, title = "Default", active = false }, { id = bossing.id, title = "Bossing", active = true } }, result.skillSets)
			assert.are.equals(0, #result.groups)
		end)

		it("gives a group's tooltip text when asked, by position or label", function()
			paste("Fireball 20/0  1\nPierce I 1/0 DISABLED 1")
			paste("Spark 20/0  1")
			local details = ok("skills_get", { details = 1 }).details
			assert.are.equals(1, details.group)
			assert.are.same({ "Active Skill #1:", "Fireball 20/0", "Inactive Gems:", "Pierce I 1/0 (Disabled)" }, details.lines)
			assert.are.equals(2, ok("skills_get", { details = "spark" }).details.group)
			assert.is_truthy(fails("skills_get", { details = "Nope" }):find("1 'Fireball', 2 'Spark'", 1, true))
			assert.is_nil(ok("skills_get").details)
		end)
	end)

	describe("skills_set, groups and gems", function()
		local function group(index)
			return build.skillsTab.socketGroupList[index]
		end

		it("adds a group as the New button does, with its label and gems through the gem slots", function()
			local result = ok("skills_set", { groups = { McpProtocol.Object({ action = "add", label = "Boss", gems = {
				McpProtocol.Object({ name = "fireball", level = 18, quality = 10 }),
				McpProtocol.Object({ name = "Magnified Area I" }),
			} }) } })
			local added = group(1)
			assert.are.equals("Boss", added.label)
			assert.are.equals("Boss", build.skillsTab.controls.groupLabel.buf)
			assert.are.equals("Fireball", added.gemList[1].nameSpec)
			assert.are.equals(18, added.gemList[1].level)
			assert.are.equals(10, added.gemList[1].quality)
			assert.are.equals("Magnified Area I", added.gemList[2].nameSpec)
			assert.is_true(build:HasUnsavedChanges())
			assert.are.equals("Boss", result.groups[1].label)
			assert.are.equals("Fireball", result.groups[1].gems[1].name)
			assert.is_table(result.statChanges)
		end)

		local function change(...)
			local list = { }
			for _, item in ipairs({ ... }) do
				table.insert(list, McpProtocol.Object(item))
			end
			return { groups = list }
		end

		it("puts a group in weapon set 3 only when the build has it", function()
			paste("Fireball 20/0  1")
			local message = fails("skills_set", change({ action = "edit", group = "fireball", weaponSets = { 3 } }))
			assert.is_truthy(message:find("no weapon set 3", 1, true), message)
			assert.are.same({ 1, 2 }, ok("skills_get").groups[1].weaponSets)
			build.configTab.input.customMods = "Gain an additional Weapon Set"
			build.configTab:BuildModList()
			build.buildFlag = true
			runCallback("OnFrame")
			ok("skills_set", change({ action = "edit", group = "fireball", weaponSets = { 3 } }))
			assert.is_false(group(1).set1)
			assert.is_true(group(1).set3)
			assert.are.same({ 3 }, ok("skills_get").groups[1].weaponSets)
		end)

		it("edits a group with its own controls: label, enabled, Full DPS, weapon sets", function()
			paste("Fireball 20/0  1")
			paste("Spark 20/0  1")
			ok("skills_set", change({ action = "edit", group = "fireball", label = "Main", groupEnabled = false, includeInFullDPS = true, weaponSets = { 2 } }))
			local edited = group(1)
			assert.are.equals("Main", edited.label)
			assert.is_false(edited.enabled)
			assert.is_true(edited.includeInFullDPS)
			assert.is_false(edited.set1)
			assert.is_true(edited.set2)
			-- The window shows the group it changed
			assert.are.equals(edited, build.skillsTab.displayGroup)
		end)

		it("refuses weapon sets the window's checkboxes do not allow", function()
			local bow = new("Item"):Item("New Item\nCrude Bow")
			build.itemsTab:AddItem(bow, true)
			build.itemsTab.slots["Weapon 1"]:SetSelItemId(bow.id)
			build.buildFlag = true
			runCallback("OnFrame")
			assert.is_truthy(fails("skills_set", change({ action = "edit", group = 1, weaponSets = { 2 } })):find("weapon set", 1, true))
		end)

		it("moves a group as dragging it does, and the main skill follows it", function()
			paste("Fireball 20/0  1")
			paste("Spark 20/0  1")
			paste("Arc 20/0  1")
			build.mainSocketGroup = 1
			ok("skills_set", change({ action = "edit", group = "Fireball", moveTo = 3 }))
			assert.are.equals("Fireball", group(3).gemList[1].nameSpec)
			assert.are.equals("Spark", group(1).gemList[1].nameSpec)
			assert.are.equals(3, build.mainSocketGroup)
			-- As after a drag, nothing stays selected in the list
			assert.is_nil(build.skillsTab.controls.groupList.selValue)
		end)

		it("deletes a group, answering the window's confirmation, and never one Path of Building adds itself", function()
			paste("Fireball 20/0  1")
			paste("Spark 20/0  1")
			build.mainSocketGroup = 2
			ok("skills_set", change({ action = "delete", group = 1 }))
			assert.are.equals(1, #build.skillsTab.socketGroupList)
			assert.are.equals("Spark", group(1).gemList[1].nameSpec)
			assert.are.equals(1, build.mainSocketGroup)
			assert.is_nil(main.popups[1])
			local bow = new("Item"):Item("New Item\nCrude Bow")
			build.itemsTab:AddItem(bow, true)
			build.itemsTab.slots["Weapon 1"]:SetSelItemId(bow.id)
			build.buildFlag = true
			runCallback("OnFrame")
			local generated
			for index, socketGroup in ipairs(build.skillsTab.socketGroupList) do
				if socketGroup.source then
					generated = index
				end
			end
			local message = fails("skills_set", change({ action = "delete", group = generated }))
			assert.is_truthy(message:find("adds this group itself", 1, true), message)
		end)

		it("adds, changes and deletes gems with their slot's controls", function()
			paste("Fireball 20/0  1\nMagnified Area I 1/0  1")
			ok("skills_set", change(
				{ action = "add_gem", group = 1, name = "Pierce I", enabled = false },
				{ action = "edit_gem", group = 1, gem = "fireball", level = 15, quality = 5, count = 2, corruption = "+1 to Gem Level" },
				{ action = "edit_gem", group = 1, gem = 2, name = "Magnified Area II" },
				{ action = "delete_gem", group = 1, gem = 3 }
			))
			local gems = group(1).gemList
			assert.are.equals(2, #gems)
			assert.are.equals(15, gems[1].level)
			assert.are.equals(5, gems[1].quality)
			assert.are.equals(2, gems[1].count)
			assert.are.equals(1, gems[1].corruptLevel)
			assert.are.equals("Magnified Area II", gems[2].nameSpec)
		end)

		it("asks which gem an ambiguous name means, and suggests names for an unknown one", function()
			paste("Fireball 20/0  1")
			local ambiguous = fails("skills_set", change({ action = "add_gem", group = 1, name = "Magnified Area" }))
			assert.is_truthy(ambiguous:find("Magnified Area I", 1, true), ambiguous)
			local unknown = fails("skills_set", change({ action = "add_gem", group = 1, name = "Magnifyed Area" }))
			assert.is_truthy(unknown:find("Unrecognised", 1, true), unknown)
			assert.is_truthy(unknown:find("Magnified Area I", 1, true), unknown)
		end)

		it("refuses what the window's controls do not allow on gems", function()
			local staff = new("Item"):Item("New Item\nRazor Quarterstaff\nGrants Skill: Level 1 Fireball")
			build.itemsTab:AddItem(staff, true)
			build.itemsTab.slots["Weapon 1"]:SetSelItemId(staff.id)
			paste("Spark 20/0  1\nMagnified Area I 1/0  1")
			local granted
			for index, socketGroup in ipairs(build.skillsTab.socketGroupList) do
				if socketGroup.sourceItem then
					granted = index
				end
			end
			assert.is_truthy(fails("skills_set", change({ action = "edit_gem", group = granted, gem = 1, level = 5 })):find("adds this gem itself", 1, true))
			assert.is_truthy(fails("skills_set", change({ action = "delete_gem", group = granted, gem = 1 })):find("adds this gem itself", 1, true))
			-- Supports can still go into it
			ok("skills_set", change({ action = "add_gem", group = granted, name = "Magnified Area I" }))
			assert.is_truthy(fails("skills_set", change({ action = "edit_gem", group = "spark", gem = 2, count = 2 })):find("support gem has no count", 1, true))
			-- Fields go with the gem a name change puts in the slot
			assert.is_truthy(fails("skills_set", change({ action = "edit_gem", group = "spark", gem = 1, name = "Pierce I", count = 2 })):find("support gem has no count", 1, true))
			assert.is_truthy(fails("skills_set", change({ action = "edit_gem", group = "spark", gem = 1, count = 1234.5 })):find("5 characters", 1, true))
		end)

		it("deletes a group added earlier in the same call", function()
			ok("skills_set", change({ action = "add", label = "Temp", gems = { { name = "Fireball" } } }, { action = "delete", group = "Temp" }))
			assert.are.equals(0, #build.skillsTab.socketGroupList)
			assert.is_nil(main.popups[1])
		end)

		it("checks every change before making any", function()
			paste("Fireball 20/0  1")
			markSaved()
			local message = fails("skills_set", change(
				{ action = "edit", group = 1, label = "Renamed" },
				{ action = "add", label = "New" },
				{ action = "add_gem", group = "New", name = "Spark" },
				{ action = "edit_gem", group = 3, gem = 1, level = 2 }
			))
			assert.is_truthy(message:find("groups[3]", 1, true), message)
			assert.are.equals("", group(1).label)
			assert.are.equals(1, #build.skillsTab.socketGroupList)
			assert.is_falsy(build:HasUnsavedChanges())
		end)

		it("leaves the build saved when nothing changes", function()
			paste("Fireball 20/0  1")
			markSaved()
			ok("skills_set", change({ action = "edit", group = 1, groupEnabled = true, weaponSets = { 1, 2 } }, { action = "edit_gem", group = 1, gem = 1, level = 20 }))
			assert.is_falsy(build:HasUnsavedChanges())
		end)

		it("reports the limits Path of Building only warns about after the change", function()
			local result = ok("skills_set", change({ action = "add", gems = {
				{ name = "Fireball" }, { name = "Adhesive Grenades I" }, { name = "Aftershock I" }, { name = "Alignment I" },
				{ name = "Ammo Conservation I" }, { name = "Ancestral Call I" }, { name = "Armour Break II" },
			} }))
			assert.are.same({ "Fireball" }, result.warnings.tooManySupports)
		end)
	end)

	describe("skills_set, main skill", function()
		local function mainSkill(fields)
			return { mainSkill = McpProtocol.Object(fields) }
		end

		-- Make a group the main one as the side bar's group list does, and let a frame pass.
		local function makeMain(index)
			build.controls.mainSocketGroup.selFunc(index)
			build.buildFlag = true
			runCallback("OnFrame")
		end

		before_each(function()
			paste("Fireball 20/0  1")
			paste("Skeletal Sniper 20/0  1")
		end)

		it("picks the main group as the side bar's group list does", function()
			local result = ok("skills_set", mainSkill({ group = "skeletal sniper" }))
			assert.are.equals(2, build.mainSocketGroup)
			assert.are.equals(2, result.mainSkill.group)
			assert.is_true(build:HasUnsavedChanges())
		end)

		it("picks the stat set and the active skill as their lists do", function()
			local choices = ok("skills_get").mainSkill.choices
			ok("skills_set", mainSkill({ statSet = choices.statSet[2] }))
			assert.are.equals(2, build.controls.statSet.selIndex)
			paste("Arc 20/0  1\nSpark 20/0  1")
			ok("skills_set", mainSkill({ group = 3, activeSkill = "Spark" }))
			assert.are.equals(2, build.skillsTab.socketGroupList[3].mainActiveSkill)
		end)

		it("takes a choice that only appears after an earlier one in the same call", function()
			makeMain(2)
			local minionSkills = ok("skills_get").mainSkill.choices.minionSkill
			makeMain(1)
			local result = ok("skills_set", mainSkill({ group = 2, minionSkill = minionSkills[2] }))
			assert.are.equals(2, build.mainSocketGroup)
			assert.are.equals(minionSkills[2], result.mainSkill.minionSkill)
		end)

		it("refuses a choice the side bar does not offer, listing what it does, and changes nothing", function()
			markSaved()
			local message = fails("skills_set", mainSkill({ group = 2, statSet = "Nope" }))
			assert.is_truthy(message:find("'Nope'", 1, true), message)
			assert.is_truthy(message:find("Minion Info", 1, true), message)
			assert.are.equals(1, build.mainSocketGroup)
			assert.is_falsy(build:HasUnsavedChanges())
			assert.is_truthy(fails("skills_set", mainSkill({ stages = 3 })):find("does not show", 1, true))
		end)

		it("never picks a list's placeholder, such as a spectre list without spectres", function()
			paste("Spectre 20/0  1")
			makeMain(3)
			local message = fails("skills_set", mainSkill({ minion = "<No spectres in build>" }))
			assert.is_truthy(message:find("There are no minion choices", 1, true), message)
			-- A minion the list offers is fine
			makeMain(2)
			ok("skills_set", mainSkill({ minion = "Skeletal Sniper" }))
		end)

		it("picks the main group by position among groups changed in the same call, and only the group", function()
			ok("skills_set", { groups = { McpProtocol.Object({ action = "add", gems = { McpProtocol.Object({ name = "Spark" }) } }) },
				mainSkill = McpProtocol.Object({ group = 3 }) })
			assert.are.equals(3, build.mainSocketGroup)
			assert.is_truthy(fails("skills_set", { groups = { McpProtocol.Object({ action = "edit", group = 1, label = "Renamed" }) },
				mainSkill = McpProtocol.Object({ group = "Renamed" }) }):find("by its position", 1, true))
			local message = fails("skills_set", { groups = { McpProtocol.Object({ action = "edit", group = 1, label = "Renamed" }) },
				mainSkill = McpProtocol.Object({ statSet = "Projectile" }) })
			assert.is_truthy(message:find("second call", 1, true), message)
			assert.are.equals("", build.skillsTab.socketGroupList[1].label)
		end)

		it("leaves the build saved when every choice is already made", function()
			markSaved()
			ok("skills_set", mainSkill({ group = 1, activeSkill = "Fireball" }))
			assert.is_falsy(build:HasUnsavedChanges())
		end)
	end)

	describe("skills_set, skill sets", function()
		local function withSet(fields, extra)
			local args = extra or { }
			args.set = McpProtocol.Object(fields)
			return args
		end
		local function titles()
			local list = { }
			for _, skillSet in ipairs(ok("skills_get").skillSets) do
				table.insert(list, skillSet.title)
			end
			return list
		end

		it("switches the active set as the set selector does, by title or id", function()
			local tab = build.skillsTab
			local bossing = tab:NewSkillSet(nil, "Bossing")
			markSaved()
			local result = ok("skills_set", withSet({ action = "switch", target = "bossing" }))
			assert.are.equals(bossing.id, tab.activeSkillSetId)
			assert.is_true(build:HasUnsavedChanges())
			assert.are.same({ id = bossing.id, title = "Bossing" }, result.skillSet)
			assert.is_truthy(result.setChange:find("Bossing", 1, true))
			ok("skills_set", withSet({ action = "switch", target = 1 }))
			markSaved()
			ok("skills_set", withSet({ action = "switch", target = 1 }))
			assert.is_falsy(build:HasUnsavedChanges())
		end)

		it("creates a set, which becomes active, and makes the group changes in the same call in it", function()
			paste("Fireball 20/0  1")
			local result = ok("skills_set", withSet({ action = "new", name = "Bossing" },
				{ groups = { McpProtocol.Object({ action = "add", gems = { McpProtocol.Object({ name = "Spark" }) } }) } }))
			assert.are.equals("Bossing", result.skillSet.title)
			assert.is_truthy(result.setChange:find("active", 1, true))
			assert.are.equals(1, #build.skillsTab.socketGroupList)
			assert.are.equals("Spark", build.skillsTab.socketGroupList[1].gemList[1].nameSpec)
			assert.are.equals("Fireball", build.skillsTab.skillSets[1].socketGroupList[1].gemList[1].nameSpec)
		end)

		it("copies a set with its groups, renames and deletes sets, but never the last", function()
			paste("Fireball 20/0  1")
			local copy = ok("skills_set", withSet({ action = "copy", name = "Mapping" })).skillSet
			assert.are.equals("Mapping", copy.title)
			assert.are.equals("Fireball", build.skillsTab.socketGroupList[1].gemList[1].nameSpec)
			-- Without a name: the tab's own title for a copy
			assert.are.equals("Mapping (Copy)", ok("skills_set", withSet({ action = "copy" })).skillSet.title)
			ok("skills_set", withSet({ action = "rename", target = 1, name = "Leveling" }))
			assert.are.same({ "Leveling", "Mapping", "Mapping (Copy)" }, titles())
			ok("skills_set", withSet({ action = "delete", target = "Mapping (Copy)" }))
			ok("skills_set", withSet({ action = "delete", target = "Mapping" }))
			assert.is_truthy(fails("skills_set", withSet({ action = "delete", target = "Leveling" })):find("last", 1, true))
		end)

		it("copies after a delete without replacing another set", function()
			ok("skills_set", withSet({ action = "new", name = "A" }))
			ok("skills_set", withSet({ action = "new", name = "B" }))
			ok("skills_set", withSet({ action = "delete", target = "A" }))
			ok("skills_set", withSet({ action = "copy", target = 1, name = "C" }))
			assert.are.same({ "Default", "B", "C" }, titles())
		end)

		it("refuses a blank or too long name, and asks for the id when two sets share a title", function()
			assert.is_truthy(fails("skills_set", withSet({ action = "new", name = " " })):find("blank", 1, true))
			assert.is_truthy(fails("skills_set", withSet({ action = "new", name = string.rep("x", 101) })):find("100", 1, true))
			ok("skills_set", withSet({ action = "new", name = "Same" }))
			ok("skills_set", withSet({ action = "new", name = "Same" }))
			assert.is_truthy(fails("skills_set", withSet({ action = "switch", target = "same" })):find("ids 2, 3", 1, true))
		end)

		it("checks group changes against the set the action leaves active, and changes nothing when anything is refused", function()
			paste("Fireball 20/0  1")
			markSaved()
			local message = fails("skills_set", withSet({ action = "new", name = "Bossing" },
				{ groups = { McpProtocol.Object({ action = "edit", group = 1, label = "x" }) } }))
			assert.is_truthy(message:find("There are no skill groups", 1, true), message)
			assert.are.equals(1, #build.skillsTab.skillSetOrderList)
			assert.is_falsy(build:HasUnsavedChanges())
			assert.is_truthy(fails("skills_set", withSet({ action = "switch", target = "Nope" })):find("No skill set is 'Nope'", 1, true))
			-- The main skill's lists follow the set made active: only its group can be chosen
			assert.is_truthy(fails("skills_set", withSet({ action = "new", name = "X" }, { mainSkill = McpProtocol.Object({ statSet = 1 }) }))
				:find("second call", 1, true))
			assert.are.equals(1, #build.skillsTab.skillSetOrderList)
		end)

		it("makes the set before the deleted active one active, as the Manage dialog does", function()
			ok("skills_set", withSet({ action = "new", name = "A" }))
			ok("skills_set", withSet({ action = "new", name = "B" }))
			ok("skills_set", withSet({ action = "switch", target = "A" }))
			local result = ok("skills_set", withSet({ action = "delete", target = "A" }))
			assert.are.equals("Default", result.skillSet.title)
			assert.is_truthy(result.setChange:find("'Default' is the active set", 1, true))
		end)

		it("leaves the groups Path of Building adds itself to a second call after the active set changes", function()
			local bow = new("Item"):Item("New Item\nCrude Bow")
			build.itemsTab:AddItem(bow, true)
			build.itemsTab.slots["Weapon 1"]:SetSelItemId(bow.id)
			build.buildFlag = true
			runCallback("OnFrame")
			ok("skills_set", withSet({ action = "copy", name = "Copy" }))
			ok("skills_set", withSet({ action = "switch", target = 1 }))
			local message = fails("skills_set", withSet({ action = "switch", target = "Copy" }, { groups = { McpProtocol.Object({ action = "edit", group = 1, label = "x" }) } }))
			assert.is_truthy(message:find("second call", 1, true), message)
			assert.are.equals(1, build.skillsTab.activeSkillSetId)
			-- Without a set action, the same change is allowed
			ok("skills_set", { groups = { McpProtocol.Object({ action = "edit", group = 1, label = "x" }) } })
		end)
	end)

	describe("skills_rank_supports", function()
		-- Call the ranking as the client does, and let frames pass until it answers.
		local function rank(args, beforeFrame)
			local def = registry.tools.find("skills_rank_supports")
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

		-- A clock that moves 60 ms on every reading, so the selector stops after each candidate.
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

		local function ranked(args)
			local result, message = rank(args)
			assert.is_truthy(result, tostring(message))
			return result
		end

		it("ranks supports by what adding each would give, as the gem selector's Sort by DPS works it out", function()
			paste("Fireball 20/0  1")
			local result = ranked({ group = 1 })
			assert.are.equals("Combined DPS", result.stat.label)
			assert.is_true(#result.gems > 5)
			for i = 2, #result.gems do
				assert.is_true(result.gems[i - 1].value >= result.gems[i].value)
			end
			-- Adding the best one gives the build what the ranking said
			local best = result.gems[1]
			assert.is_true(best.value > result.stat.current, best.name)
			paste("Fireball 20/0  1\n" .. best.name .. " 1/0  1")
			build.skillsTab.socketGroupList[1].enabled = false
			build.mainSocketGroup = 2
			build.buildFlag = true
			runCallback("OnFrame")
			local actual = build.calcsTab.mainOutput.CombinedDPS
			assert.is_true(math.abs(actual - best.value) <= math.max(1, actual * 0.001), best.name .. ": " .. actual .. " vs " .. best.value)
		end)

		it("leaves the build and the Skills tab as they were", function()
			paste("Fireball 20/0  1\nMagnified Area I 1/0  1")
			paste("Spark 20/0  1")
			markSaved()
			local xml = build:SaveDB("code")
			local shown = build.skillsTab.displayGroup
			ranked({ group = "fireball", gem = 2 })
			assert.are.equals(xml, build:SaveDB("code"))
			assert.is_falsy(build:HasUnsavedChanges())
			assert.are.equals(shown, build.skillsTab.displayGroup)
		end)

		it("narrows the candidates with the gem selector's search, ranks by another stat, and replaces a gem", function()
			paste("Fireball 20/0  1\nMagnified Area I 1/0  1")
			local all = ranked({ group = 1 })
			local fire = ranked({ group = 1, search = "fire" })
			assert.is_true(fire.page.total < all.page.total, fire.page.total .. " of " .. all.page.total)
			local pierce = ranked({ group = 1, search = "pierce" })
			for _, gem in ipairs(pierce.gems) do
				assert.is_truthy(gem.name:lower():find("pierce", 1, true), gem.name)
			end
			assert.are.equals("Full DPS", ranked({ group = 1, stat = "full dps" }).stat.label)
			assert.is_truthy(select(2, rank({ group = 1, stat = "Nope" })):find("Combined DPS", 1, true))
			local replacing = ranked({ group = 1, gem = "Magnified Area I" })
			assert.are.equals("Magnified Area I", replacing.replaces)
			assert.is_nil(all.replaces)
		end)

		it("spreads the calculation over frames, leaving the Skills tab as it was between them", function()
			paste("Fireball 20/0  1")
			paste("Spark 20/0  1")
			local inOneFrame = ranked({ group = 1, search = "fire" })
			slowClock()
			local shown = build.skillsTab.displayGroup
			local frames = 0
			local result = assert(rank({ group = 1, search = "fire" }, function(frame)
				frames = frame
				assert.are.equals(shown, build.skillsTab.displayGroup)
			end))
			assert.is_true(frames > 3, "frames: " .. frames)
			assert.are.same(inOneFrame.gems, result.gems)
		end)

		it("keeps a change made to the group while it runs, and stops", function()
			paste("Fireball 20/0  1\nMagnified Area I 1/0  1")
			slowClock()
			local result, message = rank({ group = 1 }, function(frame)
				if frame == 2 then
					local tab = build.skillsTab
					tab:SetDisplayGroup(tab.socketGroupList[1])
					tab.gemSlots[1].level:SetText("15", true)
				end
			end)
			assert.is_nil(result)
			assert.is_truthy(message:find("changed", 1, true), message)
			assert.are.equals(15, build.skillsTab.socketGroupList[1].gemList[1].level)
		end)

		it("leaves the build as it was when it stops part-way, replacing a gem", function()
			paste("Fireball 20/0  1\nMagnified Area I 1/0  1")
			markSaved()
			local xml = build:SaveDB("code")
			slowClock()
			local result = rank({ group = 1, gem = 1 }, function(frame)
				if frame == 3 then
					build.buildFlag = true
				end
			end)
			assert.is_nil(result)
			build.buildFlag = false
			assert.are.equals(xml, build:SaveDB("code"))
			assert.is_falsy(build:HasUnsavedChanges())
		end)

		it("stops when another build is opened while it runs", function()
			paste("Fireball 20/0  1")
			slowClock()
			local result, message = rank({ group = 1 }, function(frame)
				if frame == 1 then
					build.abortSave = true
					newBuild()
				end
			end)
			assert.is_nil(result)
			assert.is_truthy(message:find("changed", 1, true), message)
		end)

		it("puts the supports that apply first, as the selector does, and takes only what its search box takes", function()
			paste("Fireball 20/0  1")
			local result = ranked({ group = 1, limit = 200 })
			local seenOther = false
			for _, gem in ipairs(result.gems) do
				if not gem.canSupport then
					seenOther = true
				else
					assert.is_false(seenOther, gem.name)
				end
			end
			local odd = ranked({ group = 1, search = "fire(%" })
			assert.are.equals("fire", odd.search)
		end)

		it("says when the group ranked is not the main skill, whose values these are", function()
			paste("Fireball 20/0  1")
			paste("Spark 20/0  1")
			assert.is_nil(ranked({ group = 1, limit = 1 }).note)
			local other = ranked({ group = 2, limit = 1 })
			assert.is_truthy(other.note and other.note:find("not the main skill", 1, true), other.note)
		end)

		it("pages the ranking", function()
			paste("Fireball 20/0  1")
			local first = ranked({ group = 1, limit = 3 })
			assert.are.equals(3, #first.gems)
			local second = ranked({ group = 1, limit = 3, offset = 3 })
			assert.are_not.equals(first.gems[1].name, second.gems[1].name)
		end)

		it("stops when the build changes while it runs, and never answers with numbers for the old build", function()
			paste("Fireball 20/0  1")
			local result, message = rank({ group = 1 }, function(frame)
				if frame == 0 then
					build.characterLevel = 30
					build.buildFlag = true
					build:ProcessBuildFlag()
				end
			end)
			assert.is_nil(result)
			assert.is_truthy(message:find("changed", 1, true), message)
		end)
	end)
end)

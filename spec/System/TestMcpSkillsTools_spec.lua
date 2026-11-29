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
			paste("Fireball 20/0  1\nAdhesive Grenades I 1/0  1\nAftershock I 1/0  1\nAlignment I 1/0  1\nAmmo Conservation I 1/0  1\nAncestral Call I 1/0  1\nArmour Break I 1/0  1")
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
end)

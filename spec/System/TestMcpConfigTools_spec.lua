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

-- Change options the way a click in the Configuration tab does.
local function tick(var, state)
	local control = build.configTab.varControls[var]
	control.state = state
	control.changeFunc(state)
end

local function type_(var, text)
	build.configTab.varControls[var]:SetText(text, true)
end

local function pick(var, label)
	local control = build.configTab.varControls[var]
	for index, entry in ipairs(control.list) do
		if entry.label == label then
			control.selIndex = index
			control.selFunc(index, entry)
			return
		end
	end
	error("no choice " .. label)
end

local function byVar(options)
	local found = { }
	for _, option in ipairs(options) do
		found[option.var] = option
	end
	return found
end

describe("MCP config tools", function()
	before_each(function()
		if build then
			build.abortSave = true
		end
		while main.popups[1] do
			main:ClosePopup()
		end
		newBuild()
		registry = McpTools.New({ })
		assert.is_true(registry:Load("Config", function(T)
			LoadModule("Modules/McpTools/Config", T)
		end))
	end)

	after_each(function()
		build.abortSave = true
		while main.popups[1] do
			main:ClosePopup()
		end
	end)

	describe("config_get", function()
		it("lists nothing for a new build, with its configuration set and custom modifier group", function()
			local result = ok("config_get")
			assert.are.equals("changed from default", result.listed)
			assert.are.equals(0, #result.options)
			assert.are.same({ id = 1, title = "Default" }, result.configSet)
			assert.are.same({ { id = 1, title = "Default", active = true } }, result.configSets)
			assert.are.same({ { index = 1, title = "Default", enabled = true, text = "" } }, result.customModifiers)
		end)

		it("lists options changed in the window, with lists by the label the window shows", function()
			tick("buffOnslaught", true)
			type_("enemyPhysicalReduction", "20")
			pick("resistancePenalty", "Act 2 (-10%)")
			build:ProcessBuildFlag()
			local options = byVar(ok("config_get").options)
			assert.are.same({ var = "buffOnslaught", label = "Do you have Onslaught?", section = "When In Combat", type = "check",
				value = true, default = false, shown = true }, options.buffOnslaught)
			assert.are.same({ var = "enemyPhysicalReduction", label = "Enemy Phys. Damage Reduction", section = "Enemy Stats",
				type = "integer", value = 20, default = 0, shown = true }, options.enemyPhysicalReduction)
			local penalty = options.resistancePenalty
			assert.are.equals("Act 2 (-10%)", penalty.value)
			assert.are.equals("Endgame (-60%)", penalty.default)
			assert.are.equals("General", penalty.section)
			assert.are.same({ "Act 1 (0%)", "Act 2 (-10%)", "Act 3 (-20%)", "Act 4 (-30%)", "Act 5 (-40%)", "Act 6 (-50%)", "Endgame (-60%)" },
				penalty.choices)
		end)

		it("finds options by label, var or section, changed or not", function()
			local result = ok("config_get", { search = "onslaught" })
			assert.are.equals("matching", result.listed)
			local options = byVar(result.options)
			assert.is_false(options.buffOnslaught.value)
			assert.is_truthy(byVar(ok("config_get", { search = "enemyPhysicalReduction" }).options).enemyPhysicalReduction)
			local section = ok("config_get", { search = "enemy stats", limit = 200 })
			assert.is_truthy(byVar(section.options).enemyPhysicalReduction)
			for _, option in ipairs(section.options) do
				assert.is_truthy(option.section == "Enemy Stats" or option.label:lower():find("enemy stats", 1, true) or option.var:lower():find("enemy stats", 1, true))
			end
		end)

		it("pages through every option", function()
			local count = 0
			for _, data in ipairs(require("Modules.ConfigOptions")) do
				if data.var then
					count = count + 1
				end
			end
			local first = ok("config_get", { all = true })
			assert.are.equals("all", first.listed)
			assert.are.equals(count, first.page.total)
			assert.are.equals(50, #first.options)
			assert.are.equals(50, first.page.next_offset)
			local last = ok("config_get", { all = true, offset = count - 3 })
			assert.are.equals(3, #last.options)
			assert.is_nil(last.page.next_offset)
		end)

		it("names the skill a Skill Options entry belongs to, and finds it by that name", function()
			local options = byVar(ok("config_get", { search = "eldritch empowerment" }).options)
			local sacrifice = options.eldritchEmpowermentSacrifice
			assert.are.equals("Are you Sacrificing?", sacrifice.label)
			assert.are.equals("Eldritch Empowerment", sacrifice.heading)
			assert.are.equals("Skill Options", sacrifice.section)
		end)

		it("reports the values Path of Building fills in by itself as automatic, and compares with them", function()
			local fire = byVar(ok("config_get", { search = "enemyFireResist" }).options).enemyFireResist
			assert.are.equals(50, fire.value)
			assert.is_true(fire.automatic)
			assert.are.equals(50, fire.default)
			assert.are.equals(0, #ok("config_get").options)
			type_("enemyFireResist", "40")
			build:ProcessBuildFlag()
			fire = byVar(ok("config_get").options).enemyFireResist
			assert.are.equals(40, fire.value)
			assert.are.equals(50, fire.default)
			assert.is_nil(fire.automatic)
			-- Typing the automatic value in is no change, as the window sees it
			type_("enemyFireResist", "50")
			build:ProcessBuildFlag()
			assert.is_nil(byVar(ok("config_get").options).enemyFireResist)
		end)

		it("does not list an option set back to its default", function()
			tick("buffOnslaught", true)
			tick("buffOnslaught", false)
			pick("resistancePenalty", "Act 2 (-10%)")
			pick("resistancePenalty", "Endgame (-60%)")
			build:ProcessBuildFlag()
			assert.are.equals(0, #ok("config_get").options)
		end)

		it("says which options this build does not use; the window shows those that are set anyway, in red", function()
			local arc = byVar(ok("config_get", { search = "arcLightningInfused" }).options).arcLightningInfused
			assert.is_false(arc.shown)
			assert.is_nil(arc.invalid)
			tick("arcLightningInfused", true)
			build:ProcessBuildFlag()
			arc = byVar(ok("config_get").options).arcLightningInfused
			assert.is_true(arc.shown)
			assert.is_true(arc.invalid)
		end)

		it("reports an option that hides itself when invalid as not shown", function()
			type_("enemyDamageRollRange", "50")
			build:ProcessBuildFlag()
			local range = byVar(ok("config_get").options).enemyDamageRollRange
			assert.is_true(range.invalid)
			assert.is_false(range.shown)
		end)

		it("ignores the window's own search box and Show All button", function()
			finally(function()
				build.configTab.controls.search:SetText("")
				build.configTab.toggleConfigs = false
			end)
			build.configTab.controls.search:SetText("zzz")
			build.configTab.toggleConfigs = true
			local options = byVar(ok("config_get", { search = "onslaught" }).options)
			assert.is_true(options.buffOnslaught.shown)
			assert.is_false(byVar(ok("config_get", { search = "arcLightningInfused" }).options).arcLightningInfused.shown)
		end)

		it("lists every configuration set and reads the active one", function()
			local tab = build.configTab
			local second = tab:NewConfigSet(nil, "Bossing")
			tab:SetActiveConfigSet(second.id)
			build:ProcessBuildFlag()
			assert.are.equals(0, #ok("config_get").options)
			tick("buffOnslaught", true)
			build:ProcessBuildFlag()
			local result = ok("config_get")
			assert.are.same({ id = second.id, title = "Bossing" }, result.configSet)
			assert.are.same({ { id = 1, title = "Default", active = false }, { id = second.id, title = "Bossing", active = true } }, result.configSets)
			assert.is_truthy(byVar(result.options).buffOnslaught)
			tab:SetActiveConfigSet(1)
			build:ProcessBuildFlag()
			assert.are.equals(0, #ok("config_get").options)
		end)

		it("lists the active set's custom modifier groups as the window has them", function()
			local tab = build.configTab
			tab.controls.customModsAddBlock.onClick()
			local blocks = tab.customModsBlockControls
			blocks[1].controls.textEdit:SetText("10% increased Damage", true)
			blocks[2].controls.titleEdit:SetText("Bossing", true)
			blocks[2].controls.textEdit:SetText("+20 to Strength", true)
			blocks[2].controls.enableCheck.state = false
			blocks[2].controls.enableCheck.changeFunc(false)
			build:ProcessBuildFlag()
			assert.are.same({
				{ index = 1, title = "Default", enabled = true, text = "10% increased Damage" },
				{ index = 2, title = "Bossing", enabled = false, text = "+20 to Strength" },
			}, ok("config_get").customModifiers)
		end)
	end)
end)

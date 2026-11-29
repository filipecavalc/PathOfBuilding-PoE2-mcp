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

-- A JSON object argument, as the protocol decodes one.
local function object(t)
	return McpProtocol.Object(t)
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

-- The label of the entry a list option's dropdown shows.
local function selectedLabel(var)
	local control = build.configTab.varControls[var]
	return control.list[control.selIndex].label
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

	describe("config_set", function()
		it("ticks a check option through its checkbox, and reports what changed", function()
			local result = ok("config_set", { options = object({ buffOnslaught = true }) })
			assert.is_true(build.configTab.varControls.buffOnslaught.state)
			assert.is_true(build:HasUnsavedChanges())
			assert.are.same({ id = 1, title = "Default" }, result.configSet)
			local changed = result.changed[1]
			assert.are.equals("buffOnslaught", changed.var)
			assert.is_true(changed.value)
			assert.is_false(changed.previous)
			assert.is_truthy(byVar(ok("config_get").options).buffOnslaught)
		end)

		it("types numbers into their box, and picks list entries by the label shown or by value", function()
			local tab = build.configTab
			local result = ok("config_set", { options = object({ enemyPhysicalReduction = 20, enemyFireResist = -20, detonateDeadCorpseLife = 3000,
				linkedSourceRate = 1.5, resistancePenalty = "act 2 (-10%)" }) })
			assert.are.equals("20", tab.varControls.enemyPhysicalReduction.buf)
			assert.are.equals("-20", tab.varControls.enemyFireResist.buf)
			assert.are.equals("3000", tab.varControls.detonateDeadCorpseLife.buf)
			assert.are.equals("1.5", tab.varControls.linkedSourceRate.buf)
			assert.are.equals("Act 2 (-10%)", selectedLabel("resistancePenalty"))
			local options = byVar(result.changed)
			assert.are.equals(20, options.enemyPhysicalReduction.value)
			assert.are.equals(0, options.enemyPhysicalReduction.previous)
			assert.are.equals(-20, options.enemyFireResist.value)
			assert.are.equals(50, options.enemyFireResist.previous)
			assert.are.equals("Act 2 (-10%)", options.resistancePenalty.value)
			assert.are.equals("Endgame (-60%)", options.resistancePenalty.previous)
			ok("config_set", { options = object({ resistancePenalty = -30 }) })
			assert.are.equals("Act 4 (-30%)", byVar(ok("config_get").options).resistancePenalty.value)
		end)

		it("finds options by the label shown, ignoring case, and says which options an ambiguous or unknown name could be", function()
			local options = byVar(ok("config_set", { options = object({ ["enemy fire resistance:"] = 40, ["DO YOU HAVE ONSLAUGHT?"] = true }) }).changed)
			assert.are.equals(40, options.enemyFireResist.value)
			assert.is_true(options.buffOnslaught.value)
			local ambiguous = fails("config_set", { options = object({ ["Enable buffs"] = false }) })
			assert.is_truthy(ambiguous:find("raiseSpectreEnableBuffs", 1, true))
			assert.is_truthy(ambiguous:find("summonCompanionEnableBuffs", 1, true))
			local unknown = ok("config_set", { options = object({ buffOnslaught = false, ["onslaught buff"] = true }) }).rejected[1]
			assert.are.equals("onslaught buff", unknown.option)
			assert.are.equals("buffOnslaught", unknown.closest[1].var)
		end)

		it("rejects each value the window would not take, with the reason, and still applies the others", function()
			local tab = build.configTab
			local result = ok("config_set", { options = object({
				buffOnslaught = true,
				conditionLowLife = "yes",
				enemyFireResist = "lots",
				enemyPhysicalReduction = 2.5,
				detonateDeadCorpseLife = -5,
				linkedSourceRate = -1,
				enemyArmour = 12345678,
				resistancePenalty = "Act 9",
			}) })
			assert.are.equals(1, #result.changed)
			assert.are.equals("buffOnslaught", result.changed[1].var)
			assert.are.equals(7, #result.rejected)
			local rejected = { }
			for _, rejection in ipairs(result.rejected) do
				rejected[rejection.option] = rejection
			end
			assert.is_truthy(rejected.conditionLowLife.reason:find("true or false", 1, true))
			assert.is_truthy(rejected.enemyFireResist.reason:find("number", 1, true))
			assert.is_truthy(rejected.enemyPhysicalReduction.reason:find("whole", 1, true))
			assert.is_truthy(rejected.detonateDeadCorpseLife.reason:find("negative", 1, true))
			assert.is_truthy(rejected.linkedSourceRate.reason:find("negative", 1, true))
			assert.is_truthy(rejected.enemyArmour.reason:find("7 characters", 1, true))
			assert.are.equals("Act 1 (0%)", rejected.resistancePenalty.choices[1])
			assert.are.equals("", tab.varControls.enemyArmour.buf)
			assert.are.equals("Endgame (-60%)", selectedLabel("resistancePenalty"))
		end)

		it("fails, changing nothing, when every value is rejected", function()
			local message = fails("config_set", { options = object({ resistancePenalty = "Act 9", conditionLowLife = 1, buffOnslaught = false }) })
			assert.is_truthy(message:find("Nothing was changed. Already so: buffOnslaught.", 1, true))
			assert.is_truthy(message:find("Act 1 (0%)", 1, true))
			assert.is_truthy(message:find("true or false", 1, true))
			assert.is_falsy(build:HasUnsavedChanges())
		end)

		it("leaves the build saved when every option already has the value", function()
			ok("config_set", { options = object({ enemyPhysicalReduction = 20 }) })
			build.modFlag = false
			build.configTab.modFlag = false
			-- enemyFireResist's box is empty and shows the automatic 50
			local result = ok("config_set", { options = object({ buffOnslaught = false, resistancePenalty = "Endgame (-60%)", enemyPhysicalReduction = 20, enemyFireResist = 50 }),
				reset = { "enemyArmour" } })
			assert.are.equals(0, #result.changed)
			assert.are.same({ "resistancePenalty", "buffOnslaught", "enemyPhysicalReduction", "enemyFireResist", "enemyArmour" }, result.unchanged)
			assert.are.equals("", build.configTab.varControls.enemyFireResist.buf)
			assert.is_falsy(build:HasUnsavedChanges())
		end)

		it("applies and lists options in the order the tab lists them, whatever order they come in", function()
			local result = ok("config_set", { options = object({ ["Enemy Fire Resistance"] = 30, buffOnslaught = true, resistancePenalty = "Act 2 (-10%)" }) })
			assert.are.same({ "resistancePenalty", "buffOnslaught", "enemyFireResist" }, { result.changed[1].var, result.changed[2].var, result.changed[3].var })
		end)

		it("sets an option together with the option it depends on", function()
			local alone = byVar(ok("config_set", { options = object({ touchedDebuffsCount = 5 }) }).changed).touchedDebuffsCount
			assert.is_true(alone.invalid)
			local options = byVar(ok("config_set", { options = object({ touchedDebuffsCount = 6, embraceMadnessActive = true }) }).changed)
			assert.is_nil(options.touchedDebuffsCount.invalid)
			assert.is_true(options.touchedDebuffsCount.shown)
		end)

		it("puts options back to the default the tab uses, so an automatic value comes back", function()
			local tab = build.configTab
			ok("config_set", { options = object({ buffOnslaught = true, enemyFireResist = 40, resistancePenalty = "Act 2 (-10%)", multiplierCurrentManaPercentage = 50 }) })
			local result = ok("config_set", { reset = { "buffOnslaught", "Enemy Fire Resistance", "resistancePenalty", "multiplierCurrentManaPercentage", "conditionLowLife" } })
			assert.is_false(tab.varControls.buffOnslaught.state)
			assert.are.equals("", tab.varControls.enemyFireResist.buf)
			assert.are.equals("Endgame (-60%)", selectedLabel("resistancePenalty"))
			assert.are.equals("100", tab.varControls.multiplierCurrentManaPercentage.buf)
			local fire = byVar(result.changed).enemyFireResist
			assert.are.equals(50, fire.value)
			assert.is_true(fire.automatic)
			assert.are.equals(40, fire.previous)
			assert.are.same({ "conditionLowLife" }, result.unchanged)
			assert.are.equals(0, #ok("config_get").options)
			local both = ok("config_set", { options = object({ buffOnslaught = true }), reset = { "Do you have Onslaught?" } })
			assert.are.equals("buffOnslaught", both.changed[1].var)
			assert.are.equals("Do you have Onslaught?", both.rejected[1].option)
			assert.is_truthy(both.rejected[1].reason:find("same option as 'buffOnslaught'", 1, true))
		end)

		it("changes options this build does not use, and says which", function()
			local result = ok("config_set", { options = object({ arcLightningInfused = true, enemyDamageRollRange = 50, buffOnslaught = true }) })
			local options = byVar(result.changed)
			assert.is_true(options.arcLightningInfused.invalid)
			assert.is_true(options.arcLightningInfused.shown)
			assert.is_true(options.enemyDamageRollRange.invalid)
			assert.is_false(options.enemyDamageRollRange.shown)
			assert.is_nil(options.buffOnslaught.invalid)
			assert.is_truthy(result.note:find("arcLightningInfused, enemyDamageRollRange", 1, true))
			assert.is_falsy(result.note:find("buffOnslaught", 1, true))
			assert.is_nil(ok("config_set", { options = object({ buffOnslaught = false }) }).note)
		end)

		it("reports the side bar stats the change moved", function()
			-- PoB writes the comparison; record what it is handed (other specs replace this method and leave it so).
			local compared
			local original = build.AddStatComparesToTooltip
			finally(function()
				build.AddStatComparesToTooltip = original
			end)
			build.AddStatComparesToTooltip = function(_, tooltip, baseOutput, compareOutput, header)
				compared = { before = baseOutput.FireResist, after = compareOutput.FireResist }
				tooltip:AddLine(14, header)
				tooltip:AddLine(14, "^x33FF77+60% Fire Resistance")
				return 1
			end
			local before = build.calcsTab.mainOutput.FireResist
			local result = ok("config_set", { options = object({ resistancePenalty = "Act 1 (0%)" }) })
			assert.are.same({ before = before, after = before + 60 }, compared)
			assert.are.same({ "+60% Fire Resistance" }, result.statChanges)
		end)

		it("fails when given nothing to change, or more options than one result can report", function()
			assert.is_truthy(fails("config_set", { }):find("options", 1, true))
			local reset = { }
			for _, data in ipairs(require("Modules.ConfigOptions")) do
				if data.var and #reset < 101 then
					table.insert(reset, data.var)
				end
			end
			assert.is_truthy(fails("config_set", { options = object({ buffOnslaught = true }), reset = reset }):find("at most 100", 1, true))
			assert.is_falsy(build.configTab.varControls.buffOnslaught.state)
		end)

		it("is refused while the user has a dialog open", function()
			main:OpenPopup(200, 100, "User dialog", { })
			assert.is_truthy(fails("config_set", { options = object({ buffOnslaught = true }) }):find("dialog is open", 1, true))
			assert.is_falsy(build.configTab.varControls.buffOnslaught.state)
		end)
	end)
end)

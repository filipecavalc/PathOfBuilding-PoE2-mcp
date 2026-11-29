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

-- Clear the unsaved flags, as saving the build does.
local function markSaved()
	build.modFlag = false
	build.configTab.modFlag = false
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
			local nothing = ok("config_set", { options = object({ buffOnslaught = true, buffFortification = true }) }).rejected[1]
			assert.is_nil(nothing.closest)
			assert.is_truthy(nothing.reason:find("config_get", 1, true), nothing.reason)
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
			-- Without a boss, the box is empty with no automatic value: it holds the tab's default, 0
			ok("config_set", { options = object({ enemyIsBoss = "No" }) })
			assert.is_nil(byVar(ok("config_get", { search = "enemyFireResist" }).options).enemyFireResist.automatic)
			markSaved()
			assert.are.same({ "enemyFireResist" }, ok("config_set", { options = object({ enemyFireResist = 0 }) }).unchanged)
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

	describe("config_set, configuration sets", function()
		it("switches the active set as the set selector does, by title or id", function()
			local tab = build.configTab
			local bossing = tab:NewConfigSet(nil, "Bossing")
			markSaved()
			local result = ok("config_set", { set = object({ action = "switch", target = "bossing" }) })
			assert.are.equals(bossing.id, tab.activeConfigSetId)
			assert.is_true(build:HasUnsavedChanges())
			assert.are.same({ { id = 1, title = "Default", active = false }, { id = bossing.id, title = "Bossing", active = true } }, result.configSets)
			assert.is_truthy(result.setChange:find("Bossing", 1, true))
			ok("config_set", { set = object({ action = "switch", target = 1 }) })
			assert.are.equals(1, tab.activeConfigSetId)
			markSaved()
			ok("config_set", { set = object({ action = "switch", target = 1 }) })
			assert.is_falsy(build:HasUnsavedChanges())
		end)

		it("creates a set, which becomes active, and applies the options in the same call to it", function()
			local tab = build.configTab
			local result = ok("config_set", { set = object({ action = "new", name = "Bossing" }), options = object({ buffOnslaught = true }) })
			local bossing = result.configSet
			assert.are.equals("Bossing", bossing.title)
			assert.are.equals(bossing.id, tab.activeConfigSetId)
			assert.is_truthy(result.setChange:find("active", 1, true))
			assert.is_true(tab.configSets[bossing.id].input.buffOnslaught)
			assert.is_falsy(tab.configSets[1].input.buffOnslaught)
			assert.are.equals("buffOnslaught", result.changed[1].var)
			assert.are.equals(2, #result.configSets)
		end)

		it("copies a set with its options, and the copy becomes active", function()
			local tab = build.configTab
			ok("config_set", { options = object({ buffOnslaught = true }) })
			local result = ok("config_set", { set = object({ action = "copy", target = "Default", name = "Mapping" }) })
			local mapping = result.configSet
			assert.are.equals("Mapping", mapping.title)
			assert.are.equals(mapping.id, tab.activeConfigSetId)
			assert.is_true(tab.configSets[mapping.id].input.buffOnslaught)
			assert.is_truthy(result.setChange:find("active", 1, true))
			-- Without a name, or a target: the active set, under the tab's own title for a copy
			assert.are.equals("Mapping (Copy)", ok("config_set", { set = object({ action = "copy" }) }).configSet.title)
		end)

		it("renames a set, the active one unless another is named", function()
			local tab = build.configTab
			ok("config_set", { set = object({ action = "new", name = "Bossing" }) })
			ok("config_set", { set = object({ action = "rename", target = 1, name = "Mapping" }) })
			assert.are.equals("Mapping", tab.configSets[1].title)
			local result = ok("config_set", { set = object({ action = "rename", name = "Pinnacle" }) })
			assert.are.same({ { id = 1, title = "Mapping", active = false }, { id = 2, title = "Pinnacle", active = true } }, result.configSets)
			markSaved()
			ok("config_set", { set = object({ action = "rename", name = "Pinnacle" }) })
			assert.is_falsy(build:HasUnsavedChanges())
		end)

		it("deletes a set, as the Manage dialog does, but never the last one", function()
			local tab = build.configTab
			ok("config_set", { set = object({ action = "new", name = "Bossing" }) })
			ok("config_set", { set = object({ action = "new", name = "Mapping" }) })
			local result = ok("config_set", { set = object({ action = "delete", target = "Mapping" }) })
			assert.are.equals("Bossing", result.configSet.title)
			assert.is_truthy(result.setChange:find("Bossing", 1, true))
			assert.are.equals(2, #result.configSets)
			ok("config_set", { set = object({ action = "delete", target = "Default" }) })
			assert.is_truthy(fails("config_set", { set = object({ action = "delete", target = "Bossing" }) }):find("last", 1, true))
			assert.are.equals(1, #tab.configSetOrderList)
			assert.is_truthy(fails("config_set", { set = object({ action = "delete" }) }):find("target", 1, true))
		end)

		it("copies after a delete without replacing another set", function()
			local tab = build.configTab
			ok("config_set", { set = object({ action = "new", name = "A" }) })
			ok("config_set", { set = object({ action = "new", name = "B" }) })
			ok("config_set", { set = object({ action = "delete", target = "A" }) })
			ok("config_set", { set = object({ action = "copy", target = "Default", name = "C" }) })
			local titles = { }
			for _, set in ipairs(ok("config_get").configSets) do
				table.insert(titles, set.title)
			end
			assert.are.same({ "Default", "B", "C" }, titles)
		end)

		it("refuses a blank or too long name, and asks for the id when two sets share a title", function()
			assert.is_truthy(fails("config_set", { set = object({ action = "new", name = "  " }) }):find("blank", 1, true))
			assert.is_truthy(fails("config_set", { set = object({ action = "new", name = string.rep("x", 101) }) }):find("100", 1, true))
			ok("config_set", { set = object({ action = "new", name = string.rep("x", 100) }) })
			-- Copying it under the tab's own copy title would go over the limit
			assert.is_truthy(fails("config_set", { set = object({ action = "copy" }) }):find("give the copy a 'name'", 1, true))
			ok("config_set", { set = object({ action = "new", name = "Bossing" }) })
			ok("config_set", { set = object({ action = "new", name = "Bossing" }) })
			local message = fails("config_set", { set = object({ action = "switch", target = "bossing" }) })
			assert.is_truthy(message:find("ids 3, 4", 1, true), message)
			assert.is_truthy(fails("config_set", { set = object({ action = "switch", target = 9 }) }):find("No configuration set", 1, true))
			assert.is_truthy(fails("config_set", { set = object({ action = "switch" }) }):find("Say which set to switch to", 1, true))
		end)

		it("finds a set whose title has colour codes or spaces at either end, as the dialog lets it have", function()
			local tab = build.configTab
			ok("config_set", { set = object({ action = "new", name = " ^1Boss " }) })
			ok("config_set", { set = object({ action = "switch", target = 1 }) })
			ok("config_set", { set = object({ action = "switch", target = "boss" }) })
			assert.are.equals(" ^1Boss ", tab.configSets[tab.activeConfigSetId].title)
		end)

		it("changes nothing when the set action is refused, options included", function()
			assert.is_truthy(fails("config_set", { set = object({ action = "switch", target = "Nope" }), options = object({ buffOnslaught = true }) }))
			assert.is_falsy(build.configTab.varControls.buffOnslaught.state)
			assert.is_falsy(build:HasUnsavedChanges())
		end)
	end)

	describe("config_set, custom modifiers", function()
		local function blocks()
			return build.configTab.customModsBlockControls
		end

		it("adds a group as the Add Mod Group button does, and lists the lines Path of Building does not recognise", function()
			local result = ok("config_set", { modifiers = { object({ action = "add", title = "Bossing", text = "+20 to Strength\nGrants a pony\n\n" }) } })
			assert.are.equals(2, #blocks())
			assert.are.equals("Bossing", blocks()[2].controls.titleEdit.buf)
			assert.are.equals("+20 to Strength\nGrants a pony\n\n", blocks()[2].controls.textEdit.buf)
			assert.is_true(build:HasUnsavedChanges())
			local group = result.customModifiers[2]
			assert.are.same({ index = 2, title = "Bossing", enabled = true, text = "+20 to Strength\nGrants a pony\n\n", unrecognised = { "Grants a pony" } }, group)
			assert.is_nil(result.customModifiers[1].unrecognised)
			-- Without a title: the button's own
			assert.are.equals("Group 3", ok("config_set", { modifiers = { object({ action = "add" }) } }).customModifiers[3].title)
		end)

		it("appends lines, starting a new line when the text does not end in one, and replaces the text", function()
			ok("config_set", { modifiers = { object({ action = "append", group = 1, text = "+20 to Strength" }) } })
			ok("config_set", { modifiers = { object({ action = "append", group = "default", text = "+10 to Dexterity" }) } })
			assert.are.equals("+20 to Strength\n+10 to Dexterity", blocks()[1].controls.textEdit.buf)
			blocks()[1].controls.textEdit:SetText("+1 to Intelligence\n", true)
			ok("config_set", { modifiers = { object({ action = "append", group = 1, text = "+2 to Intelligence" }) } })
			assert.are.equals("+1 to Intelligence\n+2 to Intelligence", blocks()[1].controls.textEdit.buf)
			ok("config_set", { modifiers = { object({ action = "replace", group = 1, text = "+5 to Strength" }) } })
			assert.are.equals("+5 to Strength", build.configTab.configSets[1].customModsList[1].text)
		end)

		it("disables and enables a group with its checkbox; a disabled group stops counting", function()
			local strength = build.calcsTab.mainOutput.Str
			ok("config_set", { modifiers = { object({ action = "append", group = 1, text = "+20 to Strength" }) } })
			assert.are.equals(strength + 20, build.calcsTab.mainOutput.Str)
			local result = ok("config_set", { modifiers = { object({ action = "disable", group = 1 }) } })
			assert.is_false(blocks()[1].controls.enableCheck.state)
			assert.is_false(result.customModifiers[1].enabled)
			assert.are.equals(strength, build.calcsTab.mainOutput.Str)
			ok("config_set", { modifiers = { object({ action = "enable", group = 1 }) } })
			assert.are.equals(strength + 20, build.calcsTab.mainOutput.Str)
			markSaved()
			ok("config_set", { modifiers = { object({ action = "enable", group = 1 }) } })
			assert.is_falsy(build:HasUnsavedChanges())
		end)

		it("renames and deletes groups by position or title, as their own controls do", function()
			ok("config_set", { modifiers = { object({ action = "add", title = "Bossing" }), object({ action = "rename", group = 1, title = "Always" }) } })
			assert.are.equals("Always", blocks()[1].controls.titleEdit.buf)
			local result = ok("config_set", { modifiers = { object({ action = "delete", group = "always" }) } })
			assert.are.same({ "Bossing" }, { result.customModifiers[1].title, result.customModifiers[2] })
			-- Deleting the last group leaves an empty one, as the window does
			result = ok("config_set", { modifiers = { object({ action = "delete", group = 1 }) } })
			assert.are.same({ { index = 1, title = "Default", enabled = true, text = "" } }, result.customModifiers)
		end)

		it("refuses a wrong group before changing anything else in the call", function()
			local message = fails("config_set", { options = object({ buffOnslaught = true }), set = object({ action = "new", name = "Bossing" }),
				modifiers = { object({ action = "add", title = "One" }), object({ action = "append", group = "Nope", text = "+1 to Strength" }) } })
			assert.is_truthy(message:find("modifiers[1]", 1, true), message)
			assert.is_truthy(message:find("1 'Default', 2 'One'", 1, true), message)
			assert.is_falsy(build.configTab.varControls.buffOnslaught.state)
			assert.are.equals(1, #build.configTab.configSetOrderList)
			assert.are.equals(1, #blocks())
			assert.is_falsy(build:HasUnsavedChanges())
			ok("config_set", { modifiers = { object({ action = "add", title = "Same" }), object({ action = "add", title = "Same" }) } })
			assert.is_truthy(fails("config_set", { modifiers = { object({ action = "disable", group = "same" }) } }):find("positions 2, 3", 1, true))
			assert.is_truthy(fails("config_set", { modifiers = { object({ action = "append", group = 1 }) } }):find("text", 1, true))
		end)

		it("changes the groups of the set a set action leaves active", function()
			local tab = build.configTab
			local result = ok("config_set", { set = object({ action = "new", name = "Bossing" }), modifiers = { object({ action = "replace", group = 1, text = "+20 to Strength" }) } })
			assert.are.equals("+20 to Strength", tab.configSets[result.configSet.id].customModsList[1].text)
			assert.are.equals("", tab.configSets[1].customModsList[1].text)
			assert.are.equals("+20 to Strength", blocks()[1].controls.textEdit.buf)
			-- Groups are named as the set the action leaves active has them
			ok("config_set", { modifiers = { object({ action = "add", title = "Two" }) } })
			ok("config_set", { set = object({ action = "switch", target = 1 }) })
			assert.is_falsy(ok("config_set", { set = object({ action = "switch", target = "Bossing" }), modifiers = { object({ action = "disable", group = "Two" }) } })
				.customModifiers[2].enabled)
			local message = fails("config_set", { set = object({ action = "new", name = "Mapping" }), modifiers = { object({ action = "disable", group = 2 }) } })
			assert.is_truthy(message:find("The custom modifier groups are: 1 'Default'.", 1, true), message)
			assert.are.equals(2, #tab.configSetOrderList)
			-- Deleting the active set leaves the one before it active, with its groups
			assert.is_truthy(fails("config_set", { set = object({ action = "delete", target = "Bossing" }), modifiers = { object({ action = "disable", group = "Two" }) } })
				:find("No custom modifier group is 'Two'", 1, true))
			result = ok("config_set", { set = object({ action = "delete", target = "Bossing" }), modifiers = { object({ action = "disable", group = 1 }) } })
			assert.are.equals(1, result.configSet.id)
			assert.is_false(tab.configSets[1].customModsList[1].enabled)
		end)

		it("refuses groups past what a result can carry, unless the change shrinks them", function()
			local tab = build.configTab
			local lines = { }
			while #table.concat(lines, "\n") < 2200 do
				table.insert(lines, "+20 to maximum Life")
			end
			local text = table.concat(lines, "\n")
			ok("config_set", { modifiers = { object({ action = "replace", group = 1, text = text }), object({ action = "add", text = text }) } })
			local message = fails("config_set", { modifiers = { object({ action = "append", group = 2, text = text:sub(1, 600) }) } })
			assert.is_truthy(message:find("at most 5000", 1, true), message)
			-- Unrecognised lines count twice: they are listed again
			assert.is_truthy(fails("config_set", { modifiers = { object({ action = "replace", group = 2, text = string.rep("Grants a pony\n", 160) }) } })
				:find("at most 5000", 1, true))
			-- A build already past the limit, as a loaded one can be, can still shrink
			tab.configSets[1].customModsList[1].text = text .. "\n" .. text .. "\n" .. text
			tab:UpdateCustomModsControls()
			ok("config_set", { modifiers = { object({ action = "replace", group = 1, text = "+1 to Strength" }) } })
			-- Empty groups count too
			local refused
			for _ = 1, 10 do
				local result, failure = call("config_set", { modifiers = { object({ action = "add" }), object({ action = "add" }), object({ action = "add" }),
					object({ action = "add" }), object({ action = "add" }), object({ action = "add" }), object({ action = "add" }), object({ action = "add" }) } })
				if not result then
					refused = failure
					break
				end
			end
			assert.is_truthy(refused and refused:find("at most 5000", 1, true), refused)
		end)

		it("appends only the line break it needs, whatever is counted", function()
			ok("config_set", { modifiers = { object({ action = "replace", group = 1, text = "+1 to Strength\n" }) } })
			local result = ok("config_set", { modifiers = { object({ action = "append", group = 1, text = "" }), object({ action = "append", group = 1, text = "+2 to Strength" }) } })
			assert.are.equals("+1 to Strength\n+2 to Strength", result.customModifiers[1].text)
		end)

		it("removes control characters the group boxes do not take, and says so", function()
			local result = ok("config_set", { modifiers = { object({ action = "replace", group = 1, text = "+20 to Strength\r\n+10 to Dexterity\0" }),
				object({ action = "rename", group = 1, title = "Bo\tss" }) } })
			assert.are.equals("+20 to Strength\n+10 to Dexterity", blocks()[1].controls.textEdit.buf)
			assert.are.equals("Boss", blocks()[1].controls.titleEdit.buf)
			assert.is_truthy(result.note:find("Control characters", 1, true))
			assert.is_nil(ok("config_set", { options = object({ buffOnslaught = true }) }).customModifiers)
		end)
	end)
end)

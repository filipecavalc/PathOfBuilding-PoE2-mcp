local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")
local BuildExportPoE2 = require("Modules.BuildExportPoE2")
local dkjson = require("dkjson")

local registry

-- Call a tool and run frames until it answers; returns result, message.
local function call(name, args, beforeFrame)
	local def = registry.tools.find(name)
	assert.is_truthy(def, "no tool " .. name)
	local input = McpProtocol.Object(args or { })
	assert.is_nil(McpProtocol.ValidateArguments(def.inputSchema, input))
	local answer
	registry.tools.call(def, input, function(result, message)
		answer = { result = result, message = message }
	end)
	local frames = 0
	while not answer and frames < 100 do
		if beforeFrame then
			beforeFrame(frames)
		end
		registry:OnFrame()
		frames = frames + 1
	end
	assert.is_truthy(answer, "no answer from " .. name)
	return answer.result, answer.message
end

local function ok(name, args, beforeFrame)
	local result, message = call(name, args, beforeFrame)
	assert.is_truthy(result, tostring(message))
	return result
end

local function fails(name, args, beforeFrame)
	local result, message = call(name, args, beforeFrame)
	assert.is_nil(result)
	assert.is_string(message)
	return message
end

local function readFile(path)
	local file = io.open(path, "r")
	if not file then
		return nil
	end
	local text = file:read("*a")
	file:close()
	return text
end

local function writeFile(path, text)
	local file = assert(io.open(path, "w"))
	file:write(text)
	file:close()
end

local function isDir(path)
	local done = os.execute('test -d "' .. path .. '"')
	return done == 0 or done == true
end

local function tempFolder()
	local dir = os.tmpname() .. "-builds/"
	os.execute('mkdir -p "' .. dir .. 'Leveling"')
	return dir
end

-- Headless, NewFileSearch finds nothing, and MakeDir and RemoveDir do nothing: stand-ins that use
-- the real folders. They are set on _G: busted runs each spec file in its own environment, which
-- the tools do not see.
local realNewFileSearch, realMakeDir, realRemoveDir
local function fakeFiles()
	realNewFileSearch, realMakeDir, realRemoveDir = _G.NewFileSearch, _G.MakeDir, _G.RemoveDir
	_G.NewFileSearch = function(spec, findDirectories)
		local dir, pattern = spec:match("^(.*/)([^/]*)$")
		local namePattern = "^" .. pattern:gsub("%.", "%%."):gsub("%*", ".*") .. "$"
		local names = { }
		local pipe = io.popen('ls -1p "' .. dir .. '" 2>/dev/null')
		for line in pipe:lines() do
			local name, slash = line:match("^(.-)(/?)$")
			if (slash == "/") == (findDirectories == true) and name:match(namePattern) then
				table.insert(names, name)
			end
		end
		pipe:close()
		table.sort(names)
		if not names[1] then
			return nil
		end
		local i = 1
		return {
			GetFileName = function() return names[i] end,
			GetFileModifiedTime = function() return 0 end,
			NextFile = function() i = i + 1 return names[i] ~= nil end,
		}
	end
	_G.MakeDir = function(path)
		local done = os.execute('mkdir "' .. path .. '" 2>/dev/null')
		if done == 0 or done == true then
			return true
		end
		return nil, "could not create it"
	end
	_G.RemoveDir = function(path, recurse)
		local done = os.execute((recurse and 'rm -r "' or 'rmdir "') .. path .. '" 2>/dev/null')
		if done == 0 or done == true then
			return true
		end
		return nil, "could not remove it"
	end
end
local function restoreFiles()
	_G.NewFileSearch, _G.MakeDir, _G.RemoveDir = realNewFileSearch, realMakeDir, realRemoveDir
end

-- Headless, Deflate and Inflate return "": stand-ins that round-trip.
local realDeflate, realInflate
local function fakeCompression()
	realDeflate, realInflate = _G.Deflate, _G.Inflate
	_G.Deflate = function(text) return "Z" .. text end
	_G.Inflate = function(data) return data:sub(1, 1) == "Z" and data:sub(2) or nil end
end
local function restoreCompression()
	_G.Deflate, _G.Inflate = realDeflate, realInflate
end

local function loadFixture(name)
	local file = assert(io.open("../spec/System/fixtures/" .. name, "r"))
	local text = file:read("*a")
	file:close()
	return text
end

-- A second passive tree, so that the build has two loadouts (one skill, item and configuration set each).
local function addTree(title)
	local spec = new("PassiveSpec"):PassiveSpec(build, latestTreeVersion)
	spec.title = title
	table.insert(build.treeTab.specList, spec)
	build:SyncLoadouts()
	return spec
end

describe("MCP build file tools", function()
	before_each(function()
		if build then
			build.abortSave = true
		end
		while main.popups[1] do
			main:ClosePopup()
		end
		newBuild()
		registry = McpTools.New({ })
		assert.is_true(registry:Load("Build", function(T)
			LoadModule("Modules/McpTools/Build", T)
		end))
	end)

	after_each(function()
		build.abortSave = true
		while main.popups[1] do
			main:ClosePopup()
		end
	end)

	describe("build_export_planner", function()
		local dir

		before_each(function()
			fakeFiles()
			dir = tempFolder()
			-- The path box of the tab, pointed at a test folder as the user can edit it.
			build.importTab.controls.poe2ExportPath:SetText(dir .. "Unnamed Build.build")
		end)

		after_each(function()
			restoreFiles()
		end)

		local function plannerFile(name, spec)
			return BuildExportPoE2.BuildPath(name, (spec or build.spec).treeVersion, dir .. "x.build")
		end

		it("writes the tab's sets to one file, without changing the build", function()
			local result = ok("build_export_planner", { name = "My Build", author = "Me", description = "Line one\nLine two" })
			local path = plannerFile("My Build")
			local json = dkjson.decode(assert(readFile(path)))
			assert.are.equals("My Build", json.name)
			assert.are.equals("Me", json.author)
			assert.are.equals("Line one\nLine two", json.description)
			assert.are.equals(1, #result.files)
			assert.are.equals(path, result.folder .. result.files[1])
			assert.is_truthy(result.leftOut[1])
			assert.is_falsy(build:HasUnsavedChanges())
		end)

		it("takes the tab's name and author when none is given", function()
			build.importTab.controls.buildPlannerBuildName:SetText("From Tab")
			local result = ok("build_export_planner")
			assert.are.equals(plannerFile("From Tab"), result.folder .. result.files[1])
			assert.are.equals("Author", dkjson.decode(readFile(result.folder .. result.files[1])).author)
		end)

		it("takes the build's own name when the tab's name box is empty", function()
			build.buildName = "My Witch"
			local result = ok("build_export_planner")
			assert.are.equals(plannerFile("My Witch"), result.folder .. result.files[1])
			assert.are.equals("My Witch", dkjson.decode(readFile(result.folder .. result.files[1])).name)
		end)

		it("exports the active tree, skill set and item set when none is chosen, not the tab's dropdowns", function()
			build.treeTab.specList[1].title = "Leveling"
			local endgame = addTree("Endgame")
			build.treeTab:SetActiveSpec(2)
			build.importTab:RefreshBuildPlannerSets()
			assert.are.equals(1, build.importTab.exportSpecIndex)
			local result = ok("build_export_planner", { name = "Active" })
			assert.are.equals("Endgame", result.tree)
			assert.are.equals(plannerFile("Active", endgame), result.folder .. result.files[1])
		end)

		it("exports the chosen tree, skill set and item set", function()
			local endgame = addTree("Endgame")
			local result = ok("build_export_planner", { name = "Chosen", tree = "Endgame", skill_set = 1, item_set = "Default" })
			assert.are.equals("Endgame", result.tree)
			assert.are.equals(plannerFile("Chosen", endgame), result.folder .. result.files[1])
		end)

		it("writes one file per loadout", function()
			build.treeTab.specList[1].title = "Leveling"
			local endgame = addTree("Endgame")
			local result = ok("build_export_planner", { name = "Mine", all_loadouts = true })
			assert.are.equals(2, #result.files)
			local leveling = BuildExportPoE2.LoadoutPath(plannerFile("Mine"), "Leveling", build.treeTab.specList[1].treeVersion)
			local second = BuildExportPoE2.LoadoutPath(plannerFile("Mine"), "Endgame", endgame.treeVersion)
			assert.are.equals("Mine - Leveling", dkjson.decode(assert(readFile(leveling))).name)
			assert.are.equals("Mine - Endgame", dkjson.decode(assert(readFile(second))).name)
		end)

		it("says which loadouts' files were written and which failed", function()
			build.treeTab.specList[1].title = "Leveling"
			local endgame = addTree("Endgame")
			-- A folder where the second file goes: the file cannot be written there
			local second = BuildExportPoE2.LoadoutPath(plannerFile("Mine"), "Endgame", endgame.treeVersion)
			os.execute('mkdir -p "' .. second .. '"')
			local result = ok("build_export_planner", { name = "Mine", all_loadouts = true, overwrite = true })
			local leveling = BuildExportPoE2.LoadoutPath(plannerFile("Mine"), "Leveling", build.treeTab.specList[1].treeVersion)
			assert.are.same({ leveling:match("([^/]+)$") }, result.files)
			assert.are.same({ "Leveling" }, result.loadouts)
			assert.are.equals(1, #result.failed)
			assert.are.same({ "Endgame", second:match("([^/]+)$") }, { result.failed[1].loadout, result.failed[1].file })
			assert.is_string(result.failed[1].error)
			assert.is_truthy(result.note:find("1 of the 2", 1, true), result.note)
		end)

		it("refuses to replace an existing file unless overwrite is true", function()
			local path = plannerFile("Kept")
			writeFile(path, "the user's file")
			local message = fails("build_export_planner", { name = "Kept" })
			assert.is_truthy(message:find("overwrite", 1, true))
			assert.are.equals("the user's file", readFile(path))
			ok("build_export_planner", { name = "Kept", overwrite = true })
			assert.are.equals("Kept", dkjson.decode(readFile(path)).name)
		end)

		it("checks every loadout's file before writing any", function()
			build.treeTab.specList[1].title = "Leveling"
			local endgame = addTree("Endgame")
			local second = BuildExportPoE2.LoadoutPath(plannerFile("Mine"), "Endgame", endgame.treeVersion)
			writeFile(second, "the user's file")
			local message = fails("build_export_planner", { name = "Mine", all_loadouts = true })
			assert.is_truthy(message:find("Mine - Endgame", 1, true))
			local leveling = BuildExportPoE2.LoadoutPath(plannerFile("Mine"), "Leveling", build.treeTab.specList[1].treeVersion)
			assert.is_nil(readFile(leveling))
			assert.are.equals("the user's file", readFile(second))
		end)

		it("refuses a set the build does not have, writing nothing", function()
			local message = fails("build_export_planner", { name = "None", skill_set = "Nope" })
			assert.is_truthy(message:find("No skill set is 'Nope'", 1, true))
			message = fails("build_export_planner", { name = "None", tree = 5 })
			assert.is_truthy(message:find("No tree is '5'", 1, true))
			assert.is_nil(readFile(plannerFile("None")))
			message = fails("build_export_planner", { name = "None", all_loadouts = true, tree = 1 })
			assert.is_truthy(message:find("all_loadouts", 1, true))
		end)

		it("refuses gems Path of Building does not know, which its export fails on, and measures a real build", function()
			-- A gem Path of Building does not know (as in builds saved before a gem was renamed) next to its skill in group 3.
			local xml = loadFixture("McpTrade - Grim Pillars.xml"):gsub('nameSpec="Unleash"', 'nameSpec="Retired Support"')
			loadBuildFromXML(xml, "Grim Pillars")
			build.importTab.controls.poe2ExportPath:SetText(dir .. "Unnamed Build.build")
			local message = fails("build_export_planner", { name = "Grim Pillars" })
			assert.is_truthy(message:find("'Retired Support' in skill group 3", 1, true))
			assert.is_truthy(fails("build_export_planner", { name = "Grim Pillars", all_loadouts = true }):find("Retired Support", 1, true))
			assert.is_nil(readFile(plannerFile("Grim Pillars")))
			local gemList = build.skillsTab.skillSets[1].socketGroupList[3].gemList
			for i = #gemList, 1, -1 do
				if not gemList[i].gemData then
					table.remove(gemList, i)
				end
			end
			local one = ok("build_export_planner", { name = "Grim Pillars" })
			local all = ok("build_export_planner", { name = "Grim Pillars", all_loadouts = true, overwrite = true })
			print(string.format("build_export_planner sizes: one %d bytes, all loadouts %d bytes (%d files)",
				#McpProtocol.Encode(one), #McpProtocol.Encode(all), #all.files))
			assert.is_true(#McpProtocol.Encode(one) < 4096)
		end)

		-- What the export is asked to write; answer(path) stands in for writing it.
		local function captured(answer)
			local writes = { }
			local realWriteFile = BuildExportPoE2.WriteFile
			finally(function()
				BuildExportPoE2.WriteFile = realWriteFile
			end)
			BuildExportPoE2.WriteFile = function(_, path, metadata, selection)
				table.insert(writes, { path = path, metadata = metadata, selection = selection })
				return answer(path)
			end
			return writes
		end

		it("exports the skill set and item set chosen, naming them, with the item texts asked for", function()
			local skillsTab, itemsTab = build.skillsTab, build.itemsTab
			skillsTab:NewSkillSet(2, "Bossing")
			itemsTab:NewItemSet(2, "Budget")
			local writes = captured(function(path) return path end)
			local result = ok("build_export_planner", { name = "Chosen", skill_set = "Bossing", item_set = 2, generated_item_text = false })
			assert.are.same({ specIndex = 1, skillSetId = 2, itemSetId = 2 }, writes[1].selection)
			assert.are.same({ "Bossing", "Budget" }, { result.skillSet, result.itemSet })
			assert.is_false(writes[1].metadata.useGeneratedItemText)
			ok("build_export_planner", { name = "Default" })
			assert.are.same({ specIndex = 1, skillSetId = 1, itemSetId = 1 }, writes[2].selection)
			assert.is_true(writes[2].metadata.useGeneratedItemText)
		end)

		it("refuses a blank name and control characters in its texts, writing nothing", function()
			local writes = captured(function(path) return path end)
			assert.is_truthy(fails("build_export_planner", { name = "  " }):find("Give the build a name", 1, true))
			assert.is_truthy(fails("build_export_planner", { name = "Two\nlines" }):find("name cannot contain line breaks", 1, true))
			assert.is_truthy(fails("build_export_planner", { name = "A", author = "Me\t" }):find("author cannot contain line breaks", 1, true))
			assert.is_truthy(fails("build_export_planner", { name = "A", description = "bell\7" }):find("description cannot contain them (tabs and line breaks are fine)", 1, true))
			assert.are.equals(0, #writes)
		end)

		it("refuses loadouts that would write the same file, and a build without loadouts", function()
			build.treeTab.specList[1].title = "Boss"
			addTree("boss")
			local writes = captured(function(path) return path end)
			local message = fails("build_export_planner", { name = "Mine", all_loadouts = true })
			assert.is_truthy(message:find("Loadouts 'Boss' and 'boss' export to the same file", 1, true) and message:find("rename one of them", 1, true), message)
			local getLoadouts = BuildExportPoE2.GetLoadouts
			BuildExportPoE2.GetLoadouts = function() return { } end
			message = fails("build_export_planner", { name = "Mine", all_loadouts = true })
			BuildExportPoE2.GetLoadouts = getLoadouts
			assert.is_truthy(message:find("This build has no loadouts", 1, true), message)
			assert.are.equals(0, #writes)
		end)

		it("says why a file could not be written, one, some or all of them", function()
			build.treeTab.specList[1].title = "Leveling"
			addTree("Endgame")
			captured(function(path)
				if path:find("Leveling", 1, true) then
					return path
				end
				return nil, "the disk is full."
			end)
			local result = ok("build_export_planner", { name = "Mine", all_loadouts = true })
			assert.are.same({ "Leveling" }, result.loadouts)
			assert.are.equals("the disk is full.", result.failed[1].error)
			local message = fails("build_export_planner", { name = "Mine" })
			assert.is_truthy(message:find("could not write", 1, true) and message:find("the disk is full.", 1, true), message)
			build.treeTab.specList[1].title = "Act One"
			build:SyncLoadouts()
			message = fails("build_export_planner", { name = "Mine", all_loadouts = true })
			assert.is_truthy(message:find("so none was written", 1, true) and message:find("the disk is full.", 1, true), message)
		end)

		it("stays within its limit for a build with 50 loadouts", function()
			build.treeTab.specList[1].title = "Loadout number 1 with a long title"
			for i = 2, 50 do
				build.treeTab.specList[i] = new("PassiveSpec"):PassiveSpec(build, latestTreeVersion)
				build.treeTab.specList[i].title = "Loadout number " .. i .. " with a long title"
			end
			build:SyncLoadouts()
			local all = ok("build_export_planner", { name = "A build name of some length", all_loadouts = true })
			print(string.format("build_export_planner with 50 loadouts: %d bytes", #McpProtocol.Encode(all)))
			assert.are.equals(50, #all.files)
		end)
	end)

	describe("build_import_planner", function()
		local dir

		before_each(function()
			fakeFiles()
			dir = tempFolder()
			-- The path box of the tab, pointed at a test folder as the user can edit it.
			build.importTab.controls.poe2ExportPath:SetText(dir .. "Unnamed Build.build")
		end)

		after_each(function()
			restoreFiles()
		end)

		local function plannerFile(name, content)
			writeFile(dir .. name .. ".build", type(content) == "table" and dkjson.encode(content) or content)
		end

		-- The quest reward with the lowest id that offers choices.
		local function questRewardWithChoices()
			local best
			for id, node in pairs(build.spec.nodes) do
				if node.isQuestReward and node.isMultipleChoiceVariant and (not best or id < best.id) then
					best = node
				end
			end
			return best
		end

		it("lists the .build files in the folder of the tab's save location, as the tab's list does", function()
			plannerFile("b Second", { })
			plannerFile("A First", { })
			writeFile(dir .. "notes.txt", "not a build")
			local result = ok("build_import_planner")
			assert.are.equals(dir, result.folder)
			assert.are.same({ "A First", "b Second" }, result.files)
			-- What the tab's Refresh lists
			local importTab = build.importTab
			importTab:RefreshBuildPlannerFiles()
			local labels = { }
			for _, entry in ipairs(importTab.controls.poe2ImportFile.list) do
				table.insert(labels, entry.label)
			end
			assert.are.same(labels, result.files)
		end)

		it("leaves the tab's file list as it is, as its Import buttons do", function()
			plannerFile("A First", { name = "First", passives = { } })
			local importTab = build.importTab
			importTab:RefreshBuildPlannerFiles()
			-- Files added since the user's last Refresh, and the user's choice in the list
			plannerFile("B Second", { name = "Second", passives = { } })
			local dropdown = importTab.controls.poe2ImportFile
			local list, selIndex = dropdown.list, dropdown.selIndex
			ok("build_import_planner")
			ok("build_import_planner", { file = "B Second", tree = true })
			assert.are.equals(list, dropdown.list)
			assert.are.equals(1, #dropdown.list)
			assert.are.equals(selIndex, dropdown.selIndex)
			assert.are.equals("Second", build.spec.title)
		end)

		it("adds the file's passive tree as a new active tree, as Import Tree does, with Path of Building's warnings", function()
			assert.is_true(registry:Load("Tree", function(T)
				LoadModule("Modules/McpTools/Tree", T)
			end))
			local reward = questRewardWithChoices()
			plannerFile("Planned", { name = "Planned", passives = { reward.stringId, "not_a_passive" } })
			local result = ok("build_import_planner", { file = "planned", tree = true })
			assert.are.same({ index = 2, title = "Planned", class = "Ranger", points = 0 }, result.tree)
			assert.are.equals(2, build.treeTab.activeSpec)
			assert.are.equals("Planned", build.spec.title)
			assert.are.same({ "The file has no ascendancy, so the class was guessed from the tree as Ranger.",
				"1 unknown passive(s) were skipped." }, result.warnings)
			assert.is_nil(main.popups[1])
			assert.is_truthy(build:HasUnsavedChanges())
			-- The file holds no choice for a passive with choices, so it has none
			local rewards = ok("tree_get").questRewards
			assert.are.same({ { id = reward.id, name = reward.dn, noChoice = true } }, rewards)
		end)

		it("adds the file's skills as a new active skill set, as Import Skills does, naming the gems it skipped", function()
			-- A build opened from its XML, which starts the Skills tab's undo
			loadBuildFromXML(build:SaveDB("code"), "Saved")
			build.importTab.controls.poe2ExportPath:SetText(dir .. "Unnamed Build.build")
			plannerFile("Skills", { name = "Casting", skills = {
				{ id = "Metadata/Items/Gems/SkillGemIceNova", support_skills = { "Metadata/Items/Gems/NotASupport" } },
				{ id = "Metadata/Items/Gems/NotAGem" },
			} })
			local result = ok("build_import_planner", { file = "Skills.build", skills = true })
			local skillsTab = build.skillsTab
			assert.are.equals(skillsTab.activeSkillSetId, result.skillSet.id)
			assert.are.same({ id = skillsTab.activeSkillSetId, title = "Casting", skillGroups = 1 }, result.skillSet)
			assert.are.equals("Metadata/Items/Gems/SkillGemIceNova", skillsTab.socketGroupList[1].gemList[1].gemData.gameId)
			assert.are.same({ "2 unknown gem(s) were skipped:", "Metadata/Items/Gems/NotASupport", "Metadata/Items/Gems/NotAGem" }, result.warnings)
			assert.is_nil(result.tree)
			assert.are.equals(1, #build.treeTab.specList)
			-- A step to undo in the Skills tab, as the button adds
			skillsTab:Undo()
			assert.are.equals(1, #skillsTab.skillSetOrderList)
		end)

		it("adds both from one file", function()
			plannerFile("Both", { name = "Both", passives = { }, skills = { { id = "Metadata/Items/Gems/SkillGemIceNova" } } })
			local result = ok("build_import_planner", { file = "Both", tree = true, skills = true })
			assert.are.equals(2, result.tree.index)
			assert.are.equals("Both", result.skillSet.title)
			assert.are.same({ "The file has no ascendancy, so the class was guessed from the tree as Ranger." }, result.warnings)
		end)

		it("says the tree it added stays when the skills import then fails", function()
			plannerFile("Both", { name = "Both", passives = { }, skills = { } })
			local importTab = build.importTab
			-- A failure Path of Building could raise while it adds the skills
			importTab.ImportBuildPlannerSkills = function()
				error("no skills today")
			end
			finally(function()
				importTab.ImportBuildPlannerSkills = nil
			end)
			local message = fails("build_import_planner", { file = "Both", tree = true, skills = true })
			assert.is_truthy(message:find("no skills today", 1, true), message)
			assert.is_truthy(message:find("Changes made before this error stay", 1, true), message)
			assert.are.equals(2, #build.treeTab.specList)
			assert.is_true(build.modFlag)
		end)

		it("refuses a file the folder does not have or Path of Building cannot read, changing nothing", function()
			plannerFile("Broken", "not a build")
			plannerFile("Good", { })
			local message = fails("build_import_planner", { file = "Missing", tree = true })
			assert.is_truthy(message:find("Broken, Good", 1, true), message)
			message = fails("build_import_planner", { file = "Broken", tree = true, skills = true })
			assert.is_truthy(message:find("Invalid .build file", 1, true), message)
			message = fails("build_import_planner", { file = "Good" })
			assert.is_truthy(message:find("'tree'", 1, true), message)
			message = fails("build_import_planner", { tree = true })
			assert.is_truthy(message:find("'file'", 1, true), message)
			assert.are.equals(1, #build.treeTab.specList)
			assert.are.equals(1, #build.skillsTab.skillSetOrderList)
			assert.is_falsy(build:HasUnsavedChanges())
			assert.is_nil(main.popups[1])
		end)

		it("stays within its limit: files with the longest names listed, and a real build's tree and skills imported", function()
			local def = registry.tools.find("build_import_planner")
			-- Names as long as a file name can be (255 bytes, ".build" included)
			for i = 1, 200 do
				plannerFile(string.format("%03d", i) .. string.rep("x", 246), { })
			end
			local first = ok("build_import_planner")
			local list = ok("build_import_planner", { limit = 100 })
			assert.are.equals(249, #list.files[1])
			loadBuildFromXML(loadFixture("McpTrade - Grim Pillars.xml"), "Grim Pillars")
			build.importTab.controls.poe2ExportPath:SetText(dir .. "Unnamed Build.build")
			ok("build_export_planner", { name = "Grim Pillars" })
			local imported = ok("build_import_planner", { file = "Grim Pillars [" .. build.spec.treeVersion:gsub("_", ".") .. "]", tree = true, skills = true })
			print(string.format("build_import_planner sizes: a default page (%d files) %d bytes, the largest page (%d files) %d bytes, a real build's tree and skills %d bytes",
				#first.files, #McpProtocol.Encode(first), #list.files, #McpProtocol.Encode(list), #McpProtocol.Encode(imported)))
			assert.is_true(#McpProtocol.Encode(first) < def.maxBytes)
			assert.is_true(#McpProtocol.Encode(list) < def.maxBytes)
			assert.is_true(#McpProtocol.Encode(imported) < def.maxBytes)
		end)
	end)

	describe("builds_manage", function()
		local buildPath

		before_each(function()
			fakeFiles()
			buildPath = main.buildPath
			main.buildPath = tempFolder()
			local xml = build:SaveDB("code")
			writeFile(main.buildPath .. "Top Build.xml", xml)
			writeFile(main.buildPath .. "Leveling/Act One.xml", xml)
		end)

		after_each(function()
			restoreFiles()
			main.buildPath = buildPath
		end)

		local function exists(relative)
			return readFile(main.buildPath .. relative) ~= nil
		end

		it("creates folders, and never one that exists", function()
			local result = ok("builds_manage", { action = "new_folder", name = "Endgame" })
			assert.are.equals("Endgame/", result.path)
			assert.is_true(isDir(main.buildPath .. "Endgame"))
			ok("builds_manage", { action = "new_folder", name = "Act Two", folder = "Leveling" })
			assert.is_true(isDir(main.buildPath .. "Leveling/Act Two"))
			local message = fails("builds_manage", { action = "new_folder", name = "Leveling" })
			assert.is_truthy(message:find("already", 1, true))
			message = fails("builds_manage", { action = "new_folder", name = "X", folder = "Missing" })
			assert.is_truthy(message:find("Missing", 1, true))
		end)

		it("copies a build under a new name or into another folder", function()
			local result = ok("builds_manage", { action = "copy", path = "Top Build.xml", name = "Top Copy" })
			assert.are.equals("Top Copy.xml", result.path)
			assert.is_true(exists("Top Copy.xml") and exists("Top Build.xml"))
			ok("builds_manage", { action = "copy", path = "Top Build", folder = "Leveling" })
			assert.is_true(exists("Leveling/Top Build.xml"))
			local message = fails("builds_manage", { action = "copy", path = "Leveling/Act One.xml", folder = "", name = "Top Build" })
			assert.is_truthy(message:find("already", 1, true))
			message = fails("builds_manage", { action = "copy", path = "Top Build.xml" })
			assert.is_truthy(message:find("name", 1, true))
		end)

		it("copies a folder with what it holds, never into itself", function()
			ok("builds_manage", { action = "copy", path = "Leveling/", name = "Leveling Copy" })
			assert.is_true(exists("Leveling Copy/Act One.xml"))
			assert.is_true(exists("Leveling/Act One.xml"))
			local message = fails("builds_manage", { action = "copy", path = "Leveling", folder = "Leveling" })
			assert.is_truthy(message:find("itself", 1, true))
		end)

		it("renames builds and folders, never onto an existing one", function()
			ok("builds_manage", { action = "rename", path = "Top Build.xml", name = "Renamed" })
			assert.is_true(exists("Renamed.xml"))
			assert.is_false(exists("Top Build.xml"))
			ok("builds_manage", { action = "rename", path = "Leveling", name = "Campaign" })
			assert.is_true(exists("Campaign/Act One.xml"))
			writeFile(main.buildPath .. "Other.xml", "x")
			local message = fails("builds_manage", { action = "rename", path = "Renamed.xml", name = "Other" })
			assert.is_truthy(message:find("already", 1, true))
			assert.is_true(exists("Renamed.xml"))
		end)

		it("says why Path of Building could not move a folder, and closes its error dialog", function()
			ok("builds_manage", { action = "new_folder", name = "Endgame" })
			local makeDir = _G.MakeDir
			_G.MakeDir = function() return nil, "access denied" end
			local message = fails("builds_manage", { action = "move", path = "Leveling", folder = "Endgame" })
			_G.MakeDir = makeDir
			assert.is_truthy(message:find("access denied", 1, true))
			assert.is_nil(main.popups[1])
			assert.is_true(exists("Leveling/Act One.xml"))
		end)

		it("says a folder copied or moved partway may be partly there", function()
			local copyFolder, moveFolder = main.CopyFolder, main.MoveFolder
			finally(function()
				main.CopyFolder, main.MoveFolder = copyFolder, moveFolder
			end)
			-- As main:CopyFolder does when a file fails after others were copied: a message dialog
			main.CopyFolder = function(self, source, target)
				MakeDir(target)
				self:OpenMessagePopup("Error", "Couldn't copy 'Act One.xml'")
			end
			local message = fails("builds_manage", { action = "copy", path = "Leveling", name = "Leveling Copy" })
			assert.is_truthy(message:find("Couldn't copy", 1, true), message)
			assert.is_truthy(message:find("may already be copied", 1, true), message)
			assert.is_truthy(message:find("builds_list", 1, true), message)
			assert.is_nil(main.popups[1])
			main.MoveFolder = function(self)
				self:OpenMessagePopup("Error", "Couldn't move 'Act One.xml'")
			end
			ok("builds_manage", { action = "new_folder", name = "Endgame" })
			message = fails("builds_manage", { action = "move", path = "Leveling", folder = "Endgame" })
			assert.is_truthy(message:find("may already be moved", 1, true), message)
			assert.is_truthy(message:find("builds_list", 1, true), message)
		end)

		it("moves builds and folders, never onto an existing one or into itself", function()
			ok("builds_manage", { action = "move", path = "Top Build.xml", folder = "Leveling" })
			assert.is_true(exists("Leveling/Top Build.xml"))
			assert.is_false(exists("Top Build.xml"))
			ok("builds_manage", { action = "move", path = "Leveling/Top Build.xml", folder = "" })
			assert.is_true(exists("Top Build.xml"))
			ok("builds_manage", { action = "new_folder", name = "Endgame" })
			ok("builds_manage", { action = "move", path = "Leveling", folder = "Endgame" })
			assert.is_true(exists("Endgame/Leveling/Act One.xml"))
			assert.is_false(isDir(main.buildPath .. "Leveling"))
			local message = fails("builds_manage", { action = "move", path = "Endgame", folder = "Endgame/Leveling" })
			assert.is_truthy(message:find("itself", 1, true))
			writeFile(main.buildPath .. "Endgame/Top Build.xml", "x")
			message = fails("builds_manage", { action = "move", path = "Top Build.xml", folder = "Endgame" })
			assert.is_truthy(message:find("already", 1, true))
			assert.is_true(exists("Top Build.xml"))
		end)

		it("deletes only when the user agreed, and says what a folder holds", function()
			local message = fails("builds_manage", { action = "delete", path = "Top Build.xml" })
			assert.is_truthy(message:find("user_agreed", 1, true))
			assert.is_true(exists("Top Build.xml"))
			ok("builds_manage", { action = "delete", path = "Top Build.xml", user_agreed = true })
			assert.is_false(exists("Top Build.xml"))
			message = fails("builds_manage", { action = "delete", path = "Leveling" })
			assert.is_truthy(message:find("Act One.xml", 1, true))
			assert.is_true(exists("Leveling/Act One.xml"))
			local result = ok("builds_manage", { action = "delete", path = "Leveling", user_agreed = true })
			assert.is_false(isDir(main.buildPath .. "Leveling"))
			assert.are.equals("Leveling/Act One.xml", result.deletedWith[1])
			print(string.format("builds_manage delete of a folder: %d bytes", #McpProtocol.Encode(result)))
			ok("builds_manage", { action = "new_folder", name = "Empty" })
			fails("builds_manage", { action = "delete", path = "Empty" })
			ok("builds_manage", { action = "delete", path = "Empty", user_agreed = true })
			assert.is_false(isDir(main.buildPath .. "Empty"))
		end)

		it("refuses paths and names that leave the builds folder", function()
			for _, args in ipairs({
				{ action = "delete", path = "../Top Build.xml", user_agreed = true },
				{ action = "copy", path = "Top Build.xml", folder = "../" },
				{ action = "rename", path = "Top Build.xml", name = "../Escaped" },
				{ action = "delete", path = "C:/Windows", user_agreed = true },
				{ action = "delete", path = "Lev*", user_agreed = true },
			}) do
				fails("builds_manage", args)
			end
			assert.is_true(exists("Top Build.xml"))
			assert.is_true(exists("Leveling/Act One.xml"))
			assert.is_truthy(fails("builds_manage", { action = "delete", path = "Missing.xml", user_agreed = true }):find("builds_list", 1, true))
		end)

		it("refuses another spelling of a path, which Windows reads as the same build or folder", function()
			build.dbFileName = main.buildPath .. "Leveling/Act One.xml"
			build.buildName = "Act One"
			build.dbFileSubPath = "Leveling/"
			local odd = "cannot contain './'"
			for _, case in ipairs({
				{ "Leveling//Act One.xml", "is the build open" },
				{ "./Leveling/Act One.xml", odd },
				{ "Leveling/./Act One.xml", odd },
				{ "Leveling./Act One.xml", odd },
				{ "./Leveling", odd },
			}) do
				local path, says = case[1], case[2]
				for _, args in ipairs({
					{ action = "rename", path = path, name = "Other" },
					{ action = "move", path = path, folder = "" },
					{ action = "delete", path = path, user_agreed = true },
				}) do
					local message = fails("builds_manage", args)
					assert.is_truthy(message:find(says, 1, true), args.action .. " " .. path .. ": " .. message)
				end
			end
			assert.is_true(exists("Leveling/Act One.xml"))
			-- Nor of a folder: another could be moved into itself, and the open build saved under such a path
			assert.is_truthy(fails("builds_manage", { action = "move", path = "Leveling", folder = "./Leveling" }):find(odd, 1, true))
			assert.is_truthy(fails("build_save", { name = "Act Two", folder = "./Leveling" }):find(odd, 1, true))
		end)

		it("finds a build whose name ends in a dot, given without .xml", function()
			writeFile(main.buildPath .. "Act etc..xml", build:SaveDB("code"))
			ok("build_notes", { path = "Act etc." })
			assert.are.equals("Act Three.xml", ok("builds_manage", { action = "rename", path = "Act etc.", name = "Act Three" }).path)
		end)

		it("leaves the open build's file alone, but copies it", function()
			build.dbFileName = main.buildPath .. "Leveling/Act One.xml"
			build.buildName = "Act One"
			build.dbFileSubPath = "Leveling/"
			for _, args in ipairs({
				{ action = "rename", path = "Leveling/Act One.xml", name = "Other" },
				{ action = "move", path = "Leveling/Act One.xml", folder = "" },
				{ action = "delete", path = "Leveling/Act One.xml", user_agreed = true },
				{ action = "rename", path = "Leveling", name = "Campaign" },
				{ action = "delete", path = "Leveling", user_agreed = true },
			}) do
				assert.is_truthy(fails("builds_manage", args):find("open", 1, true))
			end
			assert.is_true(exists("Leveling/Act One.xml"))
			ok("builds_manage", { action = "copy", path = "Leveling/Act One.xml", name = "Act One Copy" })
			assert.is_true(exists("Leveling/Act One Copy.xml"))
		end)

		it("says so when a folder or build cannot be made, copied, renamed, moved or deleted, never that it was", function()
			local real = { MakeDir = _G.MakeDir, copyFile = _G.copyFile, RemoveDir = _G.RemoveDir, rename = os.rename, remove = os.remove }
			finally(function()
				_G.MakeDir, _G.copyFile, _G.RemoveDir, os.rename, os.remove = real.MakeDir, real.copyFile, real.RemoveDir, real.rename, real.remove
			end)
			local function no() return nil, "no space left" end
			_G.MakeDir, _G.copyFile, _G.RemoveDir, os.rename, os.remove = no, no, no, no, no
			for _, args in ipairs({
				{ action = "new_folder", name = "Endgame" },
				{ action = "copy", path = "Top Build.xml", name = "Top Copy" },
				{ action = "rename", path = "Top Build.xml", name = "Renamed" },
				{ action = "rename", path = "Leveling", name = "Campaign" },
				{ action = "move", path = "Top Build.xml", folder = "Leveling" },
				{ action = "delete", path = "Top Build.xml", user_agreed = true },
			}) do
				local message = fails("builds_manage", args)
				assert.is_truthy(message:find("no space left", 1, true), args.action .. ": " .. message)
			end
			local message = fails("builds_manage", { action = "delete", path = "Leveling", user_agreed = true })
			assert.is_truthy(message:find("could not delete the folder 'Leveling/'", 1, true), message)
		end)

		it("deletes an empty folder without its content, so that one filled meanwhile stays", function()
			local removeDir = _G.RemoveDir
			finally(function()
				_G.RemoveDir = removeDir
			end)
			local asked = { }
			_G.RemoveDir = function(path, recurse)
				table.insert(asked, { path:sub(#main.buildPath + 1), recurse })
				return removeDir(path, recurse)
			end
			ok("builds_manage", { action = "new_folder", name = "Empty" })
			ok("builds_manage", { action = "delete", path = "Empty", user_agreed = true })
			ok("builds_manage", { action = "delete", path = "Leveling", user_agreed = true })
			assert.are.same({ { "Empty", false }, { "Leveling", true } }, asked)
		end)

		it("lists at most 50 of the entries a deleted folder held, and counts them all", function()
			for i = 1, 56 do
				writeFile(main.buildPath .. "Leveling/Build " .. i .. ".xml", "x")
			end
			local result = ok("builds_manage", { action = "delete", path = "Leveling", user_agreed = true })
			assert.are.equals(50, #result.deletedWith)
			assert.are.equals(57, result.deletedCount)
		end)

		it("refuses the open build's file before it asks for the user's agreement", function()
			build.dbFileName = main.buildPath .. "Top Build.xml"
			build.buildName = "Top Build"
			local message = fails("builds_manage", { action = "delete", path = "Top Build.xml" })
			assert.is_truthy(message:find("is the build open in Path of Building", 1, true), message)
		end)

		it("asks for the missing name or folder before it refuses the open build's file", function()
			build.dbFileName = main.buildPath .. "Top Build.xml"
			build.buildName = "Top Build"
			local message = fails("builds_manage", { action = "rename", path = "Top Build.xml" })
			assert.is_truthy(message:find("Give the new 'name'", 1, true), message)
			message = fails("builds_manage", { action = "move", path = "Top Build.xml" })
			assert.is_truthy(message:find("Give the 'folder' to move it into", 1, true), message)
		end)

		it("renames a build when only the case of its name changes, although Windows finds its own file under the new name", function()
			local open = io.open
			finally(function()
				io.open = open
			end)
			local own = main.buildPath .. "Top Build.xml"
			-- As Windows' file names, which ignore case
			io.open = function(path, mode)
				return open(path, mode) or (mode == "r" and path:lower() == own:lower() and open(own, mode)) or nil
			end
			assert.are.equals("top build.xml", ok("builds_manage", { action = "rename", path = "Top Build.xml", name = "top build" }).path)
		end)

		it("takes a build's new name with or without .xml, and asks for one before it", function()
			assert.are.equals("Renamed.xml", ok("builds_manage", { action = "rename", path = "Top Build.xml", name = "Renamed.XML" }).path)
			assert.is_truthy(fails("builds_manage", { action = "rename", path = "Renamed.xml", name = ".xml" }):find("before '.xml'", 1, true))
			assert.is_true(exists("Renamed.xml"))
		end)

		it("renames in place and moves under the same name, whatever else is given, saying from where to where", function()
			local result = ok("builds_manage", { action = "rename", path = "Top Build.xml", name = "Renamed", folder = "Leveling" })
			assert.are.same({ action = "rename", from = "Top Build.xml", path = "Renamed.xml" }, result)
			result = ok("builds_manage", { action = "move", path = "Renamed.xml", folder = "Leveling", name = "Other" })
			assert.are.same({ action = "move", from = "Renamed.xml", path = "Leveling/Renamed.xml" }, result)
			result = ok("builds_manage", { action = "copy", path = "Leveling", name = "Campaign" })
			assert.are.same({ action = "copy", from = "Leveling/", path = "Campaign/" }, result)
			assert.is_truthy(fails("builds_manage", { action = "rename", path = "Campaign" }):find("Give the new 'name'", 1, true))
			assert.is_truthy(fails("builds_manage", { action = "move", path = "Campaign", name = "Other" }):find("Give the 'folder' to move it into", 1, true))
		end)

		it("says that a copy of the open build leaves out its unsaved changes, and only then", function()
			build.dbFileName = main.buildPath .. "Top Build.xml"
			build.buildName = "Top Build"
			build.modFlag = false
			assert.is_nil(ok("builds_manage", { action = "copy", path = "Top Build.xml", name = "Saved Copy" }).note)
			build.modFlag = true
			assert.is_nil(ok("builds_manage", { action = "copy", path = "Leveling/Act One.xml", name = "Act Copy" }).note)
			local note = ok("builds_manage", { action = "copy", path = "Top Build.xml", name = "Unsaved Copy" }).note
			assert.is_truthy(note and note:find("unsaved changes are not in it", 1, true), note)
		end)

		it("takes names with characters that mean something in Lua's patterns and formats", function()
			local result = ok("builds_manage", { action = "copy", path = "Top Build.xml", name = "100% Crit (v2) [a-z] %d" })
			assert.are.equals("100% Crit (v2) [a-z] %d.xml", result.path)
			result = ok("builds_manage", { action = "move", path = result.path, folder = "Leveling" })
			assert.are.equals("Leveling/100% Crit (v2) [a-z] %d.xml", result.path)
			local message = fails("builds_manage", { action = "delete", path = result.path })
			assert.is_truthy(message:find("Deleting 'Leveling/100% Crit (v2) [a-z] %d.xml' removes it for good", 1, true), message)
			ok("builds_manage", { action = "delete", path = result.path, user_agreed = true })
			assert.is_false(exists(result.path))
		end)

		it("works with the build list showing, and refreshes it", function()
			main:SetMode("LIST")
			main:ProcessModeChange()
			ok("builds_manage", { action = "rename", path = "Top Build.xml", name = "Listed" })
			local names = { }
			for _, entry in ipairs(main.modes.LIST.list) do
				names[entry.buildName or entry.folderName] = true
			end
			assert.is_true(names["Listed"])
			assert.is_nil(names["Top Build"])
			newBuild()
		end)
	end)

	describe("build_upload", function()
		local realLaunchSubScript, launched

		before_each(function()
			fakeCompression()
			realLaunchSubScript = _G.LaunchSubScript
			launched = { }
			-- Stands in for the sub-script PoB uploads in: records what it was given, and answers
			-- through launch:OnSubFinished as PoB does when it finishes.
			_G.LaunchSubScript = function(script, funcs, subs, code)
				local id = { }
				table.insert(launched, { id = id, script = script, code = code })
				return id
			end
		end)

		after_each(function()
			_G.LaunchSubScript = realLaunchSubScript
			restoreCompression()
		end)

		local function answer(...)
			local args = { ... }
			local n = select("#", ...)
			return function(frame)
				if frame == 0 then
					launch:OnSubFinished(launched[1].id, unpack(args, 1, n))
				end
			end
		end

		it("uploads the build's code to pobb.in and returns the link", function()
			local result = ok("build_upload", { user_agreed = true }, answer("AbC123"))
			assert.are.equals("https://pobb.in/AbC123", result.link)
			print(string.format("build_upload: %d bytes", #McpProtocol.Encode(result)))
			assert.are.equals("pobb.in", result.site)
			assert.are.equals(1, #launched)
			assert.is_truthy(launched[1].script:find("https://pobb.in/pob/", 1, true))
			local xml = Inflate(common.base64.decode((launched[1].code:gsub("-", "+"):gsub("_", "/"))))
			assert.is_truthy(xml:find("<PathOfBuilding2", 1, true))
		end)

		it("uploads to the site chosen", function()
			local result = ok("build_upload", { site = "Maxroll", user_agreed = true }, answer("xyz"))
			assert.are.equals("https://maxroll.gg/poe2/pob/xyz", result.link)
			assert.is_truthy(launched[1].script:find("https://maxroll.gg/poe2/api/pob", 1, true))
		end)

		it("refuses without the user's agreement", function()
			local message = fails("build_upload", { })
			assert.is_truthy(message:find("user_agreed", 1, true))
			assert.are.equals(0, #launched)
		end)

		it("refuses a site it cannot upload to", function()
			local message = fails("build_upload", { site = "pastebin", user_agreed = true })
			assert.is_truthy(message:find("pobb.in", 1, true))
			assert.are.equals(0, #launched)
		end)

		it("says what the site answered when it refused", function()
			local message = fails("build_upload", { user_agreed = true }, answer(nil, "Too many requests"))
			assert.is_truthy(message:find("pobb.in", 1, true))
			assert.is_truthy(message:find("Too many requests", 1, true))
			message = fails("build_upload", { user_agreed = true }, function(frame)
				if frame == 0 then
					launch:OnSubFinished(launched[2].id, nil, "")
				end
			end)
			assert.is_truthy(message:find("connection", 1, true))
		end)
	end)
end)

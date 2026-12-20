local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")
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

local function frame()
	build.buildFlag = true
	runCallback("OnFrame")
end

-- A character as pathofexile.com sends it: a belt, a helmet of a base Path of Building does not know, Fireball,
-- and a quest reward line (Path of Building reads only broken boss faces from those).
local function character(name)
	return {
		name = name, class = "Witch", league = "Standard", level = 50,
		passives = { hashes = { }, specialisations = { }, skill_overrides = { }, jewel_data = { }, mastery_effects = { },
			quest_stats = { "+30 to [Spirit|Spirit]" } },
		equipment = {
			{ id = "belt1", inventoryId = "Belt", frameType = 2, name = "Hypnotic Trap", typeLine = "Linen Belt", ilvl = 80, x = 0, y = 0,
				implicitMods = { "25% increased Mana Recovery from Flasks" }, explicitMods = { "+110 to maximum Life", "Something Path of Building does not know" } },
			{ id = "helm1", inventoryId = "Helm", frameType = 2, name = "Odd Hat", typeLine = "Nonexistent Crown", ilvl = 80, x = 0, y = 0 },
		},
		jewels = { },
		skills = {
			{ typeLine = "Fireball", properties = { { name = "Level", values = { { "20", 0 } } } } },
		},
	}
end

-- A stand-in for PoB's Path of Exile API: answers at once, as pathofexile.com would, and records what was asked.
local function fakeApi(options)
	options = options or { }
	local api = { authToken = "secret-token-value", ERROR_NO_AUTH = "No auth token", asked = { } }
	-- A new build's Import tab checks the login when it opens
	function api:ValidateAuth(callback)
		callback(true, false)
	end
	function api:DownloadCharacterList(realm, callback)
		table.insert(self.asked, "list " .. realm)
		if options.listError then
			return callback(options.listBody, options.listError)
		end
		callback(dkjson.encode({ characters = options.characters or {
			{ name = "Ember", class = "Witch", league = "Standard", level = 50 },
			{ name = "Frost", class = "Witch", league = "Dawn of the Hunt", level = 90 },
		} }))
	end
	function api:DownloadCharacter(realm, name, callback)
		table.insert(self.asked, "character " .. name)
		if options.characterError then
			return callback(options.characterBody, options.characterError)
		end
		callback(dkjson.encode({ character = character(name) }))
	end
	return api
end

describe("MCP import_character", function()
	local api

	before_each(function()
		if build then
			build.abortSave = true
		end
		while main.popups[1] do
			main:ClosePopup()
		end
		api = main.api
		newBuild()
		registry = McpTools.New({ })
		assert.is_true(registry:Load("Import", function(T)
			LoadModule("Modules/McpTools/Import", T)
		end))
	end)

	after_each(function()
		main.api = api
		build.abortSave = true
		while main.popups[1] do
			main:ClosePopup()
		end
	end)

	it("refuses when Path of Building is not signed in, without asking pathofexile.com", function()
		main.api = { authToken = nil }
		assert.matches("Authorize with Path of Exile", fails("import_character", { action = "list" }))
	end)

	it("lists the account's characters through the Import tab's lists, by league and in pages", function()
		main.api = fakeApi()
		local result = ok("import_character", { action = "list" })
		assert.are.same({ "list poe2" }, main.api.asked)
		assert.are.equals(2, result.page.total)
		assert.are.equals("Ember", result.characters[1].name)
		assert.are.same({ "Dawn of the Hunt", "Standard" }, result.leagues)
		assert.are.equals("SELECTCHAR", build.importTab.charImportMode)
		result = ok("import_character", { action = "list", league = "Standard" })
		assert.are.equals(1, #result.characters)
		result = ok("import_character", { action = "list", limit = 1 })
		assert.are.equals(1, result.page.next_offset)
		assert.is_nil(McpProtocol.Encode(result):find("secret-token-value", 1, true))
	end)

	it("says what pathofexile.com answered, as the tab words it", function()
		main.api = fakeApi({ listError = "Response code: 403" })
		assert.matches("Account profile is private", fails("import_character", { action = "list" }))
		main.api = fakeApi({ listError = "Response code: 429", listBody = os.time() + 30 })
		assert.matches("too fast", fails("import_character", { action = "list" }))
		main.api = fakeApi({ listError = "Response code: 401" })
		assert.matches("Sign%-in is required", fails("import_character", { action = "list" }))
		main.api = fakeApi({ characters = { } })
		assert.matches("no characters", fails("import_character", { action = "list" }))
		main.api = fakeApi({ listError = "Connection refused" })
		assert.matches("Connection refused", fails("import_character", { action = "list" }))
	end)

	it("says to sign in when Path of Building loses the login during the download", function()
		local fake = fakeApi()
		function fake:DownloadCharacter(realm, name, callback)
			-- PoB drops a login it cannot refresh
			self.authToken = nil
		end
		main.api = fake
		assert.matches("Authorize with Path of Exile", fails("import_character", { action = "import", name = "Ember" }))
	end)

	it("downloads the list again when the one the tab has lacks the character", function()
		main.api = fakeApi()
		ok("import_character", { action = "list" })
		main.api = fakeApi({ characters = { { name = "Newbie", class = "Witch", league = "Standard", level = 2 } } })
		local result = ok("import_character", { action = "import", name = "Newbie" })
		assert.are.same({ "list poe2", "character Newbie" }, main.api.asked)
		assert.are.equals("Newbie", result.character.name)
	end)

	it("runs one import at a time", function()
		local fake = fakeApi()
		function fake:DownloadCharacter(realm, name, callback) end
		main.api = fake
		ok("import_character", { action = "list" })
		local message = fails("import_character", { action = "import", name = "Ember" }, function(frames)
			if frames == 1 then
				assert.matches("wait for it", select(2, call("import_character", { action = "import", name = "Frost" })))
				-- Lose the login, so the first one answers
				fake.authToken = nil
			end
		end)
		assert.matches("Authorize", message)
	end)

	it("leaves the check boxes the user set when they are not given", function()
		main.api = fakeApi()
		build.importTab.controls.charImportItemsClearItems.state = false
		local result = ok("import_character", { action = "import", name = "Ember" })
		assert.is_false(result.checkBoxes.deleteEquipment)
		assert.is_false(build.importTab.controls.charImportItemsClearItems.state)
		assert.is_true(result.checkBoxes.deleteSkills)
	end)

	it("imports a character's tree and items into the open build, in one download, as the tab's buttons", function()
		main.api = fakeApi()
		local result = ok("import_character", { action = "import", name = "Ember" })
		assert.are.same({ "list poe2", "character Ember" }, main.api.asked)
		assert.are.equals("Ember", result.character.name)
		assert.are.equals("tree, jewels, items and skills", result.imported)
		assert.are.equals(50, build.characterLevel)
		-- The tab's lists show the character picked
		local charSelect = build.importTab.controls.charSelect
		assert.are.equals("Ember", charSelect.list[charSelect.selIndex].char.name)
		local belt = build.itemsTab.items[build.itemsTab.slots["Belt"].selItemId]
		assert.are.equals("Hypnotic Trap, Linen Belt", belt.name)
		assert.are.equals(1, #result.itemsNotImported)
		assert.are.equals("Odd Hat, Nonexistent Crown", result.itemsNotImported[1].name)
		assert.are.equals("Something Path of Building does not know", result.unsupportedModLines[1].line)
		assert.are.equals(1, result.skillGroups)
		assert.is_truthy(result.configChanges[1])
		assert.is_truthy(build:HasUnsavedChanges())
		assert.is_table(result.statChanges)
		-- With the list already in the tab, only the character is downloaded
		main.api.asked = { }
		ok("import_character", { action = "import", name = "Ember", parts = "items" })
		assert.are.same({ "character Ember" }, main.api.asked)
	end)

	it("imports the quest rewards the character took with their choices, as tree_get then reads them", function()
		assert.is_true(registry:Load("Tree", function(T)
			LoadModule("Modules/McpTools/Tree", T)
		end))
		local tree = build.spec.tree
		local plain, withChoices
		for id, node in pairs(tree.nodes) do
			if node.isQuestReward then
				if node.isMultipleChoiceVariant then
					withChoices = (not withChoices or id < withChoices.id) and node or withChoices
				else
					plain = (not plain or id < plain.id) and node or plain
				end
			end
		end
		local option = withChoices.options[2]
		local fake = fakeApi()
		function fake:DownloadCharacter(realm, name, callback)
			local char = character(name)
			char.passives.hashes = { plain.id, withChoices.id }
			-- The choice, by its name, as the tab reads it
			char.passives.skill_overrides = { [tostring(withChoices.id)] = { name = option.dn } }
			callback(dkjson.encode({ character = char }))
		end
		main.api = fake
		ok("import_character", { action = "import", name = "Ember", parts = "tree" })
		local rewards = { }
		for _, entry in ipairs(ok("tree_get").questRewards) do
			rewards[entry.id] = entry
		end
		assert.are.same({ id = plain.id, name = plain.dn }, rewards[plain.id])
		assert.are.same({ id = withChoices.id, name = option.dn, choice = option.dn }, rewards[withChoices.id])
	end)

	it("imports only the part asked for, with the tab's check boxes as given", function()
		main.api = fakeApi()
		build.skillsTab:PasteSocketGroup("Spark 20/0  1")
		frame()
		local result = ok("import_character", { action = "import", name = "Ember", parts = "items", deleteSkills = false })
		assert.are.equals("items and skills", result.imported)
		assert.is_false(build.importTab.controls.charImportItemsClearSkills.state)
		assert.are.equals(2, #build.skillsTab.socketGroupList)
		assert.are.equals(0, #result.configChanges)
		result = ok("import_character", { action = "import", name = "Ember", parts = "tree" })
		assert.are.equals("tree and jewels", result.imported)
	end)

	it("refuses a character the account does not have, listing them, and says why a download failed", function()
		main.api = fakeApi()
		local message = fails("import_character", { action = "import", name = "ember" })
		assert.matches("Ember, Frost", message)
		main.api = fakeApi({ characterError = "Response code: 500" })
		assert.matches("Error importing character data", fails("import_character", { action = "import", name = "Ember" }))
	end)

	it("imports nothing when another build is opened during the download", function()
		local fake = fakeApi()
		local pending
		function fake:DownloadCharacter(realm, name, callback)
			pending = function() callback(dkjson.encode({ character = character(name) })) end
		end
		main.api = fake
		ok("import_character", { action = "list" })
		local message = fails("import_character", { action = "import", name = "Ember" }, function(frames)
			if frames == 1 then
				-- Dev Mode would save the build it replaces, into the read-only test folder
				build.abortSave = true
				newBuild()
				pending()
			end
		end)
		assert.matches("Another build", message)
		assert.are.equals(0, build.itemsTab.slots["Belt"].selItemId)
	end)

	it("refuses while the user has a dialog open", function()
		main.api = fakeApi()
		main:OpenMessagePopup("Note", "The user's own dialog")
		assert.matches("dialog", fails("import_character", { action = "import", name = "Ember" }))
		assert.are.same({ }, main.api.asked)
	end)
end)

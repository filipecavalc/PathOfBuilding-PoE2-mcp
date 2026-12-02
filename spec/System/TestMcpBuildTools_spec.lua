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
	return message
end

-- Headless, Deflate and Inflate return "": stand-ins that round-trip. They are set
-- on _G: busted runs each spec file in its own environment, which the tools do not see.
local realDeflate, realInflate
local function fakeCompression()
	realDeflate, realInflate = _G.Deflate, _G.Inflate
	_G.Deflate = function(text) return "Z" .. text end
	_G.Inflate = function(data) return data:sub(1, 1) == "Z" and data:sub(2) or nil end
end
local function restoreCompression()
	_G.Deflate, _G.Inflate = realDeflate, realInflate
end

-- Headless, NewFileSearch finds nothing: a stand-in that lists a real folder.
local realNewFileSearch
local function fakeFileSearch()
	realNewFileSearch = _G.NewFileSearch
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
end

local function tempFolder()
	local dir = os.tmpname() .. "-builds/"
	os.execute('mkdir -p "' .. dir .. 'Leveling"')
	return dir
end

local function writeFile(path, text)
	local file = assert(io.open(path, "w"))
	file:write(text)
	file:close()
end

describe("MCP build tools", function()
	before_each(function()
		-- Dev Mode would save the previous spec's build when newBuild replaces it, and the
		-- read-only test folder makes that fail with an "Error" dialog.
		if build then
			build.abortSave = true
		end
		-- Other specs can leave one of PoB's dialogs open.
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

	describe("app_status", function()
		it("says what is open, and whether PoB is logged in without revealing the login", function()
			-- Other specs leave a login behind; this one sets it itself and puts it back.
			local api = main.api
			main.api = nil
			local status = ok("app_status")
			assert.are.equals("build", status.screen)
			assert.is_false(status.dialogOpen)
			assert.is_false(status.pathOfExileLogin)
			assert.is_false(status.build.unsaved)
			main.api = { authToken = "secret-token-value" }
			status = ok("app_status")
			main.api = api
			assert.is_true(status.pathOfExileLogin)
			assert.is_nil(McpProtocol.Encode(status):find("secret-token-value", 1, true))
		end)

		it("names the main skill's own companion when another group uses the same gem with another beast", function()
			-- Every Companion gem shares one granted effect, and the reservation calculation writes the
			-- last group's beast into its name: here the second group's, not the main one's.
			local function companion(beast)
				return '<Skill enabled="true" mainActiveSkill="1" set1="true" set2="true">'
					.. '<Gem enabled="true" count="1" level="20" quality="0" gemId="Metadata/Items/Gems/SkillGemSummonBeast"'
					.. ' skillId="SummonBeastPlayer" variantId="SummonBeast" skillMinion="' .. beast .. '"'
					.. ' skillMinionCalcs="' .. beast .. '" skillMinionSkill="1" skillMinionSkillCalcs="1"/></Skill>'
			end
			local mainBeast = "Metadata/Monsters/Quadrilla/QuadrillaBossMinion2"
			local other = "Metadata/Monsters/BoneCultists/BoneCultists_Beast/BoneCultistBeast"
			loadBuildFromXML('<?xml version="1.0" encoding="UTF-8"?><PathOfBuilding2>'
				.. '<Build ascendClassName="Spirit Walker" className="Huntress" level="90" mainSocketGroup="1" targetVersion="0_1">'
				.. '<BeastCompanion id="' .. mainBeast .. '"/><BeastCompanion id="' .. other .. '"/></Build>'
				.. '<Skills activeSkillSet="1"><SkillSet id="1">' .. companion(mainBeast) .. companion(other) .. '</SkillSet></Skills>'
				.. '</PathOfBuilding2>', "Two companions")
			runCallback("OnFrame")
			local mainName = "Companion: " .. build.data.minions[mainBeast].name
			local otherName = "Companion: " .. build.data.minions[other].name
			assert.are.equals(otherName, build.calcsTab.mainEnv.player.mainSkill.activeEffect.grantedEffect.name)
			local status = ok("app_status")
			assert.are.equals(mainName, (status.build.mainSkill:match("^[^(]+"):gsub("%s+$", "")))
			assert.are.equals(status.build.mainSkill, ok("build_stats", { sidebar = false }).build.mainSkill)
		end)
	end)

	describe("app_status login", function()
		it("counts a saved login that has not expired, before any tab has used it", function()
			local api, token, expiry = main.api, main.lastToken, main.tokenExpiry
			main.api = nil
			main.lastToken, main.tokenExpiry = "saved-token-value", os.time() + 3600
			local status = ok("app_status")
			assert.is_true(status.pathOfExileLogin)
			assert.is_nil(McpProtocol.Encode(status):find("saved-token-value", 1, true))
			main.tokenExpiry = os.time() - 60
			assert.is_false(ok("app_status").pathOfExileLogin)
			main.api, main.lastToken, main.tokenExpiry = api, token, expiry
		end)
	end)

	describe("build_export", function()
		before_each(fakeCompression)
		after_each(restoreCompression)

		it("returns the XML in pages, since a build's XML is often larger than one response", function()
			local full = build:SaveDB("code")
			local first = ok("build_export", { format = "xml", limit = 1000 })
			assert.are.equals(#full, first.length)
			assert.are.equals(full:sub(1, 1000), first.xml)
			assert.are.equals(1000, first.next_offset)
			local last = ok("build_export", { format = "xml", offset = #full - 10, limit = 1000 })
			assert.are.equals(full:sub(-10), last.xml)
			assert.is_nil(last.next_offset)
		end)

		it("returns the open build as XML or as the share code PoB's Import/Export tab makes", function()
			local xml = ok("build_export", { format = "xml" }).xml
			assert.is_truthy(xml:find("<PathOfBuilding2", 1, true))
			local code = ok("build_export").code
			assert.is_nil(code:find("[+/]"))
			local decoded = Inflate(common.base64.decode((code:gsub("-", "+"):gsub("_", "/"))))
			assert.are.equals(xml, decoded)
		end)
	end)

	describe("build_notes", function()
		before_each(fakeCompression)
		after_each(restoreCompression)

		it("reads the open build's notes without colour codes unless asked", function()
			build.notesTab.controls.edit:SetText("^1Red^7 and plain")
			assert.are.equals("Red and plain", ok("build_notes").notes)
			assert.are.equals("^1Red^7 and plain", ok("build_notes", { keep_colors = true }).notes)
		end)

		it("reads notes from a build code without opening it, and pages long notes", function()
			build.notesTab.controls.edit:SetText(string.rep("a", 1500))
			local code = ok("build_export").code
			build.notesTab.controls.edit:SetText("")
			local result = ok("build_notes", { code = code, limit = 1000 })
			assert.are.equals(1500, result.length)
			assert.are.equals(1000, #result.notes)
			assert.are.equals(1000, result.next_offset)
			assert.are.equals(500, #ok("build_notes", { code = code, offset = 1000, limit = 1000 }).notes)
		end)

		it("reads notes from a build link, later, without opening it", function()
			build.notesTab.controls.edit:SetText("guide notes")
			local code = ok("build_export").code
			build.notesTab.controls.edit:SetText("my own notes")
			local sites = buildSites.DownloadBuild
			local requested
			buildSites.DownloadBuild = function(link, site, callback)
				requested = callback
			end
			local answers = { }
			registry.tools.call(registry.tools.find("build_notes"), { link = "https://pobb.in/AbCdEf123" }, function(result, message)
				table.insert(answers, { result = result, message = message })
			end)
			requested(true, code)
			buildSites.DownloadBuild = sites
			assert.are.equals("guide notes", answers[1].result.notes)
			assert.are.equals("my own notes", build.notesTab.controls.edit.buf)
		end)

		it("refuses Path of Exile 1 builds", function()
			local message = fails("build_notes", { code = "<PathOfBuilding><Build/><Notes>x</Notes></PathOfBuilding>" })
			assert.is_truthy(message:find("PathOfBuilding2", 1, true))
		end)
	end)

	describe("builds_list", function()
		local buildPath

		before_each(function()
			fakeFileSearch()
			buildPath = main.buildPath
			main.buildPath = tempFolder()
			local xml = build:SaveDB("code")
			writeFile(main.buildPath .. "Top Build.xml", xml)
			writeFile(main.buildPath .. "Leveling/Act One.xml", xml)
		end)

		after_each(function()
			_G.NewFileSearch = realNewFileSearch
			main.buildPath = buildPath
		end)

		it("lists one folder, and searches every folder", function()
			local top = ok("builds_list")
			local names = { }
			for _, entry in ipairs(top.entries) do
				names[entry.type .. ":" .. entry.name] = entry.path
			end
			assert.are.equals("Top Build.xml", names["build:Top Build"])
			assert.are.equals("Leveling/", names["folder:Leveling"])
			local found = ok("builds_list", { search = "Act One" })
			assert.are.equals(1, #found.entries)
			assert.are.equals("Leveling/Act One.xml", found.entries[1].path)
		end)

		it("refuses folders outside the builds folder", function()
			assert.is_truthy(fails("builds_list", { folder = "../" }):find("inside the builds folder", 1, true))
		end)
	end)
	describe("build_stats", function()
		it("returns the side bar as PoB shows it, PoB's warnings and raw values, including Spirit", function()
			local stats = ok("build_stats")
			local labels = { }
			for _, line in ipairs(stats.sidebar) do
				labels[line.label] = line.value
			end
			assert.is_truthy(labels["Total Life"])
			assert.is_table(stats.warnings)
			assert.is_number(stats.values.Life)
			assert.is_number(stats.values.Spirit)
			-- The side bar's Total DoT DPS (ailments included), not just the skill's own DoT.
			assert.is_number(stats.values.TotalDotDPS)
			assert.are.equals(build.calcsTab.mainOutput.Life, stats.values.Life)
		end)

		it("returns the fields asked for, and lists the ones PoB did not calculate", function()
			local stats = ok("build_stats", { fields = { "Life", "NotAField" }, sidebar = false })
			assert.is_number(stats.values.Life)
			assert.are.same({ "NotAField" }, stats.missing)
			assert.is_nil(stats.sidebar)
		end)

		it("says so when asked for minion stats without a minion", function()
			assert.is_truthy(fails("build_stats", { minion = true }):find("minion", 1, true))
		end)
	end)

	describe("build_edit", function()
		it("sets the level as the level box does, which switches to manual", function()
			local lifeBefore = build.calcsTab.mainOutput.Life
			local result = ok("build_edit", { level = 60 })
			assert.are.equals(60, result.level)
			assert.are.equals("manual", result.levelMode)
			assert.are_not.equals(lifeBefore, build.calcsTab.mainOutput.Life)
			assert.is_true(build:HasUnsavedChanges())
			assert.are.equals("auto", ok("build_edit", { auto_level = true }).levelMode)
		end)

		it("leaves the build saved when nothing actually changes", function()
			local level = build.characterLevel
			build.characterLevelAutoMode = false
			build.modFlag = false
			ok("build_edit", { class = build.spec.curClassName, level = level })
			assert.is_falsy(build:HasUnsavedChanges())
		end)

		it("replaces and appends to the notes", function()
			ok("build_edit", { notes = "First line" })
			ok("build_edit", { append_notes = "Second line" })
			assert.are.equals("First line\nSecond line", ok("build_notes").notes)
		end)

		it("changes class and ascendancy by name, and lists the valid names when one is wrong", function()
			local result = ok("build_edit", { class = "Witch", ascendancy = "Blood Mage" })
			assert.are.equals("Witch", result.build.class)
			assert.are.equals("Blood Mage", result.build.ascendancy)
			local ranger = ok("build_edit", { class = "Ranger" })
			assert.is_truthy(ranger.note:find("Blood Mage", 1, true))
			assert.is_nil(ranger.build.ascendancy)
			assert.is_truthy(fails("build_edit", { class = "Necromancer Prime" }):find("Witch", 1, true))
			assert.is_truthy(fails("build_edit", { ascendancy = "Blood Mage" }):find("Deadeye", 1, true))
		end)

		it("asks how to change class when the tree does not reach the new class, as PoB's dialog does", function()
			local spec = build.spec
			local start = spec.nodes[spec.curClass.startNodeId]
			for _, node in ipairs(start.linked) do
				if not node.alloc and node.type ~= "ClassStart" and node.type ~= "AscendClassStart" then
					spec:AllocNode(node)
					break
				end
			end
			spec:BuildAllDependsAndPaths()
			local allocated = spec:CountAllocNodes()
			assert.is_true(allocated > 0)
			local message = fails("build_edit", { class = "Witch" })
			assert.is_truthy(message:find("reset_tree", 1, true))
			assert.is_truthy(message:find("connect_path", 1, true))
			assert.are_not.equals("Witch", spec.curClassName)
			local result = ok("build_edit", { class = "Witch", class_change = "reset_tree" })
			assert.are.equals("Witch", result.build.class)
			assert.are.equals(0, (spec:CountAllocNodes()))
		end)
	end)
	describe("build_open", function()
		local buildPath, sites

		before_each(function()
			fakeCompression()
			fakeFileSearch()
			buildPath = main.buildPath
			main.buildPath = tempFolder()
			sites = buildSites.DownloadBuild
		end)

		after_each(function()
			restoreCompression()
			_G.NewFileSearch = realNewFileSearch
			main.buildPath = buildPath
			buildSites.DownloadBuild = sites
		end)

		local function codeFor(name)
			build.notesTab.controls.edit:SetText(name)
			return common.base64.encode(Deflate(build:SaveDB("code"))):gsub("+", "-"):gsub("/", "_")
		end

		it("opens a build code, and refuses to replace unsaved changes unless told to discard them", function()
			local code = codeFor("from a code")
			build.characterLevelAutoMode = false
			build.controls.characterLevel:SetText("33", true)
			local message = fails("build_open", { code = code })
			assert.is_truthy(message:find("unsaved", 1, true))
			assert.is_truthy(message:find("discard_unsaved", 1, true))
			local result = ok("build_open", { code = code, name = "Guide", discard_unsaved = true })
			assert.are.equals("Guide", result.opened.name)
			assert.are.equals("from a code", ok("build_notes").notes)
		end)

		it("leaves the open build alone when the new one cannot be opened", function()
			build.notesTab.controls.edit:SetText("keep me")
			build.modFlag = true
			local oldVersion = '<PathOfBuilding2><Build level="1" targetVersion="0_0"/></PathOfBuilding2>'
			for _, code in ipairs({ "not a code", "<PathOfBuilding><Build/></PathOfBuilding>", oldVersion }) do
				fails("build_open", { code = code, discard_unsaved = true })
				assert.are.equals("BUILD", main.mode)
				assert.are.equals("keep me", build.notesTab.controls.edit.buf)
				assert.is_true(build:HasUnsavedChanges())
			end
		end)

		it("refuses builds whose passive tree version PoB does not know, or that were made for another version, before replacing anything", function()
			build.notesTab.controls.edit:SetText("keep me")
			local unknownTree = '<PathOfBuilding2><Build level="1" targetVersion="' .. liveTargetVersion .. '"/><Tree activeSpec="1"><Spec treeVersion="9_9"/></Tree></PathOfBuilding2>'
			assert.is_truthy(fails("build_open", { code = unknownTree, discard_unsaved = true }):find("passive tree", 1, true))
			local newer = '<PathOfBuilding2><Build level="1" targetVersion="9_9"/></PathOfBuilding2>'
			assert.is_truthy(fails("build_open", { code = newer, discard_unsaved = true }):find("another version", 1, true))
			assert.are.equals("keep me", build.notesTab.controls.edit.buf)
		end)

		it("puts the open build back when Path of Building fails to open the new one anyway", function()
			local code = codeFor("new build")
			build.notesTab.controls.edit:SetText("keep me")
			build.modFlag = true
			-- Make the next load fail, as an error inside PoB's own loading would.
			local loadDB, failures = build.LoadDB, 1
			build.LoadDB = function(self, ...)
				if failures > 0 then
					failures = failures - 1
					return true
				end
				return loadDB(self, ...)
			end
			local message = fails("build_open", { code = code, discard_unsaved = true })
			-- The build object is the Build module itself: put PoB's method back, never nil.
			build.LoadDB = loadDB
			assert.is_truthy(message:find("put back", 1, true))
			assert.are.equals("BUILD", main.mode)
			assert.are.equals("keep me", build.notesTab.controls.edit.buf)
			assert.is_true(build:HasUnsavedChanges())
		end)

		it("refuses a name for a saved build, which keeps its file name", function()
			assert.is_truthy(fails("build_open", { path = "x.xml", name = "Other" }):find("name", 1, true))
		end)

		it("opens a saved build from the builds folder", function()
			local xml = build:SaveDB("code")
			local file = assert(io.open(main.buildPath .. "Leveling/Act One.xml", "w"))
			file:write(xml)
			file:close()
			local result = ok("build_open", { path = "Leveling/Act One.xml" })
			assert.are.equals("Act One", result.opened.name)
			assert.are.equals("Leveling/Act One.xml", result.opened.file)
			assert.is_truthy(fails("build_open", { path = "Leveling/Missing.xml" }):find("builds_list", 1, true))
		end)

		it("opens a new empty build", function()
			local result = ok("build_open", { new = true })
			assert.are.equals("Unnamed build", result.opened.name)
			assert.is_nil(result.opened.file)
		end)

		it("needs exactly one source", function()
			assert.is_truthy(fails("build_open", { }):find("exactly one", 1, true))
			assert.is_truthy(fails("build_open", { new = true, code = "x" }):find("exactly one", 1, true))
		end)

		it("downloads a build link from a site PoB supports, later", function()
			local code = codeFor("from a link")
			local requested
			buildSites.DownloadBuild = function(link, site, callback)
				requested = { link = link, site = site.label, callback = callback }
			end
			local answers = { }
			registry.tools.call(registry.tools.find("build_open"), { link = "https://pobb.in/AbCdEf123" }, function(result, message)
				table.insert(answers, { result = result, message = message })
			end)
			assert.are.equals(0, #answers)
			assert.are.equals("pobb.in", requested.site)
			requested.callback(true, code)
			assert.are.equals(1, #answers)
			assert.are.equals("pobb.in", answers[1].result.source)
			assert.are.equals("from a link", ok("build_notes").notes)
		end)

		it("does not replace a build that changed while the link downloaded", function()
			local code = codeFor("from a link")
			local requested
			buildSites.DownloadBuild = function(link, site, callback)
				requested = callback
			end
			local answers = { }
			registry.tools.call(registry.tools.find("build_open"), { link = "https://pobb.in/AbCdEf123", discard_unsaved = true }, function(result, message)
				table.insert(answers, { result = result, message = message })
			end)
			-- The user edits the build meanwhile.
			build.notesTab.controls.edit:SetText("typed during the download")
			build.modFlag = true
			requested(true, code)
			assert.is_nil(answers[1].result)
			assert.is_truthy(answers[1].message:find("changed while", 1, true))
			assert.are.equals("typed during the download", build.notesTab.controls.edit.buf)
		end)

		it("accepts only the build sites it was checked against", function()
			buildSites.DownloadBuild = function(link, site, callback) end
			for _, link in ipairs({ "https://pobb.in/abc", "https://poe.ninja/poe2/pob/1f031", "https://maxroll.gg/poe2/pob/os3rg0yo" }) do
				-- Accepted links wait for the download: no answer yet.
				local answers = { }
				registry.tools.call(registry.tools.find("build_open"), { link = link, discard_unsaved = true }, function(result, message)
					table.insert(answers, message or "result")
				end)
				assert.are.same({ }, answers, link)
			end
			local message = fails("build_open", { link = "https://rentry.co/abcdef" })
			assert.is_truthy(message:find("pobb.in", 1, true))
		end)

		it("reports a failed download, and links from sites PoB does not support", function()
			buildSites.DownloadBuild = function(link, site, callback)
				callback(false, "404 Not Found")
			end
			local result, message = call("build_open", { link = "https://pobb.in/missing" })
			assert.is_nil(result)
			assert.is_truthy(message:find("404", 1, true))
			assert.is_truthy(fails("build_open", { link = "https://example.com/build" }):find("pobb.in", 1, true))
		end)
	end)

	describe("build_save", function()
		local buildPath

		before_each(function()
			fakeFileSearch()
			buildPath = main.buildPath
			main.buildPath = tempFolder()
		end)

		after_each(function()
			_G.NewFileSearch = realNewFileSearch
			main.buildPath = buildPath
		end)

		local function exists(relative)
			local file = io.open(main.buildPath .. relative, "r")
			if file then
				file:close()
			end
			return file ~= nil
		end

		it("needs a name for a build that has no file yet", function()
			assert.is_truthy(fails("build_save"):find("name", 1, true))
		end)

		it("saves under a name, in a folder, and the build then works on that file", function()
			build.modFlag = true
			local result = ok("build_save", { name = "My Witch", folder = "Leveling" })
			assert.are.equals("Leveling/My Witch.xml", result.saved)
			assert.is_true(exists("Leveling/My Witch.xml"))
			assert.is_false(build:HasUnsavedChanges())
			build.modFlag = true
			assert.are.equals("Leveling/My Witch.xml", ok("build_save").saved)
		end)

		it("never replaces another existing build unless told to", function()
			ok("build_save", { name = "Taken" })
			ok("build_open", { new = true })
			assert.is_truthy(fails("build_save", { name = "Taken" }):find("overwrite", 1, true))
			assert.are.equals("Taken.xml", ok("build_save", { name = "Taken", overwrite = true }).saved)
		end)

		it("refuses a folder without a name to save under", function()
			ok("build_save", { name = "Has File" })
			assert.is_truthy(fails("build_save", { folder = "Leveling" }):find("name", 1, true))
		end)

		it("refuses folders that do not exist", function()
			assert.is_truthy(fails("build_save", { name = "X", folder = "Nope" }):find("no folder", 1, true))
		end)
	end)
end)

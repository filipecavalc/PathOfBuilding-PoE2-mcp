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

-- A build share code, as the Import/Export tab makes one (with the stand-in compression).
local function codeOf(xml)
	return (common.base64.encode(Deflate(xml)):gsub("+", "-"):gsub("/", "_"))
end

-- Let the build recalculate as a frame does.
local function frame()
	build.buildFlag = true
	runCallback("OnFrame")
end

-- The XML of a new build at a level, as another build to compare with.
local function otherBuildXML(level)
	newBuild()
	build.characterLevel = level
	build.characterLevelAutoMode = false
	frame()
	local xml = build:SaveDB("code")
	build.abortSave = true
	return xml
end

local function compareTab()
	return build.compareTab
end

describe("MCP Compare tools", function()
	before_each(function()
		if build then
			build.abortSave = true
		end
		while main.popups[1] do
			main:ClosePopup()
		end
		fakeCompression()
		newBuild()
		registry = McpTools.New({ })
		assert.is_true(registry:Load("Build", function(T)
			LoadModule("Modules/McpTools/Build", T)
		end))
		assert.is_true(registry:Load("Compare", function(T)
			LoadModule("Modules/McpTools/Compare", T)
		end))
	end)

	after_each(function()
		restoreCompression()
		build.abortSave = true
		while main.popups[1] do
			main:ClosePopup()
		end
	end)

	describe("compare_set add", function()
		it("adds a build code as a comparison, shown in the tab, and compare_get lists it", function()
			local xml = otherBuildXML(70)
			newBuild()
			local result = ok("compare_set", { add = { code = codeOf(xml) } })
			assert.are.equals(1, result.shown)
			assert.are.equals(1, #compareTab().compareEntries)
			assert.are.equals(1, compareTab().activeCompareIndex)
			assert.are.equals("Imported build", compareTab().compareEntries[1].label)
			local listed = ok("compare_get")
			assert.are.equals(1, #listed.comparisons)
			assert.are.equals("Imported build", listed.comparisons[1].label)
			assert.are.equals(70, listed.comparisons[1].level)
			assert.are.equals(1, listed.shown)
		end)

		it("takes the label given instead of the window's", function()
			local xml = otherBuildXML(70)
			newBuild()
			ok("compare_set", { add = { code = codeOf(xml), name = "Guide build" } })
			assert.are.equals("Guide build", compareTab().compareEntries[1].label)
		end)

		it("refuses what is not a PoE2 build, adding nothing", function()
			newBuild()
			local message = fails("compare_set", { add = { code = codeOf('<PathOfBuilding><Build level="1"/></PathOfBuilding>') } })
			assert.matches("PoE2", message)
			fails("compare_set", { add = { code = "not a code" } })
			assert.are.equals(0, #compareTab().compareEntries)
		end)

		it("refuses no source, or two", function()
			local xml = otherBuildXML(70)
			newBuild()
			assert.matches("exactly one", fails("compare_set", { add = { } }))
			assert.matches("exactly one", fails("compare_set", { add = { code = codeOf(xml), current = true } }))
			assert.are.equals(0, #compareTab().compareEntries)
		end)

		it("adds a copy of the open build as it is now, unsaved changes included", function()
			newBuild()
			build.characterLevel = 42
			build.characterLevelAutoMode = false
			frame()
			ok("compare_set", { add = { current = true } })
			local entry = compareTab().compareEntries[1]
			assert.are.equals(42, entry.characterLevel)
			-- As the open build's own code imported with the Import tab's "Import as comparison"
			assert.are.equals("Imported comparison", entry.label)
		end)

		it("refuses a label longer than the import box takes, counted in bytes", function()
			newBuild()
			local message = fails("compare_set", { add = { current = true, name = string.rep("é", 60) } })
			assert.matches("100", message)
			assert.are.equals(0, #compareTab().compareEntries)
		end)

		it("keeps the open build's window title", function()
			local xml = otherBuildXML(70)
			newBuild()
			local titles = { }
			local setTitle = main.SetWindowTitleSubtext
			main.SetWindowTitleSubtext = function(self, subtext)
				table.insert(titles, subtext)
				return setTitle(self, subtext)
			end
			local result, message = call("compare_set", { add = { code = codeOf(xml) } })
			main.SetWindowTitleSubtext = setTitle
			assert.is_truthy(result, message)
			assert.is_truthy(titles[1])
			assert.matches("^" .. build.buildName:gsub("%p", "%%%0"), titles[#titles])
		end)

		it("adds a saved build from the builds folder, labelled with its name", function()
			local xml = otherBuildXML(55)
			newBuild()
			local buildPath = main.buildPath
			main.buildPath = os.tmpname() .. "-builds/"
			os.execute('mkdir -p "' .. main.buildPath .. 'Guides"')
			local file = assert(io.open(main.buildPath .. "Guides/Witch Guide.xml", "w"))
			file:write(xml)
			file:close()
			local result, message = call("compare_set", { add = { path = "Guides/Witch Guide.xml" } })
			local missing = fails("compare_set", { add = { path = "Guides/Nothing.xml" } })
			main.buildPath = buildPath
			assert.is_truthy(result, message)
			assert.are.equals("Witch Guide", compareTab().compareEntries[1].label)
			assert.are.equals(55, compareTab().compareEntries[1].characterLevel)
			assert.matches("builds_list", missing)
			assert.are.equals(1, #compareTab().compareEntries)
		end)

		it("downloads a build link through PoB, labelled with the site", function()
			local xml = otherBuildXML(66)
			newBuild()
			local download = buildSites.DownloadBuild
			local asked
			buildSites.DownloadBuild = function(link, site, callback)
				asked = link
				callback(true, codeOf(xml))
			end
			local result, message = call("compare_set", { add = { link = "https://pobb.in/abc123" } })
			buildSites.DownloadBuild = download
			assert.is_truthy(result, message)
			assert.are.equals("https://pobb.in/abc123", asked)
			assert.are.equals("Imported from pobb.in", compareTab().compareEntries[1].label)
			assert.are.equals(66, compareTab().compareEntries[1].characterLevel)
		end)

		it("says why a download failed, adding nothing", function()
			newBuild()
			local download = buildSites.DownloadBuild
			buildSites.DownloadBuild = function(link, site, callback)
				callback(false, "Not found")
			end
			local message = fails("compare_set", { add = { link = "https://pobb.in/abc123" } })
			buildSites.DownloadBuild = download
			assert.matches("Not found", message)
			assert.matches("Path of Building cannot download", fails("compare_set", { add = { link = "https://example.com/x" } }))
			assert.are.equals(0, #compareTab().compareEntries)
		end)

		it("leaves the open build saved", function()
			local xml = otherBuildXML(70)
			newBuild()
			frame()
			build.modFlag = false
			ok("compare_set", { add = { code = codeOf(xml) } })
			assert.is_falsy(build:HasUnsavedChanges())
		end)

		it("works while the user has a dialog open, leaving it open", function()
			local xml = otherBuildXML(70)
			newBuild()
			main:OpenMessagePopup("Note", "The user's own dialog")
			ok("compare_set", { add = { code = codeOf(xml) } })
			assert.are.equals(1, #compareTab().compareEntries)
			assert.is_truthy(main.popups[1])
		end)
	end)

	-- Two comparisons: "Level 60" (1) and "Level 80" (2), the second shown.
	local function twoComparisons()
		local first, second = otherBuildXML(60), otherBuildXML(80)
		newBuild()
		ok("compare_set", { add = { code = codeOf(first), name = "Level 60" } })
		ok("compare_set", { add = { code = codeOf(second), name = "Level 80" } })
	end

	-- A build with two of each set ("Second ...") and, in the first skill set, Fireball and Spark groups.
	local function buildWithSets()
		newBuild()
		local treeTab = build.treeTab
		local spec = new("PassiveSpec"):PassiveSpec(build, latestTreeVersion)
		spec.title = "Second tree"
		table.insert(treeTab.specList, spec)
		build.itemsTab:NewItemSet(nil, "Second items")
		build.skillsTab:NewSkillSet(nil, "Second skills")
		build.configTab:NewConfigSet(nil, "Second config")
		build.skillsTab:PasteSocketGroup("Fireball 20/0  1")
		build.skillsTab:PasteSocketGroup("Spark 20/0  1")
		frame()
		local xml = build:SaveDB("code")
		build.abortSave = true
		newBuild()
		ok("compare_set", { add = { code = codeOf(xml), name = "With sets" } })
		return compareTab().compareEntries[1]
	end

	describe("compare_set sets and main skill", function()
		it("lists the comparison's sets and main skill", function()
			buildWithSets()
			local info = ok("compare_get").comparisons[1]
			assert.are.equals(2, #info.treeSets)
			assert.are.equals("Second tree", info.treeSets[2].title)
			assert.is_true(info.treeSets[1].active)
			assert.are.equals("Second items", info.itemSets[2].title)
			assert.are.equals("Second skills", info.skillSets[2].title)
			assert.are.equals("Second config", info.configSets[2].title)
			assert.are.equals(1, info.mainSkill.group)
			assert.matches("Fireball", info.mainSkill.groupLabel)
			assert.are.equals("Fireball", info.mainSkill.activeSkill)
			assert.are.equals("Projectile", info.mainSkill.statSet)
		end)

		it("switches the comparison's sets as the tab's set lists do", function()
			local entry = buildWithSets()
			local result = ok("compare_set", { treeSet = "Second tree", itemSet = "Second items", skillSet = 2, configSet = "second config" })
			assert.are.equals(2, entry.treeTab.activeSpec)
			assert.are.equals("Second items", entry.itemsTab.itemSets[entry.itemsTab.activeItemSetId].title)
			assert.are.equals("Second skills", entry.skillsTab.skillSets[entry.skillsTab.activeSkillSetId].title)
			assert.are.equals("Second config", entry.configTab.configSets[entry.configTab.activeConfigSetId].title)
			assert.is_true(result.comparisons[1].treeSets[2].active)
			assert.is_falsy(entry.buildFlag)
		end)

		it("picks the comparison's main skill as the tab's skill lists do", function()
			local entry = buildWithSets()
			local result = ok("compare_set", { mainSkill = { group = "Spark" } })
			assert.are.equals(2, entry.mainSocketGroup)
			assert.are.equals("Spark", result.comparisons[1].mainSkill.activeSkill)
			result = ok("compare_set", { mainSkill = { group = 1, statSet = "Explosion" } })
			assert.are.equals(1, entry.mainSocketGroup)
			assert.are.equals("Explosion", result.comparisons[1].mainSkill.statSet)
		end)

		it("refuses a set or a choice that is not there, changing nothing", function()
			local entry = buildWithSets()
			local message = fails("compare_set", { treeSet = "Second tree", itemSet = "Nothing" })
			assert.matches("Second items", message)
			assert.are.equals(1, entry.treeTab.activeSpec)
			-- The second skill set has no groups, so no stat set to choose
			message = fails("compare_set", { skillSet = 2, mainSkill = { statSet = "Projectile" } })
			assert.matches("no statSet choices", message)
			assert.are.equals(1, entry.skillsTab.activeSkillSetId)
			assert.are.equals(1, entry.mainSocketGroup)
			message = fails("compare_set", { mainSkill = { group = 2, statSet = "Nothing" } })
			assert.matches("Explosion", fails("compare_set", { mainSkill = { group = 1, statSet = "Nothing" } }))
			assert.are.equals(1, entry.mainSocketGroup)
			assert.are.equals("Projectile", ok("compare_get").comparisons[1].mainSkill.statSet)
		end)

		it("puts the tree and the window title back when a later choice is refused", function()
			local entry = buildWithSets()
			local titles = { }
			local setTitle = main.SetWindowTitleSubtext
			main.SetWindowTitleSubtext = function(self, subtext)
				table.insert(titles, subtext)
				return setTitle(self, subtext)
			end
			local result, message = call("compare_set", { treeSet = 2, mainSkill = { statSet = "Nothing" } })
			main.SetWindowTitleSubtext = setTitle
			assert.is_nil(result)
			assert.matches("Explosion", message)
			assert.are.equals(1, entry.treeTab.activeSpec)
			assert.matches("^" .. build.buildName:gsub("%p", "%%%0"), titles[#titles])
		end)

		it("changes the comparison shown, then its sets", function()
			local other = otherBuildXML(80)
			local entry = buildWithSets()
			ok("compare_set", { add = { code = codeOf(other) } })
			ok("compare_set", { comparison = "With sets", treeSet = 2 })
			assert.are.equals(1, compareTab().activeCompareIndex)
			assert.are.equals(2, entry.treeTab.activeSpec)
		end)
	end)

	describe("compare_get stats", function()
		local function row(rows, label)
			for _, entry in ipairs(rows) do
				if entry.stat == label then
					return entry
				end
			end
		end

		it("gives the Summary's stats that differ, as the tab writes them", function()
			local xml = otherBuildXML(70)
			newBuild()
			frame()
			ok("compare_set", { add = { code = codeOf(xml), name = "Level 70" } })
			local result = ok("compare_get")
			assert.are.equals(1, result.stats.comparison)
			assert.are.equals("Level 70", result.stats.label)
			local life = row(result.stats.rows, "Total Life")
			assert.is_truthy(life)
			assert.are.equals(tostring(build.calcsTab.mainOutput.Life), life.yours:gsub(",", ""))
			assert.are.equals(tostring(compareTab().compareEntries[1].calcsTab.mainOutput.Life), life.compared:gsub(",", ""))
			assert.matches("^%+", life.difference)
			assert.matches("%%%)$", life.difference)
			-- Equal stats are left out
			for _, entry in ipairs(result.stats.rows) do
				assert.are_not.equals(entry.yours, entry.compared)
			end
		end)

		it("gives every stat the Summary shows when asked, and another comparison's", function()
			local first, second = otherBuildXML(70), otherBuildXML(1)
			newBuild()
			frame()
			ok("compare_set", { add = { code = codeOf(first), name = "Level 70" } })
			ok("compare_set", { add = { code = codeOf(second), name = "Level 1" } })
			local same = ok("compare_get", { onlyDifferences = false })
			assert.are.equals(2, same.stats.comparison)
			local life = row(same.stats.rows, "Total Life")
			assert.are.equals(life.yours, life.compared)
			assert.is_nil(life.difference)
			assert.is_nil(row(ok("compare_get").stats.rows, "Total Life"))
			assert.is_truthy(row(ok("compare_get", { comparison = "Level 70" }).stats.rows, "Total Life"))
			assert.are.equals(2, compareTab().activeCompareIndex)
		end)

		it("has no stats without comparisons", function()
			local result = ok("compare_get")
			assert.are.equals(0, #result.comparisons)
			assert.is_nil(result.stats)
			assert.matches("no comparisons", fails("compare_get", { comparison = 1 }))
		end)
	end)

	describe("compare_set remove and show", function()
		it("shows another comparison, by number or label", function()
			twoComparisons()
			assert.are.equals(1, ok("compare_set", { comparison = 1 }).shown)
			assert.are.equals(1, compareTab().activeCompareIndex)
			assert.are.equals(2, ok("compare_set", { comparison = "level 80" }).shown)
			assert.are.equals(2, compareTab().activeCompareIndex)
		end)

		it("refuses a comparison that is not there, listing them", function()
			twoComparisons()
			local message = fails("compare_set", { comparison = "Level 99" })
			assert.matches("1 'Level 60'", message)
			assert.matches("2 'Level 80'", message)
			assert.matches("No comparison is '3'", fails("compare_set", { comparison = 3 }))
			assert.are.equals(2, compareTab().activeCompareIndex)
		end)

		it("removes a comparison, the tab showing the one left", function()
			twoComparisons()
			local result = ok("compare_set", { remove = 2 })
			assert.are.equals("Level 80", result.removed)
			assert.are.equals(1, #compareTab().compareEntries)
			assert.are.equals(1, compareTab().activeCompareIndex)
			assert.are.equals(1, result.shown)
			ok("compare_set", { remove = "Level 60" })
			assert.are.equals(0, #compareTab().compareEntries)
			assert.is_nil(ok("compare_get").shown)
		end)

		it("removes on its own", function()
			twoComparisons()
			assert.matches("on its own", fails("compare_set", { remove = 1, comparison = 2 }))
			assert.matches("on its own", fails("compare_set", { remove = 1, treeSet = 1 }))
			assert.are.equals(2, #compareTab().compareEntries)
		end)
	end)
end)

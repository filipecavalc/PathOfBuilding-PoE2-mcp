local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")

local registry

-- The passive tree of a real PoE2 build (a level 93 Blood Mage): six nodes in each weapon set, forty
-- attribute nodes, six jewel sockets (their jewels are not part of this copy).
local GRIM_PILLARS = [[<?xml version="1.0" encoding="UTF-8"?>
<PathOfBuilding2>
	<Build ascendClassName="Blood Mage" characterLevelAutoMode="false" className="Witch" level="93" mainSocketGroup="1" targetVersion="0_1" viewMode="TREE"/>
	<Tree activeSpec="1">
		<Spec ascendClassId="2" ascendancyInternalId="Witch2" classId="1" classInternalId="1" masteryEffects="" nodes="94,535,722,1433,1755,2335,2672,2732,3165,3251,3472,3567,4140,4346,4519,4623,4739,4828,5284,5314,5501,7777,7960,8415,8616,10131,10159,10398,11672,11741,13407,13724,13823,14267,14446,15618,15775,16705,16790,18845,19044,19955,20677,21245,21984,22290,23040,23382,25026,26135,26196,26282,26383,26682,26739,28267,29009,29240,29502,29959,30117,30808,31223,31238,31765,31977,32054,32745,32763,33722,34621,36302,36379,38493,38537,38541,39037,39131,41669,41965,41972,43893,44455,45319,45569,45702,45885,45918,46088,46197,46554,46742,46819,47168,47931,47976,48524,48530,48552,48773,48821,50104,50192,51184,51741,52241,54447,54521,55596,55621,55947,56162,56265,57178,57513,57710,57821,58115,58183,59093,59362,59538,59822,60362,60515,61179,61333,61403,61419,61601,61834,62388,62677,65393" secondaryAscendClassId="nil" treeVersion="0_5">
			<WeaponSet1 nodes="94,7777,26739,43893,52241,58115"/>
			<WeaponSet2 nodes="19955,32054,41669,41972,44455,60515"/>
			<Overrides>
				<AttributeOverride dexNodes="30808" intNodes="1433,3251,4140,5314,8616,10131,11672,11741,14267,14446,15775,16705,23382,29009,29240,31238,33722,39037,39131,46554,46819,47931,48552,50104,57710,59093,59538,61403" strNodes="722,31765,45885,47168,47976,48773,51741,54521,57821,59362,62677"/>
			</Overrides>
		</Spec>
	</Tree>
</PathOfBuilding2>]]

local HELMET = [[Rarity: RARE
Onslaught Glance
Ancestral Tiara
Energy Shield: 349
Item Level: 81
Quality: 20
LevelReq: 80
Implicits: 0
71% increased Energy Shield
+37 to maximum Life
+32 to maximum Mana
+35 to Intelligence]]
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

-- Add an item from its text and put it in a slot, as choosing it in the slot's list does.
local function equip(text, slotName)
	local item = new("Item"):Item(text)
	build.itemsTab:AddItem(item, true)
	build.itemsTab.slots[slotName]:SetSelItemId(item.id)
	build.itemsTab:PopulateSlots()
	frame()
	return item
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

		it("gives an immunity only one side has, without a difference or a colon after its name", function()
			newBuild()
			frame()
			local plain = build:SaveDB("code")
			build.abortSave = true
			newBuild()
			equip("Rarity: RARE\nTest Pendant\nCrimson Amulet\nImplicits: 0\nChaos Inoculation", "Amulet")
			ok("compare_set", { add = { code = codeOf(plain), name = "Plain" } })
			local rows = ok("compare_get").stats.rows
			assert.are.same({ stat = "Chaos Resistance", yours = "Immune", compared = "-" }, row(rows, "Chaos Resistance"))
			for _, entry in ipairs(rows) do
				assert.is_nil(entry.stat:find(":$"), entry.stat)
			end
		end)

		it("gives the minion's stats for a side whose main skill is a minion skill, as the tab does", function()
			newBuild()
			frame()
			local plain = build:SaveDB("code")
			build.abortSave = true
			newBuild()
			build.skillsTab:PasteSocketGroup("Raise Zombie 20/0  1")
			frame()
			local minions = build:SaveDB("code")
			local minionLife = build.calcsTab.mainEnv.minion.output.Life
			assert.are_not.equals(minionLife, build.calcsTab.mainOutput.Life)
			local function number(text)
				return tonumber((text:gsub(",", "")))
			end
			ok("compare_set", { add = { code = codeOf(plain), name = "Plain" } })
			local life = row(ok("compare_get", { onlyDifferences = false }).stats.rows, "Total Life")
			assert.are.equals(minionLife, number(life.yours))
			assert.are.equals(compareTab().compareEntries[1].calcsTab.mainOutput.Life, number(life.compared))
			-- And the other way round
			build.abortSave = true
			newBuild()
			frame()
			ok("compare_set", { add = { code = codeOf(minions), name = "Minions" } })
			life = row(ok("compare_get", { onlyDifferences = false }).stats.rows, "Total Life")
			assert.are.equals(build.calcsTab.mainOutput.Life, number(life.yours))
			assert.are.equals(minionLife, number(life.compared))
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

	local function find(list, field, value)
		for _, entry in ipairs(list or { }) do
			if entry[field] == value then
				return entry
			end
		end
	end

	local function contains(list, pattern)
		for _, line in ipairs(list or { }) do
			if line:match(pattern) then
				return true
			end
		end
		return false
	end

	describe("compare_get tree", function()
		-- Grim Pillars with keystone 45918 left out, the passives of Weapon Set 1 and 2 swapped (94 is in
		-- Weapon Set 1), and attribute node 722 giving Dexterity instead of Strength.
		local function grimVariant()
			return (GRIM_PILLARS:gsub(",45918,", ","):gsub("<WeaponSet1 ", "<WeaponSetX "):gsub("<WeaponSet2 ", "<WeaponSet1 ")
				:gsub("<WeaponSetX ", "<WeaponSet2 "):gsub('dexNodes="30808"', 'dexNodes="722,30808"')
				:gsub('strNodes="722,', 'strNodes="'))
		end

		it("lists the passives only one side has, and the weapon set and attribute differences", function()
			loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
			frame()
			ok("compare_set", { add = { code = codeOf(grimVariant()), name = "Variant" } })
			local tree = ok("compare_get", { sections = { "tree" } }).tree
			assert.is_truthy(find(tree.onlyYours.keystones, "id", 45918))
			assert.are.equals(0, #tree.onlyCompared.keystones)
			assert.is_number(tree.onlyYours.smallPassives)
			local moved = find(tree.weaponSets, "id", 94)
			assert.are.equals(1, moved.yours)
			assert.are.equals(2, moved.compared)
			local attribute = find(tree.attributes, "id", 722)
			assert.are.equals("Strength", attribute.yours)
			assert.are.equals("Dexterity", attribute.compared)
			assert.is_nil(find(tree.attributes, "id", 1433))
		end)

		it("lists every passive that differs in pages, on request", function()
			loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
			frame()
			ok("compare_set", { add = { code = codeOf(grimVariant()) } })
			local tree = ok("compare_get", { sections = { "tree" }, treeNodes = { } }).tree
			local keystone = find(tree.nodes, "id", 45918)
			assert.are.equals("yours", keystone.side)
			assert.are.equals("Keystone", keystone.type)
			assert.are.equals(tree.page.total, #tree.nodes)
		end)
	end)

	describe("compare_get items", function()
		local function itemBuilds()
			newBuild()
			equip(HELMET:gsub("%+37 to maximum Life", "+50 to maximum Life"), "Helmet")
			equip(BELT, "Belt")
			local xml = build:SaveDB("code")
			build.abortSave = true
			newBuild()
			equip(HELMET, "Helmet")
			ok("compare_set", { add = { code = codeOf(xml) } })
		end

		it("lists the slots that differ, as the tab marks them", function()
			itemBuilds()
			local items = ok("compare_get", { sections = { "items" } }).items
			local belt = find(items.slots, "slot", "Belt")
			assert.is_nil(belt.yours)
			assert.are.equals("Hypnotic Trap, Linen Belt", belt.compared.name)
			assert.are.equals("Linen Belt", belt.compared.base)
			assert.are.equals("RARE", belt.compared.rarity)
			assert.are.equals("(missing)", belt.difference)
			assert.is_nil(find(items.slots, "slot", "Helmet"))
			local all = ok("compare_get", { sections = { "items" }, onlyDifferences = false }).items
			assert.are.equals("(match)", find(all.slots, "slot", "Helmet").difference)
		end)

		it("gives one slot's items with their mod lines marked against the other side", function()
			itemBuilds()
			local slot = ok("compare_get", { itemSlot = "Helmet" }).items.slot
			assert.are.equals("Helmet", slot.slot)
			assert.is_true(contains(slot.yours, "^< %+37 to maximum Life$"), table.concat(slot.yours, " | "))
			assert.is_true(contains(slot.compared, "^> %+50 to maximum Life$"))
			assert.is_true(contains(slot.yours, "^Onslaught Glance"))
			assert.is_false(contains(slot.yours, "^[<>+] %+35 to Intelligence"))
			assert.matches("Ring 1", fails("compare_get", { itemSlot = "Nowhere" }))
			-- With the slot list too when asked
			local both = ok("compare_get", { sections = { "items" }, itemSlot = "Helmet" }).items
			assert.is_truthy(both.slot)
			assert.is_truthy(find(both.slots, "slot", "Belt"))
		end)

		it("compares the jewels in the tree's sockets, by label or node id", function()
			loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
			frame()
			local xml = build:SaveDB("code")
			build.abortSave = true
			loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
			equip("Rarity: RARE\nGlyph Gleam\nRuby\nItem Level: 80\n--\n+20 to maximum Life", "Jewel 7960")
			ok("compare_set", { add = { code = codeOf(xml) } })
			local items = ok("compare_get", { sections = { "items" } }).items
			local jewel = find(items.slots, "nodeId", 7960)
			assert.are.equals("Glyph Gleam, Ruby", jewel.yours.name)
			assert.are.equals("(extra)", jewel.difference)
			local slot = ok("compare_get", { itemSlot = "Jewel 7960" }).items.slot
			assert.are.equals(7960, slot.nodeId)
			assert.is_true(contains(slot.yours, "^%+ %+20 to maximum Life$"), table.concat(slot.yours, " | "))
		end)
	end)

	describe("compare_get skills", function()
		it("pairs the groups as the tab does, marking gems only one side has", function()
			newBuild()
			build.skillsTab:PasteSocketGroup("Fireball 19/0  1\nPierce I 1/0  1")
			build.skillsTab:PasteSocketGroup("Spark 20/0  1")
			frame()
			local xml = build:SaveDB("code")
			build.abortSave = true
			newBuild()
			build.skillsTab:PasteSocketGroup("Fireball 20/0  1\nMagnified Area I 1/0  1")
			frame()
			ok("compare_set", { add = { code = codeOf(xml) } })
			local skills = ok("compare_get", { sections = { "skills" } }).skills
			assert.are.equals(2, #skills.groups)
			local fireball = skills.groups[1]
			assert.are.equals(1, fireball.yours.group)
			assert.are.equals(1, fireball.compared.group)
			assert.is_true(contains(fireball.yours.gems, "^Fireball 20/0$"), table.concat(fireball.yours.gems, " | "))
			assert.is_true(contains(fireball.compared.gems, "^Fireball 19/0$"))
			assert.is_true(contains(fireball.yours.gems, "^%+ Magnified Area I"))
			assert.is_true(contains(fireball.yours.gems, "^%- Pierce I$"))
			assert.is_true(contains(fireball.compared.gems, "^%+ Pierce I"))
			local spark = skills.groups[2]
			assert.is_nil(spark.yours)
			assert.are.equals(2, spark.compared.group)
		end)

		it("lists a gem both have once, at each side's level, then what only this side has, then what it lacks by name", function()
			newBuild()
			build.skillsTab:PasteSocketGroup("Fireball 20/0  1\nUnleash 1/0  1\nMagnified Area I 1/0  1\nFireball 7/0  1\nControlled Destruction 1/0  1\nSpell Echo 1/0  1")
			frame()
			local xml = build:SaveDB("code")
			build.abortSave = true
			newBuild()
			build.skillsTab:PasteSocketGroup("Pierce I 1/0  1\nFireball 19/0  1\nArcane Tempo 1/0  1\nFireball 3/0  1")
			frame()
			ok("compare_set", { add = { code = codeOf(xml) } })
			local group = ok("compare_get", { sections = { "skills" } }).skills.groups[1]
			local function gems(side)
				local names = { }
				for i, gem in ipairs(group[side].gems) do
					names[i] = gem:gsub(" [%d/]+$", "")
				end
				return names
			end
			assert.are.equals("Fireball 19/0", group.yours.gems[1])
			assert.are.equals("Fireball 20/0", group.compared.gems[1])
			assert.are.same({ "Fireball", "+ Pierce I", "+ Arcane Tempo", "- Controlled Destruction", "- Magnified Area I", "- Spell Echo", "- Unleash" }, gems("yours"))
			assert.are.same({ "Fireball", "+ Unleash", "+ Magnified Area I", "+ Controlled Destruction", "+ Spell Echo", "- Arcane Tempo", "- Pierce I" }, gems("compared"))
		end)

		it("leaves out groups that are the same", function()
			newBuild()
			build.skillsTab:PasteSocketGroup("Fireball 20/0  1")
			frame()
			ok("compare_set", { add = { current = true } })
			assert.are.equals(0, #ok("compare_get", { sections = { "skills" } }).skills.groups)
			assert.are.equals(1, #ok("compare_get", { sections = { "skills" }, onlyDifferences = false }).skills.groups)
		end)
	end)

	describe("compare_copy", function()
		it("copies the comparison's tree as 'Copy tree' does, and makes it active with use", function()
			loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
			frame()
			local xml = build:SaveDB("code")
			build.abortSave = true
			newBuild()
			frame()
			ok("compare_set", { add = { code = codeOf(xml) } })
			local result = ok("compare_copy", { what = "tree", use = true })
			assert.are.equals(2, build.treeTab.activeSpec)
			assert.is_true(result.tree.active)
			assert.is_true(build.spec.allocNodes[45918] ~= nil)
			assert.is_truthy(result.statChanges[1])
			assert.is_truthy(build:HasUnsavedChanges())
			result = ok("compare_copy", { what = "tree" })
			assert.are.equals(3, #build.treeTab.specList)
			assert.are.equals(3, result.tree.index)
			assert.matches("%(Compared%)$", result.tree.title)
			assert.is_false(result.tree.active)
			assert.are.equals(2, build.treeTab.activeSpec)
		end)

		it("says which tree is active when a copy has the title of another, as the window's loadouts pick", function()
			-- A build on the same tree version as the open one
			newBuild()
			frame()
			local xml = build:SaveDB("code")
			build.abortSave = true
			newBuild()
			frame()
			ok("compare_set", { add = { code = codeOf(xml) } })
			ok("compare_copy", { what = "tree" })
			-- A second copy titled as the first: Path of Building makes the first one active
			local result = ok("compare_copy", { what = "tree", use = true })
			assert.is_false(result.tree.active)
			assert.are.equals(2, result.activeTree.index)
		end)

		it("copies an item, or equips it in the same slot", function()
			newBuild()
			equip(BELT, "Belt")
			local xml = build:SaveDB("code")
			build.abortSave = true
			newBuild()
			frame()
			ok("compare_set", { add = { code = codeOf(xml) } })
			local result = ok("compare_copy", { what = "item", slot = "Belt" })
			assert.are.equals("Hypnotic Trap, Linen Belt", build.itemsTab.items[result.item.id].name)
			assert.is_false(result.equipped)
			assert.are.equals(0, build.itemsTab.slots["Belt"].selItemId)
			result = ok("compare_copy", { what = "item", slot = "belt", use = true })
			assert.is_true(result.equipped)
			assert.are.equals(result.item.id, build.itemsTab.slots["Belt"].selItemId)
		end)

		it("refuses a slot the comparison leaves empty, or one the open build does not show, copying nothing", function()
			loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
			equip("Rarity: RARE\nGlyph Gleam\nRuby\nItem Level: 80\n--\n+20 to maximum Life", "Jewel 7960")
			local xml = build:SaveDB("code")
			build.abortSave = true
			newBuild()
			frame()
			ok("compare_set", { add = { code = codeOf(xml) } })
			local count = 0
			for _ in pairs(build.itemsTab.items) do count = count + 1 end
			assert.matches("no item", fails("compare_copy", { what = "item", slot = "Helmet" }))
			-- The new build's tree does not allocate the socket
			assert.matches("Jewel 7960", fails("compare_copy", { what = "item", slot = "Jewel 7960", use = true }))
			local after = 0
			for _ in pairs(build.itemsTab.items) do after = after + 1 end
			assert.are.equals(count, after)
			-- Copying it to the item list is still allowed, as the window's Copy
			ok("compare_copy", { what = "item", slot = "Jewel 7960" })
			assert.matches("^slot: ", fails("compare_copy", { what = "item", slot = "Nowhere" }))
			assert.matches("'slot' is for", fails("compare_copy", { what = "tree", slot = "Helmet" }))
		end)

		it("equips a jewel in a socket the open build's tree allocates; a tree copy leaves its jewels out", function()
			loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
			equip("Rarity: RARE\nGlyph Gleam\nRuby\nItem Level: 80\n--\n+20 to maximum Life", "Jewel 7960")
			local xml = build:SaveDB("code")
			build.abortSave = true
			loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
			frame()
			ok("compare_set", { add = { code = codeOf(xml) } })
			local result = ok("compare_copy", { what = "item", slot = "Jewel 7960", use = true })
			assert.is_true(result.equipped)
			assert.are.equals(result.item.id, build.itemsTab.slots["Jewel 7960"].selItemId)
			assert.is_truthy(result.statChanges[1])
			local tree = ok("compare_copy", { what = "tree" }).tree
			assert.is_nil(next(build.treeTab.specList[tree.index].jewels))
		end)

		it("copies the configuration as the tab's button, listing what changed and what still differs", function()
			newBuild()
			build.configTab.input.usePowerCharges = true
			build.configTab:BuildModList()
			frame()
			local xml = build:SaveDB("code")
			build.abortSave = true
			newBuild()
			build.configTab.input.useFrenzyCharges = true
			build.configTab:BuildModList()
			frame()
			ok("compare_set", { add = { code = codeOf(xml) } })
			local result = ok("compare_copy", { what = "config" })
			assert.is_true(build.configTab.input.usePowerCharges)
			local charges = find(result.config.changed, "var", "usePowerCharges")
			assert.are.equals("No", charges.before)
			assert.are.equals("Yes", charges.after)
			-- Only options whose control shows another value
			for _, option in ipairs(result.config.changed) do
				assert.are_not.equals(option.before, option.after)
			end
			-- The button does not clear what only the open build has
			assert.is_true(build.configTab.input.useFrenzyCharges)
			assert.is_truthy(find(result.config.stillDifferent, "var", "useFrenzyCharges"))
		end)

		it("refuses while the user has a dialog open", function()
			local xml = otherBuildXML(70)
			newBuild()
			ok("compare_set", { add = { code = codeOf(xml) } })
			main:OpenMessagePopup("Note", "The user's own dialog")
			assert.matches("dialog", fails("compare_copy", { what = "tree" }))
			assert.are.equals(1, #build.treeTab.specList)
		end)
	end)

	describe("compare_power", function()
		-- Call compare_power and run frames until it answers.
		local function power(args, beforeFrame)
			local def = registry.tools.find("compare_power")
			local input = McpProtocol.Object(args or { })
			assert.is_nil(McpProtocol.ValidateArguments(def.inputSchema, input))
			local answer
			registry.tools.call(def, input, function(result, message)
				answer = { result = result, message = message }
			end)
			local frames = 0
			while not answer and frames < 20000 do
				if beforeFrame then
					beforeFrame(frames)
				end
				registry:OnFrame()
				frames = frames + 1
			end
			assert.is_truthy(answer, "no answer after " .. frames .. " frames")
			return answer.result, answer.message, frames
		end

		local function powered(args, beforeFrame)
			local result, message, frames = power(args, beforeFrame)
			assert.is_truthy(result, tostring(message))
			return result, frames
		end

		-- A clock that moves 60 ms on every reading, so the calculation stops after an entry or two.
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

		-- The open build is empty; the comparison has a belt and a helmet, both with life, and power charges on.
		local function powerBuilds()
			newBuild()
			equip(BELT, "Belt")
			equip(HELMET, "Helmet")
			build.configTab.input.usePowerCharges = true
			build.configTab:BuildModList()
			frame()
			local xml = build:SaveDB("code")
			build.abortSave = true
			newBuild()
			frame()
			ok("compare_set", { add = { code = codeOf(xml) } })
		end

		it("reports what each of the comparison's items would change, as the tab's Power Report works it out", function()
			powerBuilds()
			local result = powered({ metric = "Life" })
			assert.are.equals("Life", result.metric)
			local belt = find(result.rows, "slot", "Belt")
			assert.are.equals("Item", belt.category)
			assert.matches("^Hypnotic Trap, Linen Belt", belt.name)
			-- The gain is what PoB's own calculator gives with the item in the slot
			local calcFunc, calcBase = build.calcsTab:GetMiscCalculator()
			local item = new("Item"):Item(compareTab().compareEntries[1].itemsTab.items[compareTab().compareEntries[1].itemsTab.slots["Belt"].selItemId].raw)
			item:NormaliseQuality()
			local output = calcFunc({ repSlotName = "Belt", repItem = item })
			assert.is_true(math.abs((output.Life - calcBase.Life) - belt.impact) < 0.01)
			assert.matches("^%+", belt.impactText)
			for i = 2, #result.rows do
				assert.is_true(result.rows[i - 1].impact >= result.rows[i].impact)
			end
		end)

		it("takes the categories asked for, and pages the rows", function()
			powerBuilds()
			local result = powered({ metric = "Life", categories = { "config" } })
			assert.is_nil(find(result.rows, "category", "Item"))
			result = powered({ metric = "Life", limit = 1 })
			assert.are.equals(1, #result.rows)
			assert.are.equals(1, result.page.next_offset)
		end)

		it("refuses a metric the report does not have, listing them", function()
			powerBuilds()
			local _, message = power({ metric = "Nothing" })
			assert.matches("Full DPS", message)
			_, message = power({ metric = "Name" })
			assert.matches("Full DPS", message)
		end)

		it("leaves the builds and the tab's own report as they were", function()
			powerBuilds()
			local ct = compareTab()
			ct.comparePowerResults = { "the user's report" }
			ct.comparePowerStat = data.powerStatList[5]
			build.modFlag = false
			local xml = build:SaveDB("code")
			powered({ metric = "Life" })
			assert.are.same({ "the user's report" }, ct.comparePowerResults)
			assert.are.equals(data.powerStatList[5], ct.comparePowerStat)
			assert.are.equals(xml, build:SaveDB("code"))
			assert.is_false(build.modFlag)
			assert.is_true(build.configTab.input.usePowerCharges ~= true)
		end)

		it("spreads the calculation over frames, one at a time, and stops if the build changes", function()
			powerBuilds()
			slowClock()
			local result, frames = powered({ metric = "Life" })
			assert.is_true(frames > 2, "answered in " .. frames .. " frames")
			assert.is_true(#result.rows > 0)
			local _, message = power({ metric = "Life" }, function(frame)
				if frame == 1 then
					assert.matches("still running", fails("compare_power", { metric = "Life" }))
					-- A change in the window adds an undo state
					build.configTab:AddUndoState()
				end
			end)
			assert.matches("changed", message)
			_, message = power({ metric = "Life" }, function(frame)
				if frame == 1 then
					ok("compare_set", { remove = 1 })
				end
			end)
			assert.matches("changed", message)
		end)

		it("is not stopped by a calculation the build only asks for, as the tab's own report does", function()
			powerBuilds()
			slowClock()
			local result = powered({ metric = "Life" }, function()
				build.buildFlag = true
			end)
			assert.is_truthy(find(result.rows, "slot", "Belt"))
		end)

		it("measures the comparison's passives, skill groups, supports and options", function()
			-- The comparison: the Grim Pillars tree, Fireball with Controlled Destruction, Spark, power charges on
			loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
			build.skillsTab:PasteSocketGroup("Fireball 20/0  1\nControlled Destruction 1/0  1")
			build.skillsTab:PasteSocketGroup("Spark 20/0  1")
			build.configTab.input.usePowerCharges = true
			build.configTab:BuildModList()
			frame()
			local xml = build:SaveDB("code")
			build.abortSave = true
			-- The open build: a new build with Fireball alone
			newBuild()
			build.skillsTab:PasteSocketGroup("Fireball 20/0  1")
			frame()
			ok("compare_set", { add = { code = codeOf(xml) } })
			local tree = powered({ metric = "Total Attributes", categories = { "tree" }, limit = 100 })
			local passive = find(tree.rows, "category", "Tree")
			assert.is_truthy(passive)
			assert.is_true(passive.points >= 1)
			assert.is_number(passive.perPoint)
			assert.is_number(passive.nodeId)
			-- Supports come from the comparison's main group (its first group is the ascendancy's Life Remnants)
			ok("compare_set", { mainSkill = { group = "Fireball" } })
			local supports = powered({ metric = "Hit DPS", categories = { "supportGems" } })
			assert.are.equals("Controlled Destruction", find(supports.rows, "category", "Support gem").name)
			local options = powered({ metric = "Crit Chance", categories = { "config" } })
			assert.matches("^Do you use Power Charges%?", find(options.rows, "category", "Config").name)
			assert.are.equals(0, #powered({ metric = "Life", categories = { } }).rows)
			-- The open build without skills: the comparison's groups are what it would gain
			build.skillsTab.socketGroupList[1] = nil
			frame()
			local groups = powered({ metric = "Hit DPS", categories = { "skillGems" } })
			assert.is_truthy(find(groups.rows, "category", "Skill gem"))
			assert.are.equals(0, #build.skillsTab.socketGroupList)
		end)
	end)

	describe("compare_get calcs and config", function()
		it("gives the Calcs rows that differ, filtered and in pages", function()
			local xml = otherBuildXML(70)
			newBuild()
			frame()
			ok("compare_set", { add = { code = codeOf(xml) } })
			local calcs = ok("compare_get", { sections = { "calcs" }, calcsFilter = "life", limit = 2 }).calcs
			assert.are.equals(2, #calcs.rows)
			assert.is_truthy(calcs.page.next_offset)
			for _, row in ipairs(calcs.rows) do
				-- A subsection's own line (such as "4521/5000") has no label
				assert.is_truthy((row.section .. " " .. (row.label or "")):lower():find("life", 1, true))
				assert.are_not.equals(row.yours, row.compared)
			end
			local next = ok("compare_get", { sections = { "calcs" }, calcsFilter = "life", limit = 2, offset = 2 }).calcs
			assert.are.equals(2, next.page.offset)
		end)

		it("gives the Configuration options that differ, with both values as the tab shows them", function()
			newBuild()
			build.configTab.input.usePowerCharges = true
			build.configTab.input.enemyLevel = 80
			build.configTab:BuildModList()
			frame()
			local xml = build:SaveDB("code")
			build.abortSave = true
			newBuild()
			frame()
			ok("compare_set", { add = { code = codeOf(xml) } })
			local config = ok("compare_get", { sections = { "config" } }).config
			local charges = find(config.options, "var", "usePowerCharges")
			assert.are.equals("No", charges.yours)
			assert.are.equals("Yes", charges.compared)
			assert.are.equals("80", find(config.options, "var", "enemyLevel").compared)
			assert.are.equals("", find(config.options, "var", "enemyLevel").yours)
			assert.is_nil(find(config.options, "var", "conditionMoving"))
			-- Equal options as the view lists them: always, or with "Show All Configurations"
			local all = ok("compare_get", { sections = { "config" }, onlyDifferences = false }).config
			assert.are.equals("No", find(all.options, "var", "useFrenzyCharges").compared)
			assert.is_nil(find(all.options, "var", "conditionMoving"))
			local showAll = ok("compare_get", { sections = { "config" }, onlyDifferences = false, configShowAll = true }).config
			assert.is_truthy(find(showAll.options, "var", "conditionMoving"))
			-- Each section's differing options first
			local section = find(all.options, "var", "usePowerCharges").section
			local first = find(all.options, "section", section)
			assert.are_not.equals(first.yours, first.compared)
		end)

		it("gives a subsection's own line, the rows only one side has, and only the sections the build's skill has", function()
			newBuild()
			frame()
			local plain = build:SaveDB("code")
			build.abortSave = true
			newBuild()
			build.skillsTab:PasteSocketGroup("Fireball 20/0  1")
			frame()
			ok("compare_set", { add = { code = codeOf(plain) } })
			local rows = ok("compare_get", { sections = { "calcs" }, limit = 200 }).calcs.rows
			local rate
			for _, entry in ipairs(rows) do
				if entry.section == "Attack/Cast Rate" and not entry.label then
					rate = entry
				end
			end
			assert.is_truthy(rate and rate.yours:find("/s$") and rate.compared:find("/s$"), "no line of the section's own")
			assert.are.equals("1", find(rows, "label", "Projectile Count").yours)
			assert.is_true((find(rows, "label", "Projectile Count").compared or "") == "")
			local all = ok("compare_get", { sections = { "calcs" }, onlyDifferences = false, limit = 200 }).calcs
			assert.is_truthy(find(all.rows, "section", "Attack/Cast Rate"))
			-- The Calcs tab hides its Bleed and Accuracy sections for Fireball
			assert.is_nil(find(all.rows, "section", "Bleed"))
			assert.is_nil(find(all.rows, "section", "Accuracy"))
		end)

		it("gives the minion's numbers when the Calcs tab shows them", function()
			newBuild()
			build.skillsTab:PasteSocketGroup("Raise Zombie 20/0  1")
			frame()
			ok("compare_set", { add = { current = true } })
			local function life()
				for _, entry in ipairs(ok("compare_get", { sections = { "calcs" }, onlyDifferences = false, calcsFilter = "life", limit = 200 }).calcs.rows) do
					if entry.label == "Total" and entry.section == "Life" then
						return entry
					end
				end
			end
			local player = life()
			build.calcsTab.input.showMinion = true
			local minion = life()
			assert.are.equals(player.compared, minion.compared)
			assert.are_not.equals(player.yours, minion.yours)
		end)

		it("gives every Calcs row when asked", function()
			newBuild()
			frame()
			ok("compare_set", { add = { current = true } })
			assert.are.equals(0, ok("compare_get", { sections = { "calcs" } }).calcs.page.total)
			local all = ok("compare_get", { sections = { "calcs" }, onlyDifferences = false, limit = 200 }).calcs
			assert.is_true(all.page.total > 0)
			assert.are.equals(all.rows[1].yours, all.rows[1].compared)
		end)

		it("leaves the tab's own view as it was", function()
			local xml = otherBuildXML(70)
			newBuild()
			frame()
			ok("compare_set", { add = { code = codeOf(xml) } })
			local ct = compareTab()
			ct.compareViewMode = "ITEMS"
			ct.scrollY = 40
			ct.calcsShowOnlyDifferences = false
			ok("compare_get", { sections = { "tree", "items", "skills", "calcs", "config" }, itemSlot = "Helmet" })
			assert.are.equals("ITEMS", ct.compareViewMode)
			assert.are.equals(40, ct.scrollY)
			assert.is_false(ct.calcsShowOnlyDifferences)
			assert.are.equals(DrawString, _G.DrawString)
		end)
	end)
end)

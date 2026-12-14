local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")

local registry

-- Path of Building's own side bar comparison. TestItemsTab_spec replaces it on the build, a table every
-- spec shares, and leaves it replaced; the results here report what it writes.
local addStatComparesToTooltip = LoadModule("Modules/Build").AddStatComparesToTooltip

-- A real PoE2 build (a level 93 Blood Mage with its gear, skills and passive tree), as saved by Path of Building.
local function readFixture(name)
	local file = assert(io.open("../spec/System/fixtures/" .. name, "r"))
	local text = file:read("*a")
	file:close()
	return text
end
local GRIM_PILLARS = readFixture("McpTrade - Grim Pillars.xml")

-- Call a tool and run frames until it answers; returns result, message.
local function call(name, args)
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
		registry:OnFrame()
		frames = frames + 1
	end
	assert.is_truthy(answer, "no answer from " .. name)
	return answer.result, answer.message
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

-- Load the Party tools (with the Build tools they read builds through) for the build now open.
local function loadTools()
	build.AddStatComparesToTooltip = addStatComparesToTooltip
	registry = McpTools.New({ })
	assert.is_true(registry:Load("Build", function(T)
		LoadModule("Modules/McpTools/Build", T)
	end))
	assert.is_true(registry:Load("Party", function(T)
		LoadModule("Modules/McpTools/Party", T)
	end))
end

-- Equip a sceptre that grants this aura: the Purity auras are granted by sceptres, not gems.
local function equipAuraSceptre(name)
	local item = new("Item"):Item("Rarity: RARE\nAura Sceptre\nShrine Sceptre\nImplicits: 1\nGrants Skill: Level 20 " .. name)
	build.itemsTab:AddItem(item, true)
	build.itemsTab.slots["Weapon 1"]:SetSelItemId(item.id)
end

-- The XML of a support build with these skill groups, saved with Export Support on (exportSupport
-- true) or off, as the Import/Export tab's code carries it. A Purity aura comes from a sceptre.
local function supportXML(groups, exportSupport)
	newBuild()
	loadTools()
	for _, group in ipairs(groups) do
		local aura = group:match("^(Purity of %a+)")
		if aura then
			equipAuraSceptre(aura)
		else
			build.skillsTab:PasteSocketGroup(group)
		end
	end
	frame()
	if exportSupport ~= false then
		ok("party_set", { exportSupport = true })
	end
	frame()
	local xml = build:SaveDB("code")
	build.abortSave = true
	return xml
end

local function destination(result, name)
	for _, info in ipairs(result.destinations) do
		if info.name == name then
			return info
		end
	end
	error("no destination " .. name)
end

local function effectNames(info)
	local names = { }
	for _, effect in ipairs(info.effects) do
		table.insert(names, effect.name)
	end
	return table.concat(names, ", ")
end

describe("MCP Party tools", function()
	before_each(function()
		if build then
			build.abortSave = true
		end
		while main.popups[1] do
			main:ClosePopup()
		end
		fakeCompression()
		newBuild()
		loadTools()
	end)

	after_each(function()
		restoreCompression()
		build.abortSave = true
		while main.popups[1] do
			main:ClosePopup()
		end
	end)

	it("reads an empty Party tab, saying the build exports nothing", function()
		local result = ok("party_get")
		assert.is_false(result.exportSupport)
		assert.is_nil(result.exports)
		assert.matches("Export Support", result.exportNote)
		assert.are.equals(7, #result.destinations)
		for _, info in ipairs(result.destinations) do
			assert.are.equals(0, info.lines)
			assert.is_false(info.active)
		end
		assert.is_false(result.effectsOn)
		assert.is_nil(result.inactiveNote)
		assert.is_nil(result.emptyBoxNote)
	end)

	it("turns the open build's Export Support on and off, as the Import/Export tab's check box", function()
		equipAuraSceptre("Purity of Fire")
		frame()
		build.modFlag = false
		local result = ok("party_set", { exportSupport = true })
		assert.is_true(result.exportSupport)
		assert.is_true(build.importTab.controls.enablePartyExportBuffs.state)
		assert.is_true(build.partyTab.enableExportBuffs)
		assert.is_true(build:HasUnsavedChanges())
		local sections = { }
		for _, export in ipairs(result.exports) do
			sections[export.section] = export.lines
		end
		assert.is_truthy(sections.PartyMemberStats)
		assert.is_truthy(sections.Aura, "Aura is not exported")
		assert.matches("exportParty=\"true\"", build:SaveDB("code"))
		assert.matches("ExportedBuffs", build:SaveDB("code"))

		result = ok("party_set", { exportSupport = false })
		assert.is_false(result.exportSupport)
		assert.is_false(build.importTab.controls.enablePartyExportBuffs.state)
		assert.is_nil(build:SaveDB("code"):find("ExportedBuffs", 1, true))
		assert.is_true(ok("party_set", { exportSupport = false }).unchanged)
	end)

	it("imports a support build's code exported with Export Support, as the Import button", function()
		local code = codeOf(supportXML({ "Purity of Fire 20/0  1", "Despair 20/0  1" }))
		newBuild()
		loadTools()
		build.modFlag = false
		local tab = build.partyTab
		tab.controls.importCodeIn:SetText("the user's own text")
		local result = ok("party_set", { import = { code = code } })
		assert.are.equals("All", result.imported.destination)
		assert.is_false(result.imported.append)
		assert.matches("Aura", table.concat(result.imported.filled, ", "))
		assert.matches("Purity of Fire", effectNames(destination(result, "Aura")))
		assert.matches("Despair", effectNames(destination(result, "Curse")))
		assert.is_true(destination(result, "Aura").active)
		assert.is_true(destination(result, "Party Member Stats").active)
		assert.is_table(result.statChanges)
		assert.matches("Fire Resistance", table.concat(result.statChanges, "\n"))
		assert.is_true(build:HasUnsavedChanges())
		-- The window shows the same, and the tab's own controls are as they were.
		assert.matches("Purity of Fire", tab.controls.editAuras.buf)
		assert.matches("Purity of Fire", tab.controls.simpleAuras.label)
		assert.are.equals("the user's own text", tab.controls.importCodeIn.buf)
		assert.are.equals(1, tab.controls.importCodeDestination.selIndex)
		assert.is_false(tab.controls.appendNotReplace.state)
		-- party_get reads it back, with the box text on request.
		local got = ok("party_get", { text = "Aura" })
		assert.matches("Purity of Fire", destination(got, "Aura").text)
		assert.is_nil(destination(got, "Curse").text)
	end)

	it("refuses a build without Export Support, or without anything for the destination, changing nothing", function()
		local plain = codeOf(supportXML({ "Purity of Fire 20/0  1" }, false))
		local aura = codeOf(supportXML({ "Purity of Fire 20/0  1" }))
		newBuild()
		loadTools()
		build.modFlag = false
		assert.matches("Export Support", fails("party_set", { import = { code = plain } }))
		assert.matches("exports nothing for 'Link Skills'", fails("party_set", { import = { code = aura, destination = "Link Skills" } }))
		assert.matches("not a Path of Building build code", fails("party_set", { import = { code = "nonsense" } }))
		assert.are.equals("", build.partyTab.controls.editAuras.buf)
		assert.is_falsy(build:HasUnsavedChanges())
	end)

	it("replaces a destination, or appends to it with append", function()
		local fire = codeOf(supportXML({ "Purity of Fire 20/0  1" }))
		local ice = codeOf(supportXML({ "Purity of Ice 20/0  1" }))
		newBuild()
		loadTools()
		ok("party_set", { import = { code = fire } })
		local result = ok("party_set", { import = { code = ice, destination = "Aura" } })
		assert.are.same({ "Aura" }, result.imported.filled)
		assert.are.equals("Purity of Ice", effectNames(destination(result, "Aura")))
		assert.is_true(destination(result, "Party Member Stats").active)

		result = ok("party_set", { import = { code = fire, destination = "Aura", append = true } })
		assert.are.equals("Purity of Fire, Purity of Ice", effectNames(destination(result, "Aura")))
		assert.is_false(build.partyTab.controls.appendNotReplace.state)
	end)

	it("clears a destination as the Clear button, and every box with All", function()
		local code = codeOf(supportXML({ "Purity of Fire 20/0  1", "Despair 20/0  1" }))
		newBuild()
		loadTools()
		ok("party_set", { import = { code = code } })
		local result = ok("party_set", { clear = "Aura" })
		assert.are.equals(0, destination(result, "Aura").lines)
		assert.is_false(destination(result, "Aura").active)
		assert.is_true(destination(result, "Curse").active)
		assert.matches("Fire Resistance", table.concat(result.statChanges, "\n"))
		result = ok("party_set", { clear = "All" })
		for _, info in ipairs(result.destinations) do
			assert.are.equals(0, info.lines)
		end
		assert.are.equals("", build.partyTab.controls.editCurses.buf)
		assert.are.equals(1, build.partyTab.controls.importCodeDestination.selIndex)
		-- As in the window, Clear keeps the party member stats in effect with their box empty, and stops the
		-- enemy conditions and modifiers whatever the destination
		local stats = destination(result, "Party Member Stats")
		assert.is_true(stats.active)
		assert.is_false(destination(result, "EnemyConditions").active)
		assert.is_true(result.effectsOn)
		assert.matches("Party Member Stats", result.emptyBoxNote)
		assert.matches("Rebuild All %(effects: true%) or Disable Party Effects %(effects: false%)", result.emptyBoxNote)
		assert.are.equals(result.emptyBoxNote, ok("party_get").emptyBoxNote)
		-- Rebuild All reads the empty boxes: nothing is left in effect
		result = ok("party_set", { effects = true })
		assert.is_false(destination(result, "Party Member Stats").active)
		assert.is_false(result.effectsOn)
		assert.is_nil(result.emptyBoxNote)
	end)

	it("disables the effects keeping the text, and Rebuild All applies them again", function()
		local code = codeOf(supportXML({ "Purity of Fire 20/0  1" }))
		newBuild()
		loadTools()
		ok("party_set", { import = { code = code } })
		assert.is_true(ok("party_get").effectsOn)
		local result = ok("party_set", { effects = false })
		assert.is_false(destination(result, "Aura").active)
		assert.is_true(destination(result, "Aura").lines > 0)
		assert.is_false(result.effectsOn)
		assert.matches("Aura", result.inactiveNote)
		assert.matches("Fire Resistance", table.concat(result.statChanges, "\n"))
		result = ok("party_set", { effects = true })
		assert.is_true(destination(result, "Aura").active)
		assert.is_true(result.effectsOn)
		assert.is_nil(result.inactiveNote)
		assert.matches("Fire Resistance", table.concat(result.statChanges, "\n"))
		assert.is_true(ok("party_set", { effects = true }).unchanged)
	end)

	it("replaces one box's text as pasting does, in effect after Rebuild All", function()
		local code = codeOf(supportXML({ "Purity of Fire 20/0  1" }))
		newBuild()
		loadTools()
		ok("party_set", { import = { code = code } })
		local auraText = build.partyTab.controls.editAuras.buf
		local result = ok("party_set", { text = { destination = "Aura", value = "" } })
		assert.are.equals(0, destination(result, "Aura").lines)
		assert.is_true(destination(result, "Aura").active)
		assert.matches("Aura", result.emptyBoxNote)
		result = ok("party_set", { text = { destination = "Aura", value = auraText:gsub("\n", "\r\n") }, effects = true })
		assert.are.equals(auraText, build.partyTab.controls.editAuras.buf)
		assert.is_true(destination(result, "Aura").active)
		build.partyTab.controls.editAuras:Undo()
		assert.are.equals("", build.partyTab.controls.editAuras.buf)
		assert.matches("control characters", fails("party_set", { text = { destination = "Aura", value = "a\0b" } }))
	end)

	it("imports from a saved build and from a link through PoB", function()
		local xml = supportXML({ "Purity of Fire 20/0  1" })
		newBuild()
		loadTools()
		local buildPath = main.buildPath
		main.buildPath = os.tmpname() .. "-builds/"
		os.execute('mkdir -p "' .. main.buildPath .. '"')
		local file = assert(io.open(main.buildPath .. "Support.xml", "w"))
		file:write(xml)
		file:close()
		local result, message = call("party_set", { import = { path = "Support", destination = "Aura" } })
		main.buildPath = buildPath
		assert.is_truthy(result, message)
		assert.are.equals("Support.xml", result.imported.path)
		assert.are.equals("Purity of Fire", effectNames(destination(result, "Aura")))

		ok("party_set", { clear = "All" })
		local download = buildSites.DownloadBuild
		local asked
		buildSites.DownloadBuild = function(link, site, callback)
			asked = link
			callback(true, codeOf(xml))
		end
		result, message = call("party_set", { import = { link = "https://pobb.in/abc123" } })
		buildSites.DownloadBuild = download
		assert.is_truthy(result, message)
		assert.are.equals("https://pobb.in/abc123", asked)
		assert.are.equals("pobb.in", result.source)
		assert.are.equals("Purity of Fire", effectNames(destination(result, "Aura")))
		assert.matches("Path of Building cannot download", fails("party_set", { import = { link = "https://example.com/x" } }))
	end)

	it("checks every argument before changing anything", function()
		local code = codeOf(supportXML({ "Purity of Fire 20/0  1" }))
		newBuild()
		loadTools()
		build.modFlag = false
		assert.matches("Give what to change", fails("party_set", { }))
		assert.matches("separate calls", fails("party_set", { clear = "All", import = { code = code } }))
		assert.matches("exactly one", fails("party_set", { import = { code = code, path = "x" } }))
		assert.matches("control characters", fails("party_set", { exportSupport = true, text = { destination = "Aura", value = "\1" } }))
		assert.is_false(build.partyTab.enableExportBuffs)
		assert.is_falsy(build:HasUnsavedChanges())
	end)

	it("refuses changes while the user has a dialog open, and still reads the tab", function()
		local code = codeOf(supportXML({ "Purity of Fire 20/0  1" }))
		newBuild()
		loadTools()
		main:OpenMessagePopup("Note", "The user's own dialog")
		assert.matches("dialog is open", fails("party_set", { import = { code = code } }))
		assert.matches("dialog is open", fails("party_set", { exportSupport = true }))
		assert.is_truthy(ok("party_get"))
		assert.is_truthy(main.popups[1])
		assert.are.equals("", build.partyTab.controls.editAuras.buf)
	end)

	it("keeps results within their limits on a real build's export", function()
		loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
		loadTools()
		ok("party_set", { exportSupport = true })
		frame()
		local code = codeOf(build:SaveDB("code"))
		build.abortSave = true
		newBuild()
		loadTools()
		local set = ok("party_set", { import = { code = code } })
		local get = ok("party_get")
		local all = ok("party_get", { text = "All" })
		-- Measured: set 1458 bytes, get 1292, get with every box's text 2323.
		local sizes = { set = #McpProtocol.Encode(set), get = #McpProtocol.Encode(get), all = #McpProtocol.Encode(all) }
		assert.is_true(sizes.set < registry.tools.find("party_set").maxBytes)
		assert.is_true(sizes.all < registry.tools.find("party_get").maxBytes)
	end)
end)

local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")

local registry

-- Path of Building's own side bar comparison. TestItemsTab_spec replaces it on the build, a table every
-- spec shares, and leaves it replaced; the results here report what it writes.
local addStatComparesToTooltip = LoadModule("Modules/Build").AddStatComparesToTooltip

-- Call a tool the way the protocol does; returns result, message.
local function call(name, args)
	local def = registry.tools.find(name)
	assert.is_truthy(def, "no tool " .. name)
	local input = McpProtocol.Object(args or { })
	assert.is_nil(McpProtocol.ValidateArguments(def.inputSchema, input))
	local answers = { }
	registry.tools.call(def, input, function(result, message)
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

-- The ids of the monsters a library offers that Path of Building recommends, as the library finds them.
local function recommended(flag, category)
	-- In a fixed order, those with a name no other monster has first (so a test can name them by it)
	local count = { }
	for _, minion in pairs(build.data.spectres) do
		count[minion.name] = (count[minion.name] or 0) + 1
	end
	local ids = { }
	for id in pairs(build.data.spectres) do
		local minion = build.data.minions[id]
		if minion.extraFlags and minion.extraFlags[flag] and (not category or minion.monsterCategory == category) then
			table.insert(ids, id)
		end
	end
	table.sort(ids, function(a, b)
		local uniqueA, uniqueB = count[build.data.minions[a].name] == 1, count[build.data.minions[b].name] == 1
		if uniqueA ~= uniqueB then
			return uniqueA
		end
		return a < b
	end)
	return ids
end

-- A monster's id by name, when only one has that name.
local function idOf(name)
	local found
	for id, minion in pairs(build.data.spectres) do
		if minion.name == name then
			assert.is_nil(found, "several monsters are called " .. name)
			found = id
		end
	end
	assert(found, "no monster " .. name)
	return found
end

-- The name of a monster that shares it with another, and the ids of those that do.
local function sharedName(category)
	local byName = { }
	for id, minion in pairs(build.data.spectres) do
		if not category or minion.monsterCategory == category then
			byName[minion.name] = byName[minion.name] or { }
			table.insert(byName[minion.name], id)
		end
	end
	for name, ids in pairs(byName) do
		if #ids > 1 then
			return name, ids
		end
	end
end

-- A monster that the library does not recommend, with a name no other monster has.
local function notRecommended(flag, category)
	local count = { }
	for _, minion in pairs(build.data.spectres) do
		count[minion.name] = (count[minion.name] or 0) + 1
	end
	local names = { }
	for _, minion in pairs(build.data.spectres) do
		if count[minion.name] == 1 and not (minion.extraFlags and minion.extraFlags[flag])
			and (not category or minion.monsterCategory == category) then
			table.insert(names, minion.name)
		end
	end
	table.sort(names)
	return names[1]
end

local function names(monsters)
	local list = { }
	for _, monster in ipairs(monsters) do
		table.insert(list, monster.name)
	end
	return list
end

local function tooltipHas(monster, line)
	for _, text in ipairs(monster.tooltip) do
		if text == line then
			return true
		end
	end
	return false
end

-- Add a group the way the Skills tab's paste does, and let the build recalculate as a frame does.
local function paste(text)
	build.skillsTab:PasteSocketGroup(text)
	build.buildFlag = true
	runCallback("OnFrame")
end

describe("MCP minion library tool", function()
	before_each(function()
		if build then
			build.abortSave = true
		end
		while main.popups[1] do
			main:ClosePopup()
		end
		newBuild()
		build.AddStatComparesToTooltip = addStatComparesToTooltip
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

	describe("list", function()
		it("lists both libraries of a new build, empty, and leaves no dialog open", function()
			local result = ok("skills_minions", { action = "list" })
			assert.are.equals(0, #result.spectres.monsters)
			assert.are.equals(0, #result.beasts.monsters)
			assert.are.equals(0, result.spectres.page.total)
			assert.are.equals(20, result.gemLevel)
			assert.is_nil(main.popups[1])
			assert.is_nil(result.statChanges)
		end)

		it("lists the build's monsters with what the library shows, one library when asked", function()
			local spectre = build.data.minions[recommended("recommendedSpectre")[1]]
			local beast = build.data.minions[recommended("recommendedBeast", "Beast")[1]]
			table.insert(build.spectreList, recommended("recommendedSpectre")[1])
			table.insert(build.beastList, recommended("recommendedBeast", "Beast")[1])
			local result = ok("skills_minions", { action = "list" })
			assert.are.same({ spectre.name }, names(result.spectres.monsters))
			assert.are.same({ beast.name }, names(result.beasts.monsters))
			local monster = result.spectres.monsters[1]
			assert.is_true(monster.inBuild)
			assert.is_true(tooltipHas(monster, "Category: " .. spectre.monsterCategory))
			assert.is_true(tooltipHas(monster, string.format("Spectre Reservation: %d", spectre.spectreReservation)))
			-- The stats panel at the default gem level, as UpdateMinionDisplay works it out
			local life = build.data.monsterAllyLifeTable[40] * spectre.life
			assert.are.equals(round(life - life * (spectre.energyShield or 0)), monster.life)
			-- The beast library shows companion resistances
			assert.is_true(tooltipHas(result.beasts.monsters[1], string.format("Resistances: %d / %d / %d / %d", beast.companionFireResist,
				beast.companionColdResist, beast.companionLightningResist, beast.companionChaosResist)))

			local only = ok("skills_minions", { action = "list", library = "beast", gemLevel = 10 })
			assert.is_nil(only.spectres)
			assert.are.equals(1, #only.beasts.monsters)
			local beastLife = build.data.monsterAllyLifeTable[20] * beast.life
			assert.are.equals(round(beastLife - beastLife * (beast.energyShield or 0)), only.beasts.monsters[1].life)
		end)
	end)

	describe("search", function()
		it("lists the monsters a library recommends by default, sorted by name, in pages", function()
			local result = ok("skills_minions", { action = "search", library = "spectre", limit = 5 })
			assert.are.equals(#recommended("recommendedSpectre"), result.page.total)
			assert.are.equals(5, #result.monsters)
			assert.are.equals(5, result.page.next_offset)
			local list = names(result.monsters)
			local sorted = { unpack(list) }
			table.sort(sorted)
			assert.are.same(sorted, list)
			assert.are.equals(false, result.showAll)
			assert.are.equals("Names", result.sort)
			assert.is_nil(main.popups[1])

			local nextPage = ok("skills_minions", { action = "search", library = "spectre", limit = 5, offset = 5 })
			assert.are.equals(5, nextPage.page.offset)
			assert.are_not.equals(result.monsters[1].id, nextPage.monsters[1].id)
		end)

		it("filters by monster type, search text and Show All, and sorts as the dropdown does", function()
			local result = ok("skills_minions", { action = "search", library = "spectre", types = { "Undead" }, showAll = true, limit = 50 })
			assert.is_true(result.page.total > 0)
			for _, monster in ipairs(result.monsters) do
				assert.is_true(tooltipHas(monster, "Category: Undead"), monster.name)
			end

			local name = notRecommended("recommendedSpectre")
			local hidden = ok("skills_minions", { action = "search", library = "spectre", search = name })
			assert.are.equals(0, hidden.page.total)
			local shown = ok("skills_minions", { action = "search", library = "spectre", search = name, showAll = true })
			assert.are.equals(name, shown.monsters[1].name)
			assert.are.equals(name, shown.search)

			local sorted = ok("skills_minions", { action = "search", library = "spectre", showAll = true, sort = "Spectre Reservation", limit = 50 })
			for i = 2, #sorted.monsters do
				assert.is_true(build.data.minions[sorted.monsters[i - 1].id].spectreReservation <= build.data.minions[sorted.monsters[i].id].spectreReservation)
			end
		end)

		it("searches skill names when asked", function()
			local skills = ok("skills_minions", { action = "search", library = "spectre", search = "zzzz-no-such-skill", searchMode = "Skills" })
			assert.are.equals(0, skills.page.total)
			assert.are.equals("Skills", skills.searchMode)
		end)

		it("offers only beasts in the beast library, and refuses its monster types", function()
			local result = ok("skills_minions", { action = "search", library = "beast", showAll = true, limit = 50 })
			local beasts = 0
			for id in pairs(build.data.spectres) do
				if build.data.minions[id].monsterCategory == "Beast" then
					beasts = beasts + 1
				end
			end
			assert.are.equals(beasts, result.page.total)
			for _, monster in ipairs(result.monsters) do
				assert.is_true(tooltipHas(monster, "Category: Beast"))
			end
			assert.is_nil(result.types)
			local message = fails("skills_minions", { action = "search", library = "beast", types = { "Beast" } })
			assert.is_truthy(message:find("only beasts", 1, true))
			assert.is_nil(main.popups[1])
		end)

		it("shows the stats at the gem level asked for, and says what it searched for", function()
			local id = recommended("recommendedSpectre")[1]
			local spectre = build.data.minions[id]
			local result = ok("skills_minions", { action = "search", library = "spectre", search = spectre.name, gemLevel = 10 })
			assert.are.equals(10, result.gemLevel)
			assert.are.equals(spectre.name, result.search)
			assert.are.same({ "Beast", "Humanoid", "Eldritch", "Construct", "Demon", "Undead" }, result.types)
			-- The stats panel at gem level 10, as UpdateMinionDisplay works it out
			local life = build.data.monsterAllyLifeTable[20] * spectre.life
			assert.are.equals(round(life - life * (spectre.energyShield or 0)), result.monsters[1].life)
			result = ok("skills_minions", { action = "search", library = "spectre", types = { "Undead", "Demon" } })
			assert.are.equals(20, result.gemLevel)
			assert.are.same({ "Undead", "Demon" }, result.types)
			assert.is_nil(result.search)
		end)

		it("leaves control characters out of the search, as the search box does", function()
			local name = build.data.minions[recommended("recommendedSpectre")[1]].name
			local result = ok("skills_minions", { action = "search", library = "spectre", search = name:sub(1, 3) .. "\n" .. name:sub(4) .. "\t" })
			assert.are.equals(name, result.search)
			assert.is_true(result.page.total > 0)
		end)

		it("searches for text with characters that mean something in Lua's patterns, finding nothing", function()
			for _, text in ipairs({ "(", "[a", "100%", "a.b*" }) do
				assert.are.equals(0, ok("skills_minions", { action = "search", library = "spectre", search = text }).page.total, text)
			end
		end)

		it("marks the monsters already in the build", function()
			local id = recommended("recommendedSpectre")[1]
			table.insert(build.spectreList, id)
			local result = ok("skills_minions", { action = "search", library = "spectre", search = build.data.minions[id].name })
			for _, monster in ipairs(result.monsters) do
				assert.are.equals(monster.id == id or nil, monster.inBuild)
			end
		end)
	end)

	describe("add and remove", function()
		it("adds spectres the library does not recommend, as the Add button and Save do, with the stats that moved", function()
			paste("Summon Spectre 20/0  1")
			build.modFlag = false
			local name = notRecommended("recommendedSpectre")
			local result = ok("skills_minions", { action = "add", library = "spectre", monsters = { name } })
			assert.are.same({ idOf(name) }, build.spectreList)
			assert.are.same({ name }, result.spectres)
			assert.is_truthy(result.done:find(name, 1, true))
			assert.is_true(build.modFlag)
			assert.is_table(result.statChanges)
			assert.is_truthy(table.concat(result.statChanges, " "):find("Spirit", 1, true))
			assert.is_nil(main.popups[1])
		end)

		it("adds beasts to the beast library only", function()
			local beast = notRecommended("recommendedBeast", "Beast")
			ok("skills_minions", { action = "add", library = "beast", monsters = { beast } })
			assert.are.same({ idOf(beast) }, build.beastList)
			assert.are.same({ }, build.spectreList)
			local other = notRecommended("recommendedSpectre", "Undead")
			local message = fails("skills_minions", { action = "add", library = "beast", monsters = { other } })
			assert.is_truthy(message:find("only beasts", 1, true))
		end)

		it("removes monsters as the Remove button and Save do", function()
			local ids = recommended("recommendedSpectre")
			build.spectreList = { ids[1], ids[2] }
			local result = ok("skills_minions", { action = "remove", library = "spectre", monsters = { build.data.minions[ids[1]].name } })
			assert.are.same({ ids[2] }, build.spectreList)
			assert.are.same({ build.data.minions[ids[2]].name }, result.spectres)
			assert.is_true(build.modFlag)
			ok("skills_minions", { action = "remove", library = "spectre", monsters = { ids[2] } })
			assert.are.same({ }, build.spectreList)
		end)

		it("refuses an unknown monster, with close names, before anything changes", function()
			local name = notRecommended("recommendedSpectre")
			build.modFlag = false
			local message = fails("skills_minions", { action = "add", library = "spectre", monsters = { name, "Nothing Like This Monster" } })
			assert.is_truthy(message:find("monsters[1]", 1, true))
			assert.is_truthy(message:find("offers no monster 'Nothing Like This Monster'", 1, true))
			assert.are.same({ }, build.spectreList)
			assert.is_false(build.modFlag)
			assert.is_nil(main.popups[1])

			local close = fails("skills_minions", { action = "add", library = "spectre", monsters = { name:sub(1, -2) .. "x" } })
			assert.is_truthy(close:find("Close names: ", 1, true))
		end)

		it("refuses a monster already in the library, or one not in it", function()
			local id = recommended("recommendedSpectre")[1]
			build.spectreList = { id }
			local message = fails("skills_minions", { action = "add", library = "spectre", monsters = { id } })
			assert.is_truthy(message:find("already in", 1, true))
			local twice = fails("skills_minions", { action = "add", library = "spectre", monsters = { notRecommended("recommendedSpectre"), notRecommended("recommendedSpectre") } })
			assert.is_truthy(twice:find("monsters[1]", 1, true))
			assert.are.same({ id }, build.spectreList)
			local missing = fails("skills_minions", { action = "remove", library = "beast", monsters = { "Anything" } })
			assert.is_truthy(missing:find("which is empty", 1, true))
		end)

		it("asks for the id when several monsters share a name", function()
			local name, ids = sharedName()
			local message = fails("skills_minions", { action = "add", library = "spectre", monsters = { name } })
			assert.is_truthy(message:find("Several monsters are called", 1, true))
			assert.is_truthy(message:find(ids[1], 1, true))
			ok("skills_minions", { action = "add", library = "spectre", monsters = { ids[1] } })
			assert.are.same({ ids[1] }, build.spectreList)
		end)

		it("refuses arguments that do not go with the action", function()
			assert.is_truthy(fails("skills_minions", { action = "add", library = "spectre" }):find("Give the monsters", 1, true))
			assert.is_truthy(fails("skills_minions", { action = "list", monsters = { "x" } }):find("for add and remove", 1, true))
			assert.is_truthy(fails("skills_minions", { action = "list", search = "x" }):find("for search", 1, true))
			assert.is_truthy(fails("skills_minions", { action = "search" }):find("Say which library", 1, true))
		end)

		it("says what it did, and what the library holds when a monster is not in it", function()
			local ids = recommended("recommendedSpectre")
			local first, second = build.data.minions[ids[1]].name, build.data.minions[ids[2]].name
			local result = ok("skills_minions", { action = "add", library = "spectre", monsters = { ids[1], ids[2] } })
			assert.are.equals("Added " .. first .. ", " .. second .. " to the spectre library.", result.done)
			local message = fails("skills_minions", { action = "remove", library = "spectre", monsters = { "Nothing Like This Monster" } })
			assert.is_truthy(message:find("(it has " .. first .. ", " .. second .. ")", 1, true), message)
			result = ok("skills_minions", { action = "remove", library = "spectre", monsters = { ids[1] } })
			assert.are.equals("Removed " .. first .. " from the spectre library.", result.done)
		end)

		it("refuses a gem level and paging for add and remove, and says the gem level a list was read at", function()
			for _, args in ipairs({ { gemLevel = 10 }, { limit = 5 }, { offset = 5 } }) do
				args.action, args.library, args.monsters = "add", "spectre", { "x" }
				assert.is_truthy(fails("skills_minions", args):find("are for list and search", 1, true))
			end
			assert.are.equals(10, ok("skills_minions", { action = "list", gemLevel = 10 }).gemLevel)
		end)

		it("refuses while the user has a dialog open", function()
			main:OpenPopup(100, 100, "User's dialog", { })
			local message = fails("skills_minions", { action = "list" })
			assert.is_truthy(message:find("dialog is open", 1, true))
			assert.are.equals("User's dialog", main.popups[1].title)
		end)
	end)
end)

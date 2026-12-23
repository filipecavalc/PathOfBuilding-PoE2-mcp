local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")

local function readFixture(name)
	local file = assert(io.open("../spec/System/fixtures/" .. name, "r"))
	local text = file:read("*a")
	file:close()
	return text
end

-- A real PoE2 build (a level 93 Blood Mage) whose amulet is anointed with Barbaric Strength.
local GRIM_PILLARS = readFixture("McpTrade - Grim Pillars.xml")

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
	while not answer and frames < 5000 do
		if beforeFrame then
			beforeFrame(frames)
		end
		registry:OnFrame()
		frames = frames + 1
	end
	assert.is_truthy(answer, "no answer from " .. name)
	return answer.result, answer.message, frames
end

local function ok(name, args, beforeFrame)
	local result, message, frames = call(name, args, beforeFrame)
	assert.is_truthy(result, tostring(message))
	return result, frames
end

local function fails(name, args, beforeFrame)
	local result, message = call(name, args, beforeFrame)
	assert.is_nil(result)
	assert.is_string(message)
	return message
end

local function craft(args)
	return ok("items_craft", args)
end

local function frame()
	build.buildFlag = true
	runCallback("OnFrame")
end

-- A clock that moves 60 ms on every reading, so a sort stops after each calculation.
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

local function labels(options)
	local list = { }
	for _, option in ipairs(options) do
		table.insert(list, option.label or option.name)
	end
	return list
end

local function contains(list, wanted)
	for _, entry in ipairs(list or { }) do
		if entry == wanted then
			return true
		end
	end
	return false
end

-- What the Items tab and its dialogs show, to check that crafting leaves them as they were.
local function tabState()
	local tab = build.itemsTab
	return {
		displayItem = tab.displayItem,
		displayRaw = tab.displayItem and tab.displayItem:BuildRaw(),
		popups = #main.popups,
		lastCraft = { tab.lastCraftRaritySel, tab.lastCraftTypeSel, tab.lastCraftBaseSel },
		anointEnchantSlot = tab.anointEnchantSlot,
		sorting = tab.controls.craftingSorting.selIndex,
		affixList = tab.controls.displayItemAffix1.list,
		items = #tab.itemOrderList,
		modFlag = build.modFlag,
		amulet = tab.items[tab.slots["Amulet"].selItemId]:BuildRaw(),
	}
end

describe("MCP items_craft", function()
	before_each(function()
		if build then
			build.abortSave = true
		end
		while main.popups[1] do
			main:ClosePopup()
		end
		loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
		frame()
		build.modFlag = false
		registry = McpTools.New({ })
		for _, name in ipairs({ "Items", "Tree", "Crafting" }) do
			assert.is_true(registry:Load(name, function(T)
				LoadModule("Modules/McpTools/" .. name, T)
			end))
		end
	end)

	after_each(function()
		build.abortSave = true
		while main.popups[1] do
			main:ClosePopup()
		end
	end)

	it("lists base types and the bases of a type or a search, as 'Craft item...' does", function()
		local types = craft({ action = "bases" })
		assert.are.equals(#build.data.itemBaseTypeList, #types.baseTypes)
		assert.are.equals("Amulet", types.baseTypes[1].type)
		local amulets = craft({ action = "bases", base_type = "amulet", limit = 100 })
		assert.are.equals(#build.data.itemBaseLists["Amulet"], amulets.page.total)
		assert.is_true(contains(labels(amulets.bases), "Solar Amulet"))
		local solar = craft({ action = "bases", search = "solar amulet" }).bases[1]
		assert.are.same({ name = "Solar Amulet", type = "Amulet", levelReq = 30 }, { name = solar.name, type = solar.type, levelReq = solar.levelReq })
		assert.is_truthy(solar.implicits[1]:find("Spirit", 1, true))
		local message = fails("items_craft", { action = "bases", base_type = "Hat" })
		assert.is_truthy(message:find("Helmet", 1, true), message)
	end)

	it("creates an item as 'Craft item...' does, and refuses an unknown base", function()
		local before = tabState()
		local created = craft({ action = "create", base = "Solar Amulet", name = "Doom Gorget" })
		assert.are.equals("RARE", created.rarity)
		assert.are.equals("Doom Gorget", created.name:match("^[^,]+"))
		assert.is_truthy(created.item:find("Crafted: true", 1, true))
		assert.are.equals(6, #created.affixes)
		assert.is_true(created.affixes[1].empty)
		assert.are.same(before, tabState())
		local magic = craft({ action = "create", base = "Solar Amulet", rarity = "magic" })
		assert.are.equals("MAGIC", magic.rarity)
		assert.are.equals(2, #magic.affixes)
		-- Charms are magic at most
		local charmBase = build.data.itemBaseLists[build.data.itemBaseTypeList[1]]
		for _, typeName in ipairs(build.data.itemBaseTypeList) do
			if typeName == "Charm" then
				charmBase = build.data.itemBaseLists[typeName][1].name
			end
		end
		local charm = craft({ action = "create", base = charmBase })
		assert.are.equals("MAGIC", charm.rarity)
		assert.is_truthy(charm.note:find("magic at most", 1, true), charm.note)
		local unique = craft({ action = "create", base = "Solar Amulet", rarity = "Unique", name = "Mine" })
		assert.are.equals("UNIQUE", unique.rarity)
		assert.is_truthy(unique.note:find("text editor", 1, true))
		local message = fails("items_craft", { action = "create", base = "Solar Amulett" })
		assert.is_truthy(message:find("no item base 'Solar Amulett'", 1, true), message)
		assert.is_truthy(message:find("Solar Amulet", 1, true), message)
		message = fails("items_craft", { action = "create", base = "Solar Amulet", rarity = "Normal", name = "X" })
		assert.is_truthy(message:find("only rare", 1, true), message)
		assert.are.same(before, tabState())
	end)

	it("chooses a crafted item's prefixes and suffixes by tier and roll, and removes them", function()
		local before = tabState()
		local item = craft({ action = "create", base = "Solar Amulet" }).item
		local listing = craft({ action = "affix", item = item })
		assert.are.same({ type = "prefix", index = 1 }, listing.affixSlot)
		assert.is_true(listing.page.total > 5)
		-- The tab's own dropdown for the same item lists the same options
		local tab = build.itemsTab
		local control = { slider = { } }
		tab:UpdateAffixControl(control, new("Item"):Item(item), "Prefix", "prefixes", 1)
		assert.are.equals(#control.list - 1, listing.page.total)
		assert.are.equals(StripEscapes(control.list[2].label), listing.options[1].label)
		local life
		for offset = 0, listing.page.total, 25 do
			for _, option in ipairs(craft({ action = "affix", item = item, offset = offset }).options) do
				if option.label == "+# to maximum Mana" then
					life = option
				end
			end
		end
		assert.is_truthy(life, "no maximum Mana prefix")
		assert.is_true(life.tiers > 2)
		local best = craft({ action = "affix", item = item, modifier = "+# to maximum mana", roll = 1 })
		assert.are.same({ type = "prefix", index = 1 }, best.set)
		assert.are.equals(life.bestId, best.affixes[1].id)
		assert.are.equals(1, best.affixes[1].tier)
		assert.are.equals(1, best.affixes[1].roll)
		local max = tonumber(life.best[1]:match("%-(%d+)%)"))
		assert.is_truthy(contains(best.explicitMods, "+" .. max .. " to maximum Mana"), table.concat(best.explicitMods, "; "))
		-- The next prefix does not offer a modifier of the same group again, as its dropdown does not
		local message = fails("items_craft", { action = "affix", item = best.item, modifier = "+# to maximum Mana", tier = 3 })
		assert.is_truthy(message:find("prefix 2 offers no", 1, true), message)
		-- A lower tier by its number, in the prefix asked for
		local third = craft({ action = "affix", item = best.item, affix_index = 1, modifier = "+# to maximum Mana", tier = 3, roll = 0 })
		assert.are.equals(3, third.affixes[1].tier)
		local suffix = craft({ action = "affix", item = third.item, affix_type = "suffix", search = "resistance" })
		assert.are.same({ type = "suffix", index = 1 }, suffix.affixSlot)
		for _, option in ipairs(suffix.options) do
			assert.is_truthy(option.label:lower():find("resistance", 1, true), option.label)
		end
		local removed = craft({ action = "affix", item = third.item, affix_index = 1, remove = true })
		assert.is_true(removed.affixes[1].empty)
		assert.are.same(before, tabState())
		-- Only crafted items have them
		message = fails("items_craft", { action = "affix", slot = "Amulet" })
		assert.is_truthy(message:find("action 'modifier'", 1, true), message)
		message = fails("items_craft", { action = "affix", item = item, modifier = "+# to Nothing" })
		assert.is_truthy(message:find("offers no '+# to Nothing'", 1, true), message)
		message = fails("items_craft", { action = "affix", item = item, modifier = "+# to maximum Mana", tier = 30 })
		assert.is_truthy(message:find("tier", 1, true), message)
	end)

	it("lands on the tier and roll asked for at every tier of a long series", function()
		-- No series has this many tiers yet (13 at most); floating point once picked the next tier at the top
		-- of some tiers of longer ones (7 and 14 of 25, 15 of 29). A series of stand-in maximum Mana prefixes.
		local item = craft({ action = "create", base = "Solar Amulet" }).item
		local affixes = new("Item"):Item(item).affixes
		local model
		for _, option in ipairs(craft({ action = "affix", item = item, search = "to maximum Mana" }).options) do
			if option.label == "+# to maximum Mana" then
				model = affixes[option.bestId]
			end
		end
		assert.is_truthy(model, "no maximum Mana prefix")
		-- busted keeps only the last finally of a test, so one takes both series away
		finally(function()
			for id in pairs(affixes) do
				if id:find("^McpSpecTier") then
					affixes[id] = nil
				end
			end
		end)
		for _, tiers in ipairs({ 25, 29 }) do
			local ids = { }
			for tier = 1, tiers do
				local id = "McpSpecTier" .. tiers .. "_" .. tier
				local mod = copyTable(model)
				-- Ranges far apart, so none is flipped as the tab's verifyRange flips touching ones
				mod[1] = "+(" .. (tier * 10 + 1) .. "-" .. (tier * 10 + 5) .. ") to maximum Mana"
				mod.level = tier
				mod.group = "McpSpecTiers" .. tiers
				mod.statOrder = { 999990 + tiers }
				affixes[id] = mod
				ids[tier] = id
			end
			for tier = 1, tiers do
				for _, roll in ipairs({ 0, 0.5, 1 }) do
					local set = craft({ action = "affix", item = item, modifier = ids[tier], roll = roll })
					local affix = set.affixes[1]
					assert.are.same({ id = ids[tier], tier = tiers - tier + 1, tiers = tiers, roll = roll },
						{ id = affix.id, tier = affix.tier, tiers = affix.tiers, roll = affix.roll })
				end
			end
		end
	end)

	-- Prefixes only this test offers, by id; they are gone when it ends. Each is { group, line }.
	local function standInPrefixes(item, prefixes)
		local affixes = new("Item"):Item(item).affixes
		local model
		for _, option in ipairs(craft({ action = "affix", item = item, search = "to maximum Mana" }).options) do
			if option.label == "+# to maximum Mana" then
				model = affixes[option.bestId]
			end
		end
		finally(function()
			for id in pairs(prefixes) do
				affixes[id] = nil
			end
		end)
		for id, given in pairs(prefixes) do
			local mod = copyTable(model)
			mod[1], mod.group, mod.level, mod.statOrder = given[2], given[1], 1, { 999900 + #given[1] }
			affixes[id] = mod
		end
	end

	it("says which prefix or suffix is meant when it cannot tell, or the item does not have it", function()
		local rare = craft({ action = "create", base = "Solar Amulet" }).item
		local message = fails("items_craft", { action = "affix", item = rare, affix_index = 4 })
		assert.is_truthy(message:find("affix_index: this item has 3 prefixes.", 1, true), message)
		message = fails("items_craft", { action = "affix", item = rare, affix_type = "suffix", remove = true })
		assert.is_truthy(message:find("remove: give affix_index, the suffix to remove.", 1, true), message)
		local magic = craft({ action = "create", base = "Solar Amulet", rarity = "Magic" }).item
		magic = craft({ action = "affix", item = magic, modifier = "+# to maximum Mana" }).item
		message = fails("items_craft", { action = "affix", item = magic })
		assert.is_truthy(message:find("Every prefix of this item is chosen; give affix_index", 1, true), message)
		message = fails("items_craft", { action = "affix", item = magic, affix_index = 2 })
		assert.is_truthy(message:find("affix_index: this item has 1 prefix.", 1, true), message)
	end)

	it("takes the first empty prefix, and as many as the item itself allows", function()
		local item = craft({ action = "create", base = "Solar Amulet" }).item
		local set = craft({ action = "affix", item = item, affix_index = 2, modifier = "+# to maximum Mana" })
		assert.are.same({ type = "prefix", index = 1 }, craft({ action = "affix", item = set.item }).affixSlot)
		-- An item with a line of its own about how many it can have
		local more = item:gsub("Implicits: (%d+)", function(count)
			return "Implicits: " .. (tonumber(count) + 1) .. "\n+1 Prefix Modifier allowed"
		end)
		assert.are.same({ type = "prefix", index = 4 }, craft({ action = "affix", item = more, affix_index = 4 }).affixSlot)
		local message = fails("items_craft", { action = "affix", item = more, affix_index = 5 })
		assert.is_truthy(message:find("this item has 4 prefixes.", 1, true), message)
	end)

	it("chooses the best tier at the affix quality option unless told otherwise, and says how many tiers there are", function()
		local item = craft({ action = "create", base = "Solar Amulet" }).item
		local set = craft({ action = "affix", item = item, modifier = "+# to maximum Mana" })
		assert.are.equals(1, set.affixes[1].tier)
		assert.are.equals(main.defaultItemAffixQuality, set.affixes[1].roll)
		local message = fails("items_craft", { action = "affix", item = item, modifier = "+# to maximum Mana", tier = 30 })
		assert.is_truthy(message:find("tier: '+# to maximum Mana' has " .. set.affixes[1].tiers .. " tiers for this item.", 1, true), message)
	end)

	it("offers close labels for a modifier it does not know, and asks which of several with one label is meant", function()
		local item = craft({ action = "create", base = "Solar Amulet" }).item
		local message = fails("items_craft", { action = "affix", item = item, modifier = "maximum Mana" })
		assert.is_truthy(message:find("Close ones: +# to maximum Mana", 1, true), message)
		message = fails("items_craft", { action = "affix", item = item, modifier = "zzz" })
		assert.is_truthy(message:find("Leave 'modifier' out to list what it offers.", 1, true), message)
		standInPrefixes(item, { McpSpecA = { "McpSpecGroup", "Twin line" }, McpSpecB = { "McpSpecOtherGroup", "Twin line" } })
		message = fails("items_craft", { action = "affix", item = item, modifier = "Twin line" })
		assert.is_truthy(message:find("several prefixs are 'Twin line'; give the mod id of the one meant", 1, true), message)
		assert.are.equals("McpSpecB", craft({ action = "affix", item = item, modifier = "McpSpecB" }).affixes[1].id)
		-- One tier is no series
		local option = craft({ action = "affix", item = item, search = "Twin line" }).options[1]
		assert.is_nil(option.tiers)
		assert.are.same({ "Twin line" }, option.best)
	end)

	it("measures each prefix as the tab's Modifier sorting does: the middle tier, at the affix quality option", function()
		local item = craft({ action = "create", base = "Solar Amulet" }).item
		local tab = build.itemsTab
		local sorting = tab.controls.craftingSorting
		local displayItem, selected = tab.displayItem, sorting.selIndex
		for index, entry in ipairs(sorting.list) do
			if entry.label == "Mana" then
				sorting.selIndex = index
			end
		end
		tab.displayItem = new("Item"):Item(item)
		local control = { slider = { } }
		tab:UpdateAffixControl(control, tab.displayItem, "Prefix", "prefixes", 1, { })
		tab.displayItem, sorting.selIndex = displayItem, selected
		local window = { }
		for _, entry in ipairs(control.list) do
			if type(entry) == "table" then
				window[StripEscapes(entry.label)] = math.floor(entry.sortValue + 0.5)
			end
		end
		local options = craft({ action = "affix", item = item, search = "mana", sort_by = "Mana" }).options
		for _, option in ipairs(options) do
			assert.are.equals(window[option.label], option.value, option.label)
		end
		assert.is_true(options[1].value > options[#options].value)
	end)

	it("adds modifiers as 'Add modifier...' does, from each source it offers", function()
		local before = tabState()
		local listing = craft({ action = "modifier", slot = "Amulet" })
		assert.are.same({ "Prefix", "Suffix", "Essence", "Desecrated", "Bloodmarked", "Custom" }, listing.sources)
		assert.are.equals("Prefix", listing.source)
		assert.is_true(listing.page.total > 20)
		local essences = craft({ action = "modifier", slot = "Amulet", source = "Essence", limit = 100 })
		assert.are.equals("Essence", essences.source)
		local option = essences.options[1]
		assert.is_string(option.id)
		local added = craft({ action = "modifier", slot = "Amulet", source = "essence", modifier = option.id })
		assert.are.equals(option.label, added.added)
		local amulet = build.itemsTab.items[build.itemsTab.slots["Amulet"].selItemId]
		assert.are.equals(#amulet.explicitModLines + 1, #added.explicitMods)
		-- By label, from item text
		local byLabel = craft({ action = "modifier", item = amulet:BuildRaw(), source = "Essence", modifier = option.label:upper() })
		assert.are.equals(added.item, byLabel.item)
		local custom = craft({ action = "modifier", slot = "Amulet", custom = "+5 to Strength" })
		assert.is_true(contains(custom.explicitMods, "+5 to Strength"))
		assert.are.equals("Custom", custom.source)
		-- Bloodmarked modifiers come fractured, as the dialog adds them
		local bloodOption = craft({ action = "modifier", slot = "Amulet", source = "Bloodmarked" }).options[1]
		local blood = craft({ action = "modifier", slot = "Amulet", source = "Bloodmarked", modifier = bloodOption.label })
		assert.are.equals(bloodOption.label, blood.added)
		assert.is_truthy(blood.item:find("{fractured}", 1, true))
		local message = fails("items_craft", { action = "modifier", slot = "Amulet", source = "Essence", modifier = "Essence of Nothing" })
		assert.is_truthy(message:find("offers no 'Essence of Nothing'", 1, true), message)
		message = fails("items_craft", { action = "modifier", slot = "Amulet", source = "Emotion" })
		assert.is_truthy(message:find("Prefix, Suffix, Essence, Desecrated, Bloodmarked, Custom", 1, true), message)
		message = fails("items_craft", { action = "modifier", item = craft({ action = "create", base = "Solar Amulet", rarity = "Unique" }).item })
		assert.is_truthy(message:find("magic and rare", 1, true), message)
		-- A crafted item gets its prefixes and suffixes from its dropdowns
		local crafted = craft({ action = "modifier", item = craft({ action = "create", base = "Solar Amulet" }).item })
		assert.is_false(contains(crafted.sources, "Prefix"))
		assert.are.same(before, tabState())
	end)

	it("sorts options by a stat as the dialog's Sort by does, a little every frame", function()
		local before = tabState()
		slowClock()
		local sorted, frames = ok("items_craft", { action = "modifier", slot = "Amulet", source = "Essence", sort_by = "Life", limit = 100 })
		assert.is_true(frames > 5, "answered after " .. frames .. " frames")
		assert.are.equals("Life", sorted.sort.stat)
		assert.are.equals(build.calcsTab.mainOutput.Life, sorted.sort.current)
		-- The window's own dialog, on the amulet open in the editor, sorted by Life
		local tab = build.itemsTab
		local amulet = tab.items[tab.slots["Amulet"].selItemId]
		local copy = new("Item"):Item(amulet:BuildRaw())
		copy.id = amulet.id
		tab:SetDisplayItem(copy)
		tab:AddCustomModifierToDisplayItem()
		local controls = main.popups[1].controls
		for index, source in ipairs(controls.source.list) do
			if source.label == "Essence" then
				controls.source.selIndex = index
				controls.source.selFunc(index, source)
			end
		end
		for index, entry in ipairs(controls.sort.list) do
			if entry.label == "Life" then
				controls.sort.selIndex = index
				controls.sort.selFunc(index, entry)
			end
		end
		local window = { }
		for _, entry in ipairs(controls.modSelect.list) do
			table.insert(window, (StripEscapes(entry.label):gsub("%s+", " ")))
		end
		main:ClosePopup()
		tab:SetDisplayItem(before.displayItem)
		assert.are.same(window, labels(sorted.options))
		assert.is_true(sorted.options[1].change > 0)
		assert.are.equals(sorted.options[1].value - sorted.sort.current, sorted.options[1].change)
		-- Rounded as the stat comparisons show Life: whole numbers
		for _, option in ipairs(sorted.options) do
			assert.are.equals(math.floor(option.value), option.value)
			assert.are.equals(math.floor(option.change), option.change)
		end
		assert.are.same(before, tabState())
		-- An affix list too, in the order the tab's Modifier sorting gives it
		local item = craft({ action = "create", base = "Solar Amulet" }).item
		local affixes = craft({ action = "affix", item = item, search = "mana", sort_by = "Mana" })
		assert.are.equals("Mana", affixes.sort.stat)
		local sorting = tab.controls.craftingSorting
		for index, entry in ipairs(sorting.list) do
			if entry.label == "Mana" then
				sorting.selIndex = index
			end
		end
		tab.displayItem = new("Item"):Item(item)
		local control = { slider = { } }
		tab:UpdateAffixControl(control, tab.displayItem, "Prefix", "prefixes", 1, { })
		tab.displayItem, sorting.selIndex = before.displayItem, before.sorting
		window = { }
		for _, entry in ipairs(control.list) do
			if type(entry) == "table" and entry.label:lower():find("mana", 1, true) then
				table.insert(window, entry.label)
			end
		end
		assert.is_number(control.list[2].sortValue)
		assert.is_true(#window > 1)
		assert.are.same(window, labels(affixes.options))
		assert.is_true(affixes.options[1].change > 0)
		local message = fails("items_craft", { action = "affix", item = item, sort_by = "Shoe size" })
		assert.is_truthy(message:find("Full DPS", 1, true), message)
	end)

	it("stops a sort when the build changes", function()
		slowClock()
		local message = fails("items_craft", { action = "modifier", slot = "Amulet", source = "Essence", sort_by = "Life" }, function(frames)
			if frames == 2 then
				build.buildFlag = true
			end
		end)
		assert.is_truthy(message:find("changed while the sort ran", 1, true), message)
	end)

	it("anoints as 'Anoint...' does: the list in pages, by name, sorted, removed", function()
		local before = tabState()
		local listing = craft({ action = "anoint", slot = "Amulet" })
		assert.are.same({ "Barbaric Strength" }, listing.current)
		assert.is_true(listing.page.total > 100)
		assert.are.equals(25, #listing.notables)
		assert.is_truthy(listing.notables[1].emotions[1])
		local searched = craft({ action = "anoint", slot = "Amulet", search = "Cooked" })
		assert.are.same({ "Cooked" }, labels(searched.notables))
		local anointed = craft({ action = "anoint", slot = "Amulet", notable = "cooked" })
		assert.are.equals("Cooked", anointed.anointed)
		assert.are.same({ "Allocates Cooked" }, anointed.enchantMods)
		local removed = craft({ action = "anoint", slot = "Amulet", remove = true })
		assert.is_nil(removed.enchantMods)
		local message = fails("items_craft", { action = "anoint", slot = "Amulet", notable = "Cookd" })
		assert.is_truthy(message:find("no notable 'Cookd'", 1, true), message)
		message = fails("items_craft", { action = "anoint", slot = "Amulet", anoint_slot = 2 })
		assert.is_truthy(message:find("Anoint 2", 1, true), message)
		message = fails("items_craft", { action = "anoint", slot = "Ring 1" })
		assert.is_truthy(message:find("amulets", 1, true), message)
		-- Sorted as the list's Sort by does, its values kept off the tree's notables
		slowClock()
		local sorted, frames = ok("items_craft", { action = "anoint", slot = "Amulet", search = "life", sort_by = "Life" })
		assert.is_true(frames > 2, "answered after " .. frames .. " frames")
		assert.are.equals("Sort by Life", sorted.sort)
		for i = 2, #sorted.notables do
			assert.is_true((sorted.notables[i - 1].change or 0) >= (sorted.notables[i].change or 0))
		end
		assert.is_true(sorted.notables[1].change > 0)
		for _, notable in ipairs(sorted.notables) do
			assert.are.equals(math.floor(notable.change or 0), notable.change or 0)
		end
		for _, node in pairs(build.spec.tree.nodes) do
			assert.is_nil(node.measuredPower)
		end
		assert.are.same(before, tabState())
	end)

	it("says when an anoint changes nothing, marks the allocated notables, and offers close names", function()
		local allocated, free
		for offset = 0, 900, 100 do
			for _, notable in ipairs(craft({ action = "anoint", slot = "Amulet", limit = 100, offset = offset }).notables) do
				assert.are.equals(build.spec.allocNodes[notable.id] ~= nil, notable.allocated == true, notable.name)
				allocated = allocated or (notable.allocated and notable.name)
				free = free or (not notable.allocated and notable.name)
			end
		end
		local note = craft({ action = "anoint", slot = "Amulet", notable = allocated }).note
		assert.are.equals("Anointing " .. allocated .. " changes nothing because this node is already allocated on the tree.", note)
		note = craft({ action = "anoint", slot = "Amulet", notable = "Barbaric Strength" }).note
		assert.are.equals("Anointing Barbaric Strength changes nothing because this node is already anointed.", note)
		assert.is_nil(craft({ action = "anoint", slot = "Amulet", notable = free }).note)
		local message = fails("items_craft", { action = "anoint", slot = "Amulet", notable = "Cook" })
		assert.is_truthy(message:find("Close names: Cooked", 1, true), message)
		message = fails("items_craft", { action = "anoint", slot = "Amulet", notable = "zzz" })
		assert.is_truthy(message:find("Leave 'notable' out to list them, with 'search'.", 1, true), message)
	end)

	it("runs one sort at a time, and stops one of the anoint list when the build changes", function()
		slowClock()
		local args = { action = "anoint", slot = "Amulet", search = "life", sort_by = "Life" }
		local second
		local message = fails("items_craft", args, function(frames)
			if frames == 1 then
				registry.tools.call(registry.tools.find("items_craft"), args, function(_, err)
					second = err
				end)
			elseif frames == 2 then
				build.buildFlag = true
			end
		end)
		assert.is_truthy(second:find("A sort by a stat is still running", 1, true), second)
		assert.is_truthy(message:find("changed while the sort ran", 1, true), message)
	end)

	it("gives the notables' own values back after a sort, also after one that fails, and passes the failure on", function()
		slowClock()
		local node = build.spec.tree.notableMap["cooked"]
		-- A value the window's own anoint list left there
		node.measuredPower = 7
		craft({ action = "anoint", slot = "Amulet", search = "cooked", sort_by = "Life" })
		assert.are.equals(7, node.measuredPower)
		local class = common.classes.NotableDBControl
		local listBuilder = class.ListBuilder
		class.ListBuilder = function()
			node.measuredPower = 1
			coroutine.yield()
			error("the list broke")
		end
		local message = fails("items_craft", { action = "anoint", slot = "Amulet", sort_by = "Life" })
		class.ListBuilder = listBuilder
		assert.is_truthy(message:find("the list broke", 1, true), message)
		assert.are.equals(7, node.measuredPower)
		node.measuredPower = nil
	end)

	it("rounds an anoint's change as the side bar shows the stat", function()
		local notables = craft({ action = "anoint", slot = "Amulet", search = "life", sort_by = "Effective Hit Pool" }).notables
		assert.is_true(notables[1].change > 0)
		for _, notable in ipairs(notables) do
			assert.are.equals(math.floor(notable.change), notable.change, notable.name)
		end
	end)

	it("refuses an unknown item, slot or a slot that does not take the item", function()
		local message = fails("items_craft", { action = "anoint", item = "Rarity: RARE\nOdd\nNonexistent Crown" })
		assert.is_truthy(message:find("base type", 1, true), message)
		message = fails("items_craft", { action = "anoint" })
		assert.is_truthy(message:find("'slot'", 1, true), message)
		message = fails("items_craft", { action = "anoint", slot = "Hat" })
		assert.is_truthy(message:find("Amulet", 1, true), message)
		message = fails("items_craft", { action = "anoint", slot = "Ring 3" })
		assert.is_truthy(message:find("hides", 1, true) or message:find("empty", 1, true), message)
		local amulet = craft({ action = "create", base = "Solar Amulet" }).item
		message = fails("items_craft", { action = "anoint", item = amulet, slot = "Helmet" })
		assert.is_truthy(message:find("does not go in Helmet", 1, true), message)
	end)
end)

describe("MCP tree_get granted passives", function()
	before_each(function()
		if build then
			build.abortSave = true
		end
		loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
		frame()
		registry = McpTools.New({ })
		assert.is_true(registry:Load("Tree", function(T)
			LoadModule("Modules/McpTools/Tree", T)
		end))
	end)

	after_each(function()
		build.abortSave = true
	end)

	it("lists the notables items grant, with the item and slot", function()
		local tab = build.itemsTab
		local amulet = tab.items[tab.slots["Amulet"].selItemId]
		local result = ok("tree_get", { })
		assert.are.equals(1, #result.grantedByItems)
		local granted = result.grantedByItems[1]
		assert.are.same({ name = "Barbaric Strength", type = "Notable", item = { id = amulet.id, name = amulet.name }, slot = "Amulet" },
			{ name = granted.name, type = granted.type, item = granted.item, slot = granted.slot })
		assert.are.equals(build.spec.tree.notableMap["barbaric strength"].id, granted.id)
		for _, notable in ipairs(result.notables) do
			assert.are_not.equals(granted.id, notable.id)
		end
		-- A second anoint on a ring that allows it is listed too, from its own slot
		local ring = tab.items[tab.slots["Ring 1"].selItemId]
		local text = ring:BuildRaw():gsub("Implicits: (%d+)", function(count)
			return "Implicits: " .. (tonumber(count) + 1) .. "\n{enchant}Allocates Cooked"
		end)
		local anointed = new("Item"):Item(text)
		tab:AddItem(anointed, true)
		tab.slots["Ring 1"]:SetSelItemId(anointed.id)
		tab:PopulateSlots()
		frame()
		result = ok("tree_get", { })
		assert.are.equals(2, #result.grantedByItems)
		local names = { }
		for _, entry in ipairs(result.grantedByItems) do
			names[entry.name] = entry.slot
		end
		assert.are.same({ ["Barbaric Strength"] = "Amulet", ["Cooked"] = "Ring 1" }, names)
	end)
end)

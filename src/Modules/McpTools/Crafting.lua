-- Path of Building
--
-- Module: MCP Tools - Crafting
-- The Items tab's crafting: Craft item..., a crafted item's prefixes and suffixes, Add modifier... and Anoint...,
-- run on a stand-in for the tab, so its own item and dialogs are left as they are.
--
local T = ...

-- The Items tools' own helpers, so that items and slots read and choose here as there
local choose = assert(T.ChooseInDropdown, "the Crafting tools need the Items tools")
local findSlot = T.FindItemSlot
local modLines = T.ItemModLines

local t_insert = table.insert
local t_concat = table.concat
local t_sort = table.sort
local m_min = math.min
local m_max = math.max
local m_huge = math.huge
local s_format = string.format

-- Option and base lists come in pages of this many (at most OPTIONS_MAX).
local OPTIONS_PAGE = 25
local OPTIONS_MAX = 100

-- The longest item text the 'item' argument takes.
local ITEM_TEXT_MAX = 20000

-- Measured headless on a real build (Grim Pillars): the base types are 2.7 KB, a page of 100 bases 13 KB; a page
-- of 100 options is up to 11 KB (Desecrated modifiers of an amulet), 14 KB sorted by Full DPS; the anoint list's
-- 100 notables 17.6 KB, 19.5 KB sorted by Full DPS; an item made or changed 0.65 to 2 KB (a rare amulet with six
-- affixes). An item result holds the item's text and its mod lines, so one from the longest text the 'item'
-- argument takes is at most about twice that.
local MAX_BYTES = 2 * ITEM_TEXT_MAX + 4 * 1024

-- A sort by a stat calculates the build for a while every frame, then lets the window draw.
local FRAME_MS = 50
-- Measured headless on a real build (Grim Pillars, a level 93 Blood Mage): every anointable notable (875) in
-- 2.4 s, the 240 Desecrated modifiers of an amulet in about 1.7 s; the window spreads that over frames.
local SORT_TIMEOUT_SECONDS = 120

-- The sort running, by its deferred call's resolve: one at a time.
local runningSort

local function clean(text)
	return (StripEscapes(tostring(text)):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

-- A name as a client may write it: without colour codes, case, or extra spaces.
local function plain(text)
	return clean(text):lower()
end

-- Up to 10 labels that contain the text asked for, to offer when nothing is called that.
local function closeLabels(labels, wanted)
	local close = { }
	local text = plain(wanted)
	for _, label in ipairs(labels) do
		if #close < 10 and text ~= "" and plain(label):find(text, 1, true) then
			t_insert(close, label)
		end
	end
	return close
end

------------------------------------------------------------------------------
-- The stand-in
------------------------------------------------------------------------------

-- A stand-in for the Items tab: the tab's own crafting functions run on it (methods, the build, the slots and
-- items read through to the tab), while the item they work on, the choices they remember and the item a
-- dialog gives when it is done stay on the stand-in. Its only control is the "Modifier sorting" dropdown,
-- left at Default: the affix lists are sorted here, a little per frame.
local function standIn(itemsTab, item, slotName)
	local sorting = new("DropDownControl"):DropDownControl(nil, { 0, 0, 0, 0 }, itemsTab.controls.craftingSorting.list)
	local proxy = setmetatable({ displayItem = item, controls = { craftingSorting = sorting } }, { __index = itemsTab })
	-- What the dialogs do with the item they make: here it is only kept
	function proxy:SetDisplayItem(newItem)
		self.displayItem = newItem
	end
	-- "Craft item..." opens the text editor for a new unique or relic
	function proxy:EditDisplayItemText()
		self.textEditorOpened = true
	end
	if slotName then
		-- Compared in the slot asked for, as when that slot's item is open in the editor
		function proxy:GetComparisonSlotNameForItem()
			return slotName
		end
	end
	return proxy
end

-- Open one of the tab's dialogs with open() and return its controls; the dialog is closed again once the call ends.
local function openDialog(open)
	local before = #main.popups
	open()
	if #main.popups ~= before + 1 then
		T.Fail("Path of Building did not open the dialog for this item.")
	end
	return main.popups[1].controls
end

-- The item to craft on: its text, or a copy of the item in a slot of the open build (as opening it in the
-- editor makes one). With a slot, the item is compared in that slot.
local function startItem(build, args)
	local itemsTab = build.itemsTab
	local slot = args.slot and findSlot(itemsTab, args.slot, "slot")
	if slot and not slot:IsShown() then
		T.Fail("slot: the window hides %s; give a slot it shows.", slot.slotName)
	end
	local slotItem = slot and itemsTab.items[slot.selItemId]
	local item
	if args.item then
		local parsed
		parsed, item = pcall(function()
			return new("Item"):Item(args.item)
		end)
		if not parsed or not item.base then
			T.Fail("item: Path of Building does not recognise this item's base type. Give the item's text as items_craft returns it, "
				.. "or as copying it in the game (Ctrl+C) or in Path of Building gives it.")
		end
		if slot and not itemsTab:IsItemValidForSlot(item, slot.slotName) then
			T.Fail("slot: '%s' does not go in %s.", item.name, slot.slotName)
		end
	elseif slotItem then
		item = new("Item"):Item(slotItem:BuildRaw())
		item.id = slotItem.id
	elseif slot then
		T.Fail("slot: %s is empty; give the item's text ('item').", slot.slotName)
	else
		T.Fail("Give the item to craft on: its text ('item', as 'create' returns it) or a slot of the open build ('slot').")
	end
	return item, slot and slot.slotName
end

------------------------------------------------------------------------------
-- Results
------------------------------------------------------------------------------

-- The affix dropdown of a crafted item's prefix or suffix, as the tab fills it (ItemsTab:UpdateAffixControl),
-- on a stand-in control.
local function affixControl(proxy, item, outputTable, index)
	local control = { slider = { } }
	proxy:UpdateAffixControl(control, item, outputTable == "prefixes" and "Prefix" or "Suffix", outputTable, index)
	return control
end

-- A crafted item's prefixes and suffixes as its dropdowns and roll sliders show them.
local function affixSlots(proxy, item)
	local slots = { }
	for _, outputTable in ipairs({ "prefixes", "suffixes" }) do
		for index = 1, item[outputTable].limit or (item.affixLimit / 2) do
			local affix = item[outputTable][index]
			local mod = affix and item.affixes[affix.modId]
			local entry = { type = outputTable == "prefixes" and "prefix" or "suffix", index = index }
			if mod then
				local control = affixControl(proxy, item, outputTable, index)
				local chosen = control.list[control.selIndex]
				local position = type(chosen) == "table" and isValueInArray(chosen.modList, affix.modId)
				entry.id = affix.modId
				entry.affix = mod.affix
				local lines = { }
				for _, line in ipairs(mod) do
					t_insert(lines, itemLib.applyRange(line, affix.range or 0.5))
				end
				entry.lines = T.Array(lines)
				if position and #chosen.modList > 1 then
					entry.tier = #chosen.modList - position + 1
					entry.tiers = #chosen.modList
				end
				entry.roll = type(affix.range) == "number" and affix.range or nil
				entry.fractured = affix.fractured or nil
			else
				entry.empty = true
			end
			t_insert(slots, entry)
		end
	end
	return T.Array(slots)
end

-- What every action that gives an item returns: its text, to pass on or equip, and what it holds.
local function itemResult(proxy, item, extra)
	local result = extra or { }
	result.item = item:BuildRaw()
	result.name = item.name
	result.rarity = item.rarity
	result.base = item.baseName
	result.enchantMods = modLines(item, item.enchantModLines)
	result.runeMods = modLines(item, item.runeModLines)
	result.implicitMods = modLines(item, item.implicitModLines)
	result.explicitMods = modLines(item, item.explicitModLines)
	if item.crafted then
		result.affixes = affixSlots(proxy, item)
	end
	return result
end

------------------------------------------------------------------------------
-- Sorting by a stat
------------------------------------------------------------------------------

-- The stat a sort_by names, among the dialogs' "Sort by" stats: by label or output key.
local function findSortStat(ref)
	local labels = { }
	for _, entry in ipairs(data.powerStatList) do
		if entry.stat and not entry.ignoreForItems then
			if plain(entry.label) == plain(ref) or entry.stat:lower() == plain(ref) then
				return entry
			end
			t_insert(labels, entry.label)
		end
	end
	T.Fail("sort_by: the dialogs sort by no stat '%s'. Their stats: %s.", tostring(ref), t_concat(labels, ", "))
end

local function finite(value)
	return type(value) == "number" and value == value and value ~= m_huge and value ~= -m_huge and value or nil
end

-- The decimals Path of Building's stat comparisons show a stat with: its side bar format's ("d" none, ".1f"
-- one), two more for a percentage kept as a fraction (Move speed); one for a stat the side bar does not show.
local function statDecimals(build, stat)
	for _, statData in ipairs(build.displayStats) do
		if statData.stat == stat and statData.fmt then
			local places = tonumber(statData.fmt:match("%.(%d)f")) or 0
			return (statData.pc or statData.mod) and places + 2 or places
		end
	end
	return 1
end

-- A sort value rounded as the comparisons show it, or nil when there is none.
local function rounded(value, places)
	value = finite(value)
	return value and round(value, places)
end

-- A modifier's value for the sort, as the dialogs work it out (getSortedModValue in ItemsTab): the item with the
-- modifier added (by addMod), calculated in its comparison slot.
local function sortedModValue(item, sortOption, calcFunc, slotName, addMod)
	local testItem = new("Item"):Item(item:BuildRaw())
	testItem.id = item.id
	addMod(testItem)
	testItem:BuildAndParseRaw()
	local output = calcFunc({ repSlotName = slotName, repItem = testItem }, sortOption.stat == "FullDPS")
	return data.powerStatList.GetFromOutput(output, sortOption)
end

-- The dialogs' order once sorted (sortModList in ItemsTab): the highest value first, then the list's own order.
local function sortByValue(options)
	t_sort(options, function(a, b)
		if a.sortValue ~= b.sortValue then
			return a.sortValue > b.sortValue
		end
		return a.defaultSortOrder < b.defaultSortOrder
	end)
end

-- Fail when the build changed since a sort started: another build opened (the build object is reused), or a
-- change waiting for the next frame's calculation.
local function checkUnchanged(build, itemsTab, revision)
	if main.mode ~= "BUILD" or build.itemsTab ~= itemsTab or build.buildFlag or build.outputRevision ~= revision then
		T.Fail("The build changed while the sort ran; run it again.")
	end
end

local function checkNoSortRunning()
	if runningSort and not T.Answered(runningSort) then
		T.Fail("A sort by a stat is still running; wait for its answer, then try again.")
	end
end

-- Measure every option (measure(option) sets option.sortValue), a little every frame, then sort them as the
-- dialogs do and answer with finish().
local function measureOptions(build, options, measure, finish)
	checkNoSortRunning()
	return T.Defer(function(resolve)
		runningSort = resolve
		local itemsTab, revision = build.itemsTab, build.outputRevision
		local done = 0
		return function()
			checkUnchanged(build, itemsTab, revision)
			local start = GetTime()
			while done < #options do
				done = done + 1
				measure(options[done])
				if GetTime() - start >= FRAME_MS then
					break
				end
			end
			if done < #options then
				return
			end
			T.Settle(resolve, function()
				sortByValue(options)
				return finish()
			end)
		end
	end, SORT_TIMEOUT_SECONDS)
end

-- A page of options as a listing returns them, with each one's value and change when sorted (rounded to places).
local function optionsPage(options, args, describe, sort, current, places)
	local entries = { }
	for _, option in ipairs(options) do
		local entry = describe(option)
		if sort then
			local value = finite(option.sortValue)
			entry.value = rounded(value, places)
			entry.change = value and current and rounded(value - current, places) or nil
		end
		t_insert(entries, entry)
	end
	return T.Page(entries, args, OPTIONS_PAGE, OPTIONS_MAX)
end

-- Keep the options whose label contains 'search'.
local function searched(options, search, labelOf)
	if not search then
		return options
	end
	local text = plain(search)
	local kept = { }
	for _, option in ipairs(options) do
		if plain(labelOf(option)):find(text, 1, true) then
			t_insert(kept, option)
		end
	end
	return kept
end

-- A listing's options, sorted by args.sort_by when given (deferred): result(options, sort, current, places)
-- makes the answer, with the stat's current value and the decimals to round values to.
local function listOptions(build, args, options, addModFor, item, slotName, result)
	if not args.sort_by then
		return result(options)
	end
	local sortOption = findSortStat(args.sort_by)
	local calcFunc = build.calcsTab:GetMiscCalculator()
	local useFullDPS = sortOption.stat == "FullDPS"
	local current = finite(data.powerStatList.GetFromOutput(calcFunc({ repSlotName = slotName, repItem = item }, useFullDPS), sortOption))
	local places = statDecimals(build, sortOption.stat)
	for index, option in ipairs(options) do
		option.defaultSortOrder = index
	end
	return measureOptions(build, options, function(option)
		option.sortValue = sortedModValue(item, sortOption, calcFunc, slotName, addModFor(option))
	end, function()
		return result(options, { stat = sortOption.label, current = rounded(current, places) }, current, places)
	end)
end

------------------------------------------------------------------------------
-- Actions
------------------------------------------------------------------------------

local actions = { }

-- The rarities "Craft item..." offers, by the names the client gives.
local function findRarity(list, ref)
	local names = { }
	for index, entry in ipairs(list) do
		if plain(entry.label) == plain(ref) or entry.rarity:lower() == plain(ref) then
			return index
		end
		t_insert(names, clean(entry.label))
	end
	T.Fail("rarity: 'Craft item...' offers no rarity '%s'. It offers: %s.", tostring(ref), t_concat(names, ", "))
end

-- The base types "Craft item..." lists in its Type dropdown, by name.
local function findBaseType(build, ref)
	for _, typeName in ipairs(build.data.itemBaseTypeList) do
		if typeName:lower() == plain(ref) then
			return typeName
		end
	end
	T.Fail("base_type: 'Craft item...' lists no type '%s'. Its types: %s.", tostring(ref), t_concat(build.data.itemBaseTypeList, ", "))
end

-- A base by name (or by the label its dropdown shows): its type's position and its position in that type's list.
local function findBase(build, ref)
	local wanted = plain(ref)
	local byLabel, names = { }, { }
	for typeIndex, typeName in ipairs(build.data.itemBaseTypeList) do
		for baseIndex, entry in ipairs(build.data.itemBaseLists[typeName]) do
			if entry.name:lower() == wanted then
				return typeIndex, baseIndex
			elseif plain(entry.label) == wanted then
				t_insert(byLabel, { typeIndex, baseIndex, entry.name })
			end
			t_insert(names, entry.name)
		end
	end
	if #byLabel == 1 then
		return byLabel[1][1], byLabel[1][2]
	elseif byLabel[1] then
		local which = { }
		for _, found in ipairs(byLabel) do
			t_insert(which, found[3])
		end
		T.Fail("base: several bases are called '%s': %s; give the whole name.", tostring(ref), t_concat(which, ", "))
	end
	local close = closeLabels(names, ref)
	T.Fail("base: Path of Building has no item base '%s'.%s", tostring(ref),
		close[1] and s_format(" Close names: %s.", t_concat(close, ", ")) or " Find it with action 'bases'.")
end

-- "Craft item...": its Type and Base lists.
function actions.bases(build, args)
	local data = build.data
	if not args.base_type and not args.search then
		local types = { }
		for _, typeName in ipairs(data.itemBaseTypeList) do
			t_insert(types, { type = typeName, bases = #data.itemBaseLists[typeName] })
		end
		return { baseTypes = T.Array(types), note = "Give base_type or search to list bases." }
	end
	local wantedType = args.base_type and findBaseType(build, args.base_type)
	local text = args.search and plain(args.search)
	local bases = { }
	for _, typeName in ipairs(data.itemBaseTypeList) do
		if not wantedType or typeName == wantedType then
			for _, entry in ipairs(data.itemBaseLists[typeName]) do
				local implicit = entry.base.implicit
				if not text or entry.name:lower():find(text, 1, true) or (implicit and implicit:lower():find(text, 1, true)) then
					local implicits = { }
					for line in (implicit or ""):gmatch("[^\n]+") do
						t_insert(implicits, line)
					end
					t_insert(bases, {
						name = entry.name,
						type = typeName,
						levelReq = entry.base.req and entry.base.req.level or nil,
						implicits = implicits[1] and T.Array(implicits) or nil,
					})
				end
			end
		end
	end
	local page, paging = T.Page(bases, args, OPTIONS_PAGE, OPTIONS_MAX)
	return { bases = page, page = paging }
end

-- "Craft item...": Rarity, Name, Type and Base, then Create.
function actions.create(build, args)
	if not args.base then
		T.Fail("create: give the base ('base'); action 'bases' lists them.")
	end
	local itemsTab = build.itemsTab
	local proxy = standIn(itemsTab, nil)
	local controls = openDialog(function()
		proxy:CraftItem()
	end)
	controls.rarity.selIndex = findRarity(controls.rarity.list, args.rarity or "Rare")
	if args.name then
		if args.name:find("%c") then
			T.Fail("name: give it without line breaks, tabs or other control characters.")
		elseif not controls.title:IsShown() then
			T.Fail("name: only rare, unique and relic items have a name in 'Craft item...'.")
		end
		controls.title:SetText(args.name)
	end
	local typeIndex, baseIndex = findBase(build, args.base)
	choose(controls.type, typeIndex)
	controls.base.selIndex = baseIndex
	controls.save.onClick()
	local item = proxy.displayItem
	local notes = { }
	if controls.rarity.list[controls.rarity.selIndex].rarity ~= item.rarity then
		t_insert(notes, s_format("Path of Building makes this base %s at most, as 'Craft item...' does.", item.rarity:lower()))
	end
	if proxy.textEditorOpened then
		t_insert(notes, "Path of Building makes a new unique or relic without modifiers and opens its text editor for them: "
			.. "write them into the returned text.")
	elseif item.crafted then
		t_insert(notes, "Choose its prefixes and suffixes with action 'affix'; 'modifier' adds others.")
	end
	return itemResult(proxy, item, { note = notes[1] and t_concat(notes, " ") or nil })
end

-- The affix dropdown's choice of a tier and roll (the displayItemAffix controls' selFunc and their slider):
-- the tier's mod at the roll, flipped where the tiers' ranges run the other way (its verifyRange).
local function verifyRange(item, entry, range, index)
	local modList = entry.modList
	local priorMod = index - 1 > 0 and item.affixes[modList[index - 1]] or nil
	local nextMod = index + 1 < #modList and item.affixes[modList[index + 1]] or nil
	local function getMinMax(mod)
		for _, line in ipairs(mod) do
			local min, max = line:match("%((%d[%d%.]*)%-(%d[%d%.]*)%)")
			if min and max then
				return tonumber(min), tonumber(max)
			end
		end
	end
	local function flipRange(modA, modB)
		local minA, maxA = getMinMax(modA)
		local minB, maxB = getMinMax(modB)
		if not minA or not minB or not maxA or not maxB then
			return false
		end
		local allInts = minA == math.floor(minA) and maxA == math.floor(maxA) and minB == math.floor(minB) and maxB == math.floor(maxB)
		if allInts then
			if minA < minB then
				return minA + 1 == maxB
			else
				return minA - 1 == maxB
			end
		end
		return false
	end
	if priorMod then
		if flipRange(priorMod, item.affixes[modList[index]]) then
			range = 1 - range
		end
	elseif nextMod then
		if flipRange(item.affixes[modList[index]], nextMod) then
			range = 1 - range
		end
	end
	return range
end

-- How far inside a tier's part of the slider a roll at its edge is put: far below any roll that matters, far above
-- floating point error.
local ROLL_MARGIN = 1e-6

-- The roll slider's value for the tier at a position in a series and a roll within it. The slider spans every
-- tier and picks one with ceil(value * tiers): a roll at a tier's edge, taken exactly, can land in the tier next
-- to it ((7 - 1 + 1) / 25 * 25 is just above 7), so the value is kept a margin inside the tier.
local function sliderValue(position, tiers, roll)
	return (position - 1 + m_min(m_max(roll, ROLL_MARGIN), 1 - ROLL_MARGIN)) / tiers
end

-- Choose an option of an affix dropdown at a roll (0 to 1), as its selFunc and slider do; with a series of tiers,
-- the one at 'position'.
local function setAffix(item, control, entry, roll, position)
	local affix = { modId = "None", fractured = item[control.outputTable][control.outputIndex].fractured }
	if type(entry) == "table" and entry.modId then
		affix.modId = entry.modId
		affix.range = roll
	elseif type(entry) == "table" and entry.modList then
		local slider = new("SliderControl"):SliderControl(nil, { 0, 0, 100, 16 })
		slider.divCount = #entry.modList
		slider.val = sliderValue(position, slider.divCount, roll)
		local index, range = slider:GetDivVal()
		if index ~= position then
			T.Fail("Path of Building's roll slider chose another tier than the one asked for; try a roll a little further from 0 or 1.")
		end
		-- The roll asked for, without the margin
		if math.abs(range - roll) <= 2 * ROLL_MARGIN then
			range = roll
		end
		affix.modId = entry.modList[index]
		affix.range = verifyRange(item, entry, range, index)
	end
	item[control.outputTable][control.outputIndex] = affix
	item:Craft()
end

-- What an affix option is called: its label, with each value a '#' when it has several tiers.
local function affixLabel(entry)
	return clean(entry.label)
end

-- Which prefix or suffix a call is about: the one asked for, or the first empty one.
local function affixIndex(item, args, outputTable, which)
	local count = item[outputTable].limit or (item.affixLimit / 2)
	local index = args.affix_index
	if index and index > count then
		T.Fail("affix_index: this item has %d %s%s.", count, which, count == 1 and "" or "es")
	elseif index then
		return index
	elseif args.remove then
		T.Fail("remove: give affix_index, the %s to remove.", which)
	end
	for i = 1, count do
		if item[outputTable][i].modId == "None" then
			return i
		end
	end
	T.Fail("Every %s of this item is chosen; give affix_index, the one to replace (or remove).", which)
end

-- What a prefix or suffix dropdown offers, as 'affix' lists it without a modifier.
local function affixListing(build, args, item, proxy, options, outputTable, slot)
	options = searched(options, args.search, affixLabel)
	return listOptions(build, args, options, function(entry)
		-- As the Modifier sorting does: the tier at the default affix quality, at that roll
		local modId = entry.modList[1 + round((#entry.modList - 1) * main.defaultItemAffixQuality)]
		return function(testItem)
			testItem[outputTable][slot.index] = { modId = modId, range = main.defaultItemAffixQuality }
			testItem:Craft()
		end
	end, item, proxy:GetComparisonSlotNameForItem(item), function(list, sort, current, places)
		local page, paging = optionsPage(list, args, function(entry)
			local best = { }
			for _, line in ipairs(item.affixes[entry.modList[#entry.modList]]) do
				t_insert(best, line)
			end
			return {
				label = affixLabel(entry),
				tiers = #entry.modList > 1 and #entry.modList or nil,
				best = T.Array(best),
				bestId = entry.modList[#entry.modList],
			}
		end, sort, current, places)
		return { affixSlot = slot, sort = sort, options = page, page = paging,
			note = "Give one of these labels, or a mod id, as 'modifier', with 'tier' (1 is the best) and 'roll'." }
	end)
end

-- The option a client names in a prefix or suffix dropdown, by mod id (that exact tier) or by label, and the position of
-- its tier in the option's series.
local function findAffixOption(options, args, slot)
	for _, entry in ipairs(options) do
		local at = isValueInArray(entry.modList, args.modifier)
		if at then
			return entry, at
		end
	end
	local labels, found = { }, { }
	for _, entry in ipairs(options) do
		t_insert(labels, affixLabel(entry))
		if plain(entry.label) == plain(args.modifier) then
			t_insert(found, entry)
		end
	end
	if #found > 1 then
		T.Fail("modifier: several %ss are '%s'; give the mod id of the one meant (bestId in the listing).", slot.type, args.modifier)
	elseif not found[1] then
		local close = closeLabels(labels, args.modifier)
		T.Fail("modifier: %s %d offers no '%s' for this item.%s", slot.type, slot.index, args.modifier,
			close[1] and s_format(" Close ones: %s.", t_concat(close, "; ")) or " Leave 'modifier' out to list what it offers.")
	end
	local chosen = found[1]
	local tiers = #chosen.modList
	local tier = args.tier or 1
	if tier > tiers then
		T.Fail("tier: '%s' has %d tier%s for this item.", affixLabel(chosen), tiers, tiers == 1 and "" or "s")
	end
	return chosen, tiers - tier + 1
end

-- The prefix or suffix dropdowns of a crafted magic or rare item.
function actions.affix(build, args, item, proxy, slotName)
	if not item.crafted then
		T.Fail("affix: only items made with action 'create' as magic or rare (Path of Building's crafted items) have prefix and "
			.. "suffix dropdowns; use action 'modifier' to add modifiers to other magic and rare items.")
	end
	if args.sort_by and item.clusterJewel then
		T.Fail("sort_by: the editor offers no Modifier sorting for cluster jewels.")
	end
	local outputTable = args.affix_type == "suffix" and "suffixes" or "prefixes"
	local which = outputTable == "prefixes" and "prefix" or "suffix"
	local index = affixIndex(item, args, outputTable, which)
	local control = affixControl(proxy, item, outputTable, index)
	local slot = { type = which, index = index }
	if args.remove then
		setAffix(item, control, control.list[1])
		return itemResult(proxy, item, { removed = slot })
	end
	local options = { }
	for i = 2, #control.list do
		t_insert(options, control.list[i])
	end
	if not args.modifier then
		return affixListing(build, args, item, proxy, options, outputTable, slot)
	end
	local chosen, position = findAffixOption(options, args, slot)
	setAffix(item, control, chosen, args.roll or main.defaultItemAffixQuality or 0.5, position)
	return itemResult(proxy, item, { set = slot })
end

-- A mod line naming a passive by id, named by the passive's name (checkLineForAllocates in ItemsTab).
local function checkLineForAllocates(line, nodes)
	if nodes and line:match("Allocates") then
		local nodeId = tonumber(line:match("%d+"))
		if nodes[nodeId] then
			return "Allocates " .. nodes[nodeId].name
		end
	end
	return line
end

-- Ids of Path of Building's mod tables, so an option can be named by a key that does not change.
local function modIds(build, item)
	local ids = { }
	for _, pool in ipairs({ item.affixes or { }, data.itemMods.Exclusive or { }, data.itemMods.Jewel or { }, build.data.itemMods.Desecrated or { } }) do
		for id, mod in pairs(pool) do
			if type(mod) == "table" and not ids[mod] then
				ids[mod] = id
			end
		end
	end
	return ids
end

-- "Add modifier...": its Source, its Modifier list (or the custom line), then Add.
function actions.modifier(build, args, item, proxy, slotName)
	if item.rarity ~= "MAGIC" and item.rarity ~= "RARE" then
		T.Fail("modifier: the editor offers 'Add modifier...' only for magic and rare items.")
	end
	local controls = openDialog(function()
		proxy:AddCustomModifierToDisplayItem()
	end)
	local sources = controls.source.list
	local labels = { }
	for _, entry in ipairs(sources) do
		t_insert(labels, entry.label)
	end
	local ref = args.source or (args.custom and "Custom")
	if ref then
		local index
		for i, entry in ipairs(sources) do
			if plain(entry.label) == plain(ref) or entry.sourceId:lower() == plain(ref) then
				index = i
			end
		end
		if not index then
			T.Fail("source: 'Add modifier...' offers no source '%s' for this item. It offers: %s.", tostring(ref), t_concat(labels, ", "))
		end
		choose(controls.source, index)
	end
	local source = sources[controls.source.selIndex]
	if source.sourceId == "CUSTOM" then
		if not args.custom then
			T.Fail("custom: give the modifier line to add with source Custom.")
		end
		controls.custom:SetText(args.custom)
		controls.save.onClick()
		return itemResult(proxy, proxy.displayItem, { added = args.custom, source = source.label })
	elseif args.custom then
		T.Fail("custom: a custom line goes with source Custom, not %s.", source.label)
	end
	local ids = modIds(build, item)
	local modList = controls.modSelect.list
	local function label(entry)
		return clean(entry.label)
	end
	if not args.modifier then
		local options = { }
		for _, entry in ipairs(modList) do
			t_insert(options, entry)
		end
		options = searched(options, args.search, label)
		return listOptions(build, args, options, function(entry)
			-- As the dialog's Sort by adds it
			return function(testItem)
				for _, line in ipairs(entry.mod) do
					t_insert(testItem.explicitModLines, { line = checkLineForAllocates(line, build.spec.nodes), modTags = entry.mod.modTags, [entry.type] = true })
				end
			end
		end, item, proxy:GetComparisonSlotNameForItem(item), function(list, sort, current, places)
			local page, paging = optionsPage(list, args, function(entry)
				return { label = label(entry), id = ids[entry.mod] }
			end, sort, current, places)
			return { source = source.label, sources = T.Array(labels), sort = sort, options = page, page = paging,
				note = "Give one of these labels or ids as 'modifier'." }
		end)
	end
	local found = { }
	for index, entry in ipairs(modList) do
		if ids[entry.mod] == args.modifier or plain(entry.label) == plain(args.modifier) then
			t_insert(found, index)
		end
	end
	if #found > 1 then
		T.Fail("modifier: several %s modifiers are '%s'; give the id of the one meant.", source.label, args.modifier)
	elseif not found[1] then
		local all = { }
		for _, entry in ipairs(modList) do
			t_insert(all, label(entry))
		end
		local close = closeLabels(all, args.modifier)
		T.Fail("modifier: %s offers no '%s' for this item.%s", source.label, args.modifier,
			close[1] and s_format(" Close ones: %s.", t_concat(close, "; ")) or " Leave 'modifier' out to list what it offers.")
	end
	local chosen = modList[found[1]]
	controls.modSelect.selIndex = found[1]
	controls.save.onClick()
	return itemResult(proxy, proxy.displayItem, { added = label(chosen), source = source.label })
end

-- Whether the editor offers Anoint... for an item (isAnointable in ItemsTab).
local function isAnointable(item)
	return item.canBeAnointed or item.base.type == "Amulet"
end

-- Whether the editor shows the button for an anoint slot (Anoint..., Anoint 2... to Anoint 4...).
local function anointSlotShown(item, slot)
	local count = #item.enchantModLines
	if slot == 1 then
		return true
	elseif slot == 2 then
		return item.canHaveTwoEnchants and count > 0
	elseif slot == 3 then
		return item.canHaveThreeEnchants and count > 1
	end
	return item.canHaveFourEnchants and count > 2
end

-- Run the anoint list's builder (NotableDBControl:ListBuilder) to the end, at once.
local function buildNotableList(list)
	local builder = coroutine.create(list.ListBuilder)
	while coroutine.status(builder) ~= "dead" do
		local resumed, err = coroutine.resume(builder, list)
		if not resumed then
			error(err, 0)
		end
	end
end

-- A notable as the anoint list describes it.
local function describeNotable(build, node)
	local stats = { }
	for _, line in ipairs(node.sd or { }) do
		local text = clean(line)
		if text ~= "" then
			t_insert(stats, text)
		end
	end
	return {
		id = node.id,
		name = clean(node.dn),
		stats = T.Array(stats),
		emotions = node.recipe and T.Array(copyTable(node.recipe, true)) or nil,
		allocated = build.spec.allocNodes[node.id] and true or nil,
	}
end

-- Anoint the dialog's item with a notable of its list, or remove the anoint (nil), as its buttons do.
local function anointWith(build, item, proxy, controls, slot, node)
	local before = proxy:getAnoint(item)
	controls.notableDB.selValue = node
	controls.save.onClick()
	local result = itemResult(proxy, proxy.displayItem, { anointSlot = slot })
	-- As the Anoint button's tooltip says
	if node and build.spec.allocNodes[node.id] then
		result.note = s_format("Anointing %s changes nothing because this node is already allocated on the tree.", node.dn)
	elseif node and isValueInArray(before, node.dn) then
		result.note = s_format("Anointing %s changes nothing because this node is already anointed.", node.dn)
	end
	return result
end

-- The notable a client names among those the anoint list offers; fails with close names.
local function findNotable(list, ref)
	buildNotableList(list)
	local names = { }
	for _, node in ipairs(list.list) do
		if plain(node.dn) == plain(ref) then
			return node
		end
		t_insert(names, clean(node.dn))
	end
	local close = closeLabels(names, ref)
	T.Fail("notable: no notable '%s' can be anointed.%s", ref,
		close[1] and s_format(" Close names: %s.", t_concat(close, ", ")) or " Leave 'notable' out to list them, with 'search'.")
end

-- Run the anoint list's builder a little every frame until it is done, then finish(values), values being the stat's change
-- for each notable. The list writes its values on the tree's notables, which the window's own anoint list shares: they hold
-- this list's values during its turns only.
local function sortNotables(build, list, finish)
	checkNoSortRunning()
	local builder = coroutine.create(list.ListBuilder)
	return T.Defer(function(resolve)
		runningSort = resolve
		local itemsTab, revision = build.itemsTab, build.outputRevision
		local values, theirs = { }, { }
		local NONE = { }
		return function()
			checkUnchanged(build, itemsTab, revision)
			for _, node in pairs(list.db) do
				local value = node.measuredPower
				theirs[node] = value == nil and NONE or value
				node.measuredPower = values[node]
			end
			local resumed, err = coroutine.resume(builder, list)
			for _, node in pairs(list.db) do
				values[node] = node.measuredPower
				local value = theirs[node]
				node.measuredPower = value ~= NONE and value or nil
			end
			if not resumed then
				error(err, 0)
			end
			if coroutine.status(builder) ~= "dead" then
				return
			end
			T.Settle(resolve, finish, values)
		end
	end, SORT_TIMEOUT_SECONDS)
end

-- "Anoint...": the anoint list (search and Sort by), then Anoint, or Remove.
function actions.anoint(build, args, item, proxy)
	if not isAnointable(item) then
		T.Fail("anoint: the editor offers Anoint... only for amulets and items that can be anointed.")
	end
	local slot = args.anoint_slot or 1
	if not anointSlotShown(item, slot) then
		T.Fail("anoint_slot: the editor shows no 'Anoint %d...' for this item (each further anoint needs the item to allow it and the one before it taken).", slot)
	end
	local controls = openDialog(function()
		proxy:AnointDisplayItem(slot)
	end)
	local list = controls.notableDB
	if args.remove then
		return anointWith(build, item, proxy, controls, slot, nil)
	end
	if args.notable then
		local node = findNotable(list, args.notable)
		local result = anointWith(build, item, proxy, controls, slot, node)
		result.anointed = clean(node.dn)
		return result
	end
	if args.search then
		list.controls.search:SetText(args.search)
	end
	local function listing(values, places)
		local entries = { }
		for _, node in ipairs(list.list) do
			local entry = describeNotable(build, node)
			if values then
				entry.change = rounded(values[node], places)
			end
			t_insert(entries, entry)
		end
		local page, paging = T.Page(entries, args, OPTIONS_PAGE, OPTIONS_MAX)
		return { anointSlot = slot, current = T.Array(proxy:getAnoint(item)), sort = values and list.sortDetail.label or nil,
			notables = page, page = paging, note = "Give one of these names as 'notable'." }
	end
	if not args.sort_by then
		buildNotableList(list)
		return listing()
	end
	local stat = findSortStat(args.sort_by)
	for index, entry in ipairs(list.controls.sort.list) do
		if entry.stat == stat.stat then
			choose(list.controls.sort, index)
		end
	end
	return sortNotables(build, list, function(values)
		return listing(values, statDecimals(build, stat.stat))
	end)
end

T.Tool {
	name = "items_craft",
	title = "Craft an item",
	description = "Crafts an item with the Items tab's own crafting and returns its text; nothing in the build or the Items tab "
		.. "changes (try the item with simulate, equip it with items_set 'text'). Every action but 'bases' and 'create' starts "
		.. "from an item: its text ('item', as a previous call returns it) or the item in a slot of the open build ('slot'); with "
		.. "a slot the item is compared in that slot, else where Path of Building compares it. Actions: 'bases' ('Craft item...' "
		.. "base types, or the bases of 'base_type' or matching 'search'); 'create' (a new item of 'base', 'rarity' Rare by "
		.. "default, optional 'name'; magic and rare ones are crafted items, with prefix and suffix dropdowns); 'affix' (a crafted "
		.. "item's prefix or suffix dropdown: 'affix_type', 'affix_index' (default the first empty), 'modifier' by label or mod "
		.. "id, 'tier' 1 the best, 'roll' 0 to 1, or 'remove'); 'modifier' ('Add modifier...' on a magic or rare item: 'source' "
		.. "Prefix, Suffix (items not crafted), Essence, Desecrated, Rune-Influenced, Bloodmarked, Emotion (jewels) as the dialog offers "
		.. "them for the item, then 'modifier' by label or id (Bloodmarked ones by label; they come fractured); or 'custom' with a line); 'anoint' ('Anoint...' on amulets and "
		.. "anointable items: 'notable' by name, 'anoint_slot', or 'remove'). Left without 'modifier' or 'notable', an action "
		.. "lists its options instead, in pages, narrowed by 'search'; 'sort_by' a stat (Full DPS, Life, Energy Shield, ...) "
		.. "orders them as the dialogs' Sort by does, calculating the build with each option, a little every frame (anoints "
		.. "and long lists take a few seconds), and gives each option's value and change; damage taken is negated so that "
		.. "less sorts first. One sort runs at a time; if the build changes meanwhile it stops and says to run it again.",
	readOnly = true,
	idempotent = true,
	usesDialog = true,
	maxBytes = MAX_BYTES,
	input = {
		action = { type = "string", enum = { "bases", "create", "affix", "modifier", "anoint" }, description = "What to do." },
		item = { type = "string", maxLength = ITEM_TEXT_MAX, description = "The item to start from: its text, as 'create' or a previous call returns it, or as copied from the game or Path of Building." },
		slot = { type = "string", maxLength = 100, description = "A slot of the open build ('Amulet', 'Ring 2'): its item is the one to start from when 'item' is left out, and the item is compared there." },
		base_type = { type = "string", maxLength = 100, description = "bases: the type, as 'Craft item...' lists it ('Amulet', 'Body Armour: Armour')." },
		search = { type = "string", maxLength = 100, description = "bases: part of a base's name or implicit; affix, modifier: part of an option's label; anoint: the anoint list's search (names and stats)." },
		base = { type = "string", maxLength = 100, description = "create: the base ('Solar Amulet')." },
		rarity = { type = "string", maxLength = 20, description = "create: Normal, Magic, Rare (default), Unique or Relic." },
		name = { type = "string", maxLength = 100, description = "create: the name of a rare, unique or relic item." },
		affix_type = { type = "string", enum = { "prefix", "suffix" }, description = "affix: prefix (default) or suffix." },
		affix_index = { type = "integer", minimum = 1, maximum = 6, description = "affix: which prefix or suffix (default the first empty one)." },
		tier = { type = "integer", minimum = 1, maximum = 30, description = "affix: the tier, 1 the best (default 1)." },
		roll = { type = "number", minimum = 0, maximum = 1, description = "affix: the roll within the tier, 0 the lowest, 1 the highest (default Path of Building's affix quality option)." },
		remove = { type = "boolean", description = "affix: empty the prefix or suffix at affix_index; anoint: remove the anoint in anoint_slot." },
		source = { type = "string", maxLength = 30, description = "modifier: the dialog's Source (default its first)." },
		modifier = { type = "string", maxLength = 500, description = "affix, modifier: the option, by the label or id a listing gives." },
		custom = { type = "string", maxLength = 500, description = "modifier: a modifier line to add as Custom." },
		notable = { type = "string", maxLength = 100, description = "anoint: the notable to anoint, by name." },
		anoint_slot = { type = "integer", minimum = 1, maximum = 4, description = "anoint: which anoint (Anoint... is 1, the default; Anoint 2... to 4... where the item allows)." },
		sort_by = { type = "string", maxLength = 50, description = "affix, modifier, anoint listings: order by a stat, as the dialogs' Sort by ('Full DPS', 'Life')." },
		limit = T.PageArgs(OPTIONS_PAGE, OPTIONS_MAX).limit,
		offset = T.PageArgs(OPTIONS_PAGE, OPTIONS_MAX).offset,
	},
	required = { "action" },
	run = function(args)
		local build = T.Build()
		build:ProcessBuildFlag()
		local action = args.action
		if action == "bases" or action == "create" then
			return actions[action](build, args)
		end
		local item, slotName = startItem(build, args)
		local proxy = standIn(build.itemsTab, item, slotName)
		return actions[action](build, args, item, proxy, slotName)
	end,
}

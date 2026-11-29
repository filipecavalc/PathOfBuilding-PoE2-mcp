-- Path of Building
--
-- Module: MCP Tools - Items
-- The Items tab: equipped items, the build's other items, item sets and weapon sets.
--
local T = ...

local t_insert = table.insert
local s_format = string.format

-- The build's other items come in pages of this many (at most OTHER_ITEMS_MAX).
local OTHER_ITEMS_PAGE = 10
local OTHER_ITEMS_MAX = 25

-- What the window calls an item set without a title.
local UNTITLED = "Default"

local function setTitle(set)
	return set.title or UNTITLED
end

-- The item sets in the order the window lists them.
local function itemSets(tab)
	local sets = { }
	for _, id in ipairs(tab.itemSetOrderList) do
		t_insert(sets, { id = id, title = setTitle(tab.itemSets[id]), active = id == tab.activeItemSetId })
	end
	return T.Array(sets)
end

-- An item's mod lines of one kind as its tooltip shows them (ItemsTab:AddItemTooltip), without
-- colour codes, saying which ones the calculation leaves out; nil when there are none.
local function modLines(item, list)
	local lines = { }
	for _, modLine in ipairs(list or { }) do
		local formatted = itemLib.formatModLine(modLine, false, true)
		if formatted then
			local line = StripEscapes(formatted)
			if modLine.disabled then
				line = line .. " (disabled)"
			elseif modLine.extra then
				line = line .. " (not supported by Path of Building)"
			end
			for _ = 1, item:GetModLineVariantCount(modLine) do
				t_insert(lines, line)
			end
		end
	end
	return lines[1] and T.Array(lines) or nil
end

-- The runes and other augments in an item's sockets, as its rune socket controls show them.
local function socketedRunes(item)
	local runes = { }
	for index = 1, item.itemSocketCount or 0 do
		local name = item.runes and item.runes[index]
		if name and name ~= "None" then
			t_insert(runes, name)
		end
	end
	return runes[1] and T.Array(runes) or nil
end

local function positive(number)
	return number and number > 0 and number or nil
end

-- An item as items_get describes it.
local function describeItem(item)
	return {
		id = item.id,
		name = item.name,
		rarity = item.rarity,
		base = item.baseName,
		quality = positive(item.quality),
		runeSockets = positive(item.itemSocketCount),
		jewelSockets = positive(item.jewelSocketCount),
		runes = socketedRunes(item),
		effectMods = modLines(item, item.buffModLines),
		enchantMods = modLines(item, item.enchantModLines),
		runeMods = modLines(item, item.runeModLines),
		implicitMods = modLines(item, item.implicitModLines),
		explicitMods = modLines(item, item.explicitModLines),
		corrupted = item.corrupted or nil,
		sanctified = item.sanctified or nil,
		mirrored = item.mirrored or nil,
	}
end

-- The weapon set the window shows.
local function shownWeaponSet(tab)
	return tab.activeItemSet.useSecondWeaponSet and 2 or 1
end

-- Whether a slot belongs to the other weapon set: its slots stay filled, and its weapons' jewel
-- sockets follow them.
local function inOtherWeaponSet(tab, slot)
	local weaponSet = slot.weaponSet or (slot.parentSlot and slot.parentSlot.weaponSet)
	return weaponSet ~= nil and weaponSet ~= shownWeaponSet(tab) and not slot.inactive
end

-- How many charms the belt makes room for, as the Calcs tab's Charm Limit shows it. CalcPerform
-- sets it only in the calculation that keeps a breakdown, the one the Calcs tab reads.
local function charmLimit(build)
	local output = build.calcsTab.calcsOutput
	return output and output.CharmLimit
end

-- The charms the calculation leaves out because the belt has no room for them: the active ones
-- past the limit, in slot order (CalcPerform's mergeCharms).
local function charmsNotCounted(tab, limit)
	local notCounted, counted = { }, { }
	local room = limit or 0
	for _, slot in ipairs(tab.orderedSlots) do
		local item = slot.slotName:match("^Charm %d+$") and slot.active and tab.items[slot.selItemId]
		if item and not counted[item] then
			counted[item] = true
			if room > 0 then
				room = room - 1
			else
				notCounted[slot] = true
			end
		end
	end
	return notCounted
end

-- An equipped item as items_get lists it, with what the slot adds. 'where' says whether the slot is in
-- the other weapon set or hidden, and whether the belt has no room for the charm.
local function describeEquipped(slot, item, where)
	local described = describeItem(item)
	described.slot = slot.slotName
	if slot.label ~= slot.slotName then
		described.label = slot.label
	end
	if slot.controls.activate then
		described.active = slot.active and true or false
	end
	described.charmNotCounted = where.charmNotCounted
	described.otherWeaponSet = where.otherWeaponSet
	described.hidden = where.hidden
	if slot.note and slot.note ~= "" then
		described.note = slot.note
	end
	return described
end

-- The character's rune slots (when something in the build lets it tattoo runes onto its body), when
-- the window shows them.
local function characterRunes(tab)
	local runes = { }
	for _, slotName in ipairs(tab.runeSlotOrder) do
		local control = tab.runeSlots[slotName]
		if control:IsShown() then
			local rune = control:GetSelValue()
			t_insert(runes, { slot = slotName, rune = rune and rune.name or "None" })
		end
	end
	return runes[1] and T.Array(runes) or nil
end

-- Where else an item of the build is used: other item sets' slots, other passive trees' sockets.
local function usedElsewhere(build, item)
	local tab = build.itemsTab
	local places = { }
	for _, setId in ipairs(tab.itemSetOrderList) do
		local set = tab.itemSets[setId]
		if setId ~= tab.activeItemSetId then
			for _, slot in ipairs(tab.orderedSlots) do
				if not slot.nodeId and set[slot.slotName] and set[slot.slotName].selItemId == item.id then
					t_insert(places, s_format("%s in item set '%s'", slot.slotName, setTitle(set)))
				end
			end
		end
	end
	for _, spec in ipairs(build.treeTab.specList) do
		if spec ~= build.spec then
			for nodeId, itemId in pairs(spec.jewels) do
				if itemId == item.id then
					t_insert(places, s_format("socket %d of passive tree '%s'", nodeId, spec.title or UNTITLED))
				end
			end
		end
	end
	return places[1] and T.Array(places) or nil
end

-- The item a client names: by id, or by the name the item list shows. Fails saying which to give.
local function findItem(tab, ref)
	local entries = { }
	for _, id in ipairs(tab.itemOrderList) do
		t_insert(entries, { key = id, label = tab.items[id].name })
	end
	return tab.items[T.FindEntry(entries, ref, "item", "id")]
end

-- The Items tab as items_get reports it.
local function itemsState(build, args)
	local tab = build.itemsTab
	-- What every frame does before drawing the tab: tree sockets follow the allocated passives.
	tab:UpdateSockets()
	local limit = charmLimit(build)
	local notCounted = charmsNotCounted(tab, limit)
	local equipped, empty, otherSetEmpty, equippedIds = { }, { }, { }, { }
	for _, slot in ipairs(tab.orderedSlots) do
		local item = tab.items[slot.selItemId]
		local shown = slot:IsShown()
		local otherSet = not shown and inOtherWeaponSet(tab, slot)
		if item then
			-- A slot the window hides otherwise (a third ring without the extra ring slot, a jewel socket
			-- whose passive or item is gone) keeps its item; the calculation leaves it out.
			t_insert(equipped, describeEquipped(slot, item, {
				otherWeaponSet = otherSet or nil,
				hidden = not shown and not otherSet or nil,
				charmNotCounted = notCounted[slot],
			}))
			equippedIds[item.id] = true
		elseif shown then
			t_insert(empty, slot.slotName)
		elseif otherSet then
			t_insert(otherSetEmpty, slot.slotName)
		end
	end
	local others = { }
	for _, id in ipairs(tab.itemOrderList) do
		if not equippedIds[id] then
			local described = describeItem(tab.items[id])
			described.usedIn = usedElsewhere(build, tab.items[id])
			t_insert(others, described)
		end
	end
	local otherItems, otherItemsPage = T.Page(others, args, OTHER_ITEMS_PAGE, OTHER_ITEMS_MAX)
	return {
		itemSet = { id = tab.activeItemSetId, title = setTitle(tab.activeItemSet) },
		itemSets = itemSets(tab),
		weaponSet = shownWeaponSet(tab),
		equipped = T.Array(equipped),
		emptySlots = T.Array(empty),
		otherWeaponSetEmptySlots = T.Array(otherSetEmpty),
		charmLimit = limit,
		characterRunes = characterRunes(tab),
		otherItems = otherItems,
		otherItemsPage = otherItemsPage,
	}
end

-- Measured on 3 real builds (13 to 20 equipped items, 6 or 7 jewels): the result is 6.0 to 8.9 KB, and
-- the largest item 903 bytes. With both weapon sets filled, a full page of 25 copies of the build's
-- largest item and its text, it is 17.8 to 31.9 KB. A page of 50 such items went past the default
-- size limit (53 KB), hence the page of 25. A build whose every slot held an item that large would
-- come near the limit; the client then pages with a smaller limit.
T.Tool {
	name = "items_get",
	title = "Read the Items tab",
	description = "Reads the Items tab of the open build, in the active item set: the item in each slot the window shows "
		.. "(id, name, rarity, base, quality, rune and jewel sockets, the runes and other augments in them, and the mod lines "
		.. "as the item's tooltip shows them: a flask's or charm's effect, enchant, rune, implicit and explicit; a line the "
		.. "calculation leaves out ends in '(disabled)' or '(not supported by Path of Building)'), with the slot's label where "
		.. "the window shows another (jewel sockets, the passive tree's 'Socket #n'), its note, and whether each flask and "
		.. "charm is on. Also the empty slots shown, the weapon set the window shows (1 or 2; the other set's items are listed "
		.. "too, marked 'otherWeaponSet', and its empty slots apart), the belt's charm limit and the charms past it "
		.. "('charmNotCounted'), the character's rune slots when the build can tattoo runes, and the item sets. An item in a "
		.. "slot the window hides (a third ring without the extra ring slot, a jewel in a passive tree socket not allocated or "
		.. "in a socket its item no longer has) is marked 'hidden': Path of Building leaves it out. The build's other items "
		.. "come in pages, each with where else it is used (another item set, another passive tree). 'text' adds one item's text.",
	readOnly = true,
	idempotent = true,
	input = {
		text = { type = { "integer", "string" }, description = "An item, by id or name: also give its text, as copying it from the item list does." },
		limit = T.PageArgs(OTHER_ITEMS_PAGE, OTHER_ITEMS_MAX).limit,
		offset = T.PageArgs(OTHER_ITEMS_PAGE, OTHER_ITEMS_MAX).offset,
	},
	run = function(args)
		local build = T.Build()
		-- A change not yet calculated would leave the slots the window shows out of step.
		build:ProcessBuildFlag()
		local text
		if args.text ~= nil then
			local item = findItem(build.itemsTab, args.text)
			text = { id = item.id, text = item:BuildRaw() }
		end
		local result = itemsState(build, args)
		result.text = text
		return result
	end,
}

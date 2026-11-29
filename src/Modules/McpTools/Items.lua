-- Path of Building
--
-- Module: MCP Tools - Items
-- The Items tab: equipped items, the build's other items, item sets and weapon sets.
--
local T = ...

local t_insert = table.insert
local t_concat = table.concat
local t_remove = table.remove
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

-- The item a client names among items (id -> item) listed in order: by id, or by the name the item
-- list shows. Returns the item and its id; fails saying which to give.
local function findItem(items, order, ref, prefix)
	local entries = { }
	for _, id in ipairs(order) do
		t_insert(entries, { key = id, label = items[id].name })
	end
	local id = T.FindEntry(entries, ref, "item", "id", prefix)
	return items[id], id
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
-- come near the limit; the client then pages with a smaller limit. An item's text can be much longer
-- than the rest: Path of Building writes every variant of a unique, 62.5 KB for Megalomaniac, the
-- longest in its database; the limit leaves room for that text with the rest. items_set takes item
-- texts up to this long; an advanced copy of a unique from the game (Ctrl+Alt+C) measured 663 bytes.
local ITEM_TEXT_LONGEST = 64 * 1024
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
	maxBytes = T.DEFAULT_MAX_BYTES + ITEM_TEXT_LONGEST,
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
			local item = findItem(build.itemsTab.items, build.itemsTab.itemOrderList, args.text)
			text = { id = item.id, text = item:BuildRaw() }
		end
		local result = itemsState(build, args)
		result.text = text
		return result
	end,
}

-- A plan of the Items tab: the build's items and the active item set's slots as the changes checked so
-- far leave them, so that each change is checked against what the ones before it do. itemsChanged says
-- whether a change so far equips, unequips or deletes an item.
local function newPlan(tab)
	local plan = { items = { }, order = { }, set = { }, itemsChanged = false }
	for id, item in pairs(tab.items) do
		plan.items[id] = item
	end
	for _, id in ipairs(tab.itemOrderList) do
		t_insert(plan.order, id)
	end
	for _, slot in ipairs(tab.orderedSlots) do
		plan.set[slot.slotName] = { selItemId = slot.selItemId }
	end
	-- What IsItemValidForSlot reads: the build's items and the item set, as planned
	plan.tab = setmetatable({ items = plan.items, activeItemSet = plan.set }, { __index = tab })
	return plan
end

-- The id AddItem gives the next item: the lowest one not in use.
local function nextItemId(plan)
	local id = 1
	while plan.items[id] do
		id = id + 1
	end
	return id
end

-- Whether an item goes in a slot, with the planned items around it (Weapon 2 depends on Weapon 1).
local function fits(plan, item, slot)
	return plan.tab.IsItemValidForSlot(plan.tab, item, slot.slotName, plan.set) and true or false
end

-- Why the window does not show a slot now, as planned; nil when it shows it.
local function hiddenReason(tab, plan, slot)
	if slot.nodeId then
		if not tab.build.spec.allocNodes[slot.nodeId] then
			return "this passive tree socket is not allocated; allocate it in the Tree tab first"
		end
		return nil
	end
	if slot.weaponSet and slot.weaponSet ~= shownWeaponSet(tab) then
		return s_format("it is in weapon set %d, and the window shows weapon set %d", slot.weaponSet, shownWeaponSet(tab))
	end
	if slot.parentSlot then
		local parentName = slot.parentSlot.slotName
		local reason = hiddenReason(tab, plan, slot.parentSlot)
		if reason then
			return s_format("%s is hidden: %s", parentName, reason)
		end
		local parent = plan.items[plan.set[parentName].selItemId]
		local count = parent and parent.jewelSocketCount or 0
		if count < tonumber(slot.slotName:match("(%d+)$")) then
			return parent and s_format("the item in %s has %d jewel socket%s", parentName, count, count == 1 and "" or "s")
				or s_format("there is no item in %s", parentName)
		end
		return nil
	end
	if not slot:IsShown() then
		return slot.slotName == "Ring 3" and "the window shows it only when something in the build grants an extra ring "
			.. "slot; equip that first, then use Ring 3 in a second call" or "the window does not show it now"
	end
end

-- Whether the window shows a slot depends on the calculation (Ring 3 on the extra ring slot, and so its
-- jewel sockets), which an earlier change in the call that equips or removes items may change.
local function shownAfterCalculation(slot)
	return (slot.parentSlot or slot).slotName == "Ring 3"
end

-- Whether a change can use a slot: the window shows it, and nothing earlier in the call may change that.
local function usable(tab, plan, slot)
	return not hiddenReason(tab, plan, slot) and not (plan.itemsChanged and shownAfterCalculation(slot))
end

-- A name as a client may write it: without colour codes, case or spaces at either end.
local function plainName(text)
	return StripEscapes(tostring(text)):lower():match("^%s*(.-)%s*$")
end

-- The slot a client names: by the window's slot name, or a passive tree socket by its label
-- ("Socket #2"). Fails listing the slots the window shows.
local function findSlot(tab, ref, where)
	local wanted = plainName(ref)
	for _, slot in ipairs(tab.orderedSlots) do
		if slot.slotName:lower() == wanted then
			return slot
		end
	end
	for _, slot in ipairs(tab.orderedSlots) do
		if slot.nodeId and slot:IsShown() and slot.label:lower() == wanted then
			return slot
		end
	end
	local names = { }
	for _, slot in ipairs(tab.orderedSlots) do
		if slot:IsShown() then
			t_insert(names, slot.nodeId and s_format("%s (%s)", slot.slotName, slot.label) or slot.slotName)
		end
	end
	T.Fail("%s: no slot is '%s'. The slots the window shows are: %s.", where, tostring(ref), t_concat(names, ", "))
end

-- A slot the change uses, which the window must show.
local function shownSlot(tab, plan, ref, where)
	local slot = findSlot(tab, ref, where)
	local reason = hiddenReason(tab, plan, slot)
	if reason then
		T.Fail("%s: the window hides %s: %s.", where, slot.slotName, reason)
	elseif plan.itemsChanged and shownAfterCalculation(slot) then
		T.Fail("%s: whether the window shows %s depends on the items, and an earlier change in this call changes them; "
			.. "make this change in a second call.", where, slot.slotName)
	end
	return slot
end

-- A new item from its text, as pasting it does, before the anoint and runes are copied.
local function itemFromText(text, where)
	local parsed, item = pcall(function()
		return new("Item"):Item(text)
	end)
	if not parsed or not item.base then
		T.Fail("%s: Path of Building does not recognise this item's base type. Give the item's text as copying it in the game "
			.. "(Ctrl+C) or in Path of Building gives it.", where)
	end
	return item
end

-- The slots the window shows that an item goes in now, as planned.
local function slotsThatFit(tab, plan, item)
	local names = { }
	for _, slot in ipairs(tab.orderedSlots) do
		if usable(tab, plan, slot) and fits(plan, item, slot) then
			t_insert(names, slot.slotName)
		end
	end
	return names
end

-- The slot an item goes in: the one asked for, which must take it, or the first empty slot that fits
-- outside the passive tree, as "Add to build" picks one.
local function planSlot(tab, plan, item, ref, where)
	if ref then
		local slot = shownSlot(tab, plan, ref, where)
		if not fits(plan, item, slot) then
			local others = slotsThatFit(tab, plan, item)
			local weapon1 = slot.slotName:match("^Weapon 2") and slot.slotName:gsub("2", "1")
			T.Fail("%s: '%s' does not go in %s%s. %s", where, item.name, slot.slotName,
				weapon1 and s_format(" with the item in %s", weapon1) or "",
				others[1] and s_format("It goes in: %s.", t_concat(others, ", ")) or "No slot the window shows takes it.")
		end
		return slot
	end
	for _, slot in ipairs(tab.orderedSlots) do
		if not slot.nodeId and plan.set[slot.slotName].selItemId == 0 and usable(tab, plan, slot) and fits(plan, item, slot) then
			return slot
		end
	end
	local others = slotsThatFit(tab, plan, item)
	T.Fail("%s: no empty slot takes '%s'. %s", where, item.name,
		others[1] and s_format("Give the slot to put it in ('slot'): %s.", t_concat(others, ", ")) or "No slot the window shows takes it.")
end

-- The mod lines of an item's anoint and its runes, to tell what copying them changed.
local function augments(item)
	local anoint = { }
	for _, modLine in ipairs(item.enchantModLines) do
		t_insert(anoint, modLine.line)
	end
	return { anoint = anoint, runes = socketedRunes(item) or { } }
end

local function sameList(a, b)
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end

-- Make a new item as pasting it does (CreateDisplayItemFromRaw): the anoint and runes of the item in
-- the slot copied (from the slot given, as the trade window does, or the one Path of Building picks by
-- the item's type, as Ctrl+V does), unless copy is false; quality normalised. Returns what was copied.
local function prepareNewItem(tab, item, slotName, copy)
	local before = augments(item)
	if copy ~= false then
		tab:CopyAnointsAndAugments(item, main.migrateAugments, false, slotName)
	end
	item:NormaliseQuality()
	item:BuildModList()
	local after = augments(item)
	local copied = { }
	if not sameList(before.anoint, after.anoint) then
		copied.anoint = T.Array(after.anoint)
	end
	if not sameList(before.runes, after.runes) then
		copied.runes = T.Array(after.runes)
	end
	return next(copied) and copied or nil
end

-- What the window does after an item change: the slots' lists refreshed, an undo state, a calculation.
local function itemsChanged(tab)
	tab:PopulateSlots()
	tab:AddUndoState()
	tab.build.buildFlag = true
end

-- Put an item in a slot as Ctrl+clicking it in the item list or dropping it on the slot does.
local function putInSlot(tab, slot, id)
	slot:SetSelItemId(id)
	itemsChanged(tab)
end

-- The other slots an item is in.
local function alsoIn(tab, slot, id)
	local names = { }
	for _, other in ipairs(tab.orderedSlots) do
		if other ~= slot and other.selItemId == id then
			t_insert(names, other.slotName)
		end
	end
	return names[1] and T.Array(names) or nil
end

local function itemSummary(item)
	return item and { id = item.id, name = item.name } or nil
end

-- Every place an item is used: the active item set's slots and the passive tree's sockets by slot
-- name, then other item sets and other passive trees.
local function whereUsed(build, item)
	local places = { }
	for _, slot in ipairs(build.itemsTab.orderedSlots) do
		if slot.selItemId == item.id then
			t_insert(places, slot.slotName)
		end
	end
	for _, place in ipairs(usedElsewhere(build, item) or { }) do
		t_insert(places, place)
	end
	return places[1] and T.Array(places) or nil
end

-- The allocated passive tree sockets a jewel is in.
local function allocatedSockets(build, item)
	local sockets = { }
	for _, spec in ipairs(build.treeTab.specList) do
		for nodeId, itemId in pairs(spec.jewels) do
			if itemId == item.id and spec.nodes[nodeId] and spec.nodes[nodeId].alloc then
				t_insert(sockets, { spec = spec, nodeId = nodeId })
			end
		end
	end
	return sockets
end

-- The sockets of a list no longer allocated, as text.
local function socketsTakenBack(sockets)
	local names = { }
	for _, socket in ipairs(sockets) do
		local node = socket.spec.nodes[socket.nodeId]
		if not (node and node.alloc) then
			t_insert(names, s_format("socket %d of passive tree '%s'", socket.nodeId, socket.spec.title or UNTITLED))
		end
	end
	table.sort(names)
	return names
end

-- The names in a list that share a word with the name asked for, to offer when it is not there.
local function closeNames(names, wanted)
	local close = { }
	for _, name in ipairs(names) do
		for word in wanted:lower():gmatch("%w+") do
			if #word > 2 and name:lower():find(word, 1, true) then
				t_insert(close, name)
				break
			end
		end
		if #close == 20 then
			break
		end
	end
	return close
end

-- How items_set changes the Items tab. plan checks a request against the plan and changes the plan;
-- apply makes the change with the window's own paths and returns whether anything changed and what
-- the result says about it.
local ITEM_ACTIONS = {
	add = {
		fields = { text = true, copyAugments = true },
		required = { "text" },
		plan = function(tab, plan, step, where)
			step.item = itemFromText(step.request.text, where)
			local id = nextItemId(plan)
			plan.items[id] = step.item
			t_insert(plan.order, id)
		end,
		apply = function(tab, step)
			local item = step.item
			local copied = prepareNewItem(tab, item, nil, step.request.copyAugments)
			-- As "Add to build" without equipping it
			tab:AddItem(item, true)
			itemsChanged(tab)
			return true, { action = "add", id = item.id, name = item.name, copied = copied }
		end,
	},
	equip = {
		fields = { text = true, item = true, slot = true, copyAugments = true },
		plan = function(tab, plan, step, where)
			local request = step.request
			if (request.text == nil) == (request.item == nil) then
				T.Fail("%s: give the item to equip, either a build item ('item') or a new one's text ('text').", where)
			elseif request.item ~= nil and request.copyAugments ~= nil then
				T.Fail("%s: 'copyAugments' is for a new item's text; a build item keeps its anoint and runes.", where)
			end
			local item, id
			if request.text then
				item = itemFromText(request.text, where)
				id = nextItemId(plan)
				plan.items[id] = item
				t_insert(plan.order, id)
				step.new = true
			else
				-- An item an earlier change adds has its id only once it is added
				item, id = findItem(plan.items, plan.order, request.item, where .. ": ")
			end
			step.item = item
			step.slot = planSlot(tab, plan, item, request.slot, where)
			plan.set[step.slot.slotName].selItemId = id
			plan.itemsChanged = true
		end,
		apply = function(tab, step)
			local item, slot = step.item, step.slot
			local report = { action = "equip", slot = slot.slotName }
			local replaced = tab.items[slot.selItemId]
			if step.new then
				report.copied = prepareNewItem(tab, item, step.request.slot and slot.slotName, step.request.copyAugments)
				-- As dropping a new item on the slot: added to the build and put in the slot
				tab:AddItem(item, true)
			elseif slot.selItemId == item.id then
				report.id, report.name = item.id, item.name
				return false, report
			end
			putInSlot(tab, slot, item.id)
			report.id, report.name = item.id, item.name
			report.replaced = itemSummary(replaced)
			report.alsoIn = alsoIn(tab, slot, item.id)
			step.equipped = item
			return true, report
		end,
	},
	unequip = {
		fields = { slot = true },
		required = { "slot" },
		plan = function(tab, plan, step, where)
			step.slot = shownSlot(tab, plan, step.request.slot, where)
			plan.set[step.slot.slotName].selItemId = 0
			plan.itemsChanged = true
		end,
		apply = function(tab, step)
			local slot = step.slot
			local item = tab.items[slot.selItemId]
			local report = { action = "unequip", slot = slot.slotName }
			if not item then
				return false, report
			end
			putInSlot(tab, slot, 0)
			report.id, report.name = item.id, item.name
			return true, report
		end,
	},
	delete = {
		fields = { item = true },
		required = { "item" },
		plan = function(tab, plan, step, where)
			local item, id = findItem(plan.items, plan.order, step.request.item, where .. ": ")
			step.item = item
			plan.items[id] = nil
			t_remove(plan.order, isValueInArray(plan.order, id))
			for _, slotState in pairs(plan.set) do
				if slotState.selItemId == id then
					slotState.selItemId = 0
				end
			end
			plan.itemsChanged = true
		end,
		apply = function(tab, step)
			local item = step.item
			local report = { action = "delete", id = item.id, name = item.name, wasIn = whereUsed(tab.build, item) }
			local sockets = allocatedSockets(tab.build, item)
			-- As the item list's Delete, answering its confirmation when the item is in use
			tab.controls.itemList:OnSelDelete(nil, item.id)
			local popup = main.popups[1]
			if popup and popup.title == "Delete Item" then
				for _, control in pairs(popup.controls) do
					if control.label == "Delete" and control.onClick then
						control.onClick()
					end
				end
			end
			-- Deleting a jewel takes back the sockets it was in in the other passive trees
			local takenBack = socketsTakenBack(sockets)
			if takenBack[1] then
				report.note = s_format("Path of Building took back %s, which held the jewel, as deleting it in the window does.", t_concat(takenBack, " and "))
			end
			return true, report
		end,
	},
	activate = {
		fields = { slot = true, active = true },
		required = { "slot", "active" },
		plan = function(tab, plan, step, where)
			local slot = shownSlot(tab, plan, step.request.slot, where)
			if not slot.controls.activate then
				T.Fail("%s: only a flask or charm slot has an on/off check box; %s has none.", where, slot.slotName)
			elseif not plan.items[plan.set[slot.slotName].selItemId] then
				T.Fail("%s: there is no item in %s to turn on or off.", where, slot.slotName)
			end
			step.slot = slot
		end,
		apply = function(tab, step)
			local slot = step.slot
			local item = tab.items[slot.selItemId]
			local changed = T.Tick(slot.controls.activate, step.request.active)
			return changed, { action = "activate", slot = slot.slotName, id = item.id, name = item.name, active = step.request.active }
		end,
	},
	character_rune = {
		fields = { slot = true, rune = true },
		required = { "slot", "rune" },
		plan = function(tab, plan, step, where)
			local wanted = plainName(step.request.slot)
			for _, slotName in ipairs(tab.runeSlotOrder) do
				if slotName:lower() == wanted then
					step.slotName = slotName
				end
			end
			if not step.slotName then
				T.Fail("%s: no character rune slot is '%s'. They are: %s.", where, step.request.slot, t_concat(tab.runeSlotOrder, ", "))
			end
			step.control = tab.runeSlots[step.slotName]
			if not step.control:IsShown() then
				T.Fail("%s: the window shows the character's rune slots only when something in the build lets it tattoo runes onto "
					.. "its body; equip that first, then choose the rune in a second call.", where)
			elseif plan.itemsChanged then
				T.Fail("%s: whether the window shows the character's rune slots depends on the items, and an earlier change in "
					.. "this call changes them; choose the rune in a second call.", where)
			end
			local names = { }
			local rune = plainName(step.request.rune)
			for index, value in ipairs(step.control.list) do
				t_insert(names, value.name)
				if value.name:lower() == rune then
					step.index = index
				end
			end
			if not step.index then
				local close = closeNames(names, step.request.rune)
				T.Fail("%s: %s offers no rune '%s'.%s", where, step.slotName, step.request.rune,
					close[1] and s_format(" Close names: %s.", t_concat(close, ", ")) or s_format(" It offers %d runes, and 'None'.", #names - 1))
			end
		end,
		apply = function(tab, step)
			local control = step.control
			local value = control.list[step.index]
			local report = { action = "character_rune", slot = step.slotName, rune = value.name }
			if control:GetSelValue() == value then
				return false, report
			end
			-- As choosing it in the dropdown
			control.selIndex = step.index
			control.selFunc(step.index, value)
			return true, report
		end,
	},
}

-- Check a change's fields against its action before planning it.
local function checkFields(request, where)
	local action = ITEM_ACTIONS[request.action]
	for key in pairs(request) do
		if key ~= "action" and not action.fields[key] then
			T.Fail("%s: '%s' is not used by this action.", where, key)
		end
	end
	for _, key in ipairs(action.required or { }) do
		if request[key] == nil then
			T.Fail("%s: give '%s'.", where, key)
		end
	end
end

-- The requirements of an item the build does not meet: those its tooltip's "Requires" line marks in
-- red, as the window writes it (ItemsTab:AddItemTooltip through buildMode:AddRequirementsToTooltip).
local function unmetRequirements(build, item)
	local lines = { }
	local tooltip = { }
	function tooltip:AddLine(_, text)
		t_insert(lines, text)
	end
	function tooltip:AddSeparator() end
	local req = item.requirements
	build:AddRequirementsToTooltip(tooltip, req.level, req.strMod, req.dexMod, req.intMod, req.str or 0, req.dex or 0, req.int or 0)
	local unmet = { }
	for _, line in ipairs(lines) do
		local list = line:match("^%^x7F7F7FRequires (.*)$")
		for part in (list and list .. "^x7F7F7F, " or ""):gmatch("(.-)%^x7F7F7F, ") do
			if part:find(colorCodes.NEGATIVE, 1, true) then
				t_insert(unmet, StripEscapes(part))
			end
		end
	end
	return unmet[1] and T.Array(unmet) or nil
end

-- What Path of Building did on its own after the changes: items it took out of slots they no longer
-- fit (a shield when a two-handed weapon goes in Weapon 1).
local function windowNotes(tab, plan)
	local notes = { }
	for _, slot in ipairs(tab.orderedSlots) do
		local planned = plan.items[plan.set[slot.slotName].selItemId]
		if planned and slot.selItemId ~= planned.id then
			t_insert(notes, s_format("Path of Building took '%s' out of %s: it no longer fits there.", planned.name, slot.slotName))
		end
	end
	return notes[1] and T.Array(notes) or nil
end

local CHANGE_PROPERTIES = {
	action = { type = "string", enum = { "add", "equip", "unequip", "delete", "activate", "character_rune" }, description = "What to do." },
	text = { type = "string", maxLength = ITEM_TEXT_LONGEST, description = "add, equip: a new item's text, as copying it in the game (Ctrl+C) or in Path of Building gives it." },
	item = { type = { "integer", "string" }, description = "equip, delete: a build item, by id (as items_get lists them) or name." },
	slot = { type = "string", maxLength = 100, description = "equip (optional: the first empty slot that takes the item, outside the passive tree), "
		.. "unequip, activate: the slot, by the window's name ('Ring 3', 'Weapon 1 Swap', 'Flask 1', 'Helmet Jewel Socket 1', 'Jewel 26725'); "
		.. "the passive tree's sockets also by their label ('Socket #2'). character_rune: the character's rune slot ('Helmet Rune #1')." },
	active = { type = "boolean", description = "activate: turn the flask or charm on (true) or off, as its check box." },
	rune = { type = "string", maxLength = 100, description = "character_rune: the rune, by name as the slot's list offers it, or 'None'." },
	copyAugments = { type = "boolean", description = "add, equip with text: false keeps the text's own anoint and runes. Left out (or "
		.. "true), as pasting does: the anoint of the item in the slot is copied, and its runes when the user's option to migrate augments "
		.. "is on; from the slot given, else the one Path of Building picks by the item's type, as Ctrl+V does." },
}

-- Measured on 3 real builds, 30 changes (29 of them equipping a copy of an equipped item's text into its
-- slot, one adding an advanced copy from the game): the result is 13.0 to 16.8 KB, 4.1 to 4.3 KB of it
-- the 30 changes' lines, so the default size limit holds.
T.Tool {
	name = "items_set",
	title = "Add, equip, unequip and delete items",
	description = "Changes the open build's items in the active item set with the Items tab's own paths, one change after "
		.. "another ('changes', at most 30): 'add' a new item from its text (as pasting it does, without equipping it); 'equip' a "
		.. "build item (by id or name) or a new item's text into a slot, or into the first empty slot that takes it outside the "
		.. "passive tree (as 'Add to build'); 'unequip' a slot; 'delete' a build item, as the item list's Delete (it leaves every "
		.. "item set and passive tree; the window takes back the sockets a jewel was in in the other passive trees, and 'note' "
		.. "says so; 'wasIn' says where it was used); 'activate' turns a flask or charm on or off; 'character_rune' chooses the rune in "
		.. "one of the character's rune slots, among those its list offers, when the window shows them. A new item's text goes through what pasting it does: an unknown "
		.. "base is refused, quality is normalised, and the anoint and runes of the item in the slot are copied ('copyAugments'; "
		.. "the result's 'copied' says what). Only slots the window shows and lets the item into are used: a slot it hides (Ring 3 "
		.. "without the extra ring slot, a jewel socket whose passive or item is not there, the other weapon set) or that does "
		.. "not take the item is refused, naming the slots it goes in. Ring 3 and the character's rune slots show only as the "
		.. "calculation finds them, so a call that equips, unequips or deletes items before them refuses them: use a second call. The item a slot held stays in the build ('replaced'); the "
		.. "window lets one item be in several slots ('alsoIn'). Requirements the build does not meet are allowed and listed "
		.. "('unmetRequirements'). Every change is checked first: one wrong change refuses the whole call before anything "
		.. "changes. Each change can be undone with Ctrl+Z in the window. 'notes' says what Path of Building did on its own "
		.. "(an item taken out of a slot it no longer fits). The result is the Items tab as items_get reads it, with the side "
		.. "bar stats that moved.",
	destructive = true,
	modifies = true,
	usesDialog = true,
	input = {
		changes = { type = "array", minItems = 1, maxItems = 30, items = { type = "object", properties = CHANGE_PROPERTIES, required = { "action" }, additionalProperties = false },
			description = "Changes to make, one after another." },
	},
	required = { "changes" },
	run = function(args, ctx)
		local build = T.Build()
		build:ProcessBuildFlag()
		local tab = build.itemsTab
		tab:UpdateSockets()
		-- Everything is checked before anything changes, each change against the plan the ones before it leave.
		local plan = newPlan(tab)
		local steps = { }
		for n, request in ipairs(args.changes) do
			local where = s_format("changes[%d] (%s)", n - 1, request.action)
			checkFields(request, where)
			local step = { request = request, action = ITEM_ACTIONS[request.action] }
			step.action.plan(tab, plan, step, where)
			t_insert(steps, step)
		end
		local reports = { }
		for _, step in ipairs(steps) do
			local changed, report = step.action.apply(tab, step)
			if changed then
				ctx:Changed()
			end
			step.report = report
			t_insert(reports, report)
		end
		build:ProcessBuildFlag()
		for _, step in ipairs(steps) do
			if step.equipped and step.slot.selItemId == step.equipped.id then
				step.report.unmetRequirements = unmetRequirements(build, step.equipped)
			end
		end
		local result = itemsState(build, { })
		result.changes = T.Array(reports)
		result.notes = windowNotes(tab, plan)
		return result
	end,
}

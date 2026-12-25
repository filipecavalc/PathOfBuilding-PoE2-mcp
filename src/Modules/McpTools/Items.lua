-- Path of Building
--
-- Module: MCP Tools - Items
-- The Items tab: equipped items, the build's other items, item sets and weapon sets.
--
local T = ...

local t_insert = table.insert
local t_concat = table.concat
local t_remove = table.remove
local m_min = math.min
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
T.ItemModLines = modLines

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
	return tab.activeItemSet.weaponSet or 1
end

-- Whether a slot belongs to another weapon set the build has: its slots stay filled, and its weapons'
-- jewel sockets follow them. Weapon Set 3's slots without 'Gain an additional Weapon Set' are hidden.
local function inOtherWeaponSet(tab, slot)
	local weaponSet = slot.weaponSet or (slot.parentSlot and slot.parentSlot.weaponSet)
	return weaponSet ~= nil and weaponSet ~= shownWeaponSet(tab) and weaponSet <= tab:GetWeaponSetCount() and not slot.inactive
end

-- How many charms the belt makes room for, as the Calcs tab's Charm Limit shows it. CalcPerform
-- sets it only in the calculation that keeps a breakdown, the one the Calcs tab reads.
local function charmLimit(build)
	local output = build.calcsTab.calcsOutput
	return output and output.CharmLimit
end

-- The charms the calculation leaves out because the belt has no room for them: the active ones
-- past the limit, in slot order (CalcPerform's mergeCharms).
-- itemIn(slot), when given, says which item is in a slot instead of the one it holds.
local function charmsNotCounted(tab, limit, itemIn)
	local notCounted, counted = { }, { }
	local room = limit or 0
	itemIn = itemIn or function(slot)
		return tab.items[slot.selItemId]
	end
	for _, slot in ipairs(tab.orderedSlots) do
		local item = slot.slotName:match("^Charm %d+$") and slot.active and itemIn(slot)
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
-- than the rest: Path of Building writes every variant of a unique, 68.4 KB for Megalomaniac (0.27.0), the
-- longest in its database; the limit leaves room for that text with the rest. Its variant dropdowns,
-- with every choice, are the largest too: 45.3 KB (then Grip of Kulemak, 15.6 KB). Asking for both at
-- once for that item goes past the limit, and the client asks for them one at a time. items_set takes item
-- texts up to this long; an advanced copy of a unique from the game (Ctrl+Alt+C) measured 663 bytes.
local ITEM_TEXT_LONGEST = 80 * 1024

-- An item's variant dropdowns as the editor shows them; set below, with the editor's helpers.
local describeVariants

-- An item's tooltip as the window shows it, with what equipping it changes; set below.
local itemTooltip

-- Choices in an item's variant dropdowns, for items_set and items_get's tooltip.
local VARIANTS_INPUT = { type = "array", maxItems = 8, items = { type = "object", additionalProperties = false, required = { "dropdown", "choice" }, properties = {
		dropdown = { type = "integer", minimum = 1, maximum = 8, description = "The variant dropdown, by its position as items_get's 'variants' lists them." },
		choice = { type = "string", maxLength = 200, description = "The choice, as the dropdown shows it." },
	} }, description = "Choices in the item's variant dropdowns, as the editor shows them ('variants' in items_get and items_db_search "
	.. "list them), one after another (a choice can change the dropdowns after it); for an item edited, or a new one." }

local TOOLTIP_INPUT = {
	type = "object",
	description = "One item to give the tooltip of, as the window shows it when the item is hovered, with what equipping it "
		.. "changes: one of a build item, a new item's text, a unique or a rare template.",
	properties = {
		item = { type = { "integer", "string" }, description = "A build item, by id or name." },
		text = { type = "string", maxLength = ITEM_TEXT_LONGEST, description = "A new item's text, taken as pasting it does (not added)." },
		unique = { type = "string", maxLength = 200, description = "A unique from Path of Building's database, by name (not added)." },
		rare = { type = "string", maxLength = 200, description = "A rare template, by name (not added)." },
		variants = VARIANTS_INPUT,
		copyAugments = { type = "boolean", description = "A new item: false keeps its own anoint and runes; left out, they are copied from the slot as pasting does." },
		slot = { type = "string", maxLength = 100, description = "Compare with this slot only (as hovering the item over it with "
			.. "'show tooltips only for affected slots'); left out, with every slot the item fits." },
	},
	additionalProperties = false,
}

T.Tool {
	name = "items_get",
	title = "Read the Items tab",
	description = "Reads the Items tab of the open build, in the active item set: the item in each slot the window shows "
		.. "(id, name, rarity, base, quality, rune and jewel sockets, the runes and other augments in them, and the mod lines "
		.. "as the item's tooltip shows them: a flask's or charm's effect, enchant, rune, implicit and explicit; a line the "
		.. "calculation leaves out ends in '(disabled)' or '(not supported by Path of Building)'), with the slot's label where "
		.. "the window shows another (jewel sockets, the passive tree's 'Socket #n'), its note, and whether each flask and "
		.. "charm is on. Also the empty slots shown, the weapon set the window shows (1, 2, or 3 with 'Gain an additional Weapon Set'; the "
		.. "other sets' items are listed too, marked 'otherWeaponSet', and their empty slots apart), the belt's charm limit and the charms past it "
		.. "('charmNotCounted'), the character's rune slots when the build can tattoo runes, and the item sets. An item in a "
		.. "slot the window hides (a third ring without the extra ring slot, a jewel in a passive tree socket not allocated or "
		.. "in a socket its item no longer has) is marked 'hidden': Path of Building leaves it out. The build's other items "
		.. "come in pages, each with where else it is used (another item set, another passive tree). 'text' adds one item's text, "
		.. "'variants' one item's variant dropdowns. 'tooltip' adds one item's tooltip as the window shows it when hovered (a build "
		.. "item, or a new item's text, a unique or rare template taken as pasting or double clicking does, which the build does "
		.. "not get): its lines, and each comparison it makes ('Equipping this item in Ring 1 will give you:', a flask's or charm's "
		.. "'Activating...') with its slot, the item it replaces and how many side bar stats it changes; only the comparisons "
		.. "that change something have lines. With 'slot', only a slot the window shows and that takes the item. "
		.. "Each comparison is a full calculation. The stat differences show even when the window has them off (Ctrl+D), and "
		.. "'statDifferencesOff' says so; the skill an item grants has no tooltip of its own here, as without Shift.",
	readOnly = true,
	idempotent = true,
	maxBytes = T.DEFAULT_MAX_BYTES + ITEM_TEXT_LONGEST,
	input = {
		text = { type = { "integer", "string" }, description = "An item, by id or name: also give its text, as copying it from the item list does." },
		variants = { type = { "integer", "string" }, description = "An item, by id or name: also give its variant dropdowns as the editor shows "
			.. "them (position, kind, the choice made and the choices), for items_set's 'edit'." },
		tooltip = TOOLTIP_INPUT,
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
		if args.variants ~= nil then
			result.variants = describeVariants(build.itemsTab, (findItem(build.itemsTab.items, build.itemsTab.itemOrderList, args.variants)))
		end
		if args.tooltip then
			result.tooltip = itemTooltip(build, args.tooltip)
		end
		return result
	end,
}

-- A plan of the Items tab: the build's items and the slots of the item set the changes apply to (itemSet,
-- or false for a new, empty one), as the changes checked so far leave them, so that each change is
-- checked against what the ones before it do. weaponSet is the weapon set the window will show.
-- itemsChangedBy says why what the calculation finds may change before a change (the set action, the
-- weapon set, a change that equips, unequips, edits or deletes an item), or is nil.
local function newPlan(tab, itemSet, weaponSet, itemsChangedBy)
	local plan = { items = { }, order = { }, set = { }, weaponSet = weaponSet, itemsChangedBy = itemsChangedBy }
	for id, item in pairs(tab.items) do
		plan.items[id] = item
	end
	for _, id in ipairs(tab.itemOrderList) do
		t_insert(plan.order, id)
	end
	for _, slot in ipairs(tab.orderedSlots) do
		local selItemId = slot.selItemId
		-- Another set's slots are in its table; the passive tree's sockets are the same for every set
		if itemSet ~= tab.activeItemSet and not slot.nodeId then
			selItemId = itemSet and itemSet[slot.slotName] and itemSet[slot.slotName].selItemId or 0
		end
		plan.set[slot.slotName] = { selItemId = selItemId }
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
		-- The passive tree the plan is for: the build's, or a copy with other passives allocated
		if not (plan.spec or tab.build.spec).allocNodes[slot.nodeId] then
			return "this passive tree socket is not allocated; allocate it in the Tree tab first"
		end
		return nil
	end
	if slot.weaponSet and slot.weaponSet ~= plan.weaponSet then
		return s_format("it is in weapon set %d, and the window shows weapon set %d ('weaponSet' switches)", slot.weaponSet, plan.weaponSet)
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
	-- A weapon slot shows with its weapon set, as planned
	if slot.weaponSet then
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
	return not hiddenReason(tab, plan, slot) and not (plan.itemsChangedBy and shownAfterCalculation(slot))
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
T.FindItemSlot = findSlot

-- A slot the change uses, which the window must show.
local function shownSlot(tab, plan, ref, where)
	local slot = findSlot(tab, ref, where)
	local reason = hiddenReason(tab, plan, slot)
	if reason then
		T.Fail("%s: the window hides %s: %s.", where, slot.slotName, reason)
	elseif plan.itemsChangedBy and shownAfterCalculation(slot) then
		T.Fail("%s: whether the window shows %s depends on the items, and %s; make this change in a second call.",
			where, slot.slotName, plan.itemsChangedBy)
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

-- What copying the anoint and runes changed on an item, from its augments before.
local function augmentsCopied(before, item)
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
	return augmentsCopied(before, item)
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

-- Whether a word of a name is close to a word asked for: the same, the one asked for in it (for words
-- of 4 letters or more), or it starts the one asked for (a typo at its end, "anvill").
local function closeWord(nameWord, word)
	if nameWord == word then
		return true
	elseif #word >= 4 and nameWord:find(word, 1, true) then
		return true
	end
	return #nameWord >= 4 and word:sub(1, #nameWord) == nameWord
end

-- The names in a list that share words with the name asked for, the most shared first (then in the
-- list's order), to offer when it is not there.
local function closeNames(names, wanted)
	local wantedWords = { }
	for word in wanted:lower():gmatch("%w+") do
		if #word > 2 then
			t_insert(wantedWords, word)
		end
	end
	local scored = { }
	for index, name in ipairs(names) do
		local score = 0
		for _, word in ipairs(wantedWords) do
			for nameWord in name:lower():gmatch("%w+") do
				if closeWord(nameWord, word) then
					score = score + 1
					break
				end
			end
		end
		if score > 0 then
			t_insert(scored, { name = name, score = score, index = index })
		end
	end
	table.sort(scored, function(a, b)
		return a.score > b.score or (a.score == b.score and a.index < b.index)
	end)
	local close = { }
	for i = 1, m_min(#scored, 20) do
		close[i] = scored[i].name
	end
	return close
end

-- The editor's variant dropdowns, in the order the window shows them.
local VARIANT_CONTROLS = { "displayItemVersion", "displayItemBaseVariant", "displayItemVariant", "displayItemAltVariant",
	"displayItemAltVariant2", "displayItemAltVariant3", "displayItemAltVariant4", "displayItemAltVariant5" }
local VARIANT_KINDS = { displayItemVersion = "version", displayItemBaseVariant = "base" }

-- What a dropdown shows for one of its entries.
local function entryLabel(entry)
	return type(entry) == "table" and (entry.label or entry.name) or tostring(entry)
end

-- The variant dropdowns the editor shows for the item open in it.
local function variantDropdowns(tab)
	local dropdowns = { }
	for _, name in ipairs(VARIANT_CONTROLS) do
		local control = tab.controls[name]
		if control:IsShown() then
			t_insert(dropdowns, { control = control, kind = VARIANT_KINDS[name] or "variant" })
		end
	end
	return dropdowns
end

-- Run fn(copy) with a copy of an item open in the editor, as a double click in the item list opens
-- it, and put back the item the user had open, whatever fn does.
local function withItemInEditor(tab, item, id, fn)
	local saved = tab.displayItem
	local copy = new("Item"):Item(item:BuildRaw())
	copy.id = id
	tab:SetDisplayItem(copy)
	local done, result = pcall(fn, copy)
	tab:SetDisplayItem(saved)
	if not done then
		error(result, 0)
	end
	return result
end

-- The names a dropdown lists: labelOf(entry), by default what the dropdown shows.
local function dropdownLabels(control, labelOf)
	local labels = { }
	for _, entry in ipairs(control.list) do
		t_insert(labels, (labelOf or entryLabel)(entry))
	end
	return labels
end

-- A rune dropdown shows a rune's mod line; runes go by their name here, as items_get lists them.
local function runeName(entry)
	return entry.name
end

-- The index of the entry a dropdown lists under a name, or fail saying what it offers: every name when
-- 'all' (a socket's runes), else close names or the first ones (variants can number hundreds).
-- owner: what offers the list, for the message ("the editor", "Helmet Rune #1").
local function findInDropdown(control, wanted, what, where, options)
	local labels = dropdownLabels(control, options.labelOf)
	for index, label in ipairs(labels) do
		if plainName(label) == plainName(wanted) then
			return index
		end
	end
	local shown, heading = labels, "It offers"
	if not options.all then
		shown, heading = closeNames(labels, wanted), "Close names"
		if not shown[1] then
			heading = "It offers"
			for i = 1, m_min(#labels, 20) do
				shown[i] = labels[i]
			end
		end
	end
	T.Fail("%s: %s offers no %s '%s'. %s: %s%s.", where, options.owner or "the editor", what, wanted, heading, t_concat(shown, ", "),
		#labels > #shown and s_format(" (%d in all)", #labels) or "")
end

-- Choose an entry in a dropdown as a click does (DropDownControl:SetSel): nothing happens when it is
-- already the one chosen. Returns whether the choice changed.
local function choose(control, index)
	if control.selIndex == index then
		return false
	end
	control.selIndex = index
	control.selFunc(index, control.list[index])
	return true
end
T.ChooseInDropdown = choose

-- Edit the item open in the editor with its controls, as the window's editor does; fail on anything the
-- editor does not offer for it.
local function editInEditor(tab, request, where)
	local controls = tab.controls
	local function offered(control, what)
		if not control:IsShown() then
			T.Fail("%s: the editor offers no %s for '%s'.", where, what, tab.displayItem.name)
		end
	end
	for n, variant in ipairs(request.variants or { }) do
		local variantWhere = s_format("%s variants[%d]", where, n - 1)
		local dropdowns = variantDropdowns(tab)
		if not dropdowns[1] then
			T.Fail("%s: the editor shows no variant dropdown for '%s'.", variantWhere, tab.displayItem.name)
		end
		local dropdown = dropdowns[variant.dropdown]
		if not dropdown then
			T.Fail("%s: the editor shows %d variant dropdown%s for '%s'.", variantWhere, #dropdowns, #dropdowns == 1 and "" or "s", tab.displayItem.name)
		elseif not dropdown.control:IsEnabled() then
			T.Fail("%s: that dropdown offers no other choice now.", variantWhere)
		end
		choose(dropdown.control, findInDropdown(dropdown.control, variant.choice, "variant", variantWhere, { }))
	end
	if request.runeSockets then
		offered(controls.displayItemSocketRuneEdit, "rune sockets")
		controls.displayItemSocketRuneEdit:SetText(request.runeSockets, true)
	end
	for n, rune in ipairs(request.runes or { }) do
		local control = controls["displayItemRune" .. n]
		if not control:IsShown() then
			local count = tab.displayItem.itemSocketCount
			T.Fail("%s: '%s' has %d rune socket%s; give one rune per socket ('runeSockets' adds sockets).", where, tab.displayItem.name,
				count, count == 1 and "" or "s")
		end
		choose(control, findInDropdown(control, rune, "rune", s_format("%s runes[%d]", where, n - 1), { labelOf = runeName, all = true }))
	end
	if request.jewelSockets then
		offered(controls.displayItemSocketJewelEdit, "jewel sockets")
		controls.displayItemSocketJewelEdit:SetText(request.jewelSockets, true)
	end
	if request.quality then
		offered(controls.displayItemQualityEdit, "quality")
		controls.displayItemQualityEdit:SetText(request.quality, true)
	end
	if request.catalyst then
		offered(controls.displayItemCatalyst, "catalyst")
		local wanted = plainName(request.catalyst) == "none" and "Catalyst" or request.catalyst
		choose(controls.displayItemCatalyst, findInDropdown(controls.displayItemCatalyst, wanted, "catalyst", where, { all = true }))
	end
	if request.catalystQuality then
		offered(controls.displayItemCatalystQualityEdit, "catalyst quality")
		controls.displayItemCatalystQualityEdit:SetText(request.catalystQuality, true)
	end
end

-- Replace the item open in the editor with a whole new text, as the "Edit..." dialog's Save does
-- (CreateDisplayItemFromRaw, keeping the id). The anoint and runes come from the slots as slotsFrom
-- holds them: the tab, or the plan's stand-in for it. Returns what was copied.
local function replaceInEditor(tab, request, where, slotsFrom)
	local id = tab.displayItem.id
	local item = itemFromText(request.text, where)
	local before = augments(item)
	if request.copyAugments ~= false then
		tab.CopyAnointsAndAugments(slotsFrom, item, main.migrateAugments, false)
	end
	tab:SetDisplayItem(item)
	item.id = id
	return augmentsCopied(before, item)
end

-- Make an edit in the editor: a whole new text, or the editor's controls. Returns what was copied.
local function runEdit(tab, request, where, slotsFrom)
	if request.text then
		return replaceInEditor(tab, request, where, slotsFrom)
	end
	editInEditor(tab, request, where)
end

-- The variant dropdowns of an item, as the editor shows them, with their choices.
describeVariants = function(tab, item)
	return withItemInEditor(tab, item, item.id, function()
		local dropdowns = { }
		for n, dropdown in ipairs(variantDropdowns(tab)) do
			local control = dropdown.control
			local choices = dropdownLabels(control)
			t_insert(dropdowns, { dropdown = n, kind = dropdown.kind, choice = choices[control.selIndex], choices = T.Array(choices) })
		end
		return { id = item.id, name = item.name, dropdowns = T.Array(dropdowns) }
	end)
end

-- Path of Building's unique database or its rare templates, once loaded.
local function itemDatabase(which, prefix)
	local db = which == "rare" and main.rareDB or main.uniqueDB
	if db.loading then
		T.Fail("%sPath of Building is still loading its %s; try again in a moment.", prefix, which == "rare" and "rare templates" or "uniques")
	end
	return db
end

-- An item of a database by the name its list shows (a unique also by its title alone), or fail offering
-- close names.
local function findInDatabase(db, wanted, prefix)
	local names, found = { }, { }
	for name, item in pairs(db.list) do
		t_insert(names, name)
		if plainName(name) == plainName(wanted) or (item.title and plainName(item.title) == plainName(wanted)) then
			t_insert(found, item)
		end
	end
	if #found == 1 then
		return found[1]
	end
	table.sort(names)
	if found[1] then
		local matches = { }
		for _, item in ipairs(found) do
			t_insert(matches, item.name)
		end
		table.sort(matches)
		T.Fail("%sSeveral items are '%s': %s; give the whole name.", prefix, wanted, t_concat(matches, ", "))
	end
	local close = closeNames(names, wanted)
	T.Fail("%sNo item is '%s' in the list.%s", prefix, wanted, close[1] and s_format(" Close names: %s.", t_concat(close, ", "))
		or " items_db_search lists them.")
end

-- Choose a new item's variants in the editor, as the user does once it is open there.
local function chooseVariants(tab, item, variants, where)
	if not variants then
		return item
	end
	return withItemInEditor(tab, item, nil, function()
		editInEditor(tab, { variants = variants }, where)
		return tab.displayItem
	end)
end

-- A new item as a change gives it, before the anoint and runes are copied: its text, or a unique or rare
-- template by name as the database list holds it.
local function newItemText(request, where)
	if request.text then
		return itemFromText(request.text, where)
	end
	local which = request.unique and "unique" or "rare"
	local found = findInDatabase(itemDatabase(which, where .. ": "), request.unique or request.rare, where .. ": ")
	return new("Item"):Item(found.raw)
end

-- The new item a change gives, as planned: what the changes after it are checked against.
local function plannedNewItem(tab, request, where)
	return chooseVariants(tab, newItemText(request, where), request.variants, where)
end

-- Make the new item a change gives as the window does: pasted, or double clicked in the database list
-- (the anoint and runes of the item in the slot copied, quality normalised), then its variants chosen in
-- the editor. Returns the item and what was copied.
local function makeNewItem(tab, request, slotName, where)
	local item = newItemText(request, where or "")
	local copied = prepareNewItem(tab, item, slotName, request.copyAugments)
	return chooseVariants(tab, item, request.variants, where or ""), copied
end

-- How many of a change's ways to give a new item it uses.
local function newItemSources(request)
	return (request.text and 1 or 0) + (request.unique and 1 or 0) + (request.rare and 1 or 0)
end

-- What an edit changes with the editor's controls, in the order editInEditor makes the changes.
local EDIT_CONTROLS = { "variants", "runeSockets", "runes", "jewelSockets", "quality", "catalyst", "catalystQuality" }
local EDIT_FIELDS = { item = true, text = true, copyAugments = true }
for _, key in ipairs(EDIT_CONTROLS) do
	EDIT_FIELDS[key] = true
end

-- How items_set changes the Items tab. plan checks a request against the plan and changes the plan;
-- apply makes the change with the window's own paths and returns whether anything changed and what
-- the result says about it.
local ITEM_ACTIONS = {
	add = {
		fields = { text = true, unique = true, rare = true, variants = true, copyAugments = true },
		plan = function(tab, plan, step, where)
			if newItemSources(step.request) ~= 1 then
				T.Fail("%s: give the new item, one of its text ('text'), a unique ('unique') or a rare template ('rare') by name.", where)
			end
			local id = nextItemId(plan)
			plan.items[id] = plannedNewItem(tab, step.request, where)
			t_insert(plan.order, id)
		end,
		apply = function(tab, step)
			local item, copied = makeNewItem(tab, step.request, nil)
			-- As "Add to build" without equipping it
			tab:AddItem(item, true)
			itemsChanged(tab)
			return true, { action = "add", id = item.id, name = item.name, copied = copied }
		end,
	},
	equip = {
		fields = { text = true, unique = true, rare = true, variants = true, item = true, slot = true, copyAugments = true },
		plan = function(tab, plan, step, where)
			local request = step.request
			if newItemSources(request) + (request.item ~= nil and 1 or 0) ~= 1 then
				T.Fail("%s: give the item to equip, one of a build item ('item'), a new one's text ('text'), a unique ('unique') "
					.. "or a rare template ('rare') by name.", where)
			elseif request.item ~= nil and (request.copyAugments ~= nil or request.variants ~= nil) then
				T.Fail("%s: 'copyAugments' and 'variants' are for a new item; edit a build item with an 'edit' change.", where)
			end
			local item, id
			if request.item == nil then
				item = plannedNewItem(tab, request, where)
				id = nextItemId(plan)
				plan.items[id] = item
				t_insert(plan.order, id)
				step.new = true
			else
				-- An item an earlier change adds has its id only once it is added
				item, id = findItem(plan.items, plan.order, request.item, where .. ": ")
			end
			step.item, step.id = item, id
			step.slot = planSlot(tab, plan, item, request.slot, where)
			plan.set[step.slot.slotName].selItemId = id
			plan.itemsChangedBy = plan.itemsChangedBy or "an earlier change in this call changes them"
		end,
		apply = function(tab, step)
			local slot = step.slot
			local item = tab.items[step.id]
			local report = { action = "equip", slot = slot.slotName }
			local replaced = tab.items[slot.selItemId]
			if step.new then
				item, report.copied = makeNewItem(tab, step.request, step.request.slot and slot.slotName)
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
			plan.itemsChangedBy = plan.itemsChangedBy or "an earlier change in this call changes them"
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
			local _, id = findItem(plan.items, plan.order, step.request.item, where .. ": ")
			step.id = id
			plan.items[id] = nil
			t_remove(plan.order, isValueInArray(plan.order, id))
			for _, slotState in pairs(plan.set) do
				if slotState.selItemId == id then
					slotState.selItemId = 0
				end
			end
			plan.itemsChangedBy = plan.itemsChangedBy or "an earlier change in this call changes them"
		end,
		apply = function(tab, step)
			local item = tab.items[step.id]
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
	edit = {
		fields = EDIT_FIELDS,
		required = { "item" },
		plan = function(tab, plan, step, where)
			local request = step.request
			for _, key in ipairs(EDIT_CONTROLS) do
				if request.text and request[key] ~= nil then
					T.Fail("%s: a whole new text replaces the item; give '%s' in another change.", where, key)
				end
			end
			if not request.text then
				if request.copyAugments ~= nil then
					T.Fail("%s: 'copyAugments' is for a whole new text.", where)
				end
				local asked = false
				for _, key in ipairs(EDIT_CONTROLS) do
					asked = asked or request[key] ~= nil
				end
				if not asked then
					T.Fail("%s: give what to change (%s) or a whole new text ('text').", where, t_concat(EDIT_CONTROLS, ", "))
				end
			end
			local item, id = findItem(plan.items, plan.order, request.item, where .. ": ")
			-- The window's Save would then keep the user's copy as it is, undoing this edit
			if tab.displayItem and tab.displayItem.id == id then
				T.Fail("%s: the user has '%s' open in the editor; ask them to save or cancel it there first.", where, item.name)
			end
			step.id = id
			-- Checked in the editor itself, on a copy that is put away afterwards; later changes see the edited item
			local edited = withItemInEditor(tab, item, id, function()
				runEdit(tab, request, where, plan.tab)
				return tab.displayItem
			end)
			plan.items[id] = edited
			plan.itemsChangedBy = plan.itemsChangedBy or "an earlier change in this call changes them"
			-- Path of Building takes the item out of the slots it no longer fits once saved
			step.leaves = { }
			for _, slot in ipairs(tab.orderedSlots) do
				if plan.set[slot.slotName].selItemId == id and not fits(plan, edited, slot) then
					plan.set[slot.slotName].selItemId = 0
					t_insert(step.leaves, slot)
				end
			end
		end,
		apply = function(tab, step)
			local item = tab.items[step.id]
			local report = { action = "edit", id = item.id }
			local changed = withItemInEditor(tab, item, item.id, function()
				-- Compared with the item as the editor opened it: reading an item's text back can reorder its lines
				local opened = tab.displayItem:BuildRaw()
				report.copied = runEdit(tab, step.request, "", tab)
				if tab.displayItem:BuildRaw() == opened then
					return false
				end
				-- As the editor's Save: the item changes in every item set that uses it
				tab:AddDisplayItem()
				return true
			end)
			item = tab.items[step.id]
			report.name = item.name
			report.usedIn = whereUsed(tab.build, item)
			local left = { }
			for _, slot in ipairs(step.leaves) do
				if slot.selItemId ~= item.id then
					t_insert(left, slot.slotName)
				end
			end
			if left[1] then
				report.note = s_format("Path of Building took it out of %s: it no longer fits there.", t_concat(left, " and "))
			end
			return changed, report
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
			elseif plan.itemsChangedBy then
				T.Fail("%s: whether the window shows the character's rune slots depends on the items, and %s; choose the rune "
					.. "in a second call.", where, plan.itemsChangedBy)
			end
			step.index = findInDropdown(step.control, step.request.rune, "rune", where, { labelOf = runeName, owner = step.slotName })
		end,
		apply = function(tab, step)
			local report = { action = "character_rune", slot = step.slotName, rune = step.control.list[step.index].name }
			-- As choosing it in the dropdown
			return choose(step.control, step.index), report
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
		local id = plan.set[slot.slotName].selItemId
		if id ~= 0 and slot.selItemId ~= id then
			t_insert(notes, s_format("Path of Building took '%s' out of %s: it no longer fits there.", plan.items[id].name, slot.slotName))
		end
	end
	return notes[1] and T.Array(notes) or nil
end

-- The item set a client names, by id or title (or the active one, where that is the default). Fails
-- saying which to give.
local function findItemSet(tab, ref, verb, activeByDefault)
	if ref == nil then
		if activeByDefault then
			return tab.activeItemSetId
		end
		T.Fail("Say which item set to %s ('set.target': its id or title).", verb)
	end
	return T.FindSetId(tab.itemSetOrderList, function(id)
		return setTitle(tab.itemSets[id])
	end, ref, "item set", "set: ")
end

-- What each set action takes besides 'action'.
local SET_ACTION_FIELDS = {
	new = { name = true },
	copy = { target = true, name = true },
	rename = { target = true, name = true },
	delete = { target = true },
	switch = { target = true },
}

-- Check an item set request before anything changes. Returns its plan: the set it leaves active (false
-- for a new, empty one), whether that is another set than the active one, and run(), which acts as the
-- set selector and the Manage dialog do (ItemSetService) and returns what was done, or nil when nothing
-- changed.
local function planItemSetAction(tab, request)
	local service = new("ItemSetService"):ItemSetService(tab)
	local action = request.action
	for key in pairs(request) do
		if key ~= "action" and not SET_ACTION_FIELDS[action][key] then
			T.Fail("set (%s): '%s' is not used by this action.", action, key)
		end
	end
	local function title(id)
		return setTitle(tab.itemSets[id])
	end
	if action == "new" then
		local name = T.CheckSetTitle(request.name)
		return { set = false, changesActive = true, run = function()
			service:NewItemSet(name)
			return s_format("Created item set '%s' (id %d); it is now the active set.", name, tab.activeItemSetId)
		end }
	elseif action == "copy" then
		local id = findItemSet(tab, request.target, "copy", true)
		local source = title(id)
		local name = T.CopyTitle(source, request.name)
		return { set = tab.itemSets[id], changesActive = true, run = function()
			service:CopyItemSet(id, name)
			return s_format("Copied item set '%s' to '%s' (id %d); the copy is now the active set.", source, name, tab.activeItemSetId)
		end }
	elseif action == "rename" then
		local id = findItemSet(tab, request.target, "rename", true)
		local old = title(id)
		local name = T.CheckSetTitle(request.name)
		return { set = tab.activeItemSet, changesActive = false, run = function()
			-- An untitled set already shows as "Default"
			if title(id) == name then
				return nil
			end
			service:RenameItemSet(id, name)
			return s_format("Renamed item set '%s' to '%s'.", old, name)
		end }
	elseif action == "delete" then
		local id = findItemSet(tab, request.target, "delete")
		local deleted = title(id)
		if #tab.itemSetOrderList == 1 then
			T.Fail("set: '%s' is the last item set and a build always keeps one; create or copy another set first.", deleted)
		end
		local orderIndex, nextActive = T.AfterDelete(tab.itemSetOrderList, id, tab.activeItemSetId)
		return { set = tab.itemSets[nextActive], changesActive = nextActive ~= tab.activeItemSetId, run = function()
			service:DeleteItemSet(id, orderIndex)
			return s_format("Deleted item set '%s'; '%s' is the active set.", deleted, title(tab.activeItemSetId))
		end }
	elseif action == "switch" then
		local id = findItemSet(tab, request.target, "switch to")
		return { set = tab.itemSets[id], changesActive = id ~= tab.activeItemSetId, run = function()
			if id == tab.activeItemSetId then
				return nil
			end
			-- As choosing it in the set selector
			tab.controls.setSelect.selFunc(isValueInArray(tab.itemSetOrderList, id))
			return s_format("'%s' is now the active item set.", title(id))
		end }
	end
end

local SET_INPUT = {
	type = "object",
	description = "An item set action, run first, so the other changes apply to the set it leaves active.",
	properties = {
		action = { type = "string", enum = { "switch", "new", "copy", "rename", "delete" }, description = "What to do." },
		target = { type = { "integer", "string" }, description = "The set, by id or title (items_get lists them); copy and rename default to the active set." },
		name = { type = "string", description = "The title for a new, copied or renamed set; a copy without one is titled as the source with ' (Copy)'." },
	},
	required = { "action" },
	additionalProperties = false,
}

local CHANGE_PROPERTIES = {
	action = { type = "string", enum = { "add", "equip", "unequip", "delete", "edit", "activate", "character_rune" }, description = "What to do." },
	text = { type = "string", maxLength = ITEM_TEXT_LONGEST, description = "add, equip: a new item's text, as copying it in the game (Ctrl+C) or in "
		.. "Path of Building gives it. edit: the item's whole new text, which replaces it and keeps its id (no other edit field with it)." },
	item = { type = { "integer", "string" }, description = "equip, delete, edit: a build item, by id (as items_get lists them) or name." },
	unique = { type = "string", maxLength = 200, description = "add, equip: a unique from Path of Building's database, by the name its list shows "
		.. "(or its title), as a double click in the list takes it; items_db_search finds them." },
	rare = { type = "string", maxLength = 200, description = "add, equip: a rare template from Path of Building's list, by name." },
	variants = VARIANTS_INPUT,
	runeSockets = { type = "integer", minimum = 0, maximum = 6, description = "edit: how many rune sockets, as the editor's 'S' box." },
	runes = { type = "array", maxItems = 6, items = { type = "string", maxLength = 100 }, description = "edit: the rune, soul core or "
		.. "other augment in each socket from the first, by name as the socket's dropdown offers it for the item, or 'None'." },
	jewelSockets = { type = "integer", minimum = 0, maximum = 6, description = "edit: how many jewel sockets, as the editor's 'J' box." },
	quality = { type = "integer", minimum = 0, maximum = 99, description = "edit: the item's quality." },
	catalyst = { type = "string", maxLength = 50, description = "edit: the catalyst, as its dropdown shows it ('Flesh (Life)'), or 'None'." },
	catalystQuality = { type = "integer", minimum = 0, maximum = 99, description = "edit: the catalyst's quality." },
	slot = { type = "string", maxLength = 100, description = "equip (optional: the first empty slot that takes the item, outside the passive tree), "
		.. "unequip, activate: the slot, by the window's name ('Ring 3', 'Weapon 1 Swap', 'Flask 1', 'Helmet Jewel Socket 1', 'Jewel 26725'); "
		.. "the passive tree's sockets also by their label ('Socket #2'). character_rune: the character's rune slot ('Helmet Rune #1')." },
	active = { type = "boolean", description = "activate: turn the flask or charm on (true) or off, as its check box." },
	rune = { type = "string", maxLength = 100, description = "character_rune: the rune, by name as the slot's list offers it, or 'None'." },
	copyAugments = { type = "boolean", description = "add, equip, edit with text: false keeps the text's own anoint and runes. Left out (or "
		.. "true), as pasting does: the anoint of the item in the slot is copied, and its runes when the user's option to migrate augments "
		.. "is on; from the slot given, else the one Path of Building picks by the item's type, as Ctrl+V does." },
}

-- Measured on 3 real builds, 30 changes (29 of them equipping a copy of an equipped item's text into its
-- slot, one adding an advanced copy from the game): the result is 13.0 to 16.8 KB, 4.1 to 4.3 KB of it
-- the 30 changes' lines, so the default size limit holds.
T.Tool {
	name = "items_set",
	title = "Change items, item sets and weapon sets",
	description = "Item sets: 'set' switches the active set, creates one, copies one with its items (both make the new set "
		.. "active), renames or deletes one (never the last), as the set selector and the Manage dialog do; name a set by id or "
		.. "title, and give the id when two share a title. Titles are not blank and at most " .. T.SET_TITLE_LIMIT .. " bytes; "
		.. "as in the window, the build's loadouts list follows the sets. 'weaponSet' shows Weapon Set I, II or III, as its buttons "
		.. "do (III only when the build has 'Gain an additional Weapon Set', as the window shows its button); Path of Building "
		.. "calculates with the main skill's weapon set, so the stats follow the switch when the main skill is in that set too, and the side bar stats that moved say so. The set action runs first, then "
		.. "the weapon set, then the changes, in the set left active; all are checked together before anything changes. "
		.. "Changes the open build's items in that item set with the Items tab's own paths, one change after "
		.. "another ('changes', at most 30): 'add' a new item from its text (as pasting it does, without equipping it); 'equip' a "
		.. "build item (by id or name), a new item's text, or a unique or rare template from Path of Building's lists (by name, "
		.. "as a double click there takes it, with its variants) into a slot, or into the first empty slot that takes it outside the "
		.. "passive tree (as 'Add to build'); 'unequip' a slot; 'delete' a build item, as the item list's Delete (it leaves every "
		.. "item set and passive tree; the window takes back the sockets a jewel was in in the other passive trees, and 'note' "
		.. "says so; 'wasIn' says where it was used); 'activate' turns a flask or charm on or off; 'character_rune' chooses the rune in "
		.. "one of the character's rune slots, among those its list offers, when the window shows them; 'edit' changes a build "
		.. "item with the editor's own controls and saves it as its Save does (the item changes in every item set that uses it; "
		.. "'usedIn' names them): variants by the dropdowns items_get's 'variants' lists, rune and jewel socket counts, the "
		.. "runes in its sockets (only those the editor offers for the item), quality, catalyst and its quality, each only "
		.. "where the editor shows it; or a whole new text, as the Edit dialog's Save, keeping the item's id and slots. The "
		.. "item the user has open in the editor is put back afterwards. A new item's text goes through what pasting it does: an unknown "
		.. "base is refused, quality is normalised, and the anoint and runes of the item in the slot are copied ('copyAugments'; "
		.. "the result's 'copied' says what). Only slots the window shows and lets the item into are used: a slot it hides (Ring 3 "
		.. "without the extra ring slot, a jewel socket whose passive or item is not there, the other weapon set) or that does "
		.. "not take the item is refused, naming the slots it goes in. Ring 3 and the character's rune slots show only as the "
		.. "calculation finds them, so a call that equips, unequips, edits or deletes items before them, changes the active "
		.. "set or switches the weapon set refuses them: use a second call. The item a slot held stays in the build ('replaced'); the "
		.. "window lets one item be in several slots ('alsoIn'). Requirements the build does not meet are allowed and listed "
		.. "('unmetRequirements'). Every change is checked first: one wrong change refuses the whole call before anything "
		.. "changes. Each change can be undone with Ctrl+Z in the window. 'notes' says what Path of Building did on its own "
		.. "(an item taken out of a slot it no longer fits). The result is the Items tab as items_get reads it, with the side "
		.. "bar stats that moved.",
	destructive = true,
	modifies = true,
	usesDialog = true,
	input = {
		set = SET_INPUT,
		weaponSet = { type = "integer", minimum = 1, maximum = 3, description = "The weapon set the window shows, as the Weapon Set I, II and III buttons; "
			.. "switched after the set action, before the changes." },
		changes = { type = "array", minItems = 1, maxItems = 30, items = { type = "object", properties = CHANGE_PROPERTIES, required = { "action" }, additionalProperties = false },
			description = "Changes to make in the set left active, one after another." },
	},
	run = function(args, ctx)
		local build = T.Build()
		build:ProcessBuildFlag()
		local tab = build.itemsTab
		tab:UpdateSockets()
		if not args.set and not args.weaponSet and not args.changes then
			T.Fail("Give the changes to make ('set', 'weaponSet' or 'changes'); items_get lists the item sets, the slots and the items.")
		end
		-- Everything is checked before anything changes: the set action, then each change against the set it
		-- leaves active and the changes before it.
		local setPlan = args.set and planItemSetAction(tab, args.set)
		local itemSet = tab.activeItemSet
		if setPlan then
			itemSet = setPlan.set
		end
		local setsWeaponSet = itemSet and itemSet.weaponSet or 1
		local weaponSet = args.weaponSet or setsWeaponSet
		-- The window shows the Weapon Set III button only then (ItemsTab:GetWeaponSetCount)
		if weaponSet == 3 and setsWeaponSet ~= 3 and tab:GetWeaponSetCount() < 3 then
			T.Fail("The build has no Weapon Set III: Path of Building shows it only with 'Gain an additional Weapon Set'.")
		end
		local changedBy = setPlan and setPlan.changesActive and "the set action changes the active set"
			or weaponSet ~= setsWeaponSet and "the call switches the weapon set" or nil
		local plan = newPlan(tab, itemSet, weaponSet, changedBy)
		local steps = { }
		for n, request in ipairs(args.changes or { }) do
			local where = s_format("changes[%d] (%s)", n - 1, request.action)
			checkFields(request, where)
			local step = { request = request, action = ITEM_ACTIONS[request.action] }
			step.action.plan(tab, plan, step, where)
			t_insert(steps, step)
		end
		local setChange = setPlan and setPlan.run()
		if setChange then
			ctx:Changed()
		end
		if args.weaponSet and shownWeaponSet(tab) ~= args.weaponSet then
			-- As clicking the Weapon Set I, II or III button
			tab.controls["weaponSwap" .. args.weaponSet].onClick()
			ctx:Changed()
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
		result.setChange = setChange or nil
		result.changes = reports[1] and T.Array(reports) or nil
		result.notes = windowNotes(tab, plan)
		return result
	end,
}

-- items_db_search: the Items tab's unique and rare template lists.

-- The results come in pages of this many (at most DB_PAGE_MAX). Measured: a page of 100 uniques is
-- about 12 KB; with Megalomaniac's text 76 KB (0.26.0, when its text was 62.5 KB), with its variant dropdowns 49 KB (a page of 25), so the
-- size limit items_get has holds here too.
local DB_PAGE = 25
local DB_PAGE_MAX = 100

-- How long a stat sort may run before the call gives up. Measured on 3 real builds, sorting all 433
-- uniques by Full DPS takes 1.5 to 2.4 s of calculation, one slot's (39 rings by Life, 71 body armours
-- by Full DPS) 0.1 to 0.6 s; the window's frames add to that.
local DB_SORT_TIMEOUT = 120

-- The list's filters as items_db_search takes them: the argument and the dropdown (the rare template
-- list has only some of them).
local DB_FILTERS = {
	{ field = "slot", control = "slot" },
	{ field = "type", control = "type" },
	{ field = "league", control = "league" },
	{ field = "requirement", control = "requirement" },
	{ field = "source", control = "obtainable" },
	{ field = "searchMode", control = "searchMode" },
}

-- The stat sort running, by its deferred call's resolve: one at a time.
local runningSort

-- A list of the tool's own over a database, with its filters set as the window's are: the Items tab's
-- lists keep the filters the user left.
local function databaseList(build, args)
	local rare = args.database == "rare"
	local db = itemDatabase(rare and "rare" or "unique", "")
	local list = new("ItemDBControl"):ItemDBControl(nil, { 0, 0, 0, 0 }, build.itemsTab, db, rare and "RARE" or "UNIQUE")
	-- As the list's first draw does
	list:LoadLeaguesAndTypes()
	for _, filter in ipairs(DB_FILTERS) do
		local value = args[filter.field]
		local dropdown = list.controls[filter.control]
		if value ~= nil then
			if not dropdown then
				T.Fail("'%s': the rare template list has no such filter; it has slot, type and the search.", filter.field)
			end
			choose(dropdown, findInDropdown(dropdown, value, filter.field, filter.field, { all = true, owner = "the list" }))
		end
	end
	if args.search then
		list.controls.search:SetText(args.search, true)
	end
	if args.sort then
		if rare then
			T.Fail("sort: only the unique list sorts by a stat.")
		end
		local dropdown = list.controls.sort
		local wanted = plainName(args.sort):match("^sort by ") and args.sort or "Sort by " .. args.sort
		choose(dropdown, findInDropdown(dropdown, wanted, "sort", "sort", { all = true, owner = "the list" }))
	end
	return list, db
end

-- The list's items as items_db_search reports them, with the sort's values (values[item]) when it sorts
-- by a stat, one item's text (textItem) and one item's variant dropdowns (variantsItem) when asked.
local function databaseResult(build, list, args, values, textItem, variantsItem)
	local entries = { }
	for _, item in ipairs(list.list) do
		local value = values and values[item]
		t_insert(entries, {
			name = item.name,
			base = item.baseName,
			type = item.type,
			league = item.league,
			source = item.source,
			levelReq = positive(item.requirements and item.requirements.level),
			variants = item.variantList and #item.variantList > 1 and #item.variantList or nil,
			-- An item that fits no slot is measured as -inf
			value = value and value > -math.huge and value or nil,
		})
	end
	local page, paging = T.Page(entries, args, DB_PAGE, DB_PAGE_MAX)
	local result = {
		database = args.database == "rare" and "rare" or "unique",
		sort = list.sortDetail and list.sortDetail.label or nil,
		items = page,
		page = paging,
	}
	if textItem then
		result.text = { name = textItem.name, text = textItem.raw }
	end
	if variantsItem then
		-- As a double click opens it in the editor
		result.variants = describeVariants(build.itemsTab, new("Item"):Item(variantsItem.raw))
		result.variants.id = nil
	end
	return result
end

T.Tool {
	name = "items_db_search",
	title = "Search the unique and rare template lists",
	description = "Searches Path of Building's unique database ('database' left out, or 'unique') or its rare templates ('rare') "
		.. "with the Items tab's list filters, each by the label its dropdown shows: slot, type, and for uniques league, "
		.. "requirement and source; 'search' with 'searchMode' (Anywhere, Names, Modifiers), as the search box. The tab's own "
		.. "lists keep the filters the user left. 'sort' (uniques only) is one of the list's 'Sort by' choices, Name or a stat "
		.. "such as Full DPS or Life: as the list does, each item is calculated in every slot it fits (a flask or charm "
		.. "turned on), a few per frame so the window keeps responding, and the answer comes when all are done: about 2 seconds "
		.. "of calculation for all the uniques, under one for a slot's, longer in the window. One stat sort runs at a time; if "
		.. "the build changes meanwhile (or another build opens), the sort stops and says to run it again. The result: name, "
		.. "base, type, league, source, level requirement, how many variants, and the value the list sorts by (damage taken "
		.. "is negated there, so that less sorts first), in pages of 25; 'text' adds one item's text, 'variants' one item's "
		.. "variant dropdowns. Add or equip "
		.. "one with items_set ('unique' or 'rare', with its 'variants'). Refused while Path of Building is still loading the lists.",
	readOnly = true,
	idempotent = true,
	maxBytes = T.DEFAULT_MAX_BYTES + ITEM_TEXT_LONGEST,
	input = {
		database = { type = "string", enum = { "unique", "rare" }, description = "Which list: the uniques (default) or the rare templates." },
		slot = { type = "string", maxLength = 50, description = "The slot filter, as its dropdown shows it ('Ring', 'Weapon 1')." },
		type = { type = "string", maxLength = 50, description = "The type filter ('Jewellery', 'Two Handed Melee', 'Bow')." },
		league = { type = "string", maxLength = 100, description = "Uniques: the league filter ('No league')." },
		requirement = { type = "string", maxLength = 50, description = "Uniques: the requirement filter ('Current level', 'Current useable')." },
		source = { type = "string", maxLength = 50, description = "Uniques: the source filter ('Obtainable', the default; 'Any source', 'Boss Item')." },
		search = { type = "string", maxLength = 100, description = "The search box's text." },
		searchMode = { type = "string", maxLength = 20, description = "Where the search looks: Anywhere (default), Names or Modifiers." },
		sort = { type = "string", maxLength = 60, description = "Uniques: 'Sort by' Name (default) or a stat, as the list's sort dropdown ('Full DPS', 'Life')." },
		text = { type = "string", maxLength = 200, description = "An item of the list, by name: also give its text." },
		variants = { type = "string", maxLength = 200, description = "An item of the list, by name: also give its variant dropdowns as the "
			.. "editor shows them once it is double clicked (position, kind, the choice made and the choices), for items_set's 'variants'." },
		limit = T.PageArgs(DB_PAGE, DB_PAGE_MAX).limit,
		offset = T.PageArgs(DB_PAGE, DB_PAGE_MAX).offset,
	},
	run = function(args)
		local build = T.Build()
		build:ProcessBuildFlag()
		local list, db = databaseList(build, args)
		local textItem = args.text and findInDatabase(db, args.text, "text: ")
		local variantsItem = args.variants and findInDatabase(db, args.variants, "variants: ")
		local builder = coroutine.create(list.ListBuilder)
		if not (list.sortDetail and list.sortDetail.stat) then
			-- Without a stat, the list is built at once
			local resumed, err = coroutine.resume(builder, list)
			if not resumed then
				error(err, 0)
			end
			return databaseResult(build, list, args, nil, textItem, variantsItem)
		end
		if runningSort and not T.Answered(runningSort) then
			T.Fail("A stat sort is still running; wait for its answer, then try again.")
		end
		local itemsTab = build.itemsTab
		return T.Defer(function(resolve)
			runningSort = resolve
			local revision = build.outputRevision
			-- The sort writes its values on the database's items, which the Items tab's lists share: they
			-- hold the sort's values during its turns only.
			local values, theirs = { }, { }
			local NONE = { }
			return function()
				-- Another build opened (the build object is reused), or a change waiting for the next
				-- frame's calculation: the numbers would not hold.
				if main.mode ~= "BUILD" or build.itemsTab ~= itemsTab or build.buildFlag or build.outputRevision ~= revision then
					T.Fail("The build changed while the sort ran; run it again.")
				end
				for _, item in pairs(db.list) do
					local value = item.measuredPower
					theirs[item] = value == nil and NONE or value
					item.measuredPower = values[item]
				end
				local resumed, err = coroutine.resume(builder, list)
				for _, item in pairs(db.list) do
					values[item] = item.measuredPower
					local value = theirs[item]
					item.measuredPower = value ~= NONE and value or nil
				end
				if not resumed then
					error(err, 0)
				end
				if coroutine.status(builder) ~= "dead" then
					return
				end
				T.Settle(resolve, function()
					return databaseResult(build, list, args, values, textItem, variantsItem)
				end)
			end
		end, DB_SORT_TIMEOUT)
	end,
}

-- An item's tooltip as ItemsTab:AddItemTooltip writes it for the window, with each comparison it makes.
-- Measured on 3 real builds, every item's tooltip and its text's: 0.01 s on average, at most 0.09 s (a
-- jewel compared in 6 sockets) and 2.9 KB, so it is answered at once and within the size limit.
itemTooltip = function(build, request)
	local tab = build.itemsTab
	if newItemSources(request) + (request.item ~= nil and 1 or 0) ~= 1 then
		T.Fail("tooltip: give one of a build item ('item'), a new item's text ('text'), a unique ('unique') or a rare template ('rare').")
	elseif request.item ~= nil and (request.variants or request.copyAugments ~= nil) then
		T.Fail("tooltip: 'variants' and 'copyAugments' are for a new item.")
	end
	local slot = request.slot and findSlot(tab, request.slot, "tooltip")
	if slot and not slot:IsShown() then
		T.Fail("tooltip: the window hides %s; compare with a slot it shows.", slot.slotName)
	end
	local item
	if request.item ~= nil then
		item = findItem(tab.items, tab.itemOrderList, request.item, "tooltip: ")
	else
		-- As pasting it or double clicking it in a list makes it, without adding it to the build
		item = makeNewItem(tab, request, slot and slot.slotName, "tooltip")
	end
	-- As hovering it over a slot, which offers only the items that go in it
	if slot and not tab:IsItemValidForSlot(item, slot.slotName) then
		local fitting = { }
		for _, other in ipairs(tab.orderedSlots) do
			if other:IsShown() and tab:IsItemValidForSlot(item, other.slotName) then
				t_insert(fitting, other.slotName)
			end
		end
		T.Fail("tooltip: '%s' does not go in %s. %s", item.name, slot.slotName,
			fitting[1] and s_format("It goes in: %s.", t_concat(fitting, ", ")) or "No slot the window shows takes it.")
	end
	local comparisons = { }
	local showing, slotOnly = tab.showStatDifferences, main.slotOnlyTooltips
	local addStatCompares = build.AddStatComparesToTooltip
	-- The stat differences on, and with a slot, only it compared; each comparison noted with how many
	-- stats it changes, since only those that change get lines
	tab.showStatDifferences, main.slotOnlyTooltips = true, slot ~= nil
	build.AddStatComparesToTooltip = function(self, tooltip, baseOutput, compareOutput, header, ...)
		local count = addStatCompares(self, tooltip, baseOutput, compareOutput, header, ...)
		t_insert(comparisons, { header = (StripEscapes(header):gsub("^%s+", "")), changes = count })
		return count
	end
	local done, lines = pcall(T.TooltipLines, function(tooltip)
		tab:AddItemTooltip(tooltip, item, slot)
	end)
	build.AddStatComparesToTooltip = addStatCompares
	tab.showStatDifferences, main.slotOnlyTooltips = showing, slotOnly
	if not done then
		error(lines, 0)
	end
	if not showing then
		-- The tip for stat differences that are on would tell the user the opposite of their window
		for index = #lines, 1, -1 do
			if lines[index]:match("^Tip: Press Ctrl%+D") then
				t_remove(lines, index)
			end
		end
	end
	-- The slot each comparison is for, by the label its header names, and the item it replaces
	for _, comparison in ipairs(comparisons) do
		local label, rest = comparison.header:match("^Equipping this item in (.-) will give you:(.*)$")
		if not label then
			label = comparison.header:match("^Removing this item from (.-) will give you:")
		end
		for _, other in ipairs(tab.orderedSlots) do
			if label and other.label == label and other:IsShown() and tab:IsItemValidForSlot(item, other.slotName) then
				comparison.slot = other.slotName
				break
			end
		end
		comparison.replacing = rest and rest:match("%(replacing (.-)%)") or nil
	end
	return { name = item.name, lines = lines, comparisons = T.Array(comparisons), statDifferencesOff = not showing or nil }
end

-- simulate's arguments for the Items tab, as items_set takes them.
T.SIMULATE_ITEMS_INPUT = {
	equip = {
		type = "object",
		description = "One item to equip, as an items_set 'equip' change takes it: one of a build item, a new item's text, a "
			.. "unique or a rare template; in 'slot', or the first empty slot that takes it outside the passive tree.",
		properties = {
			item = CHANGE_PROPERTIES.item,
			text = { type = "string", maxLength = ITEM_TEXT_LONGEST, description = "A new item's text, as copying it in the game (Ctrl+C) or in Path of Building gives it." },
			unique = CHANGE_PROPERTIES.unique,
			rare = CHANGE_PROPERTIES.rare,
			variants = VARIANTS_INPUT,
			copyAugments = { type = "boolean", description = "A new item: false keeps its own anoint and runes; left out, they are copied as pasting does." },
			slot = { type = "string", maxLength = 100, description = "The slot, by the window's name ('Ring 2', 'Flask 1', 'Helmet Jewel Socket 1'), "
				.. "or a passive tree socket by its label ('Socket #2'); left out, the first empty slot that takes the item." },
		},
		additionalProperties = false,
	},
	unequip = { type = "string", maxLength = 100, description = "A slot whose item to take out, by the window's name." },
	characterRune = {
		type = "object",
		description = "One of the character's rune slots and the rune to choose there, as items_set's 'character_rune' change.",
		properties = {
			slot = { type = "string", maxLength = 100, description = "The character's rune slot ('Helmet Rune #1')." },
			rune = CHANGE_PROPERTIES.rune,
		},
		required = { "slot", "rune" },
		additionalProperties = false,
	},
	toggle = { type = "array", maxItems = 10, items = { type = "string", maxLength = 100 }, description = "Flask and charm slots "
		.. "('Flask 1', 'Charm 2') to turn on if off, or off if on, as their check boxes; the item given in 'equip' when it goes in that slot." },
}

-- The slot changes simulate works out, by the argument that asks for one: each checks its request against the plan as
-- items_set does, puts what the calculator is given in sim.override and what the result says in sim.simulated and
-- sim.notes, and returns the slot changed and the new item in it.
local SIMULATED_CHANGES = { }

function SIMULATED_CHANGES.equip(tab, plan, request, sim)
	local step = { request = request }
	ITEM_ACTIONS.equip.plan(tab, plan, step, "equip")
	local slot, item = step.slot, step.item
	local report = { slot = slot.slotName }
	if step.new then
		-- As items_set makes it, with the anoint and runes of the item in the slot
		item, report.copied = makeNewItem(tab, request, request.slot and slot.slotName, "equip")
	else
		report.id = step.id
	end
	report.name = item.name
	local replaced = tab.items[slot.selItemId]
	if replaced == item then
		t_insert(sim.notes, s_format("'%s' is already in %s, so equipping it changes nothing.", item.name, slot.slotName))
	end
	report.replaced = replaced ~= item and itemSummary(replaced) or nil
	sim.override.repSlotName, sim.override.repItem = slot.slotName, item
	sim.simulated.equip = report
	return slot, item
end

function SIMULATED_CHANGES.unequip(tab, plan, request, sim)
	local slot = shownSlot(tab, plan, request, "unequip")
	local item = tab.items[slot.selItemId]
	if not item then
		T.Fail("unequip: there is no item in %s.", slot.slotName)
	end
	plan.set[slot.slotName].selItemId = 0
	-- The calculator takes the slot's item out when it is given no item for the slot
	sim.override.repSlotName = slot.slotName
	sim.simulated.unequip = { slot = slot.slotName, id = item.id, name = item.name }
	return slot
end

-- A character rune is in no item slot, so it returns none.
function SIMULATED_CHANGES.characterRune(tab, plan, request, sim)
	local step = { request = request }
	ITEM_ACTIONS.character_rune.plan(tab, plan, step, "characterRune")
	local rune = step.control.list[step.index]
	local current = step.control:GetSelValue()
	if rune == current then
		t_insert(sim.notes, s_format("%s already has %s, so choosing it changes nothing.", step.slotName, rune.name))
	end
	sim.override.repSlotName, sim.override.repRune = step.slotName, rune
	sim.simulated.characterRune = { slot = step.slotName, rune = rune.name,
		replaced = current and current ~= rune and current.name ~= "None" and current.name or nil }
end

-- The slots to switch, each with the item in it as planned. Every one is checked as items_set's 'activate' checks it,
-- before any is switched.
local function plannedToggles(tab, plan, refs, changedSlot, newItem)
	local toggled = { }
	for _, ref in ipairs(refs or { }) do
		local step = { request = { slot = ref, active = true } }
		ITEM_ACTIONS.activate.plan(tab, plan, step, "toggle")
		local slot = step.slot
		for _, other in ipairs(toggled) do
			if other.slot == slot then
				T.Fail("toggle: %s is given twice.", slot.slotName)
			end
		end
		t_insert(toggled, { slot = slot, item = slot == changedSlot and newItem or plan.items[plan.set[slot.slotName].selItemId] })
	end
	return toggled
end

-- Call fn with the slots' check boxes switched, as clicks would switch them, and switch them back, also when it fails.
local function withSwitched(toggled, fn)
	local wasActive = { }
	for i, entry in ipairs(toggled) do
		wasActive[i] = entry.slot.active
		entry.slot.active = not entry.slot.active
	end
	local done, result = pcall(fn)
	for i, entry in ipairs(toggled) do
		entry.slot.active = wasActive[i]
	end
	if not done then
		error(result, 0)
	end
	return result
end

-- What the result says about the slots switched, with a note for each charm the belt has no room for.
local function reportToggles(build, plan, toggled, changedSlot, sim)
	sim.simulated.toggle = { }
	-- The belt's room as calculated now: unknown for another belt until that is calculated
	local tab, limit = build.itemsTab, charmLimit(build)
	local notCounted = { }
	if not (changedSlot and changedSlot.slotName == "Belt") then
		notCounted = withSwitched(toggled, function()
			return charmsNotCounted(tab, limit, function(slot)
				return plan.items[plan.set[slot.slotName].selItemId]
			end)
		end)
	end
	for _, entry in ipairs(toggled) do
		local active = not entry.slot.active
		t_insert(sim.simulated.toggle, { slot = entry.slot.slotName, name = entry.item.name, active = active })
		if active and notCounted[entry.slot] then
			t_insert(sim.notes, s_format("The belt has room for %d charm%s, so Path of Building leaves out the one in %s, as the window does.",
				limit or 0, limit == 1 and "" or "s", entry.slot.slotName))
		end
	end
	sim.simulated.toggle = T.Array(sim.simulated.toggle)
end

-- Path of Building calculates with the main skill's weapon set: note a change in another set's slots, or in their jewel sockets.
local function noteOtherWeaponSet(build, changedSlot, notes)
	local weaponSet = changedSlot and (changedSlot.weaponSet or (changedSlot.parentSlot and changedSlot.parentSlot.weaponSet))
	local calcWeaponSet = build.calcsTab.mainEnv and build.calcsTab.mainEnv.weaponSet
	if weaponSet and calcWeaponSet and weaponSet ~= calcWeaponSet then
		t_insert(notes, s_format("Path of Building calculates with weapon set %d, the main skill's, so %s changes nothing there.", calcWeaponSet, changedSlot.slotName))
	end
end

--- simulate's Items tab changes, checked as items_set checks them, without changing the window: one item
--- equipped (request.equip) or taken out of a slot (request.unequip), or one character rune
--- (request.characterRune), and flasks or charms turned on or off (request.toggle). Returns override (for
--- Path of Building's calculator), simulated (what the result says was simulated), notes, and
--- withToggles(fn), which calls fn with the toggled slots' check boxes switched, as clicks would switch
--- them, and switches them back. spec, when given, is the passive tree the jewel sockets are checked
--- against (a copy with other passives allocated), instead of the build's.
function T.SimulateItems(build, request, spec)
	local tab = build.itemsTab
	local plan = newPlan(tab, tab.activeItemSet, shownWeaponSet(tab))
	plan.spec = spec
	local sim = { override = { }, simulated = { }, notes = { } }
	if ((request.equip and 1 or 0) + (request.unequip and 1 or 0) + (request.characterRune and 1 or 0)) > 1 then
		T.Fail("Path of Building's calculator compares one slot at a time: give one of 'equip', 'unequip' or 'characterRune' per call.")
	end
	local kind = request.equip and "equip" or request.unequip and "unequip" or request.characterRune and "characterRune"
	local changedSlot, newItem
	if kind then
		changedSlot, newItem = SIMULATED_CHANGES[kind](tab, plan, request[kind], sim)
	end
	local toggled = plannedToggles(tab, plan, request.toggle, changedSlot, newItem)
	if toggled[1] then
		reportToggles(build, plan, toggled, changedSlot, sim)
	end
	noteOtherWeaponSet(build, changedSlot, sim.notes)
	function sim.withToggles(fn)
		return withSwitched(toggled, fn)
	end
	return sim
end

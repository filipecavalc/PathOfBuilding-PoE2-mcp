-- Path of Building
--
-- Module: MCP Tools - Skills
-- The Skills tab: skill groups and their gems, skill sets, the main skill, and the gem selector's ranking.
--
local T = ...

local t_insert = table.insert
local t_remove = table.remove
local t_sort = table.sort
local t_concat = table.concat
local m_min = math.min
local m_floor = math.floor
local s_format = string.format

-- What the window calls a skill set without a title.
local UNTITLED = "Default"

local function setTitle(set)
	return set.title or UNTITLED
end

-- The skill sets in the order the window lists them.
local function skillSets(tab)
	local sets = { }
	for _, id in ipairs(tab.skillSetOrderList) do
		t_insert(sets, { id = id, title = setTitle(tab.skillSets[id]), active = id == tab.activeSkillSetId })
	end
	return T.Array(sets)
end

-- The gems of a group that PoB uses: those its active skills (and their minions' main skill) are
-- made of, as SkillsTab:AddSocketGroupTooltip finds them.
local function gemsInUse(group)
	local used = { }
	for _, activeSkill in ipairs(group.displaySkillList or { }) do
		for _, effect in ipairs(activeSkill.effectList) do
			if effect.srcInstance then
				used[effect.srcInstance] = true
			end
		end
		local minionSkill = activeSkill.minion and activeSkill.minion.mainSkill
		if minionSkill and minionSkill.effectList[1].srcInstance then
			used[minionSkill.effectList[1].srcInstance] = true
		end
	end
	return used
end

-- The skill a gem grants: the gem's, or the one an item or passive grants without a gem.
local function grantedEffectOf(gem)
	return gem.gemData and gem.gemData.grantedEffect or gem.grantedEffect
end

-- Why the group's tooltip lists a gem among its "Inactive Gems", as SkillsTab:AddSocketGroupTooltip
-- words it, or nil where the tooltip gives no reason.
local function inactiveReason(group, gem)
	local grantedEffect = grantedEffectOf(gem)
	local effect = gem.displayEffect or gem
	if not grantedEffect then
		return "Unsupported"
	elseif not gem.enabled then
		return "Disabled"
	elseif group.enabled and grantedEffect.support then
		if effect.superseded then
			return "Superseded"
		elseif (not effect.isSupporting or not next(effect.isSupporting)) and #group.displaySkillList > 0 then
			return "Cannot apply to any of the active skills"
		end
	end
end

local function describeGem(group, gem, index, used)
	local grantedEffect = grantedEffectOf(gem)
	local described = {
		index = index,
		name = (gem.grantedEffect and gem.grantedEffect.name) or (gem.gemData and gem.gemData.name) or gem.nameSpec,
		level = gem.level,
		quality = gem.quality,
		enabled = gem.enabled and true or false,
		count = gem.count or 1,
		support = grantedEffect and grantedEffect.support and true or nil,
		error = gem.errMsg,
	}
	-- The tooltip of an explode group lists only its sources
	if group.displaySkillList and not group.explodeSources and not used[gem] then
		described.inactive = true
		described.inactiveReason = inactiveReason(group, gem)
	end
	return described
end

-- Where a group Path of Building adds itself comes from: an item, a passive or the default attack.
-- nil for a group the user made.
local function grantedBy(group)
	if not group.source then
		return nil
	elseif group.sourceItem then
		return { kind = "item", name = group.sourceItem.name }
	elseif group.sourceNode then
		return { kind = "passive", name = group.sourceNode.dn }
	elseif group.source == "Default Attack" then
		return { kind = "default attack" }
	end
	return { kind = "other", name = tostring(group.source) }
end

-- The weapon sets a group is used in, of those the build has, as the group's label names them
-- (SkillsTab:GetSocketGroupWeaponSetLabel); a group only in a set the build lacks names that set.
local function groupWeaponSets(tab, group)
	local sets = { }
	for _, limit in ipairs({ tab.build.itemsTab:GetWeaponSetCount(), 3 }) do
		for set = 1, limit do
			if group["set" .. set] ~= false then
				t_insert(sets, set)
			end
		end
		if sets[1] then
			break
		end
	end
	return sets
end

local function describeGroup(build, group, index)
	local used = gemsInUse(group)
	local weaponSets = groupWeaponSets(build.skillsTab, group)
	local gems = { }
	for gemIndex, gem in ipairs(group.gemList) do
		t_insert(gems, describeGem(group, gem, gemIndex, used))
	end
	local isMain = build.mainSocketGroup == index
	return {
		index = index,
		label = group.displayLabel,
		enabled = group.enabled and true or false,
		includeInFullDPS = group.includeInFullDPS and true or false,
		main = isMain or nil,
		-- The main group counts even when disabled; the group list says "Forced Active".
		forcedActive = (isMain and not group.enabled) or nil,
		grantedBy = grantedBy(group),
		weaponSets = T.Array(weaponSets),
		-- The weapon sets of a group from a weapon's slot follow that slot; Spirit skills that
		-- reserve in all sets are in both.
		weaponSetsLocked = build.skillsTab:IsSocketGroupWeaponSetLocked(group) or nil,
		forcedBothWeaponSets = group.forcedBoth or nil,
		gems = T.Array(gems),
	}
end

-- The limits Path of Building only warns about (in the side bar), as its calculation found them:
-- more than 5 supports in a group, more lineage supports than allowed, more skill groups than
-- allowed. nil when there are none.
local function skillWarnings(build)
	local found = build.calcsTab.mainEnv and build.calcsTab.mainEnv.itemWarnings or { }
	local warnings = { }
	if found.socketLimitWarning then
		-- The calculation can add the same group more than once.
		local labels, seen = { }, { }
		for _, label in ipairs(found.socketLimitWarning) do
			if not seen[label] then
				seen[label] = true
				t_insert(labels, label)
			end
		end
		warnings.tooManySupports = T.Array(labels)
	end
	if found.lineageSupportGemLimitWarning then
		local lineage = { }
		for _, warning in ipairs(found.lineageSupportGemLimitWarning) do
			t_insert(lineage, { gem = warning[1], allowed = warning[2], groups = warning[3] and T.Array(warning[3]) or nil })
		end
		warnings.tooManyLineageSupports = T.Array(lineage)
	end
	if found.gemGroupCountWarning then
		local warning = found.gemGroupCountWarning[1]
		warnings.tooManyGroups = { allowed = warning[1], groups = warning[2] }
	end
	return next(warnings) and warnings or nil
end

-- The side bar's main skill controls below the group, in the order shown.
local MAIN_SKILL_CONTROLS = {
	{ field = "activeSkill", control = "mainSkill" },
	{ field = "statSet", control = "statSet" },
	{ field = "part", control = "mainSkillPart" },
	{ field = "stages", control = "mainSkillStageCount", number = true },
	{ field = "mines", control = "mainSkillMineCount", number = true },
	{ field = "minion", control = "mainSkillMinion" },
	{ field = "minionSkill", control = "mainSkillMinionSkill" },
	{ field = "minionSkillStatSet", control = "mainSkillMinionSkillStatSet" },
}

-- A dropdown entry as the window shows it (some lists hold plain text).
local function entryLabel(entry)
	local label = type(entry) == "table" and entry.label or entry
	return label and StripEscapes(tostring(label)) or nil
end

-- The main skill as the side bar shows it: each control it shows, and the choices of those that
-- offer more than one. nil without skill groups.
local function mainSkill(build)
	if not build.skillsTab.socketGroupList[1] then
		return nil
	end
	local controls = build.controls
	-- What every frame does before drawing the side bar
	build:RefreshSkillSelectControls(controls, build.mainSocketGroup, "")
	local groupList = controls.mainSocketGroup
	local selected = { group = groupList.selIndex, groupLabel = entryLabel(groupList.list[groupList.selIndex]) }
	local choices = { }
	for _, shown in ipairs(MAIN_SKILL_CONTROLS) do
		local control = controls[shown.control]
		if control.shown == true then
			if shown.number then
				selected[shown.field] = tonumber(control.buf)
			else
				selected[shown.field] = entryLabel(control.list[control.selIndex])
				if #control.list > 1 then
					local labels = { }
					for _, entry in ipairs(control.list) do
						t_insert(labels, entryLabel(entry))
					end
					choices[shown.field] = T.Array(labels)
				end
			end
		end
	end
	selected.choices = T.Object(choices)
	return selected
end

-- The group a client names in the active skill set: by position, or by the label the group list
-- shows. Fails saying which to give.
local function findGroup(tab, ref)
	local entries = { }
	for index, group in ipairs(tab.socketGroupList) do
		t_insert(entries, { key = index, label = group.displayLabel or "" })
	end
	return T.FindEntry(entries, ref, "skill group", "position")
end

-- The Skills tab as skills_get and skills_set report it.
local function skillsState(build)
	local tab = build.skillsTab
	local groups = { }
	for index, group in ipairs(tab.socketGroupList) do
		t_insert(groups, describeGroup(build, group, index))
	end
	return {
		skillSet = { id = tab.activeSkillSetId, title = setTitle(tab.skillSets[tab.activeSkillSetId]) },
		skillSets = skillSets(tab),
		mainSkill = mainSkill(build),
		groups = T.Array(groups),
		warnings = skillWarnings(build),
	}
end

-- Measured on 8 real builds: the result is 2.5 to 8.4 KB (the largest, 18 groups with 64 gems), and
-- one group's details at most 0.3 KB, so the default size limit holds without paging.
T.Tool {
	name = "skills_get",
	title = "Read the Skills tab",
	description = "Reads the Skills tab of the open build, in the active skill set: every skill group in order (position, the "
		.. "label the group list shows, enabled, included in Full DPS, the weapon sets it is used in (1 to 3), whether Path of Building adds it itself "
		.. "from an item, a passive or the default attack, and whether it is the main skill) with its gems (name, level, quality, "
		.. "enabled, count, support, Path of Building's error for a name it cannot place, and 'inactive' for a gem that "
		.. "does nothing, with the reason the group's tooltip gives, if any). Also the skill sets, the main skill as the side bar shows it (with the choices of each list that "
		.. "offers more than one), and the limits Path of Building only warns about (more than 5 supports in a group, lineage "
		.. "supports, more skill groups than allowed; a support superseded by another of its family or a better version shows "
		.. "on the gem, as 'inactive' with that reason). 'details' adds one group's tooltip text.",
	readOnly = true,
	idempotent = true,
	input = {
		details = { type = { "integer", "string" }, description = "A group, by position or label: also give its tooltip text, as the window shows when hovering it." },
	},
	run = function(args)
		local build = T.Build()
		-- A change not yet calculated (a group just pasted or deleted) would leave the groups and the
		-- side bar out of step until the next frame.
		build:ProcessBuildFlag()
		local tab = build.skillsTab
		local details
		if args.details ~= nil then
			local index = findGroup(tab, args.details)
			details = {
				group = index,
				lines = T.TooltipLines(function(tooltip)
					tab:AddSocketGroupTooltip(tooltip, tab.socketGroupList[index])
				end),
			}
		end
		local result = skillsState(build)
		result.details = details
		return result
	end,
}

-- The gems the gem selector offers (it leaves out skills only items or passives grant, gems above
-- the character's level when gem levels follow it, and support types the Skills tab hides).
local function offeredGem(tab, gemData)
	local selector = new("GemSelectControl"):GemSelectControl(nil, { 0, 0, 0, 0 }, tab, 1, function() end)
	return selector.gems["Default:" .. gemData.id] ~= nil and selector:FilterSupport(gemData.id, gemData)
end

-- Up to ten gem names that share the most words, or the start of a word, with a name.
local function closeGemNames(tab, name)
	local words = { }
	for word in name:lower():gmatch("%w+") do
		if #word > 2 then
			t_insert(words, word)
		end
	end
	local scored = { }
	for _, data in pairs(tab.build.data.gems) do
		local lower = data.name:lower()
		local score = 0
		for _, word in ipairs(words) do
			if lower:find(word, 1, true) then
				score = score + 2
			elseif lower:find(word:sub(1, 5), 1, true) then
				score = score + 1
			end
		end
		if score > 0 then
			t_insert(scored, { name = data.name, score = score })
		end
	end
	t_sort(scored, function(a, b)
		return a.score > b.score or (a.score == b.score and a.name < b.name)
	end)
	local names = { }
	for i = 1, m_min(10, #scored) do
		t_insert(names, scored[i].name)
	end
	return names
end

-- The gem a name gives, through the Skills tab's own search (exact name first, then abbreviations),
-- among those the gem selector offers. Otherwise fail with Path of Building's message and close names.
local function resolveGem(tab, name, where)
	local err, gemData = tab:FindSkillGem(name)
	if gemData then
		if not offeredGem(tab, gemData) then
			T.Fail("%s: the gem selector does not offer %s (a skill only an item or passive grants, a gem above the "
				.. "character's level, or a support type the Skills tab hides).", where, gemData.name)
		end
		return gemData
	end
	local close = closeGemNames(tab, name)
	T.Fail("%s: %s.%s", where, err, close[1] and (" Close names: " .. t_concat(close, ", ") .. ".") or "")
end

-- The gem slot controls' corruption choices, as the window lists them.
local CORRUPTION = { "Not Corrupted", "+1 to Gem Level", "Corrupted", "-1 to Gem Level" }

-- Whether a gem grants a skill of its own: what the window's count and corruption controls need.
local function grantsActiveSkill(gemData)
	for index, grantedEffect in ipairs(gemData and gemData.grantedEffectList or { }) do
		if not grantedEffect.support and not grantedEffect.hideFromSideBar and (not grantedEffect.hasGlobalEffect or index <= 2) then
			return true
		end
	end
	return false
end

-- A planned copy of a gem: what the checks need to know about it.
local function plannedGem(gemData, generated)
	local grantedEffect = gemData and gemData.grantedEffect
	local list = gemData and gemData.grantedEffectList or { }
	return {
		name = gemData and gemData.name,
		recognised = gemData ~= nil,
		active = grantsActiveSkill(gemData),
		fromItemOrTree = grantedEffect and (grantedEffect.fromItem or grantedEffect.fromTree),
		-- The Vaal effect checkboxes show for each of the gem's first two skills that is not a support.
		effects = gemData and gemData.vaalGem and { list[1] and not list[1].support, list[2] and not list[2].support } or { },
		generated = generated,
	}
end

-- A planned copy of a skill set's groups (the active one, or the one a set action makes active), so
-- every change is checked, one after another, before anything changes. After a set action changes the
-- active set, the groups Path of Building adds itself are only settled once that set is calculated.
local function plannedGroups(groupList, activeSetChanges)
	local groups = { }
	for _, group in ipairs(groupList) do
		local planned = {
			label = group.displayLabel or group.label or "",
			real = group,
			generated = group.source ~= nil,
			unsettled = activeSetChanges and group.source ~= nil,
			gems = { },
		}
		for index, gem in ipairs(group.gemList) do
			local item = plannedGem(gem.gemData, index == 1 and planned.generated)
			item.name = gem.nameSpec
			item.fromItemOrTree = item.fromItemOrTree or gem.fromItem or gem.fromTree
			t_insert(planned.gems, item)
		end
		t_insert(groups, planned)
	end
	return groups
end

local function findPlanned(list, ref, what, by, where)
	if ref == nil then
		T.Fail("%s: say which %s ('%s': its position or %s).", where, what, what == "gem" and "gem" or "group", by)
	end
	local entries = { }
	for index, item in ipairs(list) do
		t_insert(entries, { key = index, label = item.label or item.name or "" })
	end
	return T.FindEntry(entries, ref, what, "position", where .. ": ")
end

-- The count box takes up to 5 characters.
local COUNT_BOX_LIMIT = 5

-- Check a gem's fields against what its slot's controls allow: a generated group's first gem has
-- them disabled; count and corruption show only for gems that grant a skill (corruption not for
-- skills from items or passives); the Vaal effect checkboxes only for Vaal gems.
local function checkGemFields(gem, fields, where)
	if gem.generated then
		for _, field in ipairs({ "name", "level", "quality", "enabled", "count" }) do
			if fields[field] ~= nil then
				T.Fail("%s: Path of Building adds this gem itself; the window does not let its %s change.", where, field)
			end
		end
	end
	if fields.enabled ~= nil and not gem.recognised then
		T.Fail("%s: Path of Building does not recognise this gem; give it a gem it knows first.", where)
	end
	if fields.count ~= nil then
		if not gem.active then
			T.Fail("%s: a support gem has no count (only a gem that grants a skill has one).", where)
		elseif #tostring(fields.count) > COUNT_BOX_LIMIT then
			T.Fail("%s: the count box takes %d characters.", where, COUNT_BOX_LIMIT)
		end
	end
	if fields.corruption ~= nil and (not gem.active or gem.fromItemOrTree) then
		T.Fail("%s: the window offers corruption only for skill gems.", where)
	end
	if fields.firstEffect ~= nil and not gem.effects[1] then
		T.Fail("%s: the gem has no first effect checkbox (only Vaal gems have them).", where)
	end
	if fields.secondEffect ~= nil and not gem.effects[2] then
		T.Fail("%s: the gem has no second effect checkbox (only Vaal gems have them).", where)
	end
end

local tick = T.Tick

-- Change a gem the way its slot's controls do. Returns whether anything changed.
local function setGemFields(tab, index, fields)
	local slot = tab.gemSlots[index]
	local gem = tab.displayGroup.gemList[index]
	local changed = false
	local function text(control, value)
		if tonumber(control.buf) ~= value then
			control:SetText(tostring(value), true)
			changed = true
		end
	end
	if fields.level ~= nil then
		text(slot.level, fields.level)
	end
	if fields.quality ~= nil then
		text(slot.quality, fields.quality)
	end
	if fields.count ~= nil then
		text(slot.count, fields.count)
	end
	if fields.enabled ~= nil then
		changed = tick(slot.enabled, fields.enabled) or changed
	end
	if fields.corruption ~= nil then
		local choice = isValueInArray(CORRUPTION, fields.corruption)
		if tab:GetCorruptIndex(gem) ~= choice then
			slot.corruptLevel.selIndex = choice
			slot.corruptLevel.selFunc(choice, slot.corruptLevel.list[choice])
			changed = true
		end
	end
	if fields.firstEffect ~= nil then
		changed = tick(slot.enableGlobal1, fields.firstEffect) or changed
	end
	if fields.secondEffect ~= nil then
		changed = tick(slot.enableGlobal2, fields.secondEffect) or changed
	end
	return changed
end

-- Choose a gem in a slot as picking it in the gem selector does.
local function chooseGem(tab, index, gemData)
	tab:UpdateGemSlots()
	local control = tab.gemSlots[index].nameSpec
	control.gemChangeFunc(gemData.id, true, false, true)
	control:SetText(gemData.name)
end

-- Show a group in the Skills tab, as clicking it in the group list does.
local function selectGroup(tab, index)
	local list = tab.controls.groupList
	list.selIndex = index
	list.selValue = tab.socketGroupList[index]
	tab:SetDisplayGroup(list.selValue)
end

-- Tick the displayed group's weapon set checkboxes as clicks do, adding sets before removing any so
-- that the window never refuses a step for leaving none. Returns whether anything changed.
local function setWeaponSets(tab, wanted)
	local changed = false
	local states = { false, false, false }
	for _, set in ipairs(wanted) do
		states[set] = true
	end
	for _, pass in ipairs({ true, false }) do
		for set = 1, tab.build.itemsTab:GetWeaponSetCount() do
			if states[set] == pass and (tab.displayGroup["set" .. set] and true or false) ~= pass then
				changed = tick(tab.controls["set" .. set .. "Enabled"], pass) or changed
			end
		end
	end
	return changed
end

-- How skills_set changes groups and gems. Each action checks a request against the planned copy of
-- the groups and changes the copy (plan), then makes the change with the window's controls (apply,
-- which returns whether anything changed). step.index is the group's position at that point.
local GROUP_ACTIONS = {
	add = {
		plan = function(tab, groups, step, where)
			local group = { label = step.request.label or "", gems = { } }
			step.gems = { }
			for gemIndex, fields in ipairs(step.request.gems or { }) do
				local gemWhere = s_format("%s gems[%d]", where, gemIndex - 1)
				local gemData = resolveGem(tab, fields.name, gemWhere)
				local gem = plannedGem(gemData, false)
				checkGemFields(gem, fields, gemWhere)
				t_insert(group.gems, gem)
				t_insert(step.gems, { data = gemData, fields = fields })
			end
			t_insert(groups, group)
			step.index = #groups
		end,
		apply = function(tab, step)
			tab.controls.groupList.controls.new.onClick()
			if step.request.label then
				tab.controls.groupLabel:SetText(step.request.label, true)
			end
			if step.request.weaponSets then
				setWeaponSets(tab, step.request.weaponSets)
			end
			for index, gem in ipairs(step.gems) do
				chooseGem(tab, index, gem.data)
				setGemFields(tab, index, gem.fields)
			end
			return true
		end,
	},
	edit = {
		plan = function(tab, groups, step, where)
			local request, group = step.request, groups[step.index]
			-- A group's weapon sets follow a weapon in its slot: the window disables them.
			if request.weaponSets and group.real and tab:IsSocketGroupWeaponSetLocked(group.real) then
				local current = groupWeaponSets(tab, group.real)
				local same = #request.weaponSets == #current
				for i, set in ipairs(request.weaponSets) do
					same = same and current[i] == set
				end
				if not same then
					T.Fail("%s: this group's weapon sets follow the weapon that grants it; the window does not let them change.", where)
				end
			end
			if request.moveTo then
				if request.moveTo > #groups then
					T.Fail("%s: there are %d groups; moveTo must be 1 to %d.", where, #groups, #groups)
				end
				t_insert(groups, request.moveTo, t_remove(groups, step.index))
			end
			if request.label then
				group.label = request.label
			end
		end,
		apply = function(tab, step)
			local request, controls, group = step.request, tab.controls, tab.displayGroup
			local changed = false
			if request.label and request.label ~= (group.label or "") then
				controls.groupLabel:SetText(request.label, true)
				changed = true
			end
			if request.groupEnabled ~= nil then
				changed = tick(controls.groupEnabled, request.groupEnabled) or changed
			end
			if request.includeInFullDPS ~= nil then
				changed = tick(controls.includeInFullDPS, request.includeInFullDPS) or changed
			end
			if request.weaponSets and not tab:IsSocketGroupWeaponSetLocked(group) then
				changed = setWeaponSets(tab, request.weaponSets) or changed
			end
			if request.moveTo and request.moveTo ~= step.index then
				-- As the group list does when a drag ends
				local list = controls.groupList
				t_insert(list.list, request.moveTo, t_remove(list.list, step.index))
				list:OnOrderChange(step.index, request.moveTo)
				list.selValue = nil
				changed = true
			end
			return changed
		end,
	},
	delete = {
		plan = function(tab, groups, step, where)
			if groups[step.index].generated then
				T.Fail("%s: Path of Building adds this group itself (from an item, a passive or the default attack); the window does not let it be deleted.", where)
			end
			t_remove(groups, step.index)
		end,
		apply = function(tab, step)
			-- The confirmation names the group by the label the calculation gives it
			tab.build:ProcessBuildFlag()
			tab.controls.groupList:OnSelDelete(step.index, tab.displayGroup)
			local popup = main.popups[1]
			if popup and popup.title == "Delete Socket Group" then
				for _, control in pairs(popup.controls) do
					if control.label == "Delete" and control.onClick then
						control.onClick()
					end
				end
			end
			return true
		end,
	},
	add_gem = {
		plan = function(tab, groups, step, where)
			local group = groups[step.index]
			step.gemData = resolveGem(tab, step.request.name or "", where)
			local gem = plannedGem(step.gemData, false)
			checkGemFields(gem, step.request, where)
			t_insert(group.gems, gem)
			step.gemIndex = #group.gems
		end,
		apply = function(tab, step)
			chooseGem(tab, step.gemIndex, step.gemData)
			setGemFields(tab, step.gemIndex, step.request)
			return true
		end,
	},
	edit_gem = {
		plan = function(tab, groups, step, where)
			local group = groups[step.index]
			step.gemIndex = findPlanned(group.gems, step.request.gem, "gem", "name", where)
			local gem = group.gems[step.gemIndex]
			if step.request.name then
				if gem.generated then
					T.Fail("%s: Path of Building adds this gem itself; the window does not let its name change.", where)
				end
				-- The other fields apply to the new gem
				step.gemData = resolveGem(tab, step.request.name, where)
				gem = plannedGem(step.gemData, false)
				group.gems[step.gemIndex] = gem
			end
			checkGemFields(gem, step.request, where)
		end,
		apply = function(tab, step)
			local changed = false
			if step.gemData and tab.displayGroup.gemList[step.gemIndex].gemId ~= step.gemData.id then
				chooseGem(tab, step.gemIndex, step.gemData)
				changed = true
			end
			tab:UpdateGemSlots()
			return setGemFields(tab, step.gemIndex, step.request) or changed
		end,
	},
	delete_gem = {
		plan = function(tab, groups, step, where)
			local group = groups[step.index]
			step.gemIndex = findPlanned(group.gems, step.request.gem, "gem", "name", where)
			if group.gems[step.gemIndex].generated then
				T.Fail("%s: Path of Building adds this gem itself; the window does not let it be removed.", where)
			end
			t_remove(group.gems, step.gemIndex)
		end,
		apply = function(tab, step)
			tab:UpdateGemSlots()
			tab.gemSlots[step.gemIndex].delete.onClick()
			return true
		end,
	},
}

local GEM_FIELDS = {
	name = { type = "string", maxLength = 100, description = "Gem name, as the gem selector finds it (exact name, or an abbreviation)." },
	level = { type = "integer", minimum = 1, maximum = 99, description = "Gem level." },
	quality = { type = "integer", minimum = 0, maximum = 99, description = "Gem quality." },
	count = { type = "number", minimum = 0.01, maximum = 99999, description = "How many of this skill (gems that grant a skill)." },
	enabled = { type = "boolean", description = "Enabled, as the gem's checkbox." },
	corruption = { type = "string", enum = CORRUPTION, description = "Corruption, as the gem's dropdown (skill gems)." },
	firstEffect = { type = "boolean", description = "Vaal gems: enable the first skill." },
	secondEffect = { type = "boolean", description = "Vaal gems: enable the second skill." },
}

local groupChangeProperties = { }
for key, schema in pairs(GEM_FIELDS) do
	groupChangeProperties[key] = schema
end
groupChangeProperties.action = { type = "string", enum = { "add", "edit", "delete", "add_gem", "edit_gem", "delete_gem" }, description = "What to do." }
groupChangeProperties.group = { type = { "integer", "string" }, description = "The group, by position (as skills_get lists them) or label; not for add." }
groupChangeProperties.gem = { type = { "integer", "string" }, description = "edit_gem, delete_gem: the gem, by position in its group or name." }
groupChangeProperties.label = { type = "string", maxLength = 50, description = "add, edit: the group's label." }
groupChangeProperties.groupEnabled = { type = "boolean", description = "edit: the group's Enabled checkbox." }
groupChangeProperties.includeInFullDPS = { type = "boolean", description = "edit: Include in Full DPS." }
groupChangeProperties.weaponSets = { type = "array", minItems = 1, maxItems = 3, items = { type = "integer", minimum = 1, maximum = 3 }, description = "add, edit: the weapon sets the group is used in, for example [1], [2] or [1, 2]; set 3 only when the build has 'Gain an additional Weapon Set'." }
groupChangeProperties.moveTo = { type = "integer", minimum = 1, description = "edit: move the group to this position, as dragging it in the list." }
groupChangeProperties.gems = { type = "array", maxItems = 12, items = { type = "object", properties = GEM_FIELDS, required = { "name" }, additionalProperties = false },
	description = "add: the group's gems, in order." }

-- Check every group and gem change, one after another, against a planned copy of the groups.
-- Returns the steps to run. Fails, before anything changes, at the first wrong one.
local function planGroupChanges(tab, requests, groupList, activeSetChanges)
	local groups = plannedGroups(groupList, activeSetChanges)
	local steps = { }
	for n, request in ipairs(requests) do
		local where = s_format("groups[%d] (%s)", n - 1, request.action)
		local step = { request = request, action = GROUP_ACTIONS[request.action] }
		-- The Set 3 checkbox shows only when the build has a third weapon set
		if request.weaponSets and isValueInArray(request.weaponSets, 3) and tab.build.itemsTab:GetWeaponSetCount() < 3 then
			T.Fail("%s: the build has no weapon set 3; Path of Building offers it only with 'Gain an additional Weapon Set'.", where)
		end
		if request.action ~= "add" then
			step.index = findPlanned(groups, request.group, "skill group", "label", where)
			if groups[step.index].unsettled then
				T.Fail("%s: Path of Building adds this group itself, and settles such groups only once the set the set action "
					.. "makes active is calculated. Change it in a second call.", where)
			end
		end
		step.action.plan(tab, groups, step, where)
		t_insert(steps, step)
	end
	return steps, groups
end

-- What Path of Building did with the weapon sets a change asked for, where it differs (a skill that
-- reserves Spirit is put in every set; a set whose weapons cannot use the skill is left out).
local function weaponSetNotes(tab, steps)
	local notes = { }
	for _, step in ipairs(steps) do
		local wanted = step.request.weaponSets
		local group = step.group
		if wanted and group then
			local asked = { }
			for _, set in ipairs(wanted) do
				asked[set] = true
			end
			local put = groupWeaponSets(tab, group)
			local same = true
			for set = 1, tab.build.itemsTab:GetWeaponSetCount() do
				same = same and (asked[set] or false) == (group["set" .. set] or false)
			end
			if not same then
				local index = isValueInArray(tab.socketGroupList, group)
				t_insert(notes, s_format("Path of Building put group %s ('%s') in weapon set%s %s, not as asked: %s.",
					tostring(index), StripEscapes(group.displayLabel or ""), #put > 1 and "s" or "", t_concat(put, ", "),
					group.forcedBoth and "the skill reserves Spirit in all weapon sets"
						or tab:IsSocketGroupWeaponSetLocked(group) and "its weapon sets follow the weapon that grants it"
						or "the weapons in the other set cannot use the skill"))
			end
		end
	end
	return notes
end


-- What the side bar's choices write on the main skill's gem.
local MAIN_SKILL_GEM_KEYS = { "statSet", "skillPart", "skillStageCount", "skillMineCount", "skillMinion", "skillMinionCalcs",
	"skillMinionItemSet", "skillMinionItemSetCalcs", "nameSpec", "skillMinionSkill", "skillMinionSkillStatSetIndexLookup" }

-- What the side bar's choices can change, to put back if a later choice is not offered.
local function saveMainSkill(build)
	local saved = { mainSocketGroup = build.mainSocketGroup, modFlag = build.modFlag, groups = { } }
	for _, group in ipairs(build.skillsTab.socketGroupList) do
		local gems = { }
		for _, gem in ipairs(group.gemList) do
			local copy = { }
			for _, key in ipairs(MAIN_SKILL_GEM_KEYS) do
				copy[key] = type(gem[key]) == "table" and copyTable(gem[key]) or gem[key]
			end
			gems[gem] = copy
		end
		saved.groups[group] = { mainActiveSkill = group.mainActiveSkill, gems = gems }
	end
	return saved
end

local function restoreMainSkill(build, saved)
	build.mainSocketGroup = saved.mainSocketGroup
	for group, groupSaved in pairs(saved.groups) do
		group.mainActiveSkill = groupSaved.mainActiveSkill
		for gem, copy in pairs(groupSaved.gems) do
			for _, key in ipairs(MAIN_SKILL_GEM_KEYS) do
				gem[key] = copy[key]
			end
		end
	end
	build.buildFlag = true
	build:ProcessBuildFlag()
	build.modFlag = saved.modFlag
end

-- The entry of a side bar list a client names: by position, or by the label shown. A list's
-- placeholder (such as "<No spectres in build>") is not a choice.
local function findChoice(control, ref, field)
	local entries = { }
	for index, entry in ipairs(control.list) do
		local label = entryLabel(entry)
		if not (type(entry) == "string" and label:match("^<.*>$")) then
			t_insert(entries, { key = index, label = label })
		end
	end
	return T.FindEntry(entries, ref, field .. " choice", "position", "mainSkill." .. field .. ": ")
end

-- Make the main skill choices as picks in the side bar do, top to bottom; each list is refreshed as
-- every frame does before the next is read. If a choice is not offered, the earlier ones are put
-- back before failing. Returns whether anything changed.
local function setMainSkill(build, fields, groupIndex)
	local controls = build.controls
	local saved = saveMainSkill(build)
	local changed = false
	-- A pick in a list, as the side bar's dropdown does it
	local function pick(control, index)
		if control.selIndex ~= index then
			control.selIndex = index
			control.selFunc(index, control.list[index])
			changed = true
		end
	end
	local function refresh()
		build:ProcessBuildFlag()
		build:RefreshSkillSelectControls(controls, build.mainSocketGroup, "")
	end
	local ok, err = pcall(function()
		if groupIndex then
			refresh()
			pick(controls.mainSocketGroup, groupIndex)
		end
		for _, shown in ipairs(MAIN_SKILL_CONTROLS) do
			local value = fields[shown.field]
			if value ~= nil then
				refresh()
				local control = controls[shown.control]
				if control.shown ~= true then
					T.Fail("mainSkill.%s: the side bar does not show it for this skill.", shown.field)
				end
				if shown.number then
					if tonumber(control.buf) ~= value then
						control:SetText(tostring(value), true)
						changed = true
					end
				else
					local index = findChoice(control, value, shown.field)
					if control.enabled == false and index ~= control.selIndex then
						T.Fail("mainSkill.%s: the side bar does not let it change.", shown.field)
					end
					pick(control, index)
				end
			end
		end
	end)
	if not ok then
		restoreMainSkill(build, saved)
		error(err, 0)
	end
	return changed
end

local function skillSetTitle(tab, id)
	return setTitle(tab.skillSets[id])
end

-- The skill set a client names, by id or title (or the active one, where that is the default).
-- Fails saying which to give.
local function findSkillSet(tab, ref, verb, activeByDefault)
	if ref == nil then
		if activeByDefault then
			return tab.activeSkillSetId
		end
		T.Fail("Say which skill set to %s ('set.target': its id or title).", verb)
	end
	return T.FindSetId(tab.skillSetOrderList, function(id)
		return skillSetTitle(tab, id)
	end, ref, "skill set", "set: ")
end

-- Check a skill set request before anything changes. Returns its plan: the groups of the set it will
-- leave active, and run(), which acts as the set selector and the Manage dialog do and returns what
-- was done, or nil when nothing changed.
local function planSkillSetAction(tab, request)
	local service = new("SkillsSetService"):SkillsSetService(tab)
	local action = request.action
	if action == "new" then
		local name = T.CheckSetTitle(request.name)
		return { groups = { }, changesActive = true, run = function()
			service:NewSkillSet(name)
			return s_format("Created skill set '%s' (id %d); it is now the active set.", name, tab.activeSkillSetId)
		end }
	elseif action == "copy" then
		local id = findSkillSet(tab, request.target, "copy", true)
		local source = skillSetTitle(tab, id)
		local name = T.CopyTitle(source, request.name)
		return { groups = tab.skillSets[id].socketGroupList, changesActive = true, run = function()
			service:CopySkillSet(id, name)
			return s_format("Copied skill set '%s' to '%s' (id %d); the copy is now the active set.", source, name, tab.activeSkillSetId)
		end }
	elseif action == "rename" then
		local id = findSkillSet(tab, request.target, "rename", true)
		local old = skillSetTitle(tab, id)
		local name = T.CheckSetTitle(request.name)
		return { groups = tab.socketGroupList, run = function()
			if tab.skillSets[id].title == name then
				return nil
			end
			service:RenameSkillSet(id, name)
			return s_format("Renamed skill set '%s' to '%s'.", old, name)
		end }
	elseif action == "delete" then
		local id = findSkillSet(tab, request.target, "delete")
		local title = skillSetTitle(tab, id)
		if #tab.skillSetOrderList == 1 then
			T.Fail("'%s' is the last skill set and a build always keeps one; create or copy another set first.", title)
		end
		local orderIndex, nextActive = T.AfterDelete(tab.skillSetOrderList, id, tab.activeSkillSetId)
		return { groups = tab.skillSets[nextActive].socketGroupList, changesActive = nextActive ~= tab.activeSkillSetId, run = function()
			service:DeleteSkillSet(id, orderIndex)
			return s_format("Deleted skill set '%s'; '%s' is the active set.", title, skillSetTitle(tab, tab.activeSkillSetId))
		end }
	elseif action == "switch" then
		local id = findSkillSet(tab, request.target, "switch to")
		return { groups = tab.skillSets[id].socketGroupList, changesActive = id ~= tab.activeSkillSetId, run = function()
			if id == tab.activeSkillSetId then
				return nil
			end
			-- As the set selector does
			tab:SetActiveSkillSet(id)
			tab:AddUndoState()
			return s_format("'%s' is now the active skill set.", skillSetTitle(tab, id))
		end }
	end
end

local SET_INPUT = {
	type = "object",
	description = "A skill set action, run first, so the group and main skill changes apply to the set it leaves active.",
	properties = {
		action = { type = "string", enum = { "switch", "new", "copy", "rename", "delete" }, description = "What to do." },
		target = { type = { "integer", "string" }, description = "The set, by id or title (skills_get lists them); copy and rename default to the active set." },
		name = { type = "string", description = "The title for a new, copied or renamed set." },
	},
	required = { "action" },
	additionalProperties = false,
}

local MAIN_SKILL_INPUT = {
	type = "object",
	description = "The main skill, as the side bar's lists choose it (each by position or the label shown; the lists depend on the "
		.. "choices above them). In a call that also changes groups, only 'group' can be given.",
	properties = {
		group = { type = { "integer", "string" }, description = "The main skill group, by position or label." },
		activeSkill = { type = { "integer", "string" }, description = "The group's active skill." },
		statSet = { type = { "integer", "string" }, description = "The skill's stat set." },
		part = { type = { "integer", "string" }, description = "The skill part." },
		stages = { type = "integer", minimum = 0, maximum = 9999999, description = "Stages." },
		mines = { type = "integer", minimum = 0, maximum = 9999999, description = "Active mines." },
		minion = { type = { "integer", "string" }, description = "The minion." },
		minionSkill = { type = { "integer", "string" }, description = "The minion's skill." },
		minionSkillStatSet = { type = { "integer", "string" }, description = "The minion skill's stat set." },
	},
	additionalProperties = false,
}

-- Measured on 8 real builds through skills_get, which returns the same Skills tab: 2.5 to 8.4 KB, so
-- the default size limit holds with the side bar stats that moved.
T.Tool {
	name = "skills_set",
	title = "Change skill sets, groups, gems and the main skill",
	description = "Skill sets: 'set' switches the active set, creates one, copies one with its groups (both make the new set "
		.. "active), renames or deletes one (never the last), as the set selector and the Manage dialog do; name a set by id or "
		.. "title, and give the id when two share a title. Titles are not blank and at most " .. T.SET_TITLE_LIMIT .. " bytes. The set action runs first, "
		.. "so the group and main skill changes apply to the set it leaves active, and it is checked with them before anything "
		.. "changes; the groups Path of Building adds itself (from items, passives, the default attack) settle only once a set "
		.. "made active is calculated, so a call that changes the active set cannot change them or make them the main group. "
		.. "Groups: changes the skill groups and gems of the open build's active skill set with the Skills tab's own controls, "
		.. "one change after another ('groups'): add a group (as the New button, with a label, weapon sets and its gems), edit "
		.. "one (label, Enabled, Include in Full DPS, weapon sets, move to a position as dragging it), delete one (answering the "
		.. "window's confirmation), add, edit (gem, level, quality, count, enabled, corruption, the Vaal effect checkboxes) or "
		.. "delete a gem. Name groups by position or label and gems by position or name; gem names go through the gem selector's "
		.. "own search, which also takes abbreviations, among the gems it offers; an ambiguous or unknown name is refused with "
		.. "close names. What the window does not allow is refused too: deleting or changing the first gem of a group Path of "
		.. "Building adds itself (from an item, a passive or the default attack), weapon sets of a group that follows its "
		.. "weapon. Every group and gem change is checked first: one wrong change refuses the whole call before anything changes. Where Path "
		.. "of Building puts a group in other weapon sets than asked (a skill that reserves Spirit goes in both; a set whose "
		.. "weapons cannot use the skill is left out) the result's 'note' says so. Limits Path of Building only warns about "
		.. "(5 supports, lineage supports, skill groups) are allowed and listed in 'warnings'. 'mainSkill' picks the main skill "
		.. "as the side bar's lists do (group, active skill, stat set, part, stages, mines, minion, minion skill and its stat "
		.. "set; each by position or the label shown, as skills_get lists the choices), after the group changes; a choice the "
		.. "side bar does not offer (or two with the same label) refuses it, and the earlier main skill choices are put back. In a "
		.. "call that changes groups, only the main group can be chosen, by its position; the same in a call with a set action. The result is the Skills tab as skills_get reads it, with the side bar stats "
		.. "that moved.",
	destructive = true,
	modifies = true,
	usesDialog = true,
	input = {
		groups = { type = "array", maxItems = 30, items = { type = "object", properties = groupChangeProperties, required = { "action" }, additionalProperties = false },
			description = "Changes to make, one after another." },
		mainSkill = MAIN_SKILL_INPUT,
		set = SET_INPUT,
	},
	run = function(args, ctx)
		local build = T.Build()
		build:ProcessBuildFlag()
		local tab = build.skillsTab
		local requests = args.groups or { }
		local mainRequest = args.mainSkill
		if not requests[1] and not mainRequest and not args.set then
			T.Fail("Give the changes to make ('set', 'groups' or 'mainSkill'); skills_get lists the sets, the groups and the main skill's choices.")
		end
		if (requests[1] or args.set) and mainRequest then
			for key in pairs(mainRequest) do
				if key ~= "group" then
					T.Fail("In a call that changes skill sets or groups, only the main group can be chosen ('mainSkill.group'): the "
						.. "side bar's other lists follow the changed groups. Choose '%s' in a second call.", key)
				end
			end
			-- The side bar names a group by the label the calculation gives it, which a changed group only gets then
			if type(mainRequest.group) == "string" then
				T.Fail("In a call that changes skill sets or groups, give the main group by its position ('mainSkill.group').")
			end
		end
		-- Everything is checked before anything changes: the set action, then the group changes against
		-- the groups of the set it leaves active, then the main group.
		local setPlan = args.set and planSkillSetAction(tab, args.set)
		local steps, groupsAfter = planGroupChanges(tab, requests, setPlan and setPlan.groups or tab.socketGroupList, setPlan and setPlan.changesActive)
		local mainGroup = mainRequest and mainRequest.group ~= nil and findPlanned(groupsAfter, mainRequest.group, "skill group", "label", "mainSkill") or nil
		if mainGroup and groupsAfter[mainGroup].unsettled then
			T.Fail("mainSkill: Path of Building adds this group itself, and settles such groups only once the set the set action "
				.. "makes active is calculated. Choose it in a second call.")
		end
		local setChange = setPlan and setPlan.run()
		if setChange then
			ctx:Changed()
		end
		for _, step in ipairs(steps) do
			if step.request.action ~= "add" then
				selectGroup(tab, step.index)
			end
			if step.action.apply(tab, step) then
				ctx:Changed()
			end
			step.group = tab.displayGroup
		end
		if mainRequest and setMainSkill(build, mainRequest, mainGroup) then
			ctx:Changed()
		end
		build:ProcessBuildFlag()
		local result = skillsState(build)
		result.setChange = setChange or nil
		local notes = weaponSetNotes(tab, steps)
		result.note = notes[1] and t_concat(notes, " ") or nil
		return result
	end,
}

-- A group's gems as they are, to put back after each turn of the gem selector's calculation, which
-- places each candidate in the slot in turn and writes on the gems while calculating (a replaced
-- gem's skill part, minion, stages).
local function saveGroupGems(group)
	local saved = { count = #group.gemList, gems = { }, displayGemList = group.displayGemList }
	for index, gem in ipairs(group.gemList) do
		saved.gems[index] = { gem = gem, fields = copyTable(gem, true) }
	end
	return saved
end

local function restoreGroupGems(group, saved)
	for index = #group.gemList, saved.count + 1, -1 do
		group.gemList[index] = nil
	end
	for index, item in ipairs(saved.gems) do
		group.gemList[index] = item.gem
		for key in pairs(item.gem) do
			if item.fields[key] == nil then
				item.gem[key] = nil
			end
		end
		for key, value in pairs(item.fields) do
			item.gem[key] = value
		end
	end
	group.displayGemList = saved.displayGemList
end

-- The stat to rank by: one of the Skills tab's "Sort gems by DPS" choices, by the label shown or the
-- output field; by default the one the tab has selected.
local function rankStat(tab, ref)
	local list = tab.controls.sortGemsByDPSFieldControl.list
	if ref == nil then
		for _, entry in ipairs(list) do
			if entry.type == tab.sortGemsByDPSField then
				return entry
			end
		end
		return list[1]
	end
	local entries = { }
	for index, entry in ipairs(list) do
		if entry.type:lower() == ref:lower() then
			return entry
		end
		t_insert(entries, { key = index, label = entry.label })
	end
	return list[T.FindEntry(entries, ref, "stat", "position", "stat: ")]
end

-- The gem slot a client names in a group: by position or name.
local function findGem(group, ref)
	local entries = { }
	for index, gem in ipairs(group.gemList) do
		t_insert(entries, { key = index, label = gem.nameSpec })
	end
	return T.FindEntry(entries, ref, "gem", "position", "gem: ")
end

-- The gem selector's search box takes only these characters.
local SEARCH_CHARACTERS = "[^ %a':%-]"

-- Measured on 8 real builds, headless: 115 to 323 candidates take 0.3 to 2.1 s of calculation, and a
-- page of 25 is at most 2.8 KB. In the window the calculation is spread over frames, 50 ms at a time,
-- so it takes longer; the time limit leaves room for that.
local RANK_TIMEOUT_SECONDS = 120

T.Tool {
	name = "skills_rank_supports",
	title = "Rank gems for a skill group",
	description = "Ranks the gems that would most improve a skill group, as the Skills tab's gem selector does with \"Sort gems "
		.. "by DPS\": each candidate (the supports that can apply to the group's skills, and skill gems with effects on the whole "
		.. "build) is placed in a new gem slot of the group, or in place of 'gem', and the build calculated with it. The order is "
		.. "the selector's: supports that apply first, then by value. 'stat' is one of the selector's sort choices (Full DPS, "
		.. "Combined DPS, Hit DPS, Average Hit, DoT DPS, Bleed DPS, Ignite DPS, Poison DPS, Effective Hit Pool; default the one "
		.. "the Skills tab has selected); in a build with a minion, every choice but Full DPS ranks by the minion's Combined DPS, "
		.. "as the selector does; the values are the build's, so for a group that is not the main skill (nor counted in Full "
		.. "DPS) they only show its effects on the build, and the result's 'note' says so. 'search' narrows the candidates as the selector's search box does (part of a name, or tags "
		.. "such as ':fire' or ':-aura'). The calculation runs a few candidates per frame, so the window keeps responding: about "
		.. "0.3 to 2 seconds of calculation for 100 to 300 candidates, longer in the window. If the build changes meanwhile (in "
		.. "the window or through this server), the ranking stops and says to run it again. The build is left as it was. The "
		.. "result: the group, the gem replaced, the stat and its current value, and the candidates with the value each would "
		.. "give and the change, in pages.",
	readOnly = true,
	idempotent = true,
	input = {
		group = { type = { "integer", "string" }, description = "The skill group, by position or label (default: the main skill's group)." },
		gem = { type = { "integer", "string" }, description = "The gem to replace, by position in the group or name (default: a new slot)." },
		stat = { type = "string", maxLength = 50, description = "What to rank by: a 'Sort gems by DPS' choice, as the Skills tab shows it." },
		search = { type = "string", maxLength = 100, description = "The gem selector's search: part of a name, or tags such as ':fire'." },
		limit = T.PageArgs(25).limit,
		offset = T.PageArgs(25).offset,
	},
	run = function(args)
		local build = T.Build()
		build:ProcessBuildFlag()
		local tab = build.skillsTab
		if not tab.socketGroupList[1] then
			T.Fail("The active skill set has no skill groups; add one with skills_set first.")
		end
		local groupIndex = args.group ~= nil and findGroup(tab, args.group) or build.mainSocketGroup
		local group = tab.socketGroupList[groupIndex]
		if not group then
			T.Fail("The main skill points at no group; give 'group' (skills_get lists them).")
		end
		local slot, replaces = #group.gemList + 1
		if args.gem ~= nil then
			slot = findGem(group, args.gem)
			if slot == 1 and group.source then
				T.Fail("gem: Path of Building adds this gem itself; the window does not let it be replaced. Rank for a new slot instead.")
			end
			replaces = group.gemList[slot].nameSpec
		end
		local stat = rankStat(tab, args.stat)
		-- As the search box filters what is typed
		local search = (args.search or ""):gsub(SEARCH_CHARACTERS, "")
		local skillSetId = tab.activeSkillSetId
		return T.Defer(function(resolve)
			local revision = build.outputRevision
			local saved = saveGroupGems(group)
			local selector = new("GemSelectControl"):GemSelectControl(nil, { 0, 0, 0, 0 }, tab, slot, function() end)
			-- The selector works on the group the Skills tab shows and the stat it sorts by: they are
			-- set for each of its turns only, and the group's gems are put back at the end of every
			-- turn, so between frames the window and the build are as they were.
			local function asSelector(fn)
				local shown, field = tab.displayGroup, tab.sortGemsByDPSField
				tab.displayGroup, tab.sortGemsByDPSField = group, stat.type
				local ok, err = pcall(fn)
				tab.displayGroup, tab.sortGemsByDPSField = shown, field
				restoreGroupGems(group, saved)
				if not ok then
					error(err, 0)
				end
			end
			local candidates = { }
			asSelector(function()
				selector:UpdateSortCache()
				selector:BuildList(search)
				local listed = { }
				for _, gemId in ipairs(selector.list) do
					listed[gemId] = true
				end
				for _, gemId in ipairs(selector.sortCache.pendingGems) do
					if listed[gemId] then
						t_insert(candidates, gemId)
					end
				end
				selector.sortCache.pendingGems = candidates
			end)
			local builder = coroutine.create(function()
				selector:DPSBuilder()
			end)
			return function()
				-- Another build opened (the build object is reused), the set or group changed, or a
				-- change waiting for the next frame's calculation: the numbers would not hold.
				if main.mode ~= "BUILD" or build.skillsTab ~= tab or tab.activeSkillSetId ~= skillSetId
					or not isValueInArray(tab.socketGroupList, group) or build.buildFlag or build.outputRevision ~= revision then
					T.Fail("The build changed while the ranking ran; run it again.")
				end
				asSelector(function()
					local resumed, err = coroutine.resume(builder)
					if not resumed then
						error(err, 0)
					end
				end)
				if coroutine.status(builder) ~= "dead" then
					return
				end
				T.Settle(resolve, function()
					local sortCache = selector.sortCache
					local base = sortCache.baseDPS
					local gems = { }
					for _, gemId in ipairs(candidates) do
						local gemData = selector.gems[gemId]
						local value = sortCache.dps[gemId]
						t_insert(gems, {
							name = gemData.name,
							canSupport = sortCache.canSupport[gemId] or nil,
							value = value,
							change = value - base,
							percent = base ~= 0 and m_floor((value - base) / base * 10000 + 0.5) / 100 or nil,
						})
					end
					-- The selector's order: supports that apply first, then by value, then by name
					t_sort(gems, function(a, b)
						if (a.canSupport or false) ~= (b.canSupport or false) then
							return a.canSupport or false
						end
						return a.value > b.value or (a.value == b.value and a.name < b.name)
					end)
					local page, paging = T.Page(gems, args, 25)
					local notes = { }
					-- As the selector does, the values are the build's: those of the main skill, or of the groups
					-- counted in Full DPS.
					local counted = groupIndex == build.mainSocketGroup or (stat.type == "FullDPS" and group.includeInFullDPS)
					if not counted then
						t_insert(notes, s_format("This group is not the main skill%s, so a gem in it changes the values only "
							.. "through its effects on the build; make the group the main skill (skills_set mainSkill.group) to "
							.. "rank for its own damage.", stat.type == "FullDPS" and " nor counted in Full DPS" or ""))
					end
					if stat.type ~= "FullDPS" and build.calcsTab.mainOutput.Minion ~= nil then
						t_insert(notes, "The build has a minion: as the gem selector does, the values are the minion's Combined DPS.")
					end
					return {
						group = groupIndex,
						groupLabel = group.displayLabel,
						replaces = replaces,
						stat = { label = stat.label, field = stat.type, current = base },
						note = notes[1] and t_concat(notes, " ") or nil,
						search = search ~= "" and search or nil,
						gems = page,
						page = paging,
					}
				end)
			end
		end, RANK_TIMEOUT_SECONDS)
	end,
}

-- The spectre and beast libraries, as the Manage Spectres... and Manage Beasts... buttons open them
-- (buildMode:OpenSpectreLibrary): the monsters a build's Spectre and Companion skills choose from.
local MINION_LIBRARIES = {
	spectre = { list = "spectreList", title = "Spectre Library", word = "spectre", plural = "spectres" },
	beast = { list = "beastList", title = "Beast Library", word = "beast", plural = "beasts" },
}

-- The Spectre Library's monster type checkboxes, in the order shown.
local MONSTER_TYPES = { "Beast", "Humanoid", "Eldritch", "Construct", "Demon", "Undead" }

-- The libraries' search mode and sort dropdowns, as the window lists them (the sorts without "Sort by ").
local MINION_SEARCH_MODES = { "Names", "Skills", "Both" }
local MINION_SORTS = { "Names", "Life + ES", "Life", "Energy Shield", "Attack Speed", "Base Damage", "Companion Reservation",
	"Spectre Reservation", "Fire Resistance", "Cold Resistance", "Lightning Resistance", "Chaos Resistance", "Total Resistance",
	"Movement Speed" }

-- The library's stats panel shows a monster at this gem level unless the Gem Level box is changed.
local LIBRARY_GEM_LEVEL = 20

-- Open a library as its button does; returns the dialog's controls.
local function openMinionLibrary(build, library)
	build:OpenSpectreLibrary(library)
	local popup = main.popups[1]
	if not popup or popup.title ~= MINION_LIBRARIES[library].title then
		T.Fail("Path of Building did not open the %s.", MINION_LIBRARIES[library].title)
	end
	return popup.controls
end

-- Pick an entry of one of the library's dropdowns by its label, as a click does.
local function pickLibraryChoice(dropDown, label)
	local index = isValueInArray(dropDown.list, label)
	if not index then
		T.Fail("The library offers no '%s' choice.", label)
	end
	dropDown:SetSel(index)
end

-- A monster as the library shows it, picked in a list of the dialog (as a click does): its row's tooltip
-- (reservations, category, multipliers, resistances, damage, speeds, skills, where it spawns) and the
-- stats panel's values at the Gem Level box's level.
local function describeLibraryMonster(controls, listControl, index, inBuild)
	local id = listControl.list[index]
	listControl:SelectIndex(index)
	local lines = T.TooltipLines(function(tooltip)
		function tooltip:CheckForUpdate()
			return true
		end
		listControl:AddValueTooltip(tooltip, index, id)
	end)
	-- The first line is the name
	t_remove(lines, 1)
	return {
		id = id,
		name = listControl.data.minions[id].name,
		inBuild = inBuild or nil,
		life = controls.lifeLabel.lifeValue,
		energyShield = controls.energyshieldLabel.energyShieldValue,
		armour = controls.armourLabel.armourValue,
		evasion = controls.evasionLabel.evasionValue,
		block = controls.blockLabel.blockValue,
		tooltip = lines,
	}
end

-- A page of the monsters a list of the dialog shows, described as the library shows them.
local function libraryPage(controls, listControl, args, defaultLimit, maxLimit)
	local indices = { }
	for index = 1, #listControl.list do
		indices[index] = index
	end
	local page, paging = T.Page(indices, args, defaultLimit, maxLimit)
	local monsters = { }
	for _, index in ipairs(page) do
		local inBuild = isValueInArray(controls.list.list, listControl.list[index]) ~= nil
		t_insert(monsters, describeLibraryMonster(controls, listControl, index, inBuild))
	end
	return T.Array(monsters), paging
end

-- The monster a client names among those a list of the dialog holds: by id, or by name ignoring case.
-- Fails saying which to give: the ids of monsters that share the name, or close names.
local function findLibraryMonster(minions, ids, ref, missing)
	local function plain(text)
		return StripEscapes(tostring(text)):lower():match("^%s*(.-)%s*$")
	end
	local found = { }
	for index, id in ipairs(ids) do
		if id == ref then
			return index
		elseif plain(minions[id].name) == plain(ref) then
			t_insert(found, index)
		end
	end
	if #found == 1 then
		return found[1]
	elseif found[1] then
		local which = { }
		for _, index in ipairs(found) do
			local minion = minions[ids[index]]
			local spawn = minion.spawnLocation and minion.spawnLocation[1]
			t_insert(which, s_format("'%s' (%s%s)", ids[index], minion.monsterCategory or "?", spawn and (", spawns in " .. spawn) or ""))
		end
		T.Fail("Several monsters are called '%s': %s. Give the id of the one meant.", ref, t_concat(which, "; "))
	end
	local words = { }
	for word in plain(ref):gmatch("[%w']+") do
		if #word > 2 then
			t_insert(words, word)
		end
	end
	local scored, seen = { }, { }
	for _, id in ipairs(ids) do
		local name = minions[id].name
		local score = 0
		for _, word in ipairs(words) do
			if name:lower():find(word, 1, true) then
				score = score + 1
			end
		end
		if score > 0 and not seen[name] then
			seen[name] = true
			t_insert(scored, { name = name, score = score })
		end
	end
	t_sort(scored, function(a, b)
		return a.score > b.score or (a.score == b.score and a.name < b.name)
	end)
	local close = { }
	for i = 1, m_min(10, #scored) do
		t_insert(close, scored[i].name)
	end
	T.Fail("%s%s", missing, close[1] and (" Close names: " .. t_concat(close, ", ") .. ".") or "")
end

-- The build's monsters in a library, by name.
local function libraryNames(build, library)
	local names = { }
	for _, id in ipairs(build[MINION_LIBRARIES[library].list]) do
		t_insert(names, build.data.minions[id].name)
	end
	return T.Array(names)
end

-- Measured headless on every monster the libraries offer (617 spectres, 35 recommended; 191 beasts, 40
-- recommended): a monster is 0.35 to 0.8 KB with its tooltip, a page of 20 at most 12.7 KB (14.5 KB for
-- the 20 largest together) and a page of 50 at most 34 KB. A build's libraries hold a few monsters.
local MINIONS_MAX_BYTES = 40 * 1024

-- Fail unless a call's arguments go with its action.
local function checkMinionArguments(args)
	local action = args.action
	if action ~= "search" then
		for _, key in ipairs({ "search", "searchMode", "types", "showAll", "sort" }) do
			if args[key] ~= nil then
				T.Fail("'%s' is for search.", key)
			end
		end
	end
	local changes = action == "add" or action == "remove"
	if changes ~= (args.monsters ~= nil) then
		T.Fail(changes and s_format("Give the monsters to %s ('monsters': names or ids).", action) or "'monsters' is for add and remove.")
	end
	if changes and (args.gemLevel or args.limit or args.offset) then
		T.Fail("'gemLevel', 'limit' and 'offset' are for list and search.")
	end
	if action ~= "list" and not args.library then
		T.Fail("Say which library ('library': spectre or beast).")
	end
end

-- Set a library dialog's filters, sort and Gem Level as the search asks; returns the search box's text.
local function filterLibrary(controls, args)
	local source = controls.source
	if args.types then
		if args.library == "beast" then
			T.Fail("The Beast Library offers only beasts; 'types' is for the spectre library.")
		end
		for _, monsterType in ipairs(MONSTER_TYPES) do
			T.Tick(controls["sortMonsterCheckbox" .. monsterType], isValueInArray(args.types, monsterType) ~= nil)
		end
	end
	if args.showAll then
		T.Tick(controls.sortMonsterCheckboxShowAll, true)
	end
	if args.searchMode then
		pickLibraryChoice(source.controls.searchModeDropDown, args.searchMode)
	end
	if args.sort then
		pickLibraryChoice(source.controls.sortModeDropDown, "Sort by " .. args.sort)
	end
	-- As the search box filters what is typed
	local search = (args.search or ""):gsub("%c", "")
	if search ~= "" then
		source.controls.searchText:SetText(search, true)
	end
	if args.gemLevel then
		controls.minionGemLevel:SetText(tostring(args.gemLevel), true)
	end
	return search
end

-- Add monsters to the dialog's copy of the library, among every monster it offers, recommended or not; returns their names.
local function addMonsters(build, controls, library, refs)
	local info, done = MINION_LIBRARIES[library], { }
	T.Tick(controls.sortMonsterCheckboxShowAll, true)
	local source = controls.source
	for n, ref in ipairs(refs) do
		local where = s_format("monsters[%d]: ", n - 1)
		local index = findLibraryMonster(build.data.minions, source.list, ref, s_format("%sThe %s offers no monster '%s'%s.",
			where, info.title, ref, library == "beast" and " (it offers only beasts)" or ""))
		source:SelectIndex(index)
		local id = source.selValue
		if not source.controls.add.enabled() then
			T.Fail("%s%s is already in the build's %s library.", where, build.data.minions[id].name, info.word)
		end
		source.controls.add.onClick()
		t_insert(done, build.data.minions[id].name)
	end
	return done
end

-- Take monsters out of the dialog's copy of the library; returns their names.
local function removeMonsters(build, controls, library, refs)
	local info, inBuild, done = MINION_LIBRARIES[library], controls.list, { }
	for n, ref in ipairs(refs) do
		local where = s_format("monsters[%d]: ", n - 1)
		local names = { }
		for _, id in ipairs(inBuild.list) do
			t_insert(names, build.data.minions[id].name)
		end
		local index = findLibraryMonster(build.data.minions, inBuild.list, ref, s_format("%s'%s' is not in the build's %s library%s.",
			where, ref, info.word, names[1] and (" (it has " .. t_concat(names, ", ") .. ")") or ", which is empty"))
		inBuild:SelectIndex(index)
		t_insert(done, build.data.minions[inBuild.selValue].name)
		inBuild.controls.delete.onClick()
	end
	return done
end

-- Change the build's library as the dialog's Add and Remove buttons and its Save do: nothing changes until Save.
local function changeLibrary(build, args, ctx)
	local library = args.library
	local info, adding = MINION_LIBRARIES[library], args.action == "add"
	local controls = openMinionLibrary(build, library)
	local done = (adding and addMonsters or removeMonsters)(build, controls, library, args.monsters)
	controls.save.onClick()
	ctx:Changed()
	return {
		library = library,
		done = s_format("%s %s %s the %s library.", adding and "Added" or "Removed", t_concat(done, ", "), adding and "to" or "from", info.word),
		[info.plural] = libraryNames(build, library),
	}
end

-- skills_minions' actions: each takes the build, the arguments and the call's ctx, and returns the result.
local MINION_ACTIONS = { add = changeLibrary, remove = changeLibrary }

function MINION_ACTIONS.list(build, args)
	local result = { gemLevel = args.gemLevel or LIBRARY_GEM_LEVEL }
	for _, name in ipairs({ "spectre", "beast" }) do
		if not args.library or args.library == name then
			local controls = openMinionLibrary(build, name)
			if args.gemLevel then
				controls.minionGemLevel:SetText(tostring(args.gemLevel), true)
			end
			local monsters, paging = libraryPage(controls, controls.list, args, 20, 50)
			controls.cancel.onClick()
			result[MINION_LIBRARIES[name].plural] = { monsters = monsters, page = paging }
		end
	end
	return result
end

function MINION_ACTIONS.search(build, args)
	local library = args.library
	local controls = openMinionLibrary(build, library)
	local source = controls.source
	local search = filterLibrary(controls, args)
	local monsters, paging = libraryPage(controls, source, args, 20, 50)
	controls.cancel.onClick()
	return {
		library = library,
		search = search ~= "" and search or nil,
		searchMode = MINION_SEARCH_MODES[source.controls.searchModeDropDown.selIndex],
		types = library == "spectre" and T.Array(args.types or MONSTER_TYPES) or nil,
		showAll = args.showAll or false,
		sort = args.sort or MINION_SORTS[1],
		gemLevel = args.gemLevel or LIBRARY_GEM_LEVEL,
		monsters = monsters,
		page = paging,
	}
end

T.Tool {
	name = "skills_minions",
	title = "Manage the spectre and beast libraries",
	description = "The spectre and beast libraries, as the Manage Spectres... and Manage Beasts... buttons open them: the monsters "
		.. "the build's Spectre and Companion skills choose from (pick one for the main skill with skills_set mainSkill.minion). "
		.. "'list' reads the build's spectres and beasts (or one 'library'). 'search' lists the monsters a library offers, as its "
		.. "dialog filters them: 'search' text in names, skills or both ('searchMode'), the monster types shown (spectre library "
		.. "only; the beast library offers only beasts), 'showAll' (as the Show All checkbox: by default only the monsters Path "
		.. "of Building recommends), and the sort dropdown's order. Each monster comes with what the library shows: its row's "
		.. "tooltip (reservations, category, life and other multipliers, resistances, base damage, attack and movement speed, "
		.. "skills, where it spawns) and the stats panel's life, energy shield, armour, evasion and block at 'gemLevel' (the "
		.. "Gem Level box, default " .. LIBRARY_GEM_LEVEL .. "), in pages. 'add' and 'remove' change the build's library with "
		.. "the dialog's Add and Remove buttons and its Save; name monsters by name or by id (several monsters share a name: "
		.. "give the id then). Every monster is checked on the dialog's copy of the library before Save, so one unknown, "
		.. "one already in the library or one not in it refuses the whole call before anything changes. 'add' finds every "
		.. "monster the library offers, recommended or not. A Spectre or Companion skill whose monster is removed is left as "
		.. "Path of Building leaves it. The result of add and remove is the library after the change, with the side bar stats "
		.. "that moved.",
	destructive = true,
	modifies = true,
	usesDialog = true,
	maxBytes = MINIONS_MAX_BYTES,
	input = {
		action = { type = "string", enum = { "list", "search", "add", "remove" }, description = "What to do." },
		library = { type = "string", enum = { "spectre", "beast" }, description = "The library: spectre or beast (list: default both; search, add, remove: required)." },
		monsters = { type = "array", minItems = 1, maxItems = 20, items = { type = "string", minLength = 1, maxLength = 200 },
			description = "add, remove: the monsters, by name or id, one after another." },
		search = { type = "string", maxLength = 100, description = "search: the search box's text (part of a name, or of a skill's name)." },
		searchMode = { type = "string", enum = MINION_SEARCH_MODES, description = "search: what the search box matches (default Names)." },
		types = { type = "array", minItems = 1, maxItems = #MONSTER_TYPES, items = { type = "string", enum = MONSTER_TYPES },
			description = "search, spectre library: the monster types to show (default all)." },
		showAll = { type = "boolean", description = "search: show every monster the library offers, not only those Path of Building recommends (default false)." },
		sort = { type = "string", enum = MINION_SORTS, description = "search: the sort dropdown's order (default Names)." },
		gemLevel = { type = "integer", minimum = 1, maximum = 999, description = "list, search: the Gem Level box, for the stats panel's values (default " .. LIBRARY_GEM_LEVEL .. ")." },
		limit = T.PageArgs(20, 50).limit,
		offset = T.PageArgs(20, 50).offset,
	},
	required = { "action" },
	run = function(args, ctx)
		local build = T.Build()
		build:ProcessBuildFlag()
		checkMinionArguments(args)
		return MINION_ACTIONS[args.action](build, args, ctx)
	end,
}

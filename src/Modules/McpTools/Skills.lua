-- Path of Building
--
-- Module: MCP Tools - Skills
-- The Skills tab: skill groups and their gems, skill sets, and the main skill.
--
local T = ...

local t_insert = table.insert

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

local function describeGroup(build, group, index)
	local used = gemsInUse(group)
	local weaponSets = { }
	if group.set1 then
		t_insert(weaponSets, 1)
	end
	if group.set2 then
		t_insert(weaponSets, 2)
	end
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

-- Measured on 8 real builds: the result is 2.5 to 8.4 KB (the largest, 18 groups with 64 gems), and
-- one group's details at most 0.3 KB, so the default size limit holds without paging.
T.Tool {
	name = "skills_get",
	title = "Read the Skills tab",
	description = "Reads the Skills tab of the open build, in the active skill set: every skill group in order (position, the "
		.. "label the group list shows, enabled, included in Full DPS, weapon sets 1 and 2, whether Path of Building adds it itself "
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
			details = details,
		}
	end,
}

-- Path of Building
--
-- Module: MCP Tools - Build
-- Status, the builds folder, opening, saving and exporting builds, notes,
-- the side bar stats, and the level, class and ascendancy.
--
local T = ...

local t_insert = table.insert
local t_concat = table.concat
local s_format = string.format

local buildListHelpers = LoadModule("Modules/BuildListHelpers")

-- Remove PoB colour codes (^7, ^xRRGGBB) from display text.
local function clean(text)
	if type(text) ~= "string" then
		return text
	end
	return (text:gsub("%^x%x%x%x%x%x%x", ""):gsub("%^%d", ""))
end

-- Which parts of the build hold unsaved changes.
local function unsavedParts(build)
	local parts = { }
	local flags = {
		{ build.modFlag, "build" }, { build.notesTab.modFlag, "notes" }, { build.partyTab.modFlag, "party" },
		{ build.configTab.modFlag, "config" }, { build.treeTab.modFlag or build.spec.modFlag, "tree" },
		{ build.treeTab.searchFlag, "tree search" }, { build.skillsTab.modFlag, "skills" },
		{ build.itemsTab.modFlag, "items" }, { build.calcsTab.modFlag, "calcs" },
	}
	for _, flag in ipairs(flags) do
		if flag[1] then
			t_insert(parts, flag[2])
		end
	end
	return parts
end

-- The skill the side bar is calculated for.
local function mainSkillName(build)
	local env = build.calcsTab.mainEnv
	local skill = env and env.player and env.player.mainSkill
	if not skill or not skill.activeEffect then
		return nil
	end
	local name = skill.activeEffect.grantedEffect.name
	if skill.skillPartName then
		name = name .. " (" .. skill.skillPartName .. ")"
	end
	return name
end

-- A short description of the open build.
local function buildSummary(build)
	local spec = build.spec
	local used, ascUsed = spec:CountAllocNodes()
	local unsaved = build:HasUnsavedChanges() and true or false
	return {
		name = build.buildName,
		file = build.dbFileName and (build.dbFileSubPath or "") .. build.buildName .. ".xml" or nil,
		class = spec.curClassName,
		ascendancy = spec.curAscendClassId ~= 0 and spec.curAscendClassName or nil,
		level = build.characterLevel,
		levelMode = build.characterLevelAutoMode and "auto" or "manual",
		mainSkill = mainSkillName(build),
		tab = build.viewMode,
		passivePointsUsed = used,
		ascendancyPointsUsed = ascUsed,
		unsaved = unsaved,
		unsavedParts = unsaved and unsavedParts(build) or nil,
	}
end

-- Decode a build share code (url-safe base64 of the deflated XML), or pass build XML through.
local function decodeBuildCode(code)
	code = code:gsub("^%s+", ""):gsub("%s+$", "")
	if code:sub(1, 1) == "<" then
		return T.CheckBuildXML(code)
	end
	local xml = Inflate(common.base64.decode((code:gsub("-", "+"):gsub("_", "/"))))
	if not xml or not xml:match("<PathOfBuilding") then
		T.Fail("That is not a Path of Building build code (or the code is incomplete).")
	end
	return T.CheckBuildXML(xml)
end

-- The share code PoB's Import/Export tab generates (ImportTab).
local function encodeBuildCode(xml)
	return (common.base64.encode(Deflate(xml)):gsub("+", "-"):gsub("/", "_"))
end

-- Whether a build is open (not the build list, and not waiting to be converted).
local function buildIsOpen()
	local build = main.modes["BUILD"]
	return main.mode == "BUILD" and build.targetVersion and build.spec and build or nil
end

-- The build sites links are accepted from: those opened with real links when the
-- tools were checked (Modules/BuildSiteTools also lists poe2db, Pastebin and Rentry).
local CHECKED_SITES = { POBBin = true, PoeNinja = true, Maxroll = true }

-- The build site a link belongs to, or nil.
local function findBuildSite(link)
	for _, site in ipairs(buildSites.websiteList) do
		if CHECKED_SITES[site.id] and site.matchURL and link:match(site.matchURL) then
			return site
		end
	end
end

local function siteLabels()
	local labels = { }
	for _, site in ipairs(buildSites.websiteList) do
		if CHECKED_SITES[site.id] then
			t_insert(labels, site.label)
		end
	end
	return t_concat(labels, ", ")
end

-- A link with surrounding spaces removed, checked to belong to a build site.
local function checkedLink(link)
	link = link:gsub("^%s+", ""):gsub("%s+$", "")
	local site = findBuildSite(link)
	if not site then
		T.Fail("Path of Building cannot download that link here. Supported sites: %s.", siteLabels())
	end
	return link, site
end

-- Download a build link through PoB, then run onBuild(xml) through T.Settle.
local function downloadBuild(link, site, onBuild)
	return T.Defer(function(resolve)
		buildSites.DownloadBuild(link, site, function(isSuccess, data)
			if not isSuccess then
				return resolve(nil, s_format("Could not download the build from %s: %s", site.label, tostring(data)))
			end
			T.Settle(resolve, function()
				return onBuild(decodeBuildCode(data))
			end)
		end)
	end, 60)
end

-- Characters of notes and XML returned at most per call: quotes are escaped in
-- JSON and the result is sent as text and as structured content, so 20000
-- characters make responses of about 50 KB (measured on real PoE2 builds).
local PAGE_CHARS = 20000

-- A path below the builds folder, refusing anything that could leave it.
local function buildFolderPath(relative, what)
	relative = (relative or ""):gsub("\\", "/"):gsub("^/+", "")
	if relative:match("%.%.") or relative:match(":") then
		T.Fail("%s must be a path inside the builds folder, without '..' or a drive", what)
	end
	return relative
end

-- A saved build's path below the builds folder, checked to exist.
local function savedBuildPath(path)
	local relative = buildFolderPath(path, "path")
	if not relative:lower():match("%.xml$") then
		relative = relative .. ".xml"
	end
	local file = io.open(main.buildPath .. relative, "r")
	if not file then
		T.Fail("No build file '%s' in the builds folder; use builds_list to find it.", relative)
	end
	file:close()
	return relative
end

-- A saved build's path below the builds folder and its XML.
local function readSavedBuild(path)
	local relative = savedBuildPath(path)
	local file = io.open(main.buildPath .. relative, "r")
	local xml = file:read("*a")
	file:close()
	return relative, xml
end

------------------------------------------------------------------------------

T.Tool {
	name = "app_status",
	title = "Path of Building status",
	description = "Shows what Path of Building (PoE2) has open: its version, whether a build is open (name, file, class, ascendancy, "
		.. "level, main skill, tab, passive points used), whether it has unsaved changes and in which parts, whether a dialog is open, "
		.. "and whether Path of Building is logged in to a Path of Exile account. Call it first, and again whenever unsure what the window shows.",
	readOnly = true,
	idempotent = true,
	needsBuild = false,
	run = function()
		local status = {
			version = launch.versionNumber,
			devMode = launch.devMode and true or false,
			screen = main.mode == "BUILD" and "build" or "build list",
			dialogOpen = main.popups[1] ~= nil,
			dialog = main.popups[1] and main.popups[1].title or nil,
			itemDatabaseReady = main.uniqueDB.loading == nil and main.rareDB.loading == nil,
			-- Logged in: a tab already uses the login, or one is saved and has not expired.
			pathOfExileLogin = ((main.api and main.api.authToken ~= nil)
				or (main.lastToken ~= nil and (main.tokenExpiry or 0) > os.time())) and true or false,
			buildFolder = main.buildPath,
		}
		local build = buildIsOpen()
		if build then
			status.build = buildSummary(build)
		end
		return status
	end,
}

T.Tool {
	name = "builds_list",
	title = "List saved builds",
	description = "Lists the builds saved in Path of Building's builds folder with their class, ascendancy and level, as the build "
		.. "screen shows them. Without search it lists one folder (the top one unless 'folder' is given); with search it looks "
		.. "through every folder with PoB's own filter (words match the name, folder or class; 'class:Witch' matches the class or "
		.. "ascendancy only). Pass a build's 'path' to build_open to open it.",
	readOnly = true,
	idempotent = true,
	needsBuild = false,
	input = {
		folder = { type = "string", description = "Folder inside the builds folder, for example 'Leveling/'. Default: the top folder." },
		search = { type = "string", description = "Filter text, as in PoB's build list search box." },
		sort = { type = "string", enum = { "name", "class", "edited", "level" }, description = "Sort order (default name; edited = most recent first)." },
		limit = T.PageArgs(50).limit,
		offset = T.PageArgs(50).offset,
	},
	run = function(args)
		local folder = buildFolderPath(args.folder, "folder")
		if folder ~= "" and not folder:match("/$") then
			folder = folder .. "/"
		end
		local index = buildListHelpers.ScanFolder("")
		local list = buildListHelpers.FilterList(index, folder, args.search)
		buildListHelpers.SortList(list, (args.sort or "name"):upper())
		local entries = { }
		for _, entry in ipairs(list) do
			if entry.folderName then
				t_insert(entries, { type = "folder", name = entry.folderName, path = entry.subPath .. entry.folderName .. "/" })
			else
				t_insert(entries, {
					type = "build",
					name = entry.buildName,
					path = entry.subPath .. entry.fileName,
					class = entry.className,
					ascendancy = entry.ascendClassName ~= "None" and entry.ascendClassName or nil,
					level = entry.level,
				})
			end
		end
		local page, paging = T.Page(entries, args, 50)
		return { buildFolder = main.buildPath, folder = folder, entries = page, page = paging }
	end,
}

T.Tool {
	name = "build_export",
	title = "Export the build",
	description = "Returns the open build as a Path of Building share code (what Import/Export's Generate button makes; other PoB "
		.. "users can import it) or as the XML PoB saves, in pages of characters (offset, next_offset). Includes unsaved changes. "
		.. "Nothing is uploaded.",
	readOnly = true,
	idempotent = true,
	-- The share code comes whole; real PoE2 builds measured 12 to 18 KB.
	maxBytes = 128 * 1024,
	input = {
		format = { type = "string", enum = { "code", "xml" }, description = "code (default) or xml." },
		offset = { type = "integer", minimum = 0, description = "For xml: character to start from, for the next page (next_offset)." },
		limit = { type = "integer", minimum = 1000, maximum = PAGE_CHARS, description = s_format("For xml: characters to return (default %d).", PAGE_CHARS) },
	},
	run = function(args)
		local xml = T.Build():SaveDB("code")
		if not xml then
			T.Fail("Path of Building could not compose the build.")
		end
		if args.format == "xml" then
			local offset = args.offset or 0
			local limit = args.limit or PAGE_CHARS
			local result = { format = "xml", length = #xml, offset = offset, xml = xml:sub(offset + 1, offset + limit) }
			if offset + limit < #xml then
				result.next_offset = offset + limit
			end
			return result
		end
		return { format = "code", code = encodeBuildCode(xml) }
	end,
}

-- The notes stored in build XML; the Notes tab keeps the last text of <Notes>.
local function notesFromXML(xmlText)
	local dbXML = common.xml.ParseXML(xmlText)
	local notes = ""
	for _, node in ipairs(dbXML[1]) do
		if type(node) == "table" and node.elem == "Notes" then
			for _, child in ipairs(node) do
				if type(child) == "string" then
					notes = child
				end
			end
		end
	end
	return notes
end

local function notesResult(text, args, source)
	text = text:gsub("\r\n", "\n")
	if not args.keep_colors then
		text = clean(text)
	end
	local offset = args.offset or 0
	local limit = args.limit or PAGE_CHARS
	local result = { source = source, length = #text, offset = offset, notes = text:sub(offset + 1, offset + limit) }
	if offset + limit < #text then
		result.next_offset = offset + limit
	end
	if not text:match("%S") then
		result.note = "This build has no notes."
	end
	return result
end

T.Tool {
	name = "build_notes",
	title = "Read build notes",
	description = "Reads a build's notes (Notes tab), where guide authors usually explain levelling steps, gear priorities and how "
		.. "to play. Without a source it reads the open build (with unsaved edits); 'path' reads a saved build, 'code' a build share "
		.. "code or XML, and 'link' a build link (Path of Building downloads it), all without opening them. PoB colour codes are "
		.. "removed unless keep_colors is true. Long notes come in pages of characters (offset, next_offset).",
	readOnly = true,
	idempotent = true,
	needsBuild = false,
	input = {
		path = { type = "string", description = "A saved build, as builds_list returns it." },
		code = { type = "string", maxLength = 2000000, description = "A build share code or build XML." },
		link = { type = "string", maxLength = 500, description = "A build link, for example https://pobb.in/abc123." },
		keep_colors = { type = "boolean", description = "Keep PoB colour codes (^1-^9, ^xRRGGBB) in the text (default false)." },
		offset = { type = "integer", minimum = 0, description = "Character to start from, for the next page (next_offset)." },
		limit = { type = "integer", minimum = 1000, maximum = PAGE_CHARS, description = s_format("Characters to return (default %d).", PAGE_CHARS) },
	},
	run = function(args)
		if (args.path and 1 or 0) + (args.code and 1 or 0) + (args.link and 1 or 0) > 1 then
			T.Fail("Give at most one of path, code or link.")
		end
		if args.path then
			local relative, xml = readSavedBuild(args.path)
			return notesResult(notesFromXML(T.CheckBuildXML(xml)), args, relative)
		elseif args.code then
			return notesResult(notesFromXML(decodeBuildCode(args.code)), args, "code")
		elseif args.link then
			local link, site = checkedLink(args.link)
			return downloadBuild(link, site, function(xml)
				return notesResult(notesFromXML(xml), args, site.label)
			end)
		end
		local build = T.Build()
		-- While the Notes tab shows colour codes, its text escapes them (NotesTab:SetShowColorCodes).
		local text = build.notesTab.controls.edit.buf:gsub("%^_x(%x%x%x%x%x%x)", "^x%1"):gsub("%^_(%d)", "^%1")
		return notesResult(text, args, "open build")
	end,
}

-- Output fields build_stats reports when no list is given: PoB-PoE2's main side bar stats.
local DEFAULT_FIELDS = {
	"CombinedDPS", "TotalDPS", "TotalDot", "TotalDotDPS", "AverageHit", "Speed", "CritChance", "CritMultiplier", "HitChance",
	"Life", "LifeUnreserved", "EnergyShield", "Mana", "ManaUnreserved", "Spirit", "SpiritUnreserved",
	"Armour", "Evasion", "EvadeChance", "DeflectionRating", "DeflectChance", "EffectiveBlockChance",
	"FireResist", "ColdResist", "LightningResist", "ChaosResist", "TotalEHP",
	"PhysicalMaximumHitTaken", "FireMaximumHitTaken", "ColdMaximumHitTaken", "LightningMaximumHitTaken", "ChaosMaximumHitTaken",
	"LifeRegenRecovery", "EffectiveMovementSpeedMod", "Str", "Dex", "Int",
}

-- A number fit for JSON (dkjson refuses NaN and infinities), rounded for reporting.
local function reportNumber(value)
	if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return nil
	end
	return round(value, 4)
end

-- Raw output values for a list of field names.
local function outputValues(output, fields)
	local values, missing = { }, { }
	for _, field in ipairs(fields) do
		local value = output[field]
		if type(value) == "number" then
			values[field] = reportNumber(value)
		elseif type(value) == "boolean" or type(value) == "string" then
			values[field] = value
		else
			t_insert(missing, field)
		end
	end
	return T.Object(values), missing
end

-- The side bar as PoB shows it (buildMode:RefreshStatList fills controls.statBox).
local function sidebarLines(build)
	local lines = { }
	for _, row in ipairs(build.controls.statBox.list) do
		if row[1] then
			local label = clean(row[1]):gsub(":$", "")
			if row[2] then
				t_insert(lines, { label = label, value = clean(row[2]) })
			elseif label:match("%S") then
				t_insert(lines, { label = label })
			end
		end
	end
	return lines
end

local function warnings(build)
	local list = { }
	for _, line in ipairs(build.controls.warnings.lines or { }) do
		t_insert(list, clean(line))
	end
	return list
end

T.Tool {
	name = "build_stats",
	title = "Build stats",
	description = "Returns the open build's stats as Path of Building calculates them: the side bar as PoB shows it (labels and "
		.. "formatted values, with the minion section), PoB's warnings, the main skill, and raw numbers for key output fields (Spirit "
		.. "included). Pass 'fields' for other raw output values by their PoB name (for example 'BleedDPS', 'IgniteDPS', 'ManaCost'); "
		.. "fields PoB did not calculate for this build are listed under 'missing'. The numbers depend on the Config tab (enemy, buffs, conditions).",
	readOnly = true,
	idempotent = true,
	input = {
		fields = { type = "array", items = { type = "string" }, maxItems = 100, description = "Output field names to return raw values for (default: key offence and defence fields)." },
		sidebar = { type = "boolean", description = "Include the formatted side bar (default true)." },
		minion = { type = "boolean", description = "Return the raw fields from the minion's output instead of the player's." },
	},
	run = function(args)
		local build = T.Build()
		build:ProcessBuildFlag()
		local output = build.calcsTab.mainOutput
		if args.minion then
			output = output.Minion
			if not output then
				T.Fail("The main skill has no minion.")
			end
		end
		local values, missing = outputValues(output, args.fields or DEFAULT_FIELDS)
		local result = {
			build = buildSummary(build),
			values = values,
			warnings = T.Array(warnings(build)),
		}
		if args.fields and missing[1] then
			result.missing = missing
		end
		if args.sidebar ~= false then
			result.sidebar = T.Array(sidebarLines(build))
		end
		return result
	end,
}

-- Text that will be shown in PoB's UI: its font only has ASCII glyphs unless a
-- Unicode font is in use, so other characters are replaced as pasted text is.
local function sanitise(text)
	if main.unicode then
		return text, false
	end
	local cleanText = sanitiseText(text)
	return cleanText, cleanText ~= text
end

-- Run what the class dropdown runs after a class is chosen (buildMode, classDrop).
local function finishClassChange(build, classId)
	build.spec:SelectClass(classId)
	build.spec:AddUndoState()
	build.spec:SetWindowTitleWithBuildClass()
	build.buildFlag = true
	build.treeTab.viewer.searchStrCached = ""
end

-- Change the class as the class dropdown does. When the tree does not reach the
-- new class, PoB asks whether to reset the tree or connect a path; classChange answers that.
-- Returns whether the class changed.
local function selectClass(build, className, classChange)
	local spec = build.spec
	local classId = spec.tree.classNameMap[className]
	if not classId then
		for name, id in pairs(spec.tree.classNameMap) do
			if name:lower() == className:lower() then
				classId = id
			end
		end
	end
	if not classId then
		local names = { }
		for name in pairs(spec.tree.classNameMap) do
			t_insert(names, name)
		end
		table.sort(names)
		T.Fail("Unknown class '%s'. Classes: %s", className, t_concat(names, ", "))
	end
	if classId == spec.curClassId then
		return false
	end
	if spec:CountAllocNodes() == 0 or spec:IsClassConnected(classId) or classChange == "reset_tree" then
		finishClassChange(build, classId)
	elseif classChange == "connect_path" then
		if not spec:ConnectToClass(classId) then
			T.Fail("Path of Building could not connect the tree to %s's start.", className)
		end
		finishClassChange(build, classId)
	else
		T.Fail("The passive tree does not reach %s's start. Path of Building asks what to do: pass class_change 'reset_tree' "
			.. "(the tree is reset) or 'connect_path' (PoB allocates a path to %s's start and keeps the tree). Ask the user which.",
			className, className)
	end
	return true
end

-- Change the ascendancy as the ascendancy dropdown does. Returns whether it changed.
local function selectAscendancy(build, ascendancyName)
	local spec = build.spec
	local ascendClassId
	local names = { }
	for id, ascendClass in pairs(spec.curClass.classes) do
		if id ~= 0 then
			t_insert(names, ascendClass.name)
		end
		if ascendClass.name:lower() == ascendancyName:lower() then
			ascendClassId = id
		end
	end
	if not ascendClassId then
		table.sort(names)
		T.Fail("%s has no ascendancy '%s'. Ascendancies: %s", spec.curClassName, ascendancyName, t_concat(names, ", "))
	end
	if ascendClassId == spec.curAscendClassId then
		return false
	end
	spec:SelectAscendClass(ascendClassId)
	spec:AddUndoState()
	spec:SetWindowTitleWithBuildClass()
	build.buildFlag = true
	return true
end

T.Tool {
	name = "build_edit",
	title = "Edit level, class and notes",
	description = "Changes the character level (as the level box does, which switches level mode to Manual), the level mode, the "
		.. "class and ascendancy (as the top bar's dropdowns do; 'None' removes the ascendancy), or the build's notes. If the passive "
		.. "tree does not reach the new class's start, Path of Building asks whether to reset the tree or connect a path: pass "
		.. "class_change with the user's choice. Changes show in the window and mark the build unsaved.",
	destructive = true,
	modifies = true,
	input = {
		level = { type = "integer", minimum = 1, maximum = 100, description = "Character level." },
		auto_level = { type = "boolean", description = "true: let PoB estimate the level from passive points (Auto mode)." },
		class = { type = "string", description = "Class name, for example 'Witch'." },
		ascendancy = { type = "string", description = "Ascendancy of the (new) class, for example 'Blood Mage', or 'None'." },
		class_change = { type = "string", enum = { "reset_tree", "connect_path" }, description = "When the tree does not reach the new class: reset the tree, or connect a path to it." },
		notes = { type = "string", maxLength = 100000, description = "Replace the notes with this text. PoB colour codes (^1-^9, ^xRRGGBB) work." },
		append_notes = { type = "string", maxLength = 100000, description = "Add this text at the end of the notes." },
	},
	run = function(args, ctx)
		local build = T.Build()
		local result = { }
		local ascendancyBefore = build.spec.curAscendClassId ~= 0 and build.spec.curAscendClassName or nil
		if args.class and selectClass(build, args.class, args.class_change) then
			ctx:Changed()
			if ascendancyBefore and not args.ascendancy then
				-- Choosing a class clears the ascendancy, as the class dropdown does.
				result.note = s_format("The ascendancy %s was cleared with the class change; choose one of %s's with ascendancy.", ascendancyBefore, build.spec.curClassName)
			end
		end
		if args.ascendancy and selectAscendancy(build, args.ascendancy) then
			ctx:Changed()
		end
		if args.level and (args.level ~= build.characterLevel or build.characterLevelAutoMode) then
			build.controls.characterLevel:SetText(tostring(args.level), true)
			ctx:Changed()
		end
		if args.auto_level ~= nil and args.auto_level ~= build.characterLevelAutoMode then
			build.controls.levelScalingButton.onClick()
			ctx:Changed()
		end
		if args.notes or args.append_notes then
			local edit = build.notesTab.controls.edit
			build.notesTab:SetShowColorCodes(false)
			local text = args.notes or edit.buf
			if args.append_notes then
				text = text .. (text ~= "" and "\n" or "") .. args.append_notes
			end
			local cleanText, changed = sanitise(text)
			edit:SetText(cleanText)
			if changed then
				result.note = "Characters Path of Building cannot display were replaced."
			end
			ctx:Changed()
		end
		build:ProcessBuildFlag()
		result.level = build.characterLevel
		result.levelMode = build.characterLevelAutoMode and "auto" or "manual"
		result.build = buildSummary(build)
		return result
	end,
}

local DISCARD_UNSAVED_ARG = {
	type = "boolean",
	description = "Replace the open build even though it has unsaved changes, losing them. Only pass true when the user agreed.",
}

-- Fail unless the open build may be replaced: no dialog open, and no unsaved
-- changes unless the caller discards them.
local function checkCanReplaceBuild(args)
	if main.popups[1] then
		T.Fail(T.DIALOG_OPEN)
	end
	local build = buildIsOpen()
	if build and build:HasUnsavedChanges() and not args.discard_unsaved then
		T.Fail("The build open in Path of Building (%s) has unsaved changes (%s). Save it with build_save, or ask the user; "
			.. "pass discard_unsaved: true only if they agreed to lose them.", build.buildName or "?", t_concat(unsavedParts(build), ", "))
	end
end

-- Fail unless Path of Building can open this build XML as it is: a PoE2 build
-- for the current game version, with passive trees PoB knows. Checked before
-- anything is replaced: a build PoB cannot load shows an error and closes, and an
-- older one asks to be converted.
local function checkOpenable(xml)
	T.CheckBuildXML(xml)
	for _, node in ipairs(common.xml.ParseXML(xml)[1]) do
		if type(node) == "table" and node.elem == "Build" then
			local version = node.attrib.targetVersion or legacyTargetVersion
			if version == legacyTargetVersion then
				T.Fail("This build was made for an older version of Path of Exile 2 and has to be converted; open it in Path of Building to choose.")
			elseif version ~= liveTargetVersion then
				T.Fail("This build was made for another version of Path of Building (game version %s); this one opens %s builds.", tostring(version), liveTargetVersion)
			end
		elseif type(node) == "table" and node.elem == "Tree" then
			for _, spec in ipairs(node) do
				if type(spec) == "table" and spec.elem == "Spec" and spec.attrib.treeVersion and not treeVersions[spec.attrib.treeVersion] then
					T.Fail("This build uses a passive tree version Path of Building does not know (%s); it may need a newer Path of Building.", spec.attrib.treeVersion)
				end
			end
		end
	end
	return xml
end

-- Switch Path of Building to a build now, as the next frame would, and check it opened.
-- Call it only once everything the switch depends on was checked. If PoB still
-- fails to open it, the build that was open is put back.
local function switchToBuild(...)
	local current = buildIsOpen()
	local previous
	if current then
		previous = { dbFileName = current.dbFileName, buildName = current.buildName, unsaved = current:HasUnsavedChanges() }
		previous.xml = previous.unsaved and current:SaveDB("code") or nil
		-- Dev Mode saves a build when it closes; the caller decided this one may be replaced
		-- (no unsaved changes, or the user chose to lose them), so nothing is written.
		current.abortSave = true
	end
	main:SetMode("BUILD", ...)
	main:ProcessModeChange()
	local build = buildIsOpen()
	if build then
		return build
	end
	if not previous then
		T.Fail("Path of Building could not open the build.")
	end
	-- Reopen the previous build: from its file, or with its unsaved changes as they were.
	main:SetMode("BUILD", previous.dbFileName or false, previous.buildName, previous.xml)
	main:ProcessModeChange()
	T.Fail(buildIsOpen() and "Path of Building could not open the build; the build that was open was put back."
		or "Path of Building could not open the build, nor reopen the one that was open.")
end

-- What identifies the open build and whether it has unsaved changes, to tell
-- whether the user changed it while a download ran.
local function openBuildState()
	local build = buildIsOpen()
	return build and { build = build, file = build.dbFileName, name = build.buildName, unsaved = build:HasUnsavedChanges() } or { }
end


T.Tool {
	name = "build_open",
	title = "Open a build",
	description = "Replaces the build open in Path of Building with another, as opening it from the build list or Import/Export "
		.. "does. Give exactly one source: 'path' (a saved build, as builds_list returns it), 'code' (a build share code or build "
		.. "XML), 'link' (a build link from a site Path of Building supports; it downloads it) or 'new' (an empty build). It refuses "
		.. "while the open build has unsaved changes unless discard_unsaved is true, which you may only pass when the user agreed "
		.. "to lose them. A build that cannot be opened leaves the open one as it was. Builds opened from a code, link or 'new' have "
		.. "no file until build_save names them.",
	destructive = true,
	needsBuild = false,
	replacesBuild = true,
	openWorld = true,
	input = {
		path = { type = "string", description = "A build file inside the builds folder, for example 'Leveling/My Witch.xml'." },
		code = { type = "string", maxLength = 2000000, description = "A build share code, or build XML." },
		link = { type = "string", maxLength = 500, description = "A build link, for example https://pobb.in/abc123." },
		new = { type = "boolean", description = "Open a new empty build." },
		name = { type = "string", maxLength = 100, description = "Name for a build opened from a code, link or 'new' (default 'Imported build' / 'Unnamed build')." },
		discard_unsaved = DISCARD_UNSAVED_ARG,
	},
	run = function(args)
		local sources = (args.path and 1 or 0) + (args.code and 1 or 0) + (args.link and 1 or 0) + (args.new and 1 or 0)
		if sources ~= 1 then
			T.Fail("Give exactly one of path, code, link or new.")
		end
		if args.path and args.name then
			T.Fail("A saved build keeps its file name; leave out name, or save it under another name with build_save afterwards.")
		end
		checkCanReplaceBuild(args)
		local name = args.name and (sanitise(args.name)) or nil
		if args.path then
			local relative, xml = readSavedBuild(args.path)
			checkOpenable(xml)
			local build = switchToBuild(main.buildPath .. relative, relative:match("([^/]+)%.[xX][mM][lL]$"))
			return { opened = buildSummary(build) }
		elseif args.code then
			local xml = checkOpenable(decodeBuildCode(args.code))
			local build = switchToBuild(false, name or "Imported build", xml)
			return { opened = buildSummary(build) }
		elseif args.link then
			local link, site = checkedLink(args.link)
			local before = openBuildState()
			return downloadBuild(link, site, function(xml)
				-- The agreement to replace the build covered it as it was: if the user opened
				-- another build or made new changes while the download ran, ask again.
				local now = openBuildState()
				if now.build ~= before.build or now.file ~= before.file or now.name ~= before.name or (now.unsaved and not before.unsaved) then
					T.Fail("The open build changed while the build downloaded; nothing was replaced. Check with the user and try again.")
				end
				checkCanReplaceBuild(args)
				checkOpenable(xml)
				local build = switchToBuild(false, name or "Imported build", xml, false, link)
				return { opened = buildSummary(build), source = site.label }
			end)
		end
		local build = switchToBuild(false, name or "Unnamed build")
		return { opened = buildSummary(build) }
	end,
}

T.Tool {
	name = "build_save",
	title = "Save the build",
	description = "Saves the open build, like PoB's Save and Save As. Without 'name' it saves to the build's own file (a build "
		.. "opened from a code, link or 'new' has none: give a name). With 'name' it saves under that name in the builds folder "
		.. "(optionally in 'folder') and the window then works on that file. It never replaces a different existing file unless "
		.. "overwrite is true. This is the only tool that writes build files.",
	destructive = true,
	idempotent = true,
	input = {
		name = { type = "string", maxLength = 100, description = "Save as this build name (the file name without .xml)." },
		folder = { type = "string", description = "Folder inside the builds folder for 'name' (must exist). Default: the build's current folder, or the top folder." },
		overwrite = { type = "boolean", description = "Allow replacing an existing different build file with the same name." },
	},
	run = function(args)
		local build = T.Build()
		if main.popups[1] then
			-- For example "Save Changes": its Save As would then go on to close or replace the build.
			T.Fail(T.DIALOG_OPEN)
		end
		if args.folder and not args.name then
			T.Fail("A folder is only used with a name: give the name to save the build under in that folder.")
		end
		local previousFile, previousName, previousSubPath = build.dbFileName, build.buildName, build.dbFileSubPath
		if args.name then
			-- The characters Save As removes from names.
			local name = (sanitise(args.name)):gsub("[\\/:%*%?\"<>|%c]", "")
			if not name:match("%S") then
				T.Fail("name must contain characters a file name can have")
			end
			local folder = args.folder and buildFolderPath(args.folder, "folder") or (build.dbFileSubPath or "")
			if folder ~= "" and not folder:match("/$") then
				folder = folder .. "/"
			end
			if folder ~= "" and not NewFileSearch(main.buildPath .. folder:gsub("/$", ""), true) then
				T.Fail("There is no folder '%s' in the builds folder.", folder)
			end
			local fileName = main.buildPath .. folder .. name .. ".xml"
			local existing = io.open(fileName, "r")
			if existing then
				existing:close()
				if fileName ~= build.dbFileName and not args.overwrite then
					T.Fail("A build named '%s' already exists in that folder. Choose another name, or pass overwrite: true if the user wants to replace it.", name)
				end
			end
			build.dbFileName = fileName
			build.buildName = name
			build.dbFileSubPath = folder
		elseif not build.dbFileName then
			T.Fail("This build has no file yet (it was opened from a code, a link or as new). Give a name to save it.")
		end
		-- A save started here never carries out an action the user chose in a dialog.
		build.actionOnSave = nil
		if build:SaveDBFile() then
			local failedFile = build.dbFileName
			build.dbFileName, build.buildName, build.dbFileSubPath = previousFile, previousName, previousSubPath
			T.Fail("Path of Building could not write %s; check the folder exists and is writable.", failedFile)
		end
		build.spec:SetWindowTitleWithBuildClass()
		return { saved = (build.dbFileSubPath or "") .. build.buildName .. ".xml", build = buildSummary(build) }
	end,
}

-- Builds from codes, links and the builds folder, checked as build_open checks them; the Compare tools use them too.
T.BuildSources = {
	DecodeCode = decodeBuildCode,
	CheckedLink = checkedLink,
	Download = downloadBuild,
	ReadSaved = readSavedBuild,
}

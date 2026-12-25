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
	-- As the side bar names it: a Companion or Spectre gem's effect is shared by every group that uses
	-- the gem, and the reservation calculation writes the last group's monster into its name.
	local name = build.calcsTab.calcs.getActiveSkillDisplayName(skill)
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

-- A path below the builds folder, refusing anything that could leave it, and any other spelling of a path: the checks for
-- the open build's file and for a folder moved into itself compare the text.
local function buildFolderPath(relative, what)
	relative = (relative or ""):gsub("\\", "/"):gsub("/+", "/"):gsub("^/", "")
	if relative:match("%.%.") or relative:match(":") then
		T.Fail("%s must be a path inside the builds folder, without '..' or a drive", what)
	end
	-- Windows opens Leveling/A.xml for "Leveling/./A.xml" and "Leveling./A.xml" too
	if relative:find("./", 1, true) then
		T.Fail("%s cannot contain './'; give it as builds_list returns it.", what)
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
		.. "overwrite is true. Only this tool writes the open build to its file (builds_manage copies and moves saved files).",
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

-- The first entries of a list, and how many more there are.
local function listed(entries, most)
	local shown = { }
	for i = 1, math.min(#entries, most) do
		t_insert(shown, entries[i])
	end
	return t_concat(shown, ", ") .. (#entries > most and s_format(" and %d more", #entries - most) or "")
end

-- Run fn(...), a Path of Building function that reports in a message dialog (main:CopyFolder and main:MoveFolder a
-- failure, the Import/Export tab's planner imports what they skipped); returns the dialog's lines, if it opened one.
local function dialogLines(fn, ...)
	local top = main.popups[1]
	fn(...)
	local popup = main.popups[1]
	if popup and popup ~= top then
		local lines = { }
		for _, control in ipairs(popup.controls) do
			if type(control.label) == "string" then
				t_insert(lines, clean(control.label))
			end
		end
		return lines
	end
end

------------------------------------------------------------------------------
-- The Import/Export tab's export to the in-game build planner (Modules/BuildExportPoE2).

local BuildExportPoE2 = require("Modules.BuildExportPoE2")

-- What a .build file does not hold, as Modules/BuildExportPoE2 writes it.
local PLANNER_LEFT_OUT = {
	"the Configuration tab, the character level and the main skill",
	"the items themselves: each slot gets only a note (its own note, or the item's name and mods as text with generated_item_text); jewels are left out",
	"gem levels and quality, except as a gem's note text ('Level 20, 20% Quality')",
	"disabled skill groups and gems, and every active skill of a group but the one chosen",
	"the attribute chosen on attribute passives, but as the note of one without a note of its own ('Allocate Strength'), which build_import_planner reads back",
	"the choice made on passives with choices (quest rewards, ascendancy passives such as Lessons in War)",
}

-- Text for the planner file as the tab's boxes take it: one line, or lines for the description.
local function plannerText(text, what, multiline)
	if text == nil then
		return nil
	end
	text = text:gsub("\r\n", "\n")
	if (multiline and text:find("[%z\1-\8\11-\31\127]")) or (not multiline and text:find("%c")) then
		T.Fail("%s cannot contain %s or other control characters.", what, multiline and "them (tabs and line breaks are fine)" or "line breaks, tabs")
	end
	return text
end

-- Fail if a skill set has gems Path of Building does not know (no gem data) next to a gem the export writes:
-- Modules/BuildExportPoE2 raises an error on them (old builds keep gems since renamed or removed).
local function checkPlannerGems(skillsTab, skillSetId)
	local skillSet = skillsTab.skillSets[skillSetId]
	local unknown = { }
	for index, group in ipairs(skillSet and skillSet.socketGroupList or { }) do
		local written = false
		for _, gem in ipairs(group.enabled ~= false and group.gemList or { }) do
			written = written or (gem.gemData and gem.gemData.gameId ~= nil)
		end
		for _, gem in ipairs(written and group.gemList or { }) do
			if gem.enabled ~= false and not gem.gemData then
				t_insert(unknown, s_format("'%s' in skill group %d", gem.nameSpec or "?", index))
			end
		end
	end
	if unknown[1] then
		T.Fail("Path of Building's planner export fails on gems it does not know: %s, in skill set '%s'. Remove or replace them in the "
			.. "Skills tab first (skills_set), or export another skill set; nothing was written.", t_concat(unknown, ", "), T.Title(skillSet))
	end
end

local function existingFiles(paths)
	local found = { }
	for _, path in ipairs(paths) do
		local file = io.open(path, "r")
		if file then
			file:close()
			t_insert(found, path:match("([^/\\]+)$"))
		end
	end
	return found
end

-- The planner's name, author, description and item texts: the tab's choices, as its export buttons take them, with the
-- arguments given instead. An empty name box gives the build's own name rather than the box's placeholder.
local function plannerMetadata(build, args)
	local importTab = build.importTab
	local metadata = importTab:GetBuildPlannerMetadata()
	local nameBox = importTab.controls.buildPlannerBuildName.buf
	local buildName = (build.buildName and build.buildName:match("%S")) and build.buildName or metadata.name
	metadata.name = plannerText(args.name, "name") or (nameBox ~= "" and nameBox or buildName)
	metadata.author = plannerText(args.author, "author") or metadata.author
	metadata.description = plannerText(args.description, "description", true) or metadata.description
	if args.generated_item_text ~= nil then
		metadata.useGeneratedItemText = args.generated_item_text
	end
	if not metadata.name:match("%S") then
		T.Fail("Give the build a name ('name').")
	end
	return metadata
end

-- The file each loadout is written to, with the loadouts' names: every one checked before any is written, as the tab's
-- confirmation lists them.
local function loadoutFiles(build, path, loadouts)
	local paths, byPath, names = { }, { }, { }
	for _, loadout in ipairs(loadouts) do
		local loadoutSpec = BuildExportPoE2.ResolveSelection(build, loadout)
		local loadoutPath = BuildExportPoE2.LoadoutPath(path, loadout.fileName or loadout.name, loadoutSpec and loadoutSpec.treeVersion)
		if byPath[loadoutPath:lower()] then
			T.Fail("Loadouts '%s' and '%s' export to the same file (%s); rename one of them.", byPath[loadoutPath:lower()], loadout.name, loadoutPath:match("([^/\\]+)$"))
		end
		byPath[loadoutPath:lower()] = loadout.name
		checkPlannerGems(build.skillsTab, loadout.skillSetId)
		t_insert(paths, loadoutPath)
		t_insert(names, loadout.name)
	end
	return paths, names
end

-- What the export of the loadouts returns: those written, and those whose file failed (WriteAllLoadouts names each
-- failure "<file>: <why>").
local function writtenLoadouts(paths, names, written, errors)
	local result = { loadouts = { }, files = { } }
	local wasWritten = { }
	for _, writtenPath in ipairs(written) do
		wasWritten[writtenPath] = true
	end
	local failed = { }
	for index, loadoutPath in ipairs(paths) do
		local file = loadoutPath:match("([^/\\]+)$")
		if wasWritten[loadoutPath] then
			t_insert(result.loadouts, names[index])
			t_insert(result.files, file)
		else
			local why
			for _, err in ipairs(errors) do
				if err:sub(1, #file + 2) == file .. ": " then
					why = err:sub(#file + 3)
				end
			end
			t_insert(failed, { loadout = names[index], file = file, error = why or "not written" })
		end
	end
	if failed[1] then
		result.failed = failed
		result.note = s_format("Only %d of the %d loadouts were written (in 'loadouts' and 'files'); the files in 'failed' "
			.. "were not. Check that the folder is writable, then export again with overwrite: true.", #written, #paths)
	end
	return result
end

-- "Export All Loadouts": one file per loadout, each with its own sets.
local function exportLoadouts(build, path, folder, metadata, overwrite)
	local loadouts = BuildExportPoE2.GetLoadouts(build)
	if not loadouts[1] then
		T.Fail("This build has no loadouts (the Loadouts dropdown lists none); export one tree, skill set and item set instead.")
	end
	local paths, names = loadoutFiles(build, path, loadouts)
	local existing = existingFiles(paths)
	if existing[1] and not overwrite then
		T.Fail("%d file(s) already exist in %s: %s. Choose another name, or pass overwrite: true if the user wants to replace them; nothing was written.",
			#existing, folder, t_concat(existing, ", "))
	end
	local written, errors = BuildExportPoE2.WriteAllLoadouts(build, path, metadata, loadouts)
	if not written[1] then
		T.Fail("Path of Building could not write the files, so none was written: %s. Check that the folder exists and is writable.", t_concat(errors, "; "))
	end
	return writtenLoadouts(paths, names, written, errors)
end

-- "Export Selected Sets": one file with one tree, skill set and item set (selection: their index and ids).
local function exportSelection(build, path, folder, metadata, selection, overwrite)
	checkPlannerGems(build.skillsTab, selection.skillSetId)
	if existingFiles({ path })[1] and not overwrite then
		T.Fail("A file named '%s' already exists in %s. Choose another name, or pass overwrite: true if the user wants to replace it.", path:match("([^/\\]+)$"), folder)
	end
	local written, err = BuildExportPoE2.WriteFile(build, path, metadata, selection)
	if not written then
		T.Fail("Path of Building could not write %s: %s Check that the folder exists and is writable.", path, tostring(err))
	end
	return {
		files = { written:match("([^/\\]+)$") },
		tree = T.Title(build.treeTab.specList[selection.specIndex]),
		skillSet = T.Title(build.skillsTab.skillSets[selection.skillSetId]),
		itemSet = T.Title(build.itemsTab.itemSets[selection.itemSetId]),
	}
end

T.Tool {
	name = "build_export_planner",
	title = "Export to the in-game build planner",
	description = "Writes the open build as a .build file the in-game build planner of Path of Exile 2 loads, as Import/Export's "
		.. "'Export Selected Sets' in the 'In-game build planner' section does: one passive tree, one skill set and one item set, or with all_loadouts one file "
		.. "per loadout (the Loadouts dropdown's). Without tree, skill_set and item_set it exports the active ones (what the side "
		.. "bar calculates). Files go to the folder of the tab's save location (by default the game's "
		.. "Documents/My Games/Path of Exile 2/BuildPlanner), named after the build name and the tree version. The name defaults to "
		.. "the tab's Build name box, or the build's own name when it is empty; author, description and 'Generated text for empty "
		.. "item notes' default to the tab's; the tab is left as it is. It never replaces an existing file unless overwrite is true. The build "
		.. "is not changed. The result lists the files written (in its folder), any loadouts whose file could not be written ('failed'), and what the format leaves out (configuration, level, items "
		.. "only as notes, gem levels only as text).",
	destructive = true,
	idempotent = true,
	-- Measured: about 600 bytes for one file or a real build's loadouts (most of it what the format leaves out),
	-- 6.4 KB for a build with 50 loadouts with long titles.
	maxBytes = 16 * 1024,
	input = {
		tree = { type = { "integer", "string" }, description = "The passive tree, by index or title, as tree_get lists them (default: the active tree)." },
		skill_set = { type = { "integer", "string" }, description = "The skill set: its id or title (default: the active skill set)." },
		item_set = { type = { "integer", "string" }, description = "The item set: its id or title (default: the active item set)." },
		all_loadouts = { type = "boolean", description = "Write one file per loadout, each with its own sets, as 'Export All Loadouts' does (leave out tree, skill_set and item_set)." },
		name = { type = "string", maxLength = 100, description = "The build's name in the planner, and the file's (default: the tab's Build name box, or the build's own name when it is empty)." },
		author = { type = "string", maxLength = 100, description = "The author shown in the planner (default: the tab's Author name box, 'Author' when empty)." },
		description = { type = "string", maxLength = 10000, description = "The description shown in the planner (default: the tab's)." },
		generated_item_text = { type = "boolean", description = "For items without a note, write their name and mods as the note (default: the tab's check box, on unless the build turned it off)." },
		overwrite = { type = "boolean", description = "Replace files that already exist. Only pass true when the user agreed." },
	},
	run = function(args)
		local build = T.Build()
		if args.all_loadouts and (args.tree ~= nil or args.skill_set ~= nil or args.item_set ~= nil) then
			T.Fail("all_loadouts writes each loadout with its own sets; leave out tree, skill_set and item_set, or leave out all_loadouts to choose them.")
		end
		local metadata = plannerMetadata(build, args)
		-- Not the tab's dropdowns, which go back to the first of each whenever the sets change: the sets the side bar calculates.
		-- One statement each: their order decides which refusal comes first, and Lua promises none inside a table constructor.
		local specIndex = args.tree ~= nil and T.FindTree(build, args.tree) or build.treeTab.activeSpec
		local skillSetId = args.skill_set ~= nil and T.FindSet(build, "skill", args.skill_set) or build.skillsTab.activeSkillSetId
		local itemSetId = args.item_set ~= nil and T.FindSet(build, "item", args.item_set) or build.itemsTab.activeItemSetId
		local selection = { specIndex = specIndex, skillSetId = skillSetId, itemSetId = itemSetId }
		-- The folder of the tab's save location (its path box), as the tab names the file.
		local pathBox = build.importTab.controls.poe2ExportPath.buf
		local treeVersion = build.treeTab.specList[selection.specIndex].treeVersion
		local path = BuildExportPoE2.BuildPath(metadata.name, treeVersion, pathBox ~= "" and pathBox or nil)
		local folder = path:match("^(.*[/\\])") or ""
		local result
		if args.all_loadouts then
			result = exportLoadouts(build, path, folder, metadata, args.overwrite)
		else
			result = exportSelection(build, path, folder, metadata, selection, args.overwrite)
		end
		result.name, result.folder, result.leftOut = metadata.name, folder, PLANNER_LEFT_OUT
		return result
	end,
}

-- The .build files the tab's list shows come in pages of this many (at most PLANNER_FILES_MAX).
local PLANNER_FILES_PAGE = 50
local PLANNER_FILES_MAX = 100

-- The folder of the tab's save location, whose .build files its Refresh lists (ImportTab:RefreshBuildPlannerFiles).
local function plannerFolder(importTab)
	return importTab.controls.poe2ExportPath.buf:match("^(.*[/\\])") or BuildExportPoE2.DefaultDir()
end

-- The entry of the .build files a client names: by its name as the tab's list shows it, with or without ".build".
local function findPlannerFile(files, ref)
	local wanted = ref:lower():gsub("%.build$", "")
	local names = { }
	for _, entry in ipairs(files) do
		if entry.label:lower() == wanted then
			return entry
		end
		t_insert(names, entry.label)
	end
	T.Fail("The build planner folder has no file '%s'. Its .build files: %s.", ref, names[1] and listed(names, 20) or "none")
end

-- Measured: with names as long as a file name can be (249 characters and ".build"), a page of 50 files 12.7 KB and of
-- 100 files 25.3 KB (200 files of 45 characters were 10.1 KB); a real build's tree and skills (a level 93 Blood Mage's,
-- written by build_export_planner), 1.1 KB.
T.Tool {
	name = "build_import_planner",
	title = "Import from the in-game build planner",
	description = "Adds a passive tree or skills from a .build file of the in-game build planner to the open build, as Import/Export's "
		.. "'Import Tree' and 'Import Skills' in the 'In-game build planner' section do. Without 'file' it lists the .build files in the "
		.. "folder of the tab's save location (by default the game's Documents/My Games/Path of Exile 2/BuildPlanner), as the tab's "
		.. "list does after Refresh, leaving that list as it is. With 'file', one of them: 'tree' adds the file's passive tree as a new tree, titled with the file's "
		.. "name for the build, and makes it active; 'skills' adds its skills as a new skill set and makes it active; give one or both. "
		.. "As the window does: the class comes from the file's ascendancy, or is guessed from the passives (the active tree's class "
		.. "first); passives Path of Building does not know, or that do not connect to the class start, are skipped; only the "
		.. "passives and skills still planned at the plan's highest level are taken; attribute passives take the attribute their "
		.. "note recommends, or Strength; gems get the Skills tab's default level and quality, and unknown gems are "
		.. "skipped. The file holds no items, configuration or choices on passives with choices (quest rewards with a choice come "
		.. "in without one; tree_set gives it). The result lists the new tree and skill set and Path of Building's warnings about "
		.. "what it skipped. The build's other trees and skill sets are left as they are. As in the window, the new skill set adds a "
		.. "step to the Skills tab's undo (Ctrl+Z); the new tree, as other tree list changes, has no undo.",
	modifies = true,
	usesDialog = true,
	maxBytes = 32 * 1024,
	input = {
		file = { type = "string", maxLength = 300, description = "A .build file in the build planner folder, by its name as the list shows it (with or without .build)." },
		tree = { type = "boolean", description = "Add the file's passive tree as a new tree, as 'Import Tree'." },
		skills = { type = "boolean", description = "Add the file's skills as a new skill set, as 'Import Skills'." },
		limit = T.PageArgs(PLANNER_FILES_PAGE, PLANNER_FILES_MAX).limit,
		offset = T.PageArgs(PLANNER_FILES_PAGE, PLANNER_FILES_MAX).offset,
	},
	run = function(args, ctx)
		local build = T.Build()
		local importTab = build.importTab
		if not args.file then
			if args.tree or args.skills then
				T.Fail("Give the .build file to import from ('file'); without it the files are listed.")
			end
			-- As the tab's Refresh lists them, leaving its list as it is
			local dir = plannerFolder(importTab)
			local names = { }
			for _, entry in ipairs(BuildExportPoE2.ListBuildFiles(dir)) do
				t_insert(names, entry.label)
			end
			local files, page = T.Page(names, args, PLANNER_FILES_PAGE, PLANNER_FILES_MAX)
			return { folder = dir, files = files, page = page }
		end
		if not (args.tree or args.skills) then
			T.Fail("Say what to import from '%s': 'tree', 'skills' or both.", args.file)
		end
		local entry = findPlannerFile(BuildExportPoE2.ListBuildFiles(plannerFolder(importTab)), args.file)
		-- The file read as the tab's imports read it, so that one it cannot read changes nothing
		local _, err = BuildExportPoE2.ReadFile(entry.path)
		if err then
			T.Fail("Path of Building could not read '%s': %s", entry.label, err)
		end
		local result = { file = entry.label, warnings = { } }
		local function addWarnings(lines)
			for _, line in ipairs(lines or { }) do
				t_insert(result.warnings, line)
			end
		end
		if args.tree then
			addWarnings(dialogLines(importTab.ImportBuildPlannerTree, importTab, entry.path))
			ctx:Changed()
			local spec = build.spec
			result.tree = {
				index = build.treeTab.activeSpec,
				title = T.Title(spec),
				class = spec.curClassName,
				ascendancy = spec.curAscendClassId ~= 0 and spec.curAscendClassName or nil,
				points = (spec:CountAllocNodes()),
			}
		end
		if args.skills then
			addWarnings(dialogLines(importTab.ImportBuildPlannerSkills, importTab, entry.path))
			ctx:Changed()
			local skillsTab = build.skillsTab
			local skillSet = skillsTab.skillSets[skillsTab.activeSkillSetId]
			result.skillSet = { id = skillsTab.activeSkillSetId, title = T.Title(skillSet), skillGroups = #skillSet.socketGroupList }
		end
		result.warnings = T.Array(result.warnings)
		return result
	end,
}

------------------------------------------------------------------------------
-- The build list's New Folder, Copy, Rename, Move and Delete (Modules/BuildList, Classes/BuildListControl).

-- A path inside the builds folder as builds_manage takes it: no wildcards, nor characters a file name cannot have.
local function managedPath(path, what)
	local relative = buildFolderPath(path, what)
	if relative:find("[%*%?\"<>|%c]") then
		T.Fail("%s cannot contain * ? \" < > | or control characters.", what)
	end
	return relative
end

-- Whether a folder exists below the builds folder ("" is the builds folder).
local function folderExists(relative)
	relative = relative:gsub("/+$", "")
	return relative == "" or NewFileSearch(main.buildPath .. relative, true) ~= nil
end

local function fileExists(relative)
	local file = io.open(main.buildPath .. relative, "r")
	if file then
		file:close()
		return true
	end
	return false
end

-- The build or folder a path names: isFolder, parent ("Leveling/"), name (without .xml), relative.
local function managedEntry(path)
	if type(path) ~= "string" or not path:match("%S") then
		T.Fail("Give the 'path' of the build or folder, as builds_list returns it.")
	end
	local relative = managedPath(path, "path"):gsub("/+$", "")
	if relative == "" then
		T.Fail("That is the builds folder itself; give a build or a folder inside it.")
	end
	local parent, name = relative:match("^(.-)([^/]+)$")
	local isXml = name:lower():match("%.xml$")
	if not isXml and folderExists(relative) then
		return { isFolder = true, parent = parent, name = name, relative = relative .. "/" }
	end
	local fileName = isXml and name or name .. ".xml"
	if fileExists(parent .. fileName) and not folderExists(parent .. fileName) then
		return { parent = parent, name = (fileName:gsub("%.[xX][mM][lL]$", "")), relative = parent .. fileName }
	end
	T.Fail("There is no build or folder '%s' in the builds folder; use builds_list to find it.", path)
end

-- A folder to put something in, checked to exist: "" for the builds folder, or "Leveling/".
local function destinationFolder(folder)
	local relative = managedPath(folder, "folder"):gsub("/+$", "")
	if not folderExists(relative) then
		T.Fail("There is no folder '%s' in the builds folder.", folder)
	end
	return relative == "" and "" or relative .. "/"
end

-- A new name as the build list's name boxes take it (they leave out characters a file name cannot have).
local function entryName(name)
	if name == nil then
		return nil
	end
	local cleanName = (sanitise(name)):gsub("[\\/:%*%?\"<>|%c]", ""):gsub("^%s+", ""):gsub("%s+$", "")
	if not cleanName:match("%S") then
		T.Fail("name must contain characters a file name can have.")
	elseif cleanName:find("..", 1, true) then
		T.Fail("name cannot contain '..'.")
	end
	return cleanName
end

-- The open build's file, relative to the builds folder, in lower case; nil without one.
local function openBuildFile()
	local build = buildIsOpen()
	if not build or not build.dbFileName then
		return nil
	end
	local file = build.dbFileName:gsub("\\", "/"):lower()
	local root = main.buildPath:gsub("\\", "/"):lower()
	if file:sub(1, #root) == root then
		return file:sub(#root + 1)
	end
end

-- Fail if the entry is the open build's file or a folder holding it: the build list renames, moves and deletes
-- files only while no build is open, and the open build would go on saving to its old file.
local function checkNotOpen(entry)
	local open = openBuildFile()
	local own = entry.relative:lower()
	if open and (open == own or (entry.isFolder and open:sub(1, #own) == own)) then
		T.Fail("%s the build open in Path of Building (%s). Path of Building renames, moves and deletes builds from its build list, "
			.. "with no build open: open another build first (or copy it instead).", entry.isFolder and ("The folder '" .. entry.relative .. "' holds") or ("'" .. entry.relative .. "' is"), buildIsOpen().buildName)
	end
end

-- What a folder holds, files first, then each folder and what it holds.
local function folderContents(relative, list)
	list = list or { }
	local folders = { }
	local handle = NewFileSearch(main.buildPath .. relative .. "*", true)
	while handle do
		t_insert(folders, handle:GetFileName())
		if not handle:NextFile() then
			break
		end
	end
	handle = NewFileSearch(main.buildPath .. relative .. "*")
	while handle do
		t_insert(list, relative .. handle:GetFileName())
		if not handle:NextFile() then
			break
		end
	end
	for _, folder in ipairs(folders) do
		t_insert(list, relative .. folder .. "/")
		folderContents(relative .. folder .. "/", list)
	end
	return list
end

-- Fail unless nothing has this path yet.
local function checkFree(relative)
	if fileExists(relative) or folderExists(relative) then
		T.Fail("'%s' already exists in the builds folder; choose another name or folder. Nothing was changed.", relative)
	end
end

-- Show the change in the build list when it is open, as the list's own buttons do.
local function refreshBuildList()
	local listMode = main.modes["LIST"]
	if main.mode ~= "LIST" or not listMode.initialised then
		return
	end
	if listMode.subPath ~= "" and not folderExists(listMode.subPath) then
		listMode.controls.buildList.controls.path:SetSubPath("")
	end
	listMode:BuildList()
end

local function fileFailure(fmt, ...)
	T.Fail("Path of Building could not " .. fmt, ...)
end

-- Where an entry goes, checked to be inside the builds folder, another place than now, and free: into a folder and under a
-- name as the client gives them, or nil to keep the entry's own. A rename or move of the open build's file, or of a folder
-- it is in, is refused here (checkNotOpen). Returns the path relative to the builds folder (a folder's without its final
-- slash) and the folder it is in.
local function newPlace(entry, action, folder, name)
	local parent = folder and destinationFolder(folder) or entry.parent
	name = entryName(name) or entry.name
	if not entry.isFolder then
		name = name:gsub("%.[xX][mM][lL]$", "")
		if not name:match("%S") then
			T.Fail("Give a name before '.xml'.")
		end
	end
	if action ~= "copy" then
		checkNotOpen(entry)
	end
	if parent:lower() == entry.parent:lower() and name == entry.name then
		T.Fail(action == "copy" and "Give the copy a new 'name' or another 'folder'."
			or action == "move" and "'%s' is already in that folder." or "'%s' already has that name.", entry.relative)
	end
	if entry.isFolder and parent:lower():sub(1, #entry.relative) == entry.relative:lower() then
		T.Fail("A folder cannot be %s into itself.", action == "copy" and "copied" or "moved")
	end
	local relative = managedPath(parent .. name .. (entry.isFolder and "" or ".xml"), "name")
	-- A rename that only changes the case of the name finds its own file on Windows.
	if relative:lower() ~= entry.relative:lower():gsub("/$", "") then
		checkFree(relative)
	end
	return relative, parent
end

-- What copy, rename and move return.
local function placed(entry, relative, note)
	return { from = entry.relative, path = relative .. (entry.isFolder and "/" or ""), note = note }
end

-- Rename or move an entry on the disk in one step.
local function renameEntry(entry, action, relative)
	local done, msg = os.rename(main.buildPath .. entry.relative:gsub("/$", ""), main.buildPath .. relative)
	if not done then
		fileFailure("%s '%s': %s", action, entry.relative, tostring(msg))
	end
end

-- builds_manage's actions: each takes the arguments and returns what the result says.
local MANAGE_ACTIONS = { }

function MANAGE_ACTIONS.new_folder(args)
	local name = entryName(args.name) or T.Fail("Give the new folder's 'name'.")
	local parent = args.folder and destinationFolder(args.folder) or ""
	local relative = managedPath(parent .. name, "name")
	checkFree(relative)
	local done, msg = MakeDir(main.buildPath .. relative)
	if not done then
		fileFailure("create the folder '%s': %s", relative, tostring(msg))
	end
	return { path = relative .. "/" }
end

function MANAGE_ACTIONS.copy(args)
	local entry = managedEntry(args.path)
	local relative = newPlace(entry, "copy", args.folder, args.name)
	local source, target = main.buildPath .. entry.relative:gsub("/$", ""), main.buildPath .. relative
	if entry.isFolder then
		local failure = dialogLines(main.CopyFolder, main, source, target)
		if failure then
			fileFailure("copy the whole folder (%s); part of it may already be copied to '%s/'; check with builds_list.", t_concat(failure, " "), relative)
		end
		return placed(entry, relative)
	end
	local done, msg = copyFile(source, target)
	if not done then
		fileFailure("copy the build: %s", tostring(msg))
	end
	local build, note = buildIsOpen(), nil
	if openBuildFile() == entry.relative:lower() and build:HasUnsavedChanges() then
		note = "The copy is the build's saved file: the open build's unsaved changes are not in it."
	end
	return placed(entry, relative, note)
end

function MANAGE_ACTIONS.rename(args)
	local entry = managedEntry(args.path)
	if not args.name then
		T.Fail("Give the new 'name'.")
	end
	local relative = newPlace(entry, "rename", nil, args.name)
	renameEntry(entry, "rename", relative)
	return placed(entry, relative)
end

function MANAGE_ACTIONS.move(args)
	local entry = managedEntry(args.path)
	if not args.folder then
		T.Fail("Give the 'folder' to move it into ('' for the top folder).")
	end
	local relative, parent = newPlace(entry, "move", args.folder)
	if not entry.isFolder then
		renameEntry(entry, "move", relative)
		return placed(entry, relative)
	end
	local failure = dialogLines(main.MoveFolder, main, entry.name, main.buildPath .. entry.parent, main.buildPath .. parent)
	if failure then
		fileFailure("move the whole folder (%s); part of it may already be moved to '%s/'; check both folders with builds_list.", t_concat(failure, " "), relative)
	end
	return placed(entry, relative)
end

function MANAGE_ACTIONS.delete(args)
	local entry = managedEntry(args.path)
	checkNotOpen(entry)
	local contents = entry.isFolder and folderContents(entry.relative) or { }
	if not args.user_agreed then
		if contents[1] then
			T.Fail("The folder '%s' is not empty: it holds %s. Deleting it removes it and all it holds for good (no undo or recycle bin). "
				.. "Ask the user; pass user_agreed: true only if they agreed.", entry.relative, listed(contents, 20))
		end
		T.Fail("Deleting '%s' removes it for good (no undo or recycle bin). Ask the user; pass user_agreed: true only if they agreed.", entry.relative)
	end
	local full = main.buildPath .. entry.relative:gsub("/$", "")
	local result = { path = entry.relative }
	if entry.isFolder then
		RemoveDir(full, contents[1] ~= nil)
		if folderExists(entry.relative) then
			fileFailure("delete the folder '%s' (or all it holds).", entry.relative)
		end
		if contents[1] then
			local shown = { }
			for i = 1, math.min(#contents, 50) do
				t_insert(shown, contents[i])
			end
			result.deletedWith = shown
			result.deletedCount = #contents
		end
	else
		local done, msg = os.remove(full)
		if not done then
			fileFailure("delete '%s': %s", entry.relative, tostring(msg))
		end
	end
	return result
end

T.Tool {
	name = "builds_manage",
	title = "Manage saved builds",
	description = "Manages the builds folder as Path of Building's build list does: new_folder (name, in 'folder'), copy (a build or "
		.. "a folder, under a new 'name' and/or into another 'folder'), rename (new 'name'), move (into 'folder'; '' is the top "
		.. "folder) and delete. Paths are as builds_list returns them and stay inside the builds folder; nothing ever replaces an "
		.. "existing build or folder. Delete removes for good, with no undo or recycle bin: it is refused unless user_agreed is "
		.. "true, which you may only pass when the user agreed; a folder that is not empty is listed in the refusal and deleted "
		.. "with all it holds. The open build's own file (or a folder holding it) is not renamed, moved or deleted, as the build "
		.. "list only does that with no build open; copying it copies its saved file.",
	destructive = true,
	needsBuild = false,
	-- main:MoveFolder and main:CopyFolder report a failure in a message dialog, which is closed again.
	usesDialog = true,
	-- Measured: about 100 bytes; deleting a folder lists at most 50 of the entries it held (about 5 KB with long paths).
	maxBytes = 8 * 1024,
	input = {
		action = { type = "string", enum = { "new_folder", "copy", "rename", "move", "delete" }, description = "What to do." },
		path = { type = "string", description = "The build or folder, as builds_list returns it, for example 'Leveling/My Witch.xml' or 'Leveling/'." },
		name = { type = "string", maxLength = 100, description = "new_folder: the folder's name. rename: the new name. copy: the copy's name (default: the same, in another folder). Without .xml." },
		folder = { type = "string", description = "new_folder: the folder to create it in. copy and move: the folder to put it in ('' or '/' is the top folder)." },
		user_agreed = { type = "boolean", description = "delete only: the user agreed to delete it for good. Only pass true when they did." },
	},
	required = { "action" },
	run = function(args)
		local result = MANAGE_ACTIONS[args.action](args)
		result.action = args.action
		refreshBuildList()
		return result
	end,
}

------------------------------------------------------------------------------
-- The Import/Export tab's Share (buildSites.UploadBuild).

-- The sites Share uploads to: those with an upload address (ImportTab).
local function uploadSites()
	local sites = { }
	for _, site in ipairs(buildSites.websiteList) do
		if site.postUrl and site.postFields and site.codeOut then
			t_insert(sites, site)
		end
	end
	return sites
end

local function findUploadSite(name)
	local wanted = (name or "pobb.in"):lower():gsub("^%s+", ""):gsub("%s+$", "")
	local labels = { }
	for _, site in ipairs(uploadSites()) do
		if site.label:lower() == wanted or site.id:lower() == wanted then
			return site
		end
		t_insert(labels, site.label)
	end
	T.Fail("Path of Building cannot upload to '%s'. Sites: %s.", name, t_concat(labels, ", "))
end

T.Tool {
	name = "build_upload",
	title = "Upload the build",
	description = "Uploads the open build's share code (with unsaved changes) to a build site and returns its link, as Import/Export's "
		.. "Share does: pobb.in (default), Maxroll, poe.ninja or poe2db.tw. It publishes the build: anyone with the link can see "
		.. "it, and it cannot be taken down from here. It is refused unless user_agreed is true, which you may only pass when the "
		.. "user agreed to publish it. Answers when the site does (a few seconds); a site's refusal says what it answered.",
	openWorld = true,
	-- Measured: about 50 bytes.
	maxBytes = 4 * 1024,
	input = {
		site = { type = "string", description = "pobb.in (default), Maxroll, poe.ninja or poe2db.tw." },
		user_agreed = { type = "boolean", description = "The user agreed to publish the build on that site. Only pass true when they did." },
	},
	run = function(args)
		local build = T.Build()
		local site = findUploadSite(args.site)
		if not args.user_agreed then
			T.Fail("Uploading publishes the build on %s: anyone with the link can see it, and it cannot be taken down from here. "
				.. "Ask the user; pass user_agreed: true only if they agreed.", site.label)
		end
		local xml = build:SaveDB("code")
		if not xml then
			T.Fail("Path of Building could not compose the build.")
		end
		local code = encodeBuildCode(xml)
		return T.Defer(function(resolve)
			local subScriptId = buildSites.UploadBuild(code, site)
			if not subScriptId then
				return resolve(nil, "Path of Building could not start the upload.")
			end
			-- The sub-script's answer comes back as the Share button gets it.
			launch:RegisterSubScript(subScriptId, function(pasteLink, errMsg)
				if errMsg or not pasteLink then
					local answer = tostring(errMsg or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
					if answer == "" then
						return resolve(nil, s_format("%s gave no answer to the upload (the connection failed, or the site refused it without saying why). Try again later.", site.label))
					end
					if #answer > 500 then
						answer = answer:sub(1, 500) .. "..."
					end
					return resolve(nil, s_format("%s refused the upload; it answered: %s", site.label, answer))
				end
				local link = site.codeOut .. (tostring(pasteLink):gsub("^%s+", ""):gsub("%s+$", ""))
				local result = { site = site.label, link = link }
				if not link:match(site.matchURL) then
					result.note = s_format("This does not look like a %s link; it is what the site answered.", site.label)
				end
				resolve(result)
			end)
		end, 60)
	end,
}

-- Builds from codes, links and the builds folder, checked as build_open checks them; the Compare tools use them too.
T.BuildSources = {
	DecodeCode = decodeBuildCode,
	CheckedLink = checkedLink,
	Download = downloadBuild,
	ReadSaved = readSavedBuild,
}

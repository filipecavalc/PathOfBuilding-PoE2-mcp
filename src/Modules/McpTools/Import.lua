-- Path of Building
--
-- Module: MCP Tools - Import
-- Importing a character from the Path of Exile account Path of Building is signed in to, through the
-- Import/Export tab's own controls. The sign-in itself stays with the user, in the window.
--
local T = ...

local t_insert = table.insert
local t_concat = table.concat
local s_format = string.format

local configOptions = LoadModule("Modules/ConfigOptions")

local function clean(text)
	return text and (StripEscapes(tostring(text)):gsub("^%s+", ""):gsub("%s+$", ""))
end

local NOT_SIGNED_IN = "Path of Building is not signed in to Path of Exile. Ask the user to sign in with 'Authorize with "
	.. "Path of Exile' on the Import/Export tab, then try again."

-- Characters listed per page.
local LIST_PAGE = 50
local LIST_MAX = 200
local TIMEOUT_SECONDS = 120

-- The status line the Import tab shows under "Character Import".
local function statusText(importTab)
	local status = importTab.charImportStatus
	if type(status) == "function" then
		status = status()
	end
	return clean(status) or "no answer"
end

-- The tab's own download steps leave it in one of these while they wait.
local BUSY_MODES = { DOWNLOADCHARLIST = true, IMPORTING = true }

-- The import running, by its deferred call's resolve: one at a time, as the tab's check boxes and lists are shared.
local runningImport

-- A failure of the tab's download, as its status line words it; a login that was lost says what to do.
local function downloadFailure(importTab, what)
	if not (main.api and main.api.authToken) or importTab.charImportMode == "AUTHENTICATION" then
		T.Fail(NOT_SIGNED_IN)
	end
	T.Fail("Path of Building could not download %s: %s.", what, (statusText(importTab):gsub("%.+$", "")))
end

-- The Import tab, signed in and not busy; fails saying what to do otherwise.
local function readyImportTab(build)
	local importTab = build.importTab
	if not (main.api and main.api.authToken) then
		T.Fail(NOT_SIGNED_IN)
	end
	if BUSY_MODES[importTab.charImportMode] then
		T.Fail("The Import/Export tab is already downloading (%s); wait for it, then try again.", statusText(importTab))
	end
	return importTab
end

-- A character as the tab's list names it: its class as the ascendancy's name (ImportTab:DownloadCharacterList).
local function characterInfo(build, char)
	local class = char.class
	local internal = class and build.latestTree.internalAscendNameMap[class]
	return { name = char.name, class = internal and internal.ascendClass.name or class, league = char.league, level = char.level }
end

-- The tab's character list, as its League and character lists filter it.
local function characterList(build, importTab, args)
	local list, leagues = { }, { }
	for _, char in ipairs(importTab.lastCharList or { }) do
		if not args.league or char.league == args.league then
			t_insert(list, characterInfo(build, char))
		end
	end
	table.sort(list, function(a, b) return tostring(a.name):lower() < tostring(b.name):lower() end)
	for _, entry in ipairs(importTab.controls.charSelectLeague.list) do
		if entry.league then
			t_insert(leagues, entry.league)
		end
	end
	local page, paging = T.Page(list, args, LIST_PAGE, LIST_MAX)
	return { leagues = T.Array(leagues), characters = page, page = paging }
end

local function listedCharacter(importTab, name)
	for _, char in ipairs(importTab.lastCharList or { }) do
		if char.name == name then
			return char
		end
	end
end

-- Choose a character in the tab's League and character lists, as a person does; fails naming the characters.
local function selectCharacter(importTab, name)
	local found = listedCharacter(importTab, name)
	if not found then
		local names = { }
		for _, char in ipairs(importTab.lastCharList or { }) do
			t_insert(names, char.name)
		end
		table.sort(names)
		T.Fail("The account has no character '%s' (names are exact). Its characters: %s.", name, t_concat(names, ", "))
	end
	local leagueSelect = importTab.controls.charSelectLeague
	leagueSelect:SelByValue(found.league, "league")
	leagueSelect.selFunc(leagueSelect.selIndex, leagueSelect.list[leagueSelect.selIndex])
	local charSelect = importTab.controls.charSelect
	for index, entry in ipairs(charSelect.list) do
		if entry.char.name == found.name then
			charSelect.selIndex = index
			return found
		end
	end
	T.Fail("The Import/Export tab did not list '%s'.", name)
end

-- The tab's check boxes for what an import deletes and skips, by the arguments that tick them.
local CHECK_BOXES = {
	{ arg = "deleteJewels", control = "charImportTreeClearJewels", tree = true },
	{ arg = "deleteSkills", control = "charImportItemsClearSkills", items = true },
	{ arg = "deleteEquipment", control = "charImportItemsClearItems", items = true },
	{ arg = "ignoreWeaponSwap", control = "charImportItemsIgnoreWeaponSwap", items = true },
}

-- Tick or untick the boxes of the parts imported as asked, as clicks do (they have no handler of their own);
-- the others keep what the user chose. Returns the state of each box the import reads.
local function setCheckBoxes(importTab, args, withTree, withItems)
	local states = { }
	for _, box in ipairs(CHECK_BOXES) do
		local control = importTab.controls[box.control]
		if (box.tree and withTree) or (box.items and withItems) then
			if args[box.arg] ~= nil then
				control.state = args[box.arg]
			end
			states[box.arg] = control.state and true or false
		end
	end
	return states
end

-- The quest options as the Configuration tab's controls show them, to tell which an import set.
local QUEST_OPTIONS = { }
for _, varData in ipairs(configOptions) do
	if varData.var and varData.var:match("^quest") then
		t_insert(QUEST_OPTIONS, varData)
	end
end

local function questValues(configTab)
	local values = { }
	for _, varData in ipairs(QUEST_OPTIONS) do
		local value = configTab.input[varData.var]
		if varData.type == "check" then
			if value == nil then
				value = varData.defaultState
			end
			values[varData.var] = value and "Yes" or "No"
		else
			value = value == nil and varData.list[1].val or value
			for _, entry in ipairs(varData.list) do
				if entry.val == value then
					value = clean(entry.label)
				end
			end
			values[varData.var] = tostring(value)
		end
	end
	return values
end

-- The inventories ImportTab:ImportItem puts into a slot.
local IMPORTED_INVENTORIES = { Weapon = true, Offhand = true, Weapon2 = true, Offhand2 = true, Helm = true, BodyArmour = true,
	Gloves = true, Boots = true, Amulet = true, Ring = true, Ring2 = true, Ring3 = true, Belt = true, Flask = true, PassiveJewels = true,
	IncursionArmLeft = true, IncursionArmRight = true, IncursionLegLeft = true, IncursionLegRight = true }

-- What the import left out: the character's items PoB could not import (an unknown base, for example; ImportItem
-- marks the ones it imports with their id), and the mod lines of the imported items it does not understand (shown
-- in red in the window, counting for nothing).
local function audit(build, char, withTree, withItems, ignoreWeaponSwap)
	local imported = { }
	for _, item in pairs(build.itemsTab.items) do
		if item.uniqueID then
			imported[item.uniqueID] = item
		end
	end
	local missing, unsupported = { }, { }
	local function check(list)
		for _, itemData in ipairs(list or { }) do
			local skipped = ignoreWeaponSwap and (itemData.inventoryId == "Weapon2" or itemData.inventoryId == "Offhand2")
			if IMPORTED_INVENTORIES[itemData.inventoryId] and not skipped and itemData.id then
				local item = imported[itemData.id]
				if not item then
					local name = (itemData.name and itemData.name ~= "" and (itemData.name .. ", ") or "") .. tostring(itemData.typeLine)
					t_insert(missing, { inventory = itemData.inventoryId, name = clean(name) })
				else
					for _, listName in ipairs({ "enchantModLines", "runeModLines", "implicitModLines", "explicitModLines" }) do
						for _, modLine in ipairs(item[listName] or { }) do
							if modLine.extra then
								t_insert(unsupported, { item = clean(item.name), line = clean(modLine.line) })
							end
						end
					end
				end
			end
		end
	end
	if withItems then
		check(char.equipment)
	end
	if withTree then
		check(char.jewels)
	end
	return T.Array(missing), T.Array(unsupported)
end

-- Import the downloaded character as the tab's buttons do: the passive tree and jewels, then (after the
-- calculation the tree needs, as the tab's own import of a character's data) the items and skills.
local function importInto(build, importTab, char, args, withTree, withItems)
	-- The boxes are read while importing, so they are ticked as asked just before
	local boxes = setCheckBoxes(importTab, args, withTree, withItems)
	local questsBefore = questValues(build.configTab)
	local configTab = build.configTab
	local otherBefore = { configTab.input.resistancePenalty, configTab.placeholder.configBossFaceBroken }
	if withTree then
		importTab:ImportPassiveTreeAndJewels(char)
	end
	if withTree and withItems then
		build.calcsTab:BuildOutput()
	end
	if withItems then
		importTab:ImportItemsAndSkills(char)
	end
	local questOptions = { }
	if withTree then
		local after = questValues(build.configTab)
		for _, varData in ipairs(QUEST_OPTIONS) do
			if questsBefore[varData.var] ~= after[varData.var] then
				t_insert(questOptions, { var = varData.var, label = clean(varData.label), before = questsBefore[varData.var], after = after[varData.var] })
			end
		end
		-- The tree import also sets the resistance penalty from the acts the level reaches, and the broken boss faces
		if otherBefore[1] ~= configTab.input.resistancePenalty then
			t_insert(questOptions, { var = "resistancePenalty", label = "Elemental Resistance penalty", before = otherBefore[1], after = configTab.input.resistancePenalty })
		end
		if otherBefore[2] ~= configTab.placeholder.configBossFaceBroken then
			t_insert(questOptions, { var = "configBossFaceBroken", label = "Broken boss faces", before = otherBefore[2], after = configTab.placeholder.configBossFaceBroken })
		end
	end
	local missing, unsupported = audit(build, char, withTree, withItems, args.ignoreWeaponSwap == true)
	local equipped = 0
	for _, slot in pairs(build.itemsTab.slots) do
		if build.itemsTab.items[slot.selItemId] then
			equipped = equipped + 1
		end
	end
	return {
		character = characterInfo(build, char),
		imported = withTree and withItems and "tree, jewels, items and skills" or withTree and "tree and jewels" or "items and skills",
		checkBoxes = boxes,
		equippedItems = equipped,
		skillGroups = #build.skillsTab.socketGroupList,
		questOptions = T.Array(questOptions),
		itemsNotImported = missing,
		unsupportedModLines = unsupported,
	}
end

T.Tool {
	name = "import_character",
	title = "Import a Path of Exile 2 character",
	description = "Imports a character from the Path of Exile account Path of Building is signed in to, through the "
		.. "Import/Export tab's own controls, as a person does there: its League and character lists show what was picked. "
		.. "action 'list' downloads the account's characters (name, class, level, league; filter by league; in pages). action "
		.. "'import' downloads one character by its exact name into the open build: parts 'tree' (\"Passive Tree and Jewels\": "
		.. "replaces the tree; the window's question about overwriting it is answered by this call), 'items' (\"Items and "
		.. "Skills\") or 'both' (default, one download). The tab's check boxes apply, ticked as given or left as the user "
		.. "left them (ticked by default): deleteJewels, deleteSkills and deleteEquipment delete the open build's jewels, "
		.. "skills and equipment first, ignoreWeaponSwap skips the weapon swap's items and skills; the result says how they "
		.. "were. As in the window, importing the tree also sets the level, the resistance penalty and the Configuration's "
		.. "quest rewards from the character; the result lists those that changed, the items Path of Building could not "
		.. "import, the mod lines of the imported items it does not understand, and the side bar's changes. The tree, items "
		.. "and skills can be undone with Ctrl+Z in their tabs; the level and the Configuration changes cannot. To import into "
		.. "a new build, open one with build_open first. One import runs at a time. Path of Building must be signed in: only "
		.. "the user can sign in, with 'Authorize with Path of Exile' on the Import/Export tab; the login is never shown here. "
		.. "Other people's builds come as links (build_open, compare_set).",
	destructive = true,
	openWorld = true,
	modifies = true,
	input = {
		action = { type = "string", enum = { "list", "import" }, description = "List the account's characters, or import one." },
		league = { type = "string", maxLength = 100, description = "list: only the characters in this league, for example 'Standard'." },
		name = { type = "string", maxLength = 50, description = "import: the character's name, exactly as in the game." },
		parts = { type = "string", enum = { "both", "tree", "items" }, description = "import: what to import (default both)." },
		deleteJewels = { type = "boolean", description = "import: delete the open build's jewels first, as the tab's 'Delete jewels' (default: as the box is)." },
		deleteSkills = { type = "boolean", description = "import: delete the open build's skills first, as 'Delete skills' (default: as the box is)." },
		deleteEquipment = { type = "boolean", description = "import: delete the open build's equipped items first, as 'Delete equipment' (default: as the box is)." },
		ignoreWeaponSwap = { type = "boolean", description = "import: skip the weapon swap's items and skills, as 'Ignore weapon swap' (default: as the box is)." },
		limit = T.PageArgs(LIST_PAGE, LIST_MAX).limit,
		offset = T.PageArgs(LIST_PAGE, LIST_MAX).offset,
	},
	required = { "action" },
	run = function(args, ctx)
		local build = T.Build()
		local importTab = readyImportTab(build)
		if runningImport and not T.Answered(runningImport) then
			T.Fail("A character import is still running; wait for its answer, then try again.")
		end
		if args.action == "import" and (type(args.name) ~= "string" or not args.name:match("%S")) then
			T.Fail("Give the 'name' of the character to import (action 'list' lists them).")
		end
		local withTree, withItems = args.parts ~= "items", args.parts ~= "tree"
		return T.Defer(function(resolve)
			runningImport = resolve
			-- The list the tab already has is used, as a person picks from it; it is downloaded again when it lacks
			-- the character (a new one, or another account's).
			local step = "list"
			if args.action == "import" and importTab.charImportMode == "SELECTCHAR" and listedCharacter(importTab, args.name) then
				step = "character"
			else
				importTab:DownloadCharacterList()
			end
			local downloaded
			return function()
				if build.importTab ~= importTab or main.mode ~= "BUILD" then
					T.Fail("Another build was opened meanwhile; nothing was imported.")
				end
				if step == "list" then
					if importTab.charImportMode == "DOWNLOADCHARLIST" then
						return
					elseif importTab.charImportMode ~= "SELECTCHAR" then
						downloadFailure(importTab, "the character list")
					end
					if args.action == "list" then
						return T.Settle(resolve, characterList, build, importTab, args)
					end
					step = "character"
				end
				if step == "character" then
					step = "downloading"
					selectCharacter(importTab, args.name)
					importTab:DownloadCharacter(function(char)
						downloaded = true
						T.Settle(resolve, function()
							if build.importTab ~= importTab or main.mode ~= "BUILD" then
								T.Fail("Another build was opened meanwhile; nothing was imported.")
							end
							ctx:Changed()
							return importInto(build, importTab, char, args, withTree, withItems)
						end)
					end)
					return
				end
				-- The tab's download failed without calling back: its status line says why. A list download the
				-- user started meanwhile keeps the tab busy too.
				if not downloaded and not BUSY_MODES[importTab.charImportMode] then
					downloadFailure(importTab, "the character")
				end
				-- PoB drops a login it cannot refresh before failing, without a status
				if not (main.api and main.api.authToken) then
					T.Fail(NOT_SIGNED_IN)
				end
			end
		end, TIMEOUT_SECONDS)
	end,
}

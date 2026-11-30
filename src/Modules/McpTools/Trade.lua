-- Path of Building
--
-- Module: MCP Tools, Trade
-- The Items tab's Trader ("Trade for these items"): the weighted search its "Find best" builds for a slot.
--
local T = ...

local dkjson = require "dkjson"
local tradeHelpers = LoadModule("Classes/TradeHelpers")

local t_insert = table.insert
local t_concat = table.concat
local t_sort = table.sort
local s_format = string.format

local HOST = "https://www.pathofexile.com/"
local REALM = "poe2"

-- The Trader's listing types, in the order of its dropdown (the API's options are TradeQueryGenerator:FinishQuery's).
local LISTING_TYPES = { "instant_buyout", "instant_buyout_and_in_person", "in_person_online_in_league", "in_person_online", "any" }
local LISTING_TYPE_INDEX = { }
for index, key in ipairs(LISTING_TYPES) do
	LISTING_TYPE_INDEX[key] = index
end

-- The Query Options dialog's max price currencies (TradeQueryGenerator's currencyTable): the trade site's ids, or
-- exalted_equivalent for its first entry, which filters on the site's own conversion.
local CURRENCIES = { "exalted_equivalent", "exalted", "chaos", "divine", "aug", "transmute", "regal", "vaal", "annul", "alch", "mirror" }

-- The Trader's slot rows (TradeQuery's baseSlots), then its "Other trades" rows.
local BASE_SLOTS = { "Weapon 1", "Weapon 2", "Weapon 1 Swap", "Weapon 2 Swap", "Helmet", "Body Armour", "Gloves", "Boots", "Amulet", "Ring 1", "Ring 2", "Ring 3", "Belt", "Charm 1", "Charm 2", "Charm 3", "Flask 1", "Flask 2" }
local UNIQUE_ROWS = {
	{ name = "Megalomaniac", alreadyCorrupted = true },
	{ name = "Heart of the Well" },
	{ name = "Against the Darkness" },
}

-- The Trader's default stat weights (TradeQuery's initStatSortSelectionList).
local DEFAULT_WEIGHTS = {
	{ stat = "FullDPS", weightMult = 1 },
	{ stat = "TotalEHP", weightMult = 0.5 },
}

-- Pseudo stats the Query Options dialog leaves out of its stat lists.
local IGNORED_PSEUDO = { "^pseudo.lake", "^pseudo.pseudo_lake", "^pseudo.pseudo_logbook", "^pseudo.pseudo_temple", "^pseudo.pseudo_map", "^pseudo.pseudo_ritual" }

local function plain(text)
	return StripEscapes(tostring(text)):lower():match("^%s*(.-)%s*$")
end

-- A trade stat's text as a client may write it: also with the "+" the game shows before a number.
local function plainStat(text)
	return (plain(text):gsub("%+#", "#"))
end

-- The trade site's stat texts by id, from the data Path of Building ships.
local statTexts
local function statText(id)
	if not statTexts then
		statTexts = { }
		for _, category in ipairs(tradeHelpers.getTradeStats() or { }) do
			for _, entry in ipairs(category.entries) do
				statTexts[entry.id] = entry.text
			end
		end
	end
	return statTexts[id]
end

-- The stats the Trader can weight by (its "Adjust search weights" list).
local function weightableStats()
	local stats = { }
	for _, stat in ipairs(data.powerStatList) do
		if not stat.ignoreForItems and stat.label ~= "Name" then
			t_insert(stats, stat)
		end
	end
	return stats
end

-- The stat weights for a search: those given, else the build's saved ones, else the Trader's defaults.
local function statWeights(tradeQuery, given)
	local stats = weightableStats()
	local function lookup(ref)
		for _, stat in ipairs(stats) do
			if stat.stat == ref or plain(stat.label) == plain(ref) then
				return stat
			end
		end
	end
	-- An entry as the Trader's statSortSelectionList holds it
	local list = { }
	local function add(stat, weightMult)
		t_insert(list, { label = stat.label, stat = stat.stat, transform = stat.transform, weightMult = weightMult })
	end
	if given then
		for _, entry in ipairs(given) do
			local stat = lookup(entry.stat)
			if not stat then
				local keys = { }
				for _, candidate in ipairs(stats) do
					t_insert(keys, s_format("%s (%s)", candidate.stat, candidate.label))
				end
				T.Fail("'%s' is not a stat the Trader weights by. Give one of: %s.", tostring(entry.stat), t_concat(keys, ", "))
			end
			add(stat, entry.weight)
		end
	elseif tradeQuery.statSortSelectionList and tradeQuery.statSortSelectionList[1] then
		for _, entry in ipairs(tradeQuery.statSortSelectionList) do
			add(entry, entry.weightMult)
		end
	else
		for _, entry in ipairs(DEFAULT_WEIGHTS) do
			add(lookup(entry.stat), entry.weightMult)
		end
	end
	return list
end

-- The rows of the Trader for the open build, as TradeQuery:PriceItem lists them: the slots shown, the jewel
-- sockets of items, the passive tree's jewel sockets, then the unique rows.
local function traderRows(itemsTab)
	-- the socket labels and which sockets are allocated, as the Items tab works them out when drawn
	itemsTab:UpdateSockets()
	local rows = { }
	local itemJewels = { }
	for slotName, slot in pairs(itemsTab.slots) do
		if slotName:find("Jewel Socket") and slot.shown() then
			local parent = slot.parentSlot.slotName
			itemJewels[parent] = itemJewels[parent] or { }
			t_insert(itemJewels[parent], slot)
		end
	end
	for _, slotName in ipairs(BASE_SLOTS) do
		local slot = itemsTab.slots[slotName]
		if slot and slot.shown() then
			t_insert(rows, { name = slotName, slot = slot })
		end
		if itemJewels[slotName] then
			t_sort(itemJewels[slotName], function(a, b) return a.label < b.label end)
			for _, jewel in ipairs(itemJewels[slotName]) do
				t_insert(rows, { name = jewel.slotName, slot = jewel })
			end
		end
	end
	local nodeIds = { }
	for nodeId, socket in pairs(itemsTab.sockets) do
		if not socket.inactive then
			t_insert(nodeIds, nodeId)
		end
	end
	t_sort(nodeIds)
	for _, nodeId in ipairs(nodeIds) do
		t_insert(rows, { name = itemsTab.sockets[nodeId].label, slot = itemsTab.sockets[nodeId] })
	end
	for _, unique in ipairs(UNIQUE_ROWS) do
		t_insert(rows, { name = unique.name, unique = true, alreadyCorrupted = unique.alreadyCorrupted })
	end
	return rows
end

local function findRow(rows, ref)
	for _, row in ipairs(rows) do
		if plain(row.name) == plain(ref) then
			return row
		end
	end
	local names = { }
	for _, row in ipairs(rows) do
		t_insert(names, "'" .. row.name .. "'")
	end
	T.Fail("The Trader has no row '%s'. Its rows for this build are: %s.", tostring(ref), t_concat(names, ", "))
end

-- The jewel sockets a unique row can be measured in (the Query Options dialog's Jewel Slot list), by node id.
local function uniqueSockets(build)
	local itemsTab = build.itemsTab
	local nodeIds = { }
	for nodeId, socket in pairs(itemsTab.sockets) do
		if not socket.inactive and not build.spec.nodes[nodeId].containJewelSocket then
			t_insert(nodeIds, nodeId)
		end
	end
	t_sort(nodeIds)
	return nodeIds
end

local function uniqueSocket(build, ref)
	local nodeIds = uniqueSockets(build)
	if not nodeIds[1] then
		T.Fail("The Trader's unique rows are measured in an allocated jewel socket of the passive tree; this build has none.")
	end
	if ref == nil then
		-- the Trader's choice: the first by node id
		return build.itemsTab.sockets[nodeIds[1]]
	end
	local labels = { }
	for _, nodeId in ipairs(nodeIds) do
		local socket = build.itemsTab.sockets[nodeId]
		if plain(socket.label) == plain(ref) then
			return socket
		end
		t_insert(labels, "'" .. socket.label .. "'")
	end
	T.Fail("No allocated jewel socket is '%s'. Give one of: %s.", tostring(ref), t_concat(labels, ", "))
end

-- The stats the Query Options dialog offers as required or blocked for a slot (its getModList).
local function offeredStats(generator, itemCategory)
	local offered = { }
	local included = { }
	for _, modType in ipairs({ "Explicit", "Implicit", "Corrupted" }) do
		for _, modData in pairs(generator.modData[modType]) do
			if modData[itemCategory] ~= nil and not included[modData.tradeMod.id] then
				included[modData.tradeMod.id] = true
				t_insert(offered, { id = modData.tradeMod.id, text = modData.tradeMod.text })
			end
		end
	end
	for _, category in ipairs(tradeHelpers.getTradeStats() or { }) do
		if category.id == "pseudo" then
			for _, entry in ipairs(category.entries) do
				local ignored = false
				for _, pattern in ipairs(IGNORED_PSEUDO) do
					ignored = ignored or entry.id:find(pattern) ~= nil
				end
				if not ignored then
					t_insert(offered, { id = entry.id, text = entry.text })
				end
			end
		end
	end
	return offered
end

-- Required or blocked stats as the dialog's lists hold them: { tradeId, value }.
local function statFilters(given, offered, what)
	if not given then
		return nil
	end
	local list = { }
	for _, entry in ipairs(given) do
		local found = { }
		for _, stat in ipairs(offered) do
			if stat.id == entry.stat then
				found = { stat }
				break
			elseif plainStat(stat.text) == plainStat(entry.stat) then
				t_insert(found, stat)
			end
		end
		if not found[1] then
			T.Fail("'%s' is not one of the stats the Query Options dialog offers as %s for this slot. Give a trade stat id or its exact text (# for the number).", tostring(entry.stat), what)
		elseif found[2] then
			local ids = { }
			for _, stat in ipairs(found) do
				t_insert(ids, stat.id)
			end
			T.Fail("Several stats are '%s' (%s); give the id of the one meant.", tostring(entry.stat), t_concat(ids, ", "))
		end
		t_insert(list, { tradeId = found[1].id, value = entry.min })
	end
	return list[1] and list or nil
end

-- Path of Building's own weight generator, loaded once (its mod data is large). It holds no user choices: the
-- Trader uses one of its own.
local generatorInstance
local function generator(itemsTab)
	if not generatorInstance then
		generatorInstance = new("TradeQueryGenerator"):TradeQueryGenerator({ itemsTab = itemsTab })
	end
	generatorInstance.queryTab = { itemsTab = itemsTab }
	generatorInstance.itemsTab = itemsTab
	generatorInstance.calcContext = { }
	generatorInstance.lastMaxPrice, generatorInstance.lastMaxPriceTypeIndex, generatorInstance.lastMaxLevel = nil, nil, nil
	return generatorInstance
end

-- Run fn with PoB's popups turned into no-ops: the generator opens and closes its "Please Wait" popup itself, and
-- closing would take down whatever dialog is on top.
local function withoutPopups(fn)
	local open, close = main.OpenPopup, main.ClosePopup
	main.OpenPopup = function() return { } end
	main.ClosePopup = function() end
	local ok, err = pcall(fn)
	main.OpenPopup, main.ClosePopup = open, close
	if not ok then
		error(err, 0)
	end
end

-- The league for a search: the one given, else the Trader's, else the first seasonal league on the trade site
-- (read again after an hour, as leagues start and end).
local LEAGUE_LIST_SECONDS = 60 * 60
local leagueFromSite, leagueFromSiteTime
local function findLeague(tradeQuery, given, callback)
	if given then
		return callback(given)
	elseif tradeQuery.pbLeague and tradeQuery.pbLeague ~= "" then
		return callback(tradeQuery.pbLeague)
	elseif leagueFromSite and os.time() - leagueFromSiteTime < LEAGUE_LIST_SECONDS then
		return callback(leagueFromSite)
	end
	local token = main.api and main.api.authToken
	launch:DownloadPage(HOST .. "api/trade2/data/leagues", function(response, errMsg)
		local parsed = not errMsg and dkjson.decode(response.body or "")
		for _, league in ipairs(type(parsed) == "table" and type(parsed.result) == "table" and parsed.result or { }) do
			local id = league.id
			if league.realm == REALM and type(id) == "string" and id ~= "Standard" and not id:find("Hardcore") and not id:match("^HC ") then
				leagueFromSite, leagueFromSiteTime = id, os.time()
				return callback(id)
			end
		end
		callback(nil, s_format("The trade site's league list could not be read (%s); give 'league'.", tostring(errMsg or "no seasonal league in it")))
	end, token and { header = "Authorization: Bearer " .. token } or nil)
end

local RUNE_BEHAVIOURS = { "Copy Current", "Keep", "Remove" }
local JEWEL_TYPES = { "Base", "Radius" }

-- The Query Options for a row, as the dialog's Execute button collects them; fails on choices it does not offer.
-- What is not given is what the dialog would show: the Trader's remembered choices (read, never changed), else its
-- defaults. Returns the generator's options and the choices made, for the result.
local function queryOptions(build, row, slot, args, weights, gen)
	local remembered = build.itemsTab.tradeQuery.tradeQueryGenerator or { }
	local slotName = slot and slot.slotName or ""
	local isJewelSlot = slotName:find("Jewel") ~= nil
	local augmentable = not row.unique and (slotName:find("Weapon 1") or slotName:find("Weapon 2") or slotName:find("Helmet") or slotName:find("Body Armour") or slotName:find("Gloves") or slotName:find("Boots"))
	local offersSockets = not row.unique and not isJewelSlot and not slotName:find("Flask") and not slotName:find("Belt") and not slotName:find("Ring") and not slotName:find("Amulet") and not slotName:find("Charm")
	local function refuse(arg, where)
		T.Fail("The Query Options dialog offers '%s' only %s; leave it out for %s.", arg, where, row.name)
	end
	if args.runeBehaviour and not augmentable then
		refuse("runeBehaviour", "for weapons, helmets, body armours, gloves and boots")
	end
	if args.sockets and not offersSockets then
		refuse("sockets", "for weapons and armour")
	end
	if args.jewelType and (row.unique or not isJewelSlot) then
		refuse("jewelType", "for jewel sockets")
	end
	if args.jewelSocket and not row.unique then
		refuse("jewelSocket", "for Megalomaniac, Heart of the Well and Against the Darkness")
	end
	if (args.required or args.blocked) and row.unique then
		refuse("required and blocked", "for slots, not for the unique rows")
	end
	if row.alreadyCorrupted and args.includeCorrupted then
		T.Fail("%s is already corrupted; the dialog does not weight corruption mods for it.", row.name)
	end
	local function given(name, rememberedValue, default)
		if args[name] ~= nil then
			return args[name]
		elseif rememberedValue ~= nil then
			return rememberedValue
		end
		return default
	end
	local chosen = {
		includeCorrupted = not row.alreadyCorrupted and given("includeCorrupted", remembered.lastIncludeCorrupted, true),
		includeMirrored = given("includeMirrored", remembered.lastIncludeMirrored, true),
		runeBehaviour = augmentable and given("runeBehaviour", RUNE_BEHAVIOURS[remembered.lastAugmentBehaviourIdx], "Copy Current") or nil,
		jewelType = isJewelSlot and not row.unique and given("jewelType", JEWEL_TYPES[remembered.lastJewelType], "Base") or nil,
		maxPrice = given("maxPrice", remembered.lastMaxPrice, 0),
		maxPriceCurrency = given("maxPriceCurrency", CURRENCIES[remembered.lastMaxPriceTypeIndex], "exalted_equivalent"),
		maxLevel = given("maxLevel", remembered.lastMaxLevel, 0),
		sockets = offersSockets and given("sockets", remembered.lastSockets, 0) or nil,
	}
	local options = {
		includeCorrupted = chosen.includeCorrupted,
		includeMirrored = chosen.includeMirrored,
		includeRunes = chosen.runeBehaviour == "Keep" or nil,
		jewelType = chosen.jewelType,
		maxLevel = chosen.maxLevel,
		sockets = chosen.sockets,
		statWeights = weights,
	}
	if chosen.maxPrice > 0 then
		options.maxPrice = chosen.maxPrice
		options.maxPriceType = chosen.maxPriceCurrency ~= "exalted_equivalent" and chosen.maxPriceCurrency or nil
	end
	if row.unique then
		options.special = { itemName = row.name }
	end
	if not row.unique and (args.required or args.blocked) then
		local _, itemCategory = tradeHelpers.getTradeCategory(slotName, build.itemsTab.items[slot.selItemId])
		if options.jewelType and itemCategory then
			itemCategory = options.jewelType .. itemCategory
		end
		local offered = offeredStats(gen, itemCategory)
		options.requiredMods = statFilters(args.required, offered, "required")
		options.blockedMods = statFilters(args.blocked, offered, "blocked")
	end
	return options, chosen
end

local queryInput = {
	slot = { type = "string", maxLength = 100, description = "The Trader's row: a slot ('Helmet', 'Ring 1', 'Weapon 1 Swap', 'Flask 1'), the jewel socket of an item by its full name ('Ring 1 Jewel Socket 1', which the Trader labels 'Jewel #1'), a passive tree jewel socket by the Items tab's label ('Socket #1'), or one of its unique rows: 'Megalomaniac', 'Heart of the Well', 'Against the Darkness'." },
	league = { type = "string", maxLength = 100, description = "Trade league (default: the league chosen in the Trader, else the first seasonal league on the trade site)." },
	listingType = { type = "string", enum = LISTING_TYPES, description = "Listings to search, as the Trader's dropdown (default: its choice, else instant_buyout)." },
	weights = {
		type = "array", minItems = 1, maxItems = 30, description = "Stats to weight by, as the Trader's 'Adjust search weights', for example [{stat:'FullDPS', weight:1}, {stat:'Life', weight:0.5}] (default: the build's saved weights, else Full DPS 1 and Effective Hit Pool 0.5).",
		items = { type = "object", required = { "stat", "weight" }, additionalProperties = false, properties = {
			stat = { type = "string", maxLength = 100, description = "The stat's key or label (data.powerStatList, as the dialog lists them)." },
			weight = { type = "number", minimum = 0.01, maximum = 1, description = "Its weight, 0.01 to 1 (the dialog's slider)." },
		} },
	},
	includeCorrupted = { type = "boolean", description = "Weight corruption mods (default: the Trader's last choice, else true; never for Megalomaniac, which is already corrupted)." },
	includeMirrored = { type = "boolean", description = "Allow mirrored items (default: the Trader's last choice, else true)." },
	runeBehaviour = { type = "string", enum = RUNE_BEHAVIOURS, description = "Weapons, helmet, body armour, gloves, boots: the dialog's Rune Behaviour; Keep also weights runes (default: the Trader's last choice, else Copy Current)." },
	jewelType = { type = "string", enum = JEWEL_TYPES, description = "Jewel sockets: which jewels to search (default: the Trader's last choice, else Base)." },
	jewelSocket = { type = "string", maxLength = 100, description = "The unique rows: the passive tree jewel socket to measure in, by label ('Socket #1'; default the Trader's choice)." },
	maxPrice = { type = "integer", minimum = 0, description = "Maximum price; 0 for none (default: the Trader's last choice, else none)." },
	maxPriceCurrency = { type = "string", enum = CURRENCIES, description = "Currency of maxPrice (default: the Trader's last choice, else exalted_equivalent: the trade site's own conversion; any other only finds listings in that currency)." },
	maxLevel = { type = "integer", minimum = 0, maximum = 100, description = "Maximum level requirement; 0 for none (default: the Trader's last choice, else none)." },
	sockets = { type = "integer", minimum = 0, maximum = 6, description = "Weapons and armour: number of empty rune sockets; 0 for any (default: the Trader's last choice, else any)." },
	required = {
		type = "array", maxItems = 5, description = "Slots: the dialog's Required Stats, by trade stat id or exact text ('+# to maximum Life'), each with an optional minimum.",
		items = { type = "object", required = { "stat" }, additionalProperties = false, properties = {
			stat = { type = "string", maxLength = 200 },
			min = { type = "number" },
		} },
	},
	blocked = {
		type = "array", maxItems = 5, description = "Slots: the dialog's Blocked Stats, as required.",
		items = { type = "object", required = { "stat" }, additionalProperties = false, properties = {
			stat = { type = "string", maxLength = 200 },
			min = { type = "number" },
		} },
	},
}

-- At most this many of the weighted stats the query had no room for are named in the result.
local LEFT_OUT_LISTED = 10

-- The weighted search for a row, worked out a little every frame. Returns the work for T.Defer, which calls
-- done(search) once the query and the league are ready.
local function weightedSearch(build, args, done)
	local itemsTab = build.itemsTab
	local tradeQuery = itemsTab.tradeQuery
	local row = findRow(traderRows(itemsTab), args.slot)
	local slot = row.slot
	if row.unique then
		slot = uniqueSocket(build, args.jewelSocket)
	end
	local weights = statWeights(tradeQuery, args.weights)
	local gen = generator(itemsTab)
	local options, choices = queryOptions(build, row, slot, args, weights, gen)
	local listingIndex = LISTING_TYPE_INDEX[args.listingType] or tradeQuery.tradeTypeIndex or 1

	local spec, revision = build.spec, build.outputRevision
	local generated
	gen.tradeTypeIndex = listingIndex
	gen.requesterContext = nil
	gen.requesterCallback = function(_, queryTable, errMsg)
		generated = { query = queryTable, err = errMsg }
	end
	withoutPopups(function()
		gen:StartQuery(slot, options)
	end)
	local weighing = gen.calcContext.co
	if not weighing then
		T.Fail("The Trader cannot build a weighted search for %s.", row.name)
	end
	local league
	findLeague(tradeQuery, args.league, function(found, err)
		league = { name = found, err = err }
	end)
	return function()
		if not generated then
			-- Another build or tree, or a change waiting for the next frame's calculation: the weights would not hold
			if main.mode ~= "BUILD" or build.spec ~= spec or build.buildFlag or build.outputRevision ~= revision then
				T.Fail("The build changed while the weights were worked out; run it again.")
			end
			-- It stops by itself every 50 ms
			local resumed, err = coroutine.resume(weighing, gen)
			if not resumed then
				error(err, 0)
			end
			if coroutine.status(weighing) == "dead" then
				gen.calcContext.co = nil
				withoutPopups(function()
					gen:FinishQuery()
				end)
			end
		end
		if generated and generated.err then
			T.Fail("%s (%s).", generated.err, row.name)
		end
		if generated and league then
			if league.err then
				T.Fail(league.err)
			end
			done({
				row = row, slot = slot, query = generated.query, league = league.name, weights = weights, choices = choices,
				listingType = LISTING_TYPES[listingIndex], modWeights = gen.modWeights,
			})
		end
	end
end

-- The trade_query result for a weighted search.
local function queryResult(build, search)
	local query = search.query
	local weightGroup = query.stats[1]
	local weightedStats = { }
	for _, filter in ipairs(weightGroup.filters) do
		t_insert(weightedStats, { id = filter.id, text = statText(filter.id), weight = filter.value.weight })
	end
	local statWeightsUsed = { }
	for _, entry in ipairs(search.weights) do
		t_insert(statWeightsUsed, { stat = entry.stat, label = entry.label, weight = entry.weightMult })
	end
	local result = {
		slot = search.row.name,
		jewelSocket = search.row.unique and search.slot.label or nil,
		league = search.league,
		listingType = search.listingType,
		options = search.choices,
		statWeights = T.Array(statWeightsUsed),
		weightedStats = T.Array(weightedStats),
		minWeight = weightGroup.value.min,
		query = { query = query, sort = { ["statgroup.0"] = "desc" } },
	}
	-- The generator fills the weighted group in the order of its weights, as far as the trade site's query limit goes
	local leftOut = #search.modWeights - #weightGroup.filters
	if leftOut > 0 then
		local listed = { }
		for i = #weightGroup.filters + 1, math.min(#search.modWeights, #weightGroup.filters + LEFT_OUT_LISTED) do
			local entry = search.modWeights[i]
			t_insert(listed, { id = entry.tradeModId, text = statText(entry.tradeModId), weight = entry.weight })
		end
		result.leftOut = { count = leftOut, stats = T.Array(listed) }
	end
	local code = tradeHelpers.B64GzipEncode(dkjson.encode(query))
	if code then
		result.link = build.itemsTab.tradeQuery.tradeQueryRequests:buildUrl(HOST .. "trade2/search", REALM, search.league) .. "/" .. code
	end
	return result
end

-- The resolve of the weighted search being worked out, if any: one at a time.
local runningSearch

T.Tool {
	name = "trade_query",
	title = "Weighted trade search",
	description = "Builds the weighted trade search the Items tab's Trader ('Find best') makes for one of its rows of the open build: "
		.. "Path of Building measures every modifier that can appear on that item with the build's calculator, weights each by how "
		.. "much it improves the chosen stats, and sets the minimum weighted sum to half the current item's. Returns the query for the "
		.. "trade site, the weighted stats in readable form (and the best ones the site's query limit left out), the options used and the trade site link. Nothing is sent to the trade site (only its "
		.. "league list may be read); it takes a few seconds, a little every frame, so the window keeps responding. Options are the "
		.. "Trader's Query Options dialog's, by default as it last had them; the Trader's own choices and the build's saved weights are left as they are. To run "
		.. "the search, use trade_search.",
	readOnly = true,
	idempotent = true,
	openWorld = true,
	input = queryInput,
	required = { "slot" },
	-- Measured on 2 real builds (Grim Pillars, MCP test), every row: 1 to 8 KB, up to 33 weighted stats and the link
	maxBytes = 16 * 1024,
	run = function(args)
		local build = T.Build()
		if runningSearch and not T.Answered(runningSearch) then
			T.Fail("A weighted search is already being worked out; wait for it, then try again.")
		end
		return T.Defer(function(resolve)
			runningSearch = resolve
			return weightedSearch(build, args, function(search)
				T.Settle(resolve, queryResult, build, search)
			end)
		end, 120)
	end,
}

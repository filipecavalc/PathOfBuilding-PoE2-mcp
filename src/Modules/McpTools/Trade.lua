-- Path of Building
--
-- Module: MCP Tools, Trade
-- The Items tab's Trader ("Trade for these items"): the weighted search its "Find best" builds for a slot.
--
local T = ...

local dkjson = require "dkjson"
local tradeHelpers = LoadModule("Classes/TradeHelpers")
local McpPricing = LoadModule("Modules/McpPricing")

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
local BASE_SLOTS = { "Weapon 1", "Weapon 2", "Weapon 1 Swap", "Weapon 2 Swap", "Weapon 1 Set 3", "Weapon 2 Set 3", "Helmet", "Body Armour", "Gloves", "Boots", "Amulet", "Ring 1", "Ring 2", "Ring 3", "Belt", "Charm 1", "Charm 2", "Charm 3", "Charm 4", "Charm 5", "Charm 6", "Flask 1", "Flask 2" }
local UNIQUE_ROWS = {
	{ name = "Megalomaniac", alreadyCorrupted = true },
	{ name = "Heart of the Well" },
	{ name = "Against the Darkness" },
	{ name = "Pale Sovereign's Demand", alreadyCorrupted = true },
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

local AUGMENT_BEHAVIOURS = { "Copy Current", "Keep", "Remove" }
local JEWEL_TYPES = { "Base", "Radius" }

-- Whether a slot's name has one of these words in it.
local function namedAny(slotName, words)
	for _, word in ipairs(words) do
		if slotName:find(word, 1, true) then
			return true
		end
	end
	return false
end

local RUNE_BEHAVIOUR_SLOTS = { "Weapon 1", "Weapon 2", "Helmet", "Body Armour", "Gloves", "Boots" }
local NO_SOCKET_SLOTS = { "Jewel", "Flask", "Belt", "Ring", "Amulet", "Charm" }

-- Which of the Query Options that only some rows have the dialog shows for this one, by argument; stats stands for required
-- and blocked.
local function offeredOptions(row, slotName)
	local forSlot = not row.unique
	local isJewelSlot = namedAny(slotName, { "Jewel" })
	return {
		runeBehaviour = forSlot and not isJewelSlot and namedAny(slotName, RUNE_BEHAVIOUR_SLOTS),
		sockets = forSlot and not namedAny(slotName, NO_SOCKET_SLOTS),
		jewelType = forSlot and isJewelSlot,
		jewelSocket = not forSlot,
		stats = forSlot,
	}
end

-- Fail on the first option given that the dialog does not offer for the row.
local function checkOffered(row, offers, args)
	for _, option in ipairs({
		{ args.runeBehaviour, offers.runeBehaviour, "runeBehaviour", "for weapons, helmets, body armours, gloves and boots" },
		{ args.sockets, offers.sockets, "sockets", "for weapons and armour" },
		{ args.jewelType, offers.jewelType, "jewelType", "for jewel sockets" },
		{ args.jewelSocket, offers.jewelSocket, "jewelSocket", "for Megalomaniac, Heart of the Well, Against the Darkness and Pale Sovereign's Demand" },
		{ args.required or args.blocked, offers.stats, "required and blocked", "for slots, not for the unique rows" },
	}) do
		local given, offered, name, where = unpack(option, 1, 4)
		if given and not offered then
			T.Fail("The Query Options dialog offers '%s' only %s; leave it out for %s.", name, where, row.name)
		end
	end
	if row.alreadyCorrupted and args.includeCorrupted then
		T.Fail("%s is already corrupted; the dialog does not weight corruption mods for it.", row.name)
	end
end

-- The choices the dialog's Execute button would find, for the result: the ones given, else the Trader's remembered ones
-- (read, never changed), else its defaults.
local function chosenOptions(row, offers, args, remembered)
	local function given(name, rememberedValue, default)
		if args[name] ~= nil then
			return args[name]
		elseif rememberedValue ~= nil then
			return rememberedValue
		end
		return default
	end
	return {
		includeCorrupted = not row.alreadyCorrupted and given("includeCorrupted", remembered.lastIncludeCorrupted, true),
		includeMirrored = given("includeMirrored", remembered.lastIncludeMirrored, true),
		runeBehaviour = offers.runeBehaviour and given("runeBehaviour", AUGMENT_BEHAVIOURS[remembered.lastAugmentBehaviourIdx], "Copy Current") or nil,
		jewelType = offers.jewelType and given("jewelType", JEWEL_TYPES[remembered.lastJewelType], "Base") or nil,
		maxPrice = given("maxPrice", remembered.lastMaxPrice, 0),
		maxPriceCurrency = given("maxPriceCurrency", CURRENCIES[remembered.lastMaxPriceTypeIndex], "exalted_equivalent"),
		maxLevel = given("maxLevel", remembered.lastMaxLevel, 0),
		sockets = offers.sockets and given("sockets", remembered.lastSockets, 0) or nil,
	}
end

-- The Query Options for a row, as the dialog's Execute button collects them; fails on choices it does not offer.
-- What is not given is what the dialog would show: the Trader's remembered choices (read, never changed), else its
-- defaults. Returns the generator's options and the choices made, for the result.
local function queryOptions(build, row, slot, args, weights, gen)
	local slotName = slot and slot.slotName or ""
	local offers = offeredOptions(row, slotName)
	checkOffered(row, offers, args)
	local chosen = chosenOptions(row, offers, args, build.itemsTab.tradeQuery.tradeQueryGenerator or { })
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
	slot = { type = "string", maxLength = 100, description = "The Trader's row: a slot ('Helmet', 'Ring 1', 'Weapon 1 Swap', 'Flask 1'), the jewel socket of an item by its full name ('Ring 1 Jewel Socket 1', which the Trader labels 'Jewel #1'), a passive tree jewel socket by the Items tab's label ('Socket #1'), or one of its unique rows: 'Megalomaniac', 'Heart of the Well', 'Against the Darkness', 'Pale Sovereign\'s Demand'." },
	league = { type = "string", maxLength = 100, description = "Trade league (default: the league chosen in the Trader, else the first seasonal league on the trade site)." },
	listingType = { type = "string", enum = LISTING_TYPES, description = "Listings to search, as the Trader's dropdown (default: its choice, else instant_buyout)." },
	weights = {
		type = "array", minItems = 1, maxItems = 30, description = "Stats to weight by, as the Trader's 'Adjust search weights', for example [{stat:'FullDPS', weight:1}, {stat:'Life', weight:0.5}] (default: the build's saved weights, else Full DPS 1 and Effective Hit Pool 0.5).",
		items = { type = "object", required = { "stat", "weight" }, additionalProperties = false, properties = {
			stat = { type = "string", maxLength = 100, description = "The stat's key or label (data.powerStatList, as the dialog lists them)." },
			weight = { type = "number", minimum = 0.01, maximum = 1, description = "Its weight, 0.01 to 1 (the dialog's slider)." },
		} },
	},
	includeCorrupted = { type = "boolean", description = "Weight corruption mods (default: the Trader's last choice, else true; never for Megalomaniac and Pale Sovereign's Demand, which are already corrupted)." },
	includeMirrored = { type = "boolean", description = "Allow mirrored items (default: the Trader's last choice, else true)." },
	runeBehaviour = { type = "string", enum = AUGMENT_BEHAVIOURS, description = "Weapons, helmet, body armour, gloves, boots: the dialog's Rune Behaviour; Keep also weights runes (default: the Trader's last choice, else Copy Current)." },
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
		t_insert(weightedStats, { id = filter.id, text = McpPricing.StatText(filter.id), weight = filter.value.weight })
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
			t_insert(listed, { id = entry.tradeModId, text = McpPricing.StatText(entry.tradeModId), weight = entry.weight })
		end
		result.leftOut = { count = leftOut, stats = T.Array(listed) }
	end
	local code = tradeHelpers.B64GzipEncode(dkjson.encode(query))
	if code then
		result.link = build.itemsTab.tradeQuery.tradeQueryRequests:buildUrl(HOST .. "trade2/search", REALM, search.league) .. "/" .. code
	end
	return result
end

-- The resolve of the trade tool call being worked out (weighted search, trade search or pricing), if any: one at a time.
local runningSearch
local SEARCH_RUNNING = "Another trade tool (weighted search, trade search or pricing) is still working; wait for it, then try again."

T.Tool {
	name = "trade_query",
	title = "Weighted trade search",
	description = "Builds the weighted trade search the Items tab's Trader ('Find best') makes for one of its rows of the open build: "
		.. "Path of Building measures every modifier that can appear on that item with the build's calculator, weights each by how "
		.. "much it improves the chosen stats, and sets the minimum weighted sum to half the current item's. Returns the query for the "
		.. "trade site, the weighted stats in readable form (and the best ones the site's query limit left out), the options used "
		.. "and the trade site link. Nothing is sent to the trade site (only its league list may be read); it takes a few seconds, "
		.. "a little every frame, so the window keeps responding. Options are the Trader's Query Options dialog's, by default as "
		.. "it last had them; the Trader's own choices and the build's saved weights are left as they are. To run the search and "
		.. "measure the listings, use trade_search.",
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
			T.Fail(SEARCH_RUNNING)
		end
		return T.Defer(function(resolve)
			runningSearch = resolve
			return weightedSearch(build, args, function(search)
				T.Settle(resolve, queryResult, build, search)
			end)
		end, 120)
	end,
}

-- trade_search: the search run on the trade site and each listing measured on the build, as the Trader's "Price Item".

-- The Trader's Sort By choices in its dropdown's order: the key clients give, its label (TradeQuery's sortModes) and
-- the name the Trader keeps it under.
local SORTS = {
	{ key = "stat_value", mode = "(Highest) Stat Value", trader = "StatValue" },
	{ key = "stat_value_per_price", mode = "Stat Value / Price", trader = "StatValuePrice" },
	{ key = "price", mode = "(Lowest) Price", trader = "Price" },
	{ key = "weighted_sum", mode = "(Highest) Weighted Sum", trader = "Weight" },
}
local SORT_KEYS, SORT_MODE, TRADER_SORT_MODES = { }, { }, { }
for _, sort in ipairs(SORTS) do
	t_insert(SORT_KEYS, sort.key)
	SORT_MODE[sort.key] = sort.mode
	TRADER_SORT_MODES[sort.trader] = sort.mode
end
local DEFAULT_PAGES = 2
local MAX_PAGES = 5
-- Listings returned per call; the rest of a search's listings come from it again with 'offset'
local LISTINGS_PAGE = 20
-- How long the last search's listings serve further pages, in seconds
local LAST_SEARCH_SECONDS = 15 * 60
-- The longest the trade site's rate limit is waited for once the search starts, and the longest the login renewal is
-- waited for, in seconds
local RATE_LIMIT_WAIT = 120
local LOGIN_WAIT = 30
-- Listings measured on the build per frame, in milliseconds of calculation
local FRAME_MS = 50
-- PullCXData downloads the Currency Exchange rates at most once in this many seconds
local RATES_SECONDS = 61 * 60

local LOGIN_NEEDED = "Path of Building is not logged in to Path of Exile, which the trade site needs. Ask the user to log in "
	.. "with 'Authorize with Path of Exile' (Import/Export tab), or the login button of the Items tab's Trader, then try again."
local LOGIN_RENEWAL = "Path of Building's Path of Exile login could not be renewed. Ask the user to log in again with "
	.. "'Authorize with Path of Exile' (Import/Export tab), or the login button of the Items tab's Trader, then try again."

-- Path of Building's Path of Exile login, made from the saved one as the Import tab and the Trader make it when they open
-- (with no build open, neither has).
local function loginApi()
	if not main.api then
		main.api = new("PoEAPI"):PoEAPI(main.lastToken, main.lastRefreshToken, main.tokenExpiry)
	end
	return main.api
end

-- Keep a login PoEAPI:ValidateAuth renewed: the next start needs the new one. With a build open, the Import tab's
-- SaveApiSettings does it; with none, what it does is done here.
local function saveRenewedLogin(build)
	if build then
		return build.importTab:SaveApiSettings()
	end
	main.lastToken, main.lastRefreshToken, main.tokenExpiry = main.api.authToken, main.api.refreshToken, main.api.tokenExpiry
	main:SaveSettings()
end

-- The login renewed as the Trader and the Import tab renew it (PoEAPI:ValidateAuth). Returns ready(), false while
-- it is being renewed and true once it is; it fails when the login is gone or cannot be renewed.
local function loginWatch(build)
	local answer
	local asked = os.time()
	main.api:ValidateAuth(function(valid, updateSettings)
		answer = { valid = valid, update = updateSettings }
	end)
	return function()
		if not answer then
			if os.time() - asked > LOGIN_WAIT then
				T.Fail(LOGIN_RENEWAL)
			end
			return false
		elseif not answer.valid then
			T.Fail(LOGIN_RENEWAL)
		elseif answer.update then
			answer.update = false
			saveRenewedLogin(build)
		end
		return true
	end
end

-- Watches the trade site's rate limit for TradeQueryRequests:ProcessQueue: once a search starts (start()), a wait that
-- would end more than RATE_LIMIT_WAIT seconds later sets failure, saying when to try again.
local function rateLimitWatch()
	local watch = { }
	function watch.start()
		watch.started = os.time()
	end
	function watch.onRateLimit(seconds)
		if os.time() + seconds > watch.started + RATE_LIMIT_WAIT then
			watch.failure = s_format("The trade site asks Path of Building to wait %d more seconds (its rate limit); try again in %d seconds.", seconds, seconds)
		end
	end
	return watch
end

-- The start of the failure given when Path of Building's listing reader cannot read what the trade site returned.
local UNREADABLE_LISTINGS = "Path of Building could not read the listings the trade site returned"

-- What to tell the client when the trade site refuses a request; check says what to look at.
local function tradeSiteFailure(errMsg, check)
	if errMsg:find(UNREADABLE_LISTINGS, 1, true) == 1 then
		return errMsg
	elseif errMsg:find("Authorization") or errMsg:find("Response code: 40[13]") then
		return LOGIN_RENEWAL .. s_format(" (The trade site answered: %s.)", StripEscapes(errMsg))
	end
	return s_format("The trade site answered: %s. %s", StripEscapes(errMsg), check)
end

-- The query a client gave: the object the trade site sends as 'query', or the whole request with 'query' inside.
local function readyQuery(args)
	return args.query.query or args.query
end

-- A part of a link's path in plain text ("Forbidden%20Rites" -> "Forbidden Rites").
local function decodeLinkPart(text)
	return (text:gsub("%+", " "):gsub("%%(%x%x)", function(hex)
		return string.char(tonumber(hex, 16))
	end))
end

-- A pasted trade search link as TradeQueryRequests:SearchWithURL reads it, with its league in plain text (PoB encodes it
-- again) and the poe2 realm. Returns the link, its league and its search part.
local function normalisedLink(link)
	local path = link:match("^https://www%.pathofexile%.com/trade2/search/([^?#]+)")
	local parts = { }
	for part in (path or ""):gmatch("[^/]+") do
		t_insert(parts, part)
	end
	if #parts == 3 and parts[1] ~= REALM then
		T.Fail("That trade link is for the '%s' realm; Path of Building (PoE2) searches only Path of Exile 2's. Give a link from https://www.pathofexile.com/trade2/search/poe2/.", parts[1])
	elseif #parts < 2 or #parts > 3 then
		T.Fail("'link' is not a trade search link: give one like https://www.pathofexile.com/trade2/search/poe2/<league>/<search>.")
	end
	local searchPart = parts[#parts]
	local decoded = tradeHelpers.B64GzipDecode(searchPart)
	if type(dkjson.decode(decoded or "")) ~= "table" then
		T.Fail("Path of Building reads only trade links that carry their whole search (as the Trader's Price Item does), and this one "
			.. "is a saved search's short id. Give the search as 'query' instead, or a link the trade site made for it.")
	end
	return HOST .. "trade2/search/" .. REALM .. "/" .. decodeLinkPart(parts[#parts - 1]) .. "/" .. searchPart, decodeLinkPart(parts[#parts - 1]), searchPart
end

-- A trade site time ("2026-11-30T13:19:31Z") as seconds since the epoch.
local function tradeTime(text)
	local year, month, day, hour, min, sec = tostring(text):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
	if not year then
		return nil
	end
	-- os.time reads the fields as local time, so its answer is off by the zone's offset. Reading that answer's UTC fields the
	-- same way is off by as much again, and the difference takes the offset out. Both are read as standard time (isdst = false,
	-- which "!*t" gives too), so daylight saving time moves neither. Not the offset at the epoch: a zone may have had another
	-- one in 1970, and east of UTC Windows gives no time for the epoch's own fields.
	local asLocal = os.time({ year = tonumber(year), month = tonumber(month), day = tonumber(day), hour = tonumber(hour), min = tonumber(min), sec = tonumber(sec), isdst = false })
	return 2 * asLocal - os.time(os.date("!*t", asLocal))
end

-- How long ago a listing was listed, in words.
local function ageText(indexed)
	local listedAt = tradeTime(indexed)
	if not listedAt then
		return nil
	end
	local hours = math.max(0, os.time() - listedAt) / 3600
	if hours < 1 then
		return "under an hour"
	elseif hours < 48 then
		return s_format("%d hours", hours)
	end
	return s_format("%d days", hours / 24)
end

-- The trade site's request queue for one call: its own queue and fetch count, and the Trader's rate limiter (so both
-- stay under the site's limits together). It also keeps what Path of Building's listing reader leaves out: when each listing
-- was listed. A listing the reader cannot read (a gem has no rarity, which it writes first) fails the fetch, instead of
-- raising in the download callback, where the call would wait for its timeout and the window show an error.
local function searchRequests(rateLimiter, fetchCount)
	local requests = new("TradeQueryRequests"):TradeQueryRequests(rateLimiter)
	requests.maxFetchPerSearch = fetchCount
	requests.listed = { }
	local fetchBlock = requests.FetchResultBlock
	function requests:FetchResultBlock(url, callback)
		fetchBlock(self, url, callback)
		local queued = self.requestQueue.fetch[#self.requestQueue.fetch]
		local read = queued.callback
		queued.callback = function(body, errMsg, ...)
			local parsed = not errMsg and dkjson.decode(body or "")
			for _, entry in ipairs(type(parsed) == "table" and type(parsed.result) == "table" and parsed.result or { }) do
				if type(entry) == "table" and entry.id and type(entry.listing) == "table" then
					self.listed[entry.id] = entry.listing.indexed
				end
			end
			local readOk, readErr = pcall(read, body, errMsg, ...)
			if not readOk then
				return callback(nil, s_format("%s (%s). Its listing reader reads items with a rarity, not gems: search for "
					.. "items that fit the slot.", UNREADABLE_LISTINGS, tostring(readErr)))
			end
		end
	end
	return requests
end

-- A stand-in for the Trader, with a result row of its own for a search: the Trader's own methods measure, score and sort
-- the listings, and its rows, results and notices are left as they are. It shares the Trader's currency rates.
local function traderStandIn(tradeQuery, itemsTab, search, gen)
	local slotTbl = { slotName = search.row.unique and search.row.name or search.slot.slotName }
	if search.row.unique then
		slotTbl.selectedJewelNodeId = search.slot.nodeId
	elseif search.slot.nodeId then
		slotTbl.nodeId = search.slot.nodeId
	end
	return setmetatable({
		itemsTab = itemsTab,
		resultTbl = { },
		sortedResultTbl = { },
		slotTables = { slotTbl },
		onlyWeightedBaseOutput = { },
		lastComparedWeightList = { },
		statSortSelectionList = search.weights,
		tradeQueryGenerator = gen,
		sortModes = TRADER_SORT_MODES,
		pbRealm = REALM,
		pbLeague = search.league,
		controls = { pbNotice = { } },
	}, { __index = tradeQuery })
end

-- The Trader's handling of a generated search's listings (TradeQuery's Find best callback): their quality, as if the
-- buyer adds it, then their runes and anoint, as the Query Options chose. It sits inside a callback there, so it is
-- followed here.
local function applyAugmentBehaviour(itemsTab, slotName, listings, runeBehaviour, anointBehaviour)
	for _, listing in ipairs(listings) do
		local item = new("Item"):Item(listing.item_string)
		if item.base then
			item:NormaliseQuality()
			listing.item_string = item:BuildRaw()
		end
	end
	if runeBehaviour == "Copy Current" or anointBehaviour == "Copy Current" then
		for _, listing in ipairs(listings) do
			local item = new("Item"):Item(listing.item_string)
			if item.base and item.type then
				itemsTab:CopyAnointsAndAugments(item, true, true, slotName)
				listing.item_string = item:BuildRaw()
			end
		end
	elseif runeBehaviour == "Remove" then
		for _, listing in ipairs(listings) do
			local item = new("Item"):Item(listing.item_string)
			local validRunes = itemsTab:GetValidRunesForItem(item)
			for index in ipairs(item.runes or { }) do
				if not itemsTab:IsSocketBoundRune(item, item.runes[index], validRunes) then
					item.runes[index] = "None"
				end
			end
			item:UpdateRunes()
			listing.item_string = item:BuildRaw()
		end
	elseif anointBehaviour == "Remove" then
		for _, listing in ipairs(listings) do
			local item = new("Item"):Item(listing.item_string)
			item.enchantModLines = { }
			listing.item_string = item:BuildRaw()
		end
	end
end

-- A short link to a listing: the seller's listings of that item on the trade site. (The Trader's own link searches the
-- exact listing, but is 600 to 1000 characters long.)
local function listingLink(requests, league, listing)
	local item = new("Item"):Item(listing.item_string)
	local query = {
		status = { option = "any" },
		type = item.baseName,
		name = (item.rarity == "UNIQUE" or item.rarity == "RELIC") and item.title or nil,
		stats = { { type = "and", filters = { } } },
		filters = { trade_filters = { filters = { account = { input = listing.trader } } } },
	}
	local code = tradeHelpers.B64GzipEncode(dkjson.encode(query))
	return code and requests:buildUrl(HOST .. "trade2/search", REALM, league) .. "/" .. code
end

local function round(value, places)
	local scale = 10 ^ (places or 0)
	return math.floor(value * scale + 0.5) / scale
end

-- A price in divine and exalted orbs with the Currency Exchange rates the Trader uses (nil when it has none).
local function convertedPrice(standIn, currency, amount)
	local divine = standIn:ConvertCurrencyToDivs(currency, amount)
	if not divine then
		return nil
	end
	local map = standIn.pbCurrencyConversion[REALM][standIn.pbLeague]
	return round(divine, 3), map.exalted and round(divine / map.exalted, 1) or nil
end

-- The Trader stand-in's listings sorted as Sort By, falling back to stat value as the Trader does.
local function sortListings(standIn, search)
	if standIn.controls.pbNotice.label then
		t_insert(search.notes, "Currency Exchange rates: " .. StripEscapes(standIn.controls.pbNotice.label))
	end
	local sorted, errMsg = standIn:SortFetchResults(1, SORT_MODE[search.sortBy])
	if errMsg == "MissingConversionRates" then
		t_insert(search.notes, "Some listings' currencies have no Currency Exchange rate, so they are sorted by stat value, as the Trader falls back.")
		search.sortBy = "stat_value"
		sorted = standIn:SortFetchResults(1, SORT_MODE.stat_value)
	end
	standIn.sortedResultTbl[1] = sorted
end

-- The search's listings as trade_search returns them, best first, and the rest of its result.
local function searchResult(standIn, requests, search)
	local listings = { }
	for rank, sorted in ipairs(standIn.sortedResultTbl[1]) do
		local listing = standIn.resultTbl[1][sorted.index]
		local evaluation = listing.evaluation and listing.evaluation[1]
		local stats = { }
		for _, detail in ipairs(evaluation and evaluation.statDetails or { }) do
			t_insert(stats, { label = detail.label, change = round(detail.percentChange, 1) })
		end
		local score = evaluation and standIn:GetResultScorePercent(evaluation)
		local divine, exalted = convertedPrice(standIn, listing.currency, listing.amount)
		local indexed = requests.listed[listing.id]
		t_insert(listings, {
			rank = rank,
			price = { amount = listing.amount, currency = listing.currency, type = listing.priceType },
			divine = divine,
			exalted = exalted,
			listed = indexed,
			age = ageText(indexed),
			score = score and round(score, 1),
			stats = T.Array(stats),
			seller = listing.trader,
			whisper = listing.whisper,
			link = not listing.whisper and listingLink(requests, search.league, listing) or nil,
			item = listing.item_string,
		})
	end
	local statWeightsUsed = { }
	for _, entry in ipairs(search.weights) do
		t_insert(statWeightsUsed, { stat = entry.stat, label = entry.label, weight = entry.weightMult })
	end
	return {
		slot = search.row.name,
		jewelSocket = search.row.unique and search.slot.label or nil,
		league = search.league,
		searched = search.kind,
		link = search.queryId and requests:buildUrl(HOST .. "trade2/search", REALM, search.league, search.queryId) or nil,
		sortBy = search.sortBy,
		notes = search.notes[1] and T.Array(search.notes) or nil,
		statWeights = T.Array(statWeightsUsed),
	}, listings
end

-- A call's arguments as text that is the same for the same arguments, to know a repeated search.
local function argumentsKey(value)
	if type(value) ~= "table" then
		return type(value) .. ":" .. tostring(value)
	end
	local keys = { }
	for key in pairs(value) do
		t_insert(keys, key)
	end
	t_sort(keys, function(a, b) return tostring(a) < tostring(b) end)
	local parts = { }
	for _, key in ipairs(keys) do
		if key ~= "limit" and key ~= "offset" then
			t_insert(parts, tostring(key) .. "=" .. argumentsKey(value[key]))
		end
	end
	return "{" .. t_concat(parts, ",") .. "}"
end

-- The last search's listings, which serve further pages of the same search without asking the trade site again.
local lastSearch

-- A page of a search's listings, as the result returns them.
local function pagedResult(result, listings, args)
	local page, paging = T.Page(listings, args, LISTINGS_PAGE, 10 * MAX_PAGES)
	result.found = paging.total
	result.offset = paging.offset
	result.next_offset = paging.next_offset
	result.listings = page
	return result
end

local searchInput = { }
for key, value in pairs(queryInput) do
	searchInput[key] = value
end
searchInput.link = { type = "string", maxLength = 8000, description = "A trade search link to run instead of generating a search (the Trader's 'Price Item' with a pasted link): https://www.pathofexile.com/trade2/search/poe2/<league>/<search>, carrying its search as the trade site makes them; its league is used." }
searchInput.query = { type = "object", description = "A ready trade site query to run instead of generating one: the object the trade site sends as 'query' (or the whole request, with 'query' inside), for example {\"name\": \"Astramentis\", \"type\": \"Stellar Amulet\", \"status\": {\"option\": \"securable\"}}. Sorted by price on the site unless the request has its own 'sort'." }
searchInput.pages = { type = "integer", minimum = 1, maximum = MAX_PAGES, description = "Pages of 10 listings to fetch, as the Trader's 'Fetch Pages' (default: its choice, at most 5, else 2)." }
searchInput.sortBy = { type = "string", enum = SORT_KEYS, description = "The Trader's 'Sort By': stat_value (the weighted improvement measured on the build), stat_value_per_price, price (lowest first) or weighted_sum (the trade site's order). Default: its choice, else stat_value." }
searchInput.anointBehaviour = { type = "string", enum = AUGMENT_BEHAVIOURS, description = "Amulet, generated searches: the Query Options' Anoint Behaviour for the listings before they are measured (default: the Trader's last choice, else Copy Current)." }
searchInput.limit = T.PageArgs(LISTINGS_PAGE, 10 * MAX_PAGES).limit
searchInput.offset = { type = "integer", minimum = 0, description = "How many listings to skip, for the next page (next_offset from the previous result). The same search asked again within 15 minutes, with only limit and offset changed, pages through its listings without asking the trade site again." }

-- The Query Options choices, which a link or a ready query does not take.
local GENERATED_ONLY = { "listingType", "includeCorrupted", "includeMirrored", "runeBehaviour", "anointBehaviour", "jewelType", "maxPrice", "maxPriceCurrency", "maxLevel", "sockets", "required", "blocked" }

-- What a call searches for: its kind ("link", "query" or "generated"), the row and slot it is for, the weights that measure
-- its listings, its league (or leagueErr), sortBy, pages and notes. A link adds link and queryId. A generated search is
-- still being worked out: generating is that work, and fills in the rest, with query and choices, when it is done. A ready
-- query is read from args when the search starts; only its league is looked up here, as the other two name their own.
local function plannedSearch(build, args)
	local itemsTab = build.itemsTab
	local tradeQuery = itemsTab.tradeQuery
	local search = { kind = "generated", notes = { }, pages = args.pages or tradeQuery.maxFetchPages or DEFAULT_PAGES }
	if search.pages > MAX_PAGES then
		t_insert(search.notes, s_format("The Trader fetches %d pages; this fetches at most %d.", search.pages, MAX_PAGES))
		search.pages = MAX_PAGES
	end
	search.sortBy = args.sortBy or SORT_KEYS[tradeQuery.pbItemSortSelectionIndex or 1] or "stat_value"
	if args.link and args.query then
		T.Fail("Give 'link' or 'query', not both.")
	elseif args.link or args.query then
		for _, name in ipairs(GENERATED_ONLY) do
			if args[name] ~= nil then
				T.Fail("'%s' is a Query Options choice for a generated search; a link or a ready query searches as it is, so leave it out.", name)
			end
		end
		search.kind = args.link and "link" or "query"
		search.row = findRow(traderRows(itemsTab), args.slot)
		search.slot = search.row.unique and uniqueSocket(build, args.jewelSocket) or search.row.slot
		search.weights = statWeights(tradeQuery, args.weights)
		if args.link then
			search.link, search.league, search.queryId = normalisedLink(args.link)
		end
	else
		local remembered = tradeQuery.tradeQueryGenerator or { }
		local anointBehaviour = args.anointBehaviour
		if anointBehaviour and findRow(traderRows(itemsTab), args.slot).name ~= "Amulet" then
			T.Fail("The Query Options dialog offers 'anointBehaviour' only for the amulet; leave it out for %s.", args.slot)
		end
		search.generating = weightedSearch(build, args, function(generated)
			search.row, search.slot, search.weights, search.choices = generated.row, generated.slot, generated.weights, generated.choices
			search.query, search.league = generated.query, generated.league
			if generated.row.name == "Amulet" then
				search.choices.anointBehaviour = anointBehaviour or AUGMENT_BEHAVIOURS[remembered.lastAnointBehaviourIdx] or "Copy Current"
			end
			search.generating = nil
		end)
	end
	if not search.generating and not search.league then
		findLeague(tradeQuery, args.league, function(found, err)
			search.league, search.leagueErr = found, err
		end)
	end
	return search
end

-- The listings for a search, measured on the build. Returns the work for T.Defer.
local function searchListings(build, args, resolve)
	local itemsTab = build.itemsTab
	local tradeQuery = itemsTab.tradeQuery
	local search = plannedSearch(build, args)
	local loggedIn = loginWatch(build)
	local spec, revision = build.spec, build.outputRevision
	local requests = searchRequests(tradeQuery.tradeQueryRequests.rateLimiter, 10 * search.pages)
	local rateLimit = rateLimitWatch()
	local standIn, ratesBefore, fetched, failure
	local measured = 0
	local function onListings(items, errMsg)
		if errMsg == "No Matching Results Found" then
			fetched = { }
		elseif errMsg then
			failure = tradeSiteFailure(errMsg, "Check the search (for a ready query or a link, its filters), then try again.")
		else
			fetched = items
		end
	end
	local function startSearch()
		rateLimit.start()
		standIn = traderStandIn(tradeQuery, itemsTab, search, generator(itemsTab))
		ratesBefore = tradeQuery.pbCurrencyConversion[REALM]
		standIn:PullCXData()
		local params = { callbackQueryId = function(queryId) search.queryId = queryId end }
		if search.kind == "generated" then
			requests:SearchWithQueryWeightAdjusted(REALM, search.league, dkjson.encode({ query = search.query, sort = { ["statgroup.0"] = "desc" } }), onListings, params)
		elseif search.kind == "link" then
			requests:SearchWithURL(search.link, onListings)
		else
			local query = readyQuery(args)
			requests:SearchWithQuery(REALM, search.league, dkjson.encode({ query = query, sort = args.query.sort or { price = "asc" } }), onListings, params)
		end
	end

	return function()
		if failure or rateLimit.failure then
			T.Fail(failure or rateLimit.failure)
		end
		if search.generating then
			return search.generating()
		end
		if not loggedIn() then
			return
		end
		if search.leagueErr then
			T.Fail(search.leagueErr)
		elseif not search.league then
			return
		end
		-- The listings are measured on the build as it is now; a change stops the search before more requests go out
		if main.mode ~= "BUILD" or build.spec ~= spec or build.buildFlag or build.outputRevision ~= revision then
			T.Fail("The build changed during the trade search; run it again.")
		end
		if not standIn then
			startSearch()
		end
		if not fetched then
			requests:ProcessQueue(rateLimit.onRateLimit)
			return
		end
		-- Measure the listings on the build, a few each frame
		if not standIn.resultTbl[1] then
			local safe = tradeQuery:FilterToSafeItems(fetched, search.slot.slotName)
			if search.kind == "generated" then
				applyAugmentBehaviour(itemsTab, search.slot.slotName, safe, search.choices.runeBehaviour, search.choices.anointBehaviour)
			end
			standIn.resultTbl[1] = safe
		end
		local listings = standIn.resultTbl[1]
		local start = GetTime()
		while measured < #listings and GetTime() - start < FRAME_MS do
			measured = measured + 1
			standIn:GetResultEvaluation(1, measured)
		end
		if measured < #listings then
			return
		end
		-- The Currency Exchange rates the price sorts and the prices in exalted and divine need: wait for the download
		-- the Trader's own PullCXData started, unless its rates were fresh
		local rates = tradeQuery.pbCurrencyConversion[REALM]
		local fresh = rates and os.time() - rates.timestamp < RATES_SECONDS
		if rates == ratesBefore and not fresh and not standIn.controls.pbNotice.label then
			return
		end
		sortListings(standIn, search)
		T.Settle(resolve, function()
			local result, all = searchResult(standIn, requests, search)
			lastSearch = { key = argumentsKey(args), spec = spec, revision = revision, time = os.time(), result = result, listings = all }
			return pagedResult(copyTable(result, true), all, args)
		end)
	end
end

T.Tool {
	name = "trade_search",
	title = "Search the trade site",
	description = "Runs a search on the Path of Exile 2 trade site and measures every listing on the open build, as the Items tab's "
		.. "Trader does ('Find best' then the search, or 'Price Item' with a pasted link): the weighted search trade_query builds "
		.. "(same options), a trade search link, or a ready query (for example a unique by name). Needs Path of Building to be "
		.. "logged in to Path of Exile; its requests go through Path of Building's own queue and the trade site's rate limits "
		.. "(waiting up to 2 minutes when the site asks to), and it only reads listings: nothing is bought or sent to sellers. "
		.. "Returns the listings sorted as the Trader's 'Sort By' (default: highest stat value), 20 at a time, each with its price "
		.. "as listed and in divine and exalted orbs (Currency Exchange rates), when it was listed, the score per weighted stat as "
		.. "the Trader's tooltip shows it, the seller with the whisper or a link to the seller's listings, and the item text to equip with items_set (for a "
		.. "weighted search, as the Trader leaves it: the quality raised to the default as if the buyer adds it, but on uniques, "
		.. "corrupted or mirrored items and charms, then as the Query Options chose: 'Copy Current' for either copies in both the "
		.. "build's runes and anoint; otherwise removing the runes, but socket-bound ones, goes before and instead of removing the "
		.. "anoint). A search takes some seconds; the "
		.. "window keeps responding. The Trader's own choices and results are left as they are.",
	readOnly = true,
	openWorld = true,
	input = searchInput,
	required = { "slot" },
	-- Measured on real PoE2 ring listings: about 0.7 KB a listing (item text, price, scores, link); a page of 20 longer
	-- items (armour, weapons) stays well under this
	maxBytes = 48 * 1024,
	run = function(args)
		local build = T.Build()
		-- Further pages of the last search, while it and the build are as they were
		if args.offset and lastSearch and lastSearch.key == argumentsKey(args) and os.time() - lastSearch.time < LAST_SEARCH_SECONDS
			and build.spec == lastSearch.spec and build.outputRevision == lastSearch.revision then
			return pagedResult(copyTable(lastSearch.result, true), lastSearch.listings, args)
		end
		if not loginApi().authToken then
			T.Fail(LOGIN_NEEDED)
		end
		if runningSearch and not T.Answered(runningSearch) then
			T.Fail(SEARCH_RUNNING)
		end
		return T.Defer(function(resolve)
			runningSearch = resolve
			return searchListings(build, args, resolve)
		end, 300)
	end,
}

-- trade_price: an item pasted from the game priced on the trade site (McpPricing works out the searches and the price).

-- The open build, if any: trade_price needs none.
local function openBuild()
	local build = main.modes["BUILD"]
	return main.mode == "BUILD" and build and build.itemsTab and build.itemsTab.tradeQuery and build or nil
end

-- The rate limiter for the trade site: the open build's Trader's, so both stay under the site's limits together; with
-- no build open there is no Trader, and this one is kept for later calls.
local ownRateLimiter
local function rateLimiter()
	local build = openBuild()
	if build then
		return build.itemsTab.tradeQuery.tradeQueryRequests.rateLimiter
	end
	ownRateLimiter = ownRateLimiter or new("TradeQueryRateLimiter"):TradeQueryRateLimiter()
	return ownRateLimiter
end

-- The Currency Exchange rates of a league in exalted orbs (McpPricing.ExchangeRates), downloaded at most once an hour
-- from where TradeQuery:PullCXData downloads them. PullCXData is not used: it keeps only the currencies that trade with
-- Chaos or Divine Orbs, which leaves out Transmutation and Augmentation Orbs, common prices of cheap items. As with
-- PullCXData, these two downloads are not trade searches and go outside the rate limiter.
-- callback(rates) or callback(nil, why).
local exchangeCache = { }
local function exchangeRates(league, callback)
	local now = os.time()
	local cached = exchangeCache[league]
	if cached and now - cached.time < RATES_SECONDS then
		return callback(cached.rates)
	end
	launch:DownloadPage(HOST .. "api/trade2/data/static", function(response, errMsg)
		local static = not errMsg and dkjson.decode(response.body or "")
		if type(static) ~= "table" then
			return callback(nil, "the trade site's currency names could not be read (" .. tostring(errMsg or "unreadable answer") .. ")")
		end
		local hour = 60 * 60
		local url = "https://web.poecdn.com/api/currency-exchange/" .. REALM .. "/" .. ((math.floor(now / hour) - 1) * hour)
		launch:DownloadPage(url, function(response, errMsg)
			local exchange = not errMsg and dkjson.decode(response.body or "")
			local rates = type(exchange) == "table" and McpPricing.ExchangeRates(static, exchange, league)
			if not rates then
				return callback(nil, "the Currency Exchange rates could not be read (" .. tostring(errMsg or "no Divine Orb market in this league") .. ")")
			end
			exchangeCache[league] = { time = now, rates = rates }
			callback(rates)
		end)
	end)
end

-- The league for trade_price (as findLeague finds it) and its Currency Exchange rates, into state: state.league,
-- state.rates, or state.failure saying why not.
local function leagueAndRates(args, state)
	findLeague(openBuild() and openBuild().itemsTab.tradeQuery or { }, args.league, function(found, err)
		if err then
			state.failure = err
			return
		end
		state.league = found
		exchangeRates(found, function(rates, why)
			state.rates = rates
			if not rates then
				state.failure = s_format("Path of Building could not read the Currency Exchange: %s. Try again later.", why)
			end
		end)
	end)
end

local PRICE_STATUSES = { "securable", "available", "any" }
local DEFAULT_LISTINGS = 8

-- A price in exalted orbs, and in divine orbs with the rates.
local function inOrbs(exalted, rates)
	return { exalted = round(exalted, 2), divine = round(exalted / rates.divine, 3) }
end

-- A filter as the result shows it, at a share of the item's value.
local function filterEntry(driver, share)
	return { key = driver.key, text = driver.text, line = driver.line, value = driver.value, min = McpPricing.Minimum(driver, share) }
end

local function itemSummary(item)
	return {
		name = item.title or item.name,
		base = item.baseName,
		rarity = item.rarity,
		itemLevel = item.itemLevel,
		corrupted = item.corrupted or nil,
	}
end

-- The first search's query, or a failure when the trade site has no category for the item.
local function priceQuery(item, drivers, status, share)
	local query = McpPricing.Query(item, drivers, { status = status, share = share })
	if not query then
		T.Fail("The trade site has no category Path of Building knows for %s (%s); give the search as 'query'.", item.baseName, tostring(item.type))
	end
	return query
end

-- The price from a search's listings: the result trade_price returns.
local function priceResult(item, unmatched, args, state, rates, requests)
	local chosen = state.chosen
	local converted, unconverted = { }, 0
	for _, listing in ipairs(chosen.listings) do
		local value = rates.byId[listing.currency]
		if value then
			t_insert(converted, { listing = listing, exalted = listing.amount * value })
		else
			unconverted = unconverted + 1
		end
	end
	-- the trade site sorts by its own idea of each currency's worth; the rates decide here
	t_sort(converted, function(a, b) return a.exalted < b.exalted end)
	local prices, listings = { }, { }
	for _, entry in ipairs(converted) do
		t_insert(prices, entry.exalted)
		if #listings < (args.listings or DEFAULT_LISTINGS) then
			local listing = entry.listing
			t_insert(listings, {
				price = { amount = listing.amount, currency = listing.currency },
				exalted = round(entry.exalted, 2),
				divine = round(entry.exalted / rates.divine, 3),
				age = ageText(requests.listed[listing.id]),
				seller = listing.trader,
				item = listing.item_string,
			})
		end
	end
	local summary = McpPricing.Summary(prices)
	if unconverted > 0 then
		if not prices[1] then
			summary.verdict = "not priced"
			summary.reasons = { }
		end
		t_insert(summary.reasons, s_format("%d listings were in currencies with no Currency Exchange rate and are left out.", unconverted))
	end
	local searched = { }
	for _, search in ipairs(state.searches) do
		local filters = { }
		for _, driver in ipairs(search.drivers) do
			t_insert(filters, driver.text)
		end
		t_insert(searched, { filters = T.Array(filters), share = search.share, total = search.total, listings = #search.listings })
	end
	local used = { }
	for _, driver in ipairs(chosen.drivers) do
		t_insert(used, filterEntry(driver, chosen.share))
	end
	return {
		item = itemSummary(item),
		verdict = summary.verdict,
		league = state.league,
		status = state.status,
		price = summary.quickSale and {
			quickSale = inOrbs(summary.quickSale, rates),
			fair = inOrbs(summary.fair, rates),
			ceiling = inOrbs(summary.ceiling, rates),
		} or nil,
		confidence = summary.confidence,
		reasons = T.Array(summary.reasons),
		notes = state.notes[1] and T.Array(state.notes) or nil,
		filters = not args.query and T.Array(used) or nil,
		unmatched = unmatched[1] and T.Array(unmatched) or nil,
		searches = T.Array(searched),
		divineInExalted = round(rates.divine, 1),
		link = chosen.id and requests:buildUrl(HOST .. "trade2/search", REALM, state.league, chosen.id) or nil,
		listings = T.Array(listings),
	}
end

-- The searches for an item, run one after another; each next one is looser or tighter, as the last one's listings
-- show. Returns the work for T.Defer.
local function priceItem(args, item, drivers, unmatched, resolve)
	local requests = searchRequests(rateLimiter(), McpPricing.PRICED_LISTINGS)
	local maxSearches = args.query and 1 or (args.maxSearches or McpPricing.MAX_SEARCHES)
	local unique = McpPricing.IsUnique(item)
	local state = { status = args.status or "securable", searches = { }, notes = { } }
	-- the share of the item's value each filter asks for
	local share = McpPricing.FirstShare(item)
	local active = { }
	for _, driver in ipairs(drivers) do
		if #active < McpPricing.MAX_FILTERS then
			t_insert(active, driver)
		end
	end
	local query = args.query and readyQuery(args) or priceQuery(item, active, state.status, share)
	local loggedIn = loginWatch(openBuild())
	local rateLimit = rateLimitWatch()
	local failure, current
	leagueAndRates(args, state)
	local function search()
		current = { query = query, share = share, drivers = copyTable(active, true), previous = current }
		t_insert(state.searches, current)
		rateLimit.start()
		requests:PerformSearch(REALM, state.league, dkjson.encode({ query = query, sort = { price = "asc" } }), function(response, errMsg)
			if errMsg == "No Matching Results Found" then
				current.total, current.listings, current.id = 0, { }, response and response.id
			elseif errMsg then
				failure = tradeSiteFailure(errMsg, "Check the item text (or the query), then try again.")
			else
				current.total, current.id = response.total, response.id
				requests:FetchResults(response.result, response.id, function(listings, fetchErr)
					if fetchErr then
						failure = tradeSiteFailure(fetchErr, "Try again.")
					else
						current.listings = listings
					end
				end)
			end
		end)
	end
	-- Changes the search for the next one when the last one calls for it; returns whether there is a next one.
	local function adjusted()
		if #state.searches >= maxSearches or args.query then
			return false
		elseif current.previous and current.share > current.previous.share then
			-- after tightening, the price comes from this search or, with too few listings, the one before
			return false
		end
		if #current.listings < McpPricing.FEW_LISTINGS and active[1] then
			if unique and #active > 1 then
				-- loosen: the most important roll only, then the name alone
				active = { active[1] }
				t_insert(state.notes, s_format("Loosened: kept only the roll %s.", active[1].text))
			elseif unique then
				active = { }
				t_insert(state.notes, "Loosened: searched by name alone, without the rolls.")
			elseif #active > 1 then
				-- loosen: leave out the least important filter, or half of them when nothing at all matched
				local keep = current.total == 0 and math.ceil(#active / 2) or #active - 1
				local dropped = { }
				while #active > keep do
					t_insert(dropped, 1, table.remove(active).text)
				end
				t_insert(state.notes, s_format("Loosened: left out %s.", t_concat(dropped, ", ")))
			else
				return false
			end
		elseif current.total > McpPricing.MANY_ITEMS and share < McpPricing.TIGHT and active[1] then
			share = McpPricing.TIGHT
			t_insert(state.notes, s_format("Tightened: %d items matched, so every filter asks for %d%% of the item's value.", current.total, McpPricing.TIGHT * 100))
		else
			return false
		end
		query = priceQuery(item, active, state.status, share)
		return true
	end

	return function()
		if failure or rateLimit.failure or state.failure then
			T.Fail(failure or rateLimit.failure or state.failure)
		end
		if not loggedIn() or not state.league then
			return
		end
		if not current then
			search()
		end
		if not current.listings then
			requests:ProcessQueue(rateLimit.onRateLimit)
			return
		end
		if not state.chosen then
			if adjusted() then
				return search()
			end
			state.chosen = current
			if current.previous and current.share > current.previous.share and #current.listings < McpPricing.FEW_LISTINGS then
				state.chosen = current.previous
				t_insert(state.notes, "The tightened search found too few listings, so the price comes from the search before it.")
			end
		end
		if state.rates then
			T.Settle(resolve, priceResult, item, unmatched, args, state, state.rates, requests)
		end
	end
end

-- A bulk item's price in exalted and divine orbs: each item's, and the stack's.
local function eachAndStack(each, stack, rates)
	return { each = inOrbs(each, rates), stack = stack > 1 and inOrbs(each * stack, rates) or nil }
end

-- The trade site's currency exchange search for an item (api/trade2/exchange, which has a rate limit of its own),
-- queued as the trade searches are, through the same rate limiter. callback(result) or callback(nil, errMsg).
local EXCHANGE_POLICY = "trade-exchange-request-limit"
local function exchangeSearch(requests, league, itemId, callback)
	-- TradeQueryRateLimiter knows the policies its tables name ("can be extended", it says); the exchange is one more
	local limiter = requests.rateLimiter
	limiter.policyNames.exchange = EXCHANGE_POLICY
	limiter.pendingRequests[EXCHANGE_POLICY] = limiter.pendingRequests[EXCHANGE_POLICY] or { }
	requests.requestQueue.exchange = requests.requestQueue.exchange or { }
	t_insert(requests.requestQueue.exchange, {
		url = requests:buildUrl(HOST .. "api/trade2/exchange", REALM, league),
		body = dkjson.encode({
			query = { status = { option = "online" }, have = { "exalted", "divine", "chaos" }, want = { itemId } },
			sort = { have = "asc" },
			engine = "new",
		}),
		callback = function(body, errMsg)
			local parsed = dkjson.decode(body or "")
			if errMsg and not (type(parsed) == "table" and parsed.result) then
				return callback(nil, errMsg)
			end
			callback(type(parsed) == "table" and parsed.result or { })
		end,
	})
end

-- Send a request queue's requests without Path of Building's login: the trade site's currency exchange refuses it
-- (403; the login's scope covers trade searches, not the exchange) and answers without one. TradeQueryRequests adds the
-- login when it sends a request, so it is left out while the queue is processed, and put back at once.
local function processWithoutLogin(requests, onRateLimit)
	local api = main.api
	local token = api and api.authToken
	if api then
		api.authToken = nil
	end
	local ok, err = pcall(requests.ProcessQueue, requests, onRateLimit)
	if api then
		api.authToken = token
	end
	if not ok then
		error(err, 0)
	end
end

-- A bulk item priced from the Currency Exchange's last hour when Path of Building names it, else from the offers on
-- the trade site's currency exchange. Returns the work for T.Defer.
local function priceBulk(args, bulk, resolve)
	local state = { }
	local requests, rateLimit, offers, failure
	leagueAndRates(args, state)
	local function result(fields)
		fields.item = bulk
		fields.verdict = fields.verdict or "bulk"
		fields.league = state.league
		fields.divineInExalted = round(state.rates.divine, 1)
		return fields
	end
	return function()
		local why = failure or (rateLimit and rateLimit.failure) or state.failure
		if why then
			T.Fail(why)
		end
		local rates = state.rates
		if not rates then
			return
		end
		local name = bulk.name:lower()
		local exchangeItem = rates.metaByName[name]
		if exchangeItem and rates.byMeta[exchangeItem] then
			local traded = rates.traded[exchangeItem] or 0
			return T.Settle(resolve, result, {
				source = "currency_exchange",
				price = eachAndStack(rates.byMeta[exchangeItem], bulk.stack, rates),
				confidence = McpPricing.TradedConfidence(traded),
				reasons = T.Array({ s_format("The Currency Exchange's rate over its last hour, when %d of it were traded.", traded) }),
			})
		end
		local itemId = rates.idByName[name]
		if not itemId then
			return T.Settle(resolve, result, {
				verdict = "not priced",
				reasons = T.Array({ s_format("Neither the Currency Exchange nor the trade site's currency exchange lists '%s' (cut skill and support gems are traded as items, which trade_price does not price).", bulk.name) }),
			})
		end
		-- the trade site's currency exchange, through the same request queue and rate limiter, without the login
		if not requests then
			requests = searchRequests(rateLimiter(), McpPricing.PRICED_LISTINGS)
			rateLimit = rateLimitWatch()
		end
		if not offers then
			if not rateLimit.started then
				rateLimit.start()
				exchangeSearch(requests, state.league, itemId, function(found, errMsg)
					if errMsg then
						failure = tradeSiteFailure(errMsg, "Try again.")
					else
						offers = McpPricing.ExchangeOffers(found, rates)
					end
				end)
			end
			return processWithoutLogin(requests, rateLimit.onRateLimit)
		end
		T.Settle(resolve, function()
			local listed = { }
			for _, offer in ipairs(offers) do
				if #listed < (args.listings or DEFAULT_LISTINGS) then
					t_insert(listed, { exalted = round(offer.exalted, 3), divine = round(offer.exalted / rates.divine, 4), stock = offer.stock, seller = offer.seller, age = ageText(offer.listed) })
				end
			end
			if not offers[1] then
				return result({ source = "trade_exchange", verdict = "not found", confidence = "low", reasons = T.Array({ "No one online offers it on the trade site's currency exchange." }) })
			end
			local summary = McpPricing.StockSummary(offers)
			return result({
				source = "trade_exchange",
				price = {
					quickSale = eachAndStack(summary.quickSale, bulk.stack, rates),
					fair = eachAndStack(summary.fair, bulk.stack, rates),
					ceiling = eachAndStack(summary.ceiling, bulk.stack, rates),
				},
				confidence = summary.confidence,
				reasons = T.Array(summary.reasons),
				offers = T.Array(listed),
			})
		end)
	end
end

T.Tool {
	name = "trade_price",
	title = "Price an item on the trade site",
	description = "Prices an item pasted from Path of Exile 2 (the text Ctrl+Alt+C copies; Ctrl+C works too) for selling it: Path of "
		.. "Building reads it, picks what drives its price (the stats buyers filter by: life, resistances, skill levels, weapon "
		.. "damage, defences, spirit, rune sockets; a unique's name and rolls; base and item level for a base to craft on), searches "
		.. "the trade site for comparable listings of the last 3 days, loosens or tightens the search when it finds too few or too "
		.. "many (at most 3 searches), and sums up the cheapest: quick sale, fair and ceiling prices in exalted and divine orbs "
		.. "(Currency Exchange rates for every currency), with a confidence and why. 'filters' lists what the search used, with "
		.. "keys to leave out with 'drop'. Needs Path of Building to be logged in to Path of Exile (bulk items need no login), "
		.. "but no build. Only reads "
		.. "listings: nothing is bought, posted or sent to sellers. Verdict 'cheap': it sells for under an exalted orb; 'not "
		.. "found': no recent comparable listings; 'not priced': listings only in currencies with no rate. Bulk items (currency, "
		.. "runes, soul cores, gems, fragments, essences, omens) come back as verdict 'bulk', priced per item and for the stack: "
		.. "from the Currency Exchange's last hour when Path of Building knows the item, else from the offers on the trade "
		.. "site's currency exchange (which refuses Path of Building's login, so it is asked without); 'not priced' when "
		.. "neither lists it, 'not found' when no one offers it.",
	readOnly = true,
	openWorld = true,
	needsBuild = false,
	input = {
		item = { type = "string", maxLength = 20000, description = "The item text as the game copies it (Ctrl+Alt+C, or Ctrl+C)." },
		league = { type = "string", maxLength = 100, description = "Trade league (default: the open build's Trader's, else the first seasonal league on the trade site)." },
		status = { type = "string", enum = PRICE_STATUSES, description = "Listings to compare with: securable = Instant Buyout (default), available = Instant Buyout and in person, any." },
		maxSearches = { type = "integer", minimum = 1, maximum = McpPricing.MAX_SEARCHES, description = "Most searches to run (default 3)." },
		drop = { type = "array", maxItems = 10, items = { type = "string", maxLength = 200 }, description = "Filters to leave out, by key (as in 'filters' of an earlier answer, or the dry run's)." },
		query = { type = "object", description = "A ready trade site query (the object the trade site sends as 'query'); skips the automatic search and runs it once, with the price worked out from its listings." },
		listings = { type = "integer", minimum = 0, maximum = McpPricing.PRICED_LISTINGS, description = "Cheapest listings to return (default 8)." },
		dryRun = { type = "boolean", description = "Only read the item and return what drives its price and the first search, without contacting the trade site." },
	},
	required = { "item" },
	-- Measured on real PoE2 ring listings: 8.4 KB with 20 listings (about 0.35 KB each) and the search summary; longer
	-- items (armour, weapons) about double
	maxBytes = 32 * 1024,
	run = function(args)
		local item, why, bulk = McpPricing.ReadItem(args.item)
		if why == "bulk" then
			if args.dryRun then
				return { item = bulk, verdict = "bulk" }
			end
			if runningSearch and not T.Answered(runningSearch) then
				T.Fail(SEARCH_RUNNING)
			end
			return T.Defer(function(resolve)
				runningSearch = resolve
				return priceBulk(args, bulk, resolve)
			end, 300)
		elseif not item and bulk then
			T.Fail("Path of Building cannot read items of the class '%s' (it reads equipment, jewels, flasks and charms; map items such as tablets and waystones are not priced). Price it on the trade site directly.", bulk)
		elseif not item then
			T.Fail("Path of Building could not read that item. Give the text the game copies with Ctrl+Alt+C (or Ctrl+C), whole.")
		end
		local drivers, unmatched = McpPricing.Drivers(item, args.item)
		if args.drop then
			local keys = { }
			for _, key in ipairs(args.drop) do
				keys[key] = true
			end
			local kept = { }
			for _, driver in ipairs(drivers) do
				if keys[driver.key] then
					keys[driver.key] = nil
				else
					t_insert(kept, driver)
				end
			end
			local unknown = next(keys)
			if unknown then
				local known = { }
				for _, driver in ipairs(drivers) do
					t_insert(known, s_format("'%s' (%s)", driver.key, driver.text))
				end
				T.Fail("'%s' is not one of this item's filters. They are: %s.", unknown, t_concat(known, ", "))
			end
			drivers = kept
		end
		if args.dryRun then
			local share = McpPricing.FirstShare(item)
			local filters = { }
			for index, driver in ipairs(drivers) do
				local entry = filterEntry(driver, share)
				entry.searched = index <= McpPricing.MAX_FILTERS
				t_insert(filters, entry)
			end
			return {
				item = itemSummary(item),
				filters = T.Array(filters),
				unmatched = unmatched[1] and T.Array(unmatched) or nil,
				query = args.query and readyQuery(args) or priceQuery(item, drivers, args.status, share),
			}
		end
		if not loginApi().authToken then
			T.Fail(LOGIN_NEEDED)
		end
		if runningSearch and not T.Answered(runningSearch) then
			T.Fail(SEARCH_RUNNING)
		end
		return T.Defer(function(resolve)
			runningSearch = resolve
			return priceItem(args, item, drivers, unmatched, resolve)
		end, 300)
	end,
}

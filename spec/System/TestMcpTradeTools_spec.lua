local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")
local dkjson = require "dkjson"
local tradeHelpers = LoadModule("Classes/TradeHelpers")

local registry

-- A real PoE2 build (a level 93 Blood Mage with its gear, skills and passive tree), as saved by Path of Building.
local function readFixture(name)
	local file = assert(io.open("../spec/System/fixtures/" .. name, "r"))
	local text = file:read("*a")
	file:close()
	return text
end
local GRIM_PILLARS = readFixture("McpTrade - Grim Pillars.xml")

-- The trade site's league list as it answered on 2026-11-30 (api/trade2/data/leagues).
local LEAGUES = [[{"result":[{"id":"Forbidden Rites","realm":"poe2","text":"Forbidden Rites"},{"id":"HC Forbidden Rites","realm":"poe2","text":"HC Forbidden Rites"},{"id":"Runes of Aldur","realm":"poe2","text":"Runes of Aldur"},{"id":"HC Runes of Aldur","realm":"poe2","text":"HC Runes of Aldur"},{"id":"Standard","realm":"poe2","text":"Standard"},{"id":"Hardcore","realm":"poe2","text":"Hardcore"}]}]]

-- Real PoE2 listings of rare rings, fetched on 2026-11-30 (api/trade2/fetch), with the sellers renamed; the fourth
-- is made an in-person listing, with a whisper.
local LISTINGS = dkjson.decode(readFixture("McpTrade - ring listings.json")).result
local LISTING_IDS = { }
local LISTING_BY_ID = { }
for _, entry in ipairs(LISTINGS) do
	table.insert(LISTING_IDS, entry.id)
	LISTING_BY_ID[entry.id] = entry
end
-- The trade site's currency names and the Currency Exchange's markets between them for Forbidden Rites, as they
-- answered on 2026-11-30 (Transmutation and Augmentation have no market with a Chaos or Divine Orb).
local TRADE_STATIC = readFixture("McpTrade - trade static.json")
local CURRENCY_EXCHANGE = readFixture("McpTrade - currency exchange.json")
-- The trade site's currency exchange offers for Lesser Iron Runes in exalted orbs, as it answered on 2026-11-30
-- (api/trade2/exchange), with the sellers renamed: 1, 10, 30 and 150 exalted orbs a rune.
local RUNE_EXCHANGE = readFixture("McpTrade - rune exchange.json")
local RATE_LIMIT_HEADERS = "X-Rate-Limit-Policy: trade-search-request-limit\nX-Rate-Limit-Rules: Ip\nX-Rate-Limit-Ip: 5:10:60,15:60:300,30:300:1800\nX-Rate-Limit-Ip-State: 1:10:0,1:60:0,1:300:0"

-- The pages asked for, and the answers the stand-in site gives: site[url] = { status, header, body, error }, or
-- routes[pattern] = function(url, params, captures...) returning one.
local downloads, site, routes
-- What the stand-in trade site's searches answer: the listing ids and the total, those of each search in turn
-- (search.sequence), or a whole answer (search.answer)
local search
local realDownloadPage, realDeflate, realInflate

-- Let the build recalculate as a frame does.
local function frame()
	build.buildFlag = true
	runCallback("OnFrame")
end

local function loadGrimPillars()
	loadBuildFromXML(GRIM_PILLARS, "Grim Pillars")
	frame()
	build.modFlag = false
end

-- Call a tool as the client does and let frames pass until it answers. beforeFrame(n) runs before each frame.
local function call(name, args, beforeFrame)
	local def = registry.tools.find(name)
	assert.is_truthy(def, "no tool " .. name)
	local input = McpProtocol.Object(args or { })
	local invalid = McpProtocol.ValidateArguments(def.inputSchema, input)
	assert.is_nil(invalid)
	local answer
	registry.tools.call(def, input, function(result, message)
		assert.is_nil(answer, "answered twice")
		answer = { result = result, message = message }
	end)
	local frames = 0
	while not answer and frames < 20000 do
		if beforeFrame then
			beforeFrame(frames)
		end
		registry:OnFrame()
		frames = frames + 1
	end
	assert.is_truthy(answer, "no answer after " .. frames .. " frames")
	return answer.result, answer.message
end

local function ok(name, args, beforeFrame)
	local result, message = call(name, args, beforeFrame)
	assert.is_truthy(result, tostring(message))
	return result
end

local function fails(name, args, beforeFrame)
	local result, message = call(name, args, beforeFrame)
	assert.is_nil(result)
	assert.is_string(message)
	return message
end

describe("MCP trade tools", function()
	before_each(function()
		registry = McpTools.New()
		assert.is_true(registry:Load("Trade", function(T)
			LoadModule("Modules/McpTools/Trade", T)
		end))
		downloads = { }
		search = { ids = LISTING_IDS, total = 150 }
		site = {
			["https://www.pathofexile.com/api/trade2/data/leagues"] = { body = LEAGUES },
			["https://www.pathofexile.com/api/trade2/data/static"] = { body = TRADE_STATIC },
		}
		routes = {
			["^https://web%.poecdn%.com/api/currency%-exchange/poe2/%d+$"] = function()
				return { body = CURRENCY_EXCHANGE }
			end,
			["^https://www%.pathofexile%.com/api/trade2/search/poe2/(.+)$"] = function()
				if search.answer then
					return search.answer
				end
				local step = search.sequence and table.remove(search.sequence, 1) or search
				return { header = RATE_LIMIT_HEADERS, body = dkjson.encode({ id = "QID", total = step.total, result = step.ids, inexact = true }) }
			end,
			["^https://www%.pathofexile%.com/api/trade2/exchange/poe2/(.+)$"] = function()
				return { header = "X-Rate-Limit-Policy: trade-exchange-request-limit\nX-Rate-Limit-Rules: Ip\nX-Rate-Limit-Ip: 5:15:60,10:90:300,30:300:1800\nX-Rate-Limit-Ip-State: 1:15:0,1:90:0,1:300:0", body = RUNE_EXCHANGE }
			end,
			["^https://www%.pathofexile%.com/api/trade2/fetch/([^?]+)%?query=(.+)$"] = function(url, params, ids)
				local result = { }
				for id in ids:gmatch("[^,]+") do
					table.insert(result, LISTING_BY_ID[id])
				end
				return { body = dkjson.encode({ result = result }) }
			end,
		}
		realDownloadPage = launch.DownloadPage
		launch.DownloadPage = function(self, url, callback, params)
			table.insert(downloads, { url = url, params = params })
			local answer = site[url]
			for pattern, route in pairs(routes) do
				if not answer and url:match(pattern) then
					answer = route(url, params, url:match(pattern))
				end
			end
			if not answer then
				return callback({ header = "HTTP/1.1 404 Not Found", body = "" }, "Response code: 404")
			end
			local header = "HTTP/1.1 " .. (answer.status or "200 OK") .. (answer.header and "\n" .. answer.header or "")
			callback({ header = header, body = answer.body or "" }, answer.error)
		end
		-- Headless, Deflate and Inflate are stubs; stand in for them so links can be made and read.
		realDeflate, realInflate = _G.Deflate, _G.Inflate
		_G.Deflate = function(text) return "Z" .. text end
		_G.Inflate = function(data) return data:sub(1, 1) == "Z" and data:sub(2) or nil end
	end)

	after_each(function()
		launch.DownloadPage = realDownloadPage
		_G.Deflate, _G.Inflate = realDeflate, realInflate
	end)

	describe("trade_query", function()
		-- One weighted search for the helmet with the defaults, shared by the tests that only read it.
		local helmet
		local function helmetQuery()
			if not helmet then
				loadGrimPillars()
				helmet = ok("trade_query", { slot = "Helmet" })
			end
			return helmet
		end

		it("builds the Trader's weighted search for a slot, as Find best does", function()
			local result = helmetQuery()
			assert.are.equals("Helmet", result.slot)
			local query = result.query.query
			assert.are.equals("armour.helmet", query.filters.type_filters.filters.category.option)
			assert.are.equals("nonunique", query.filters.type_filters.filters.rarity.option)
			assert.are.equals("securable", query.status.option)
			assert.are.same({ ["statgroup.0"] = "desc" }, result.query.sort)
			local weightGroup = query.stats[1]
			assert.are.equals("weight", weightGroup.type)
			assert.is_true(#weightGroup.filters > 5)
			assert.is_number(weightGroup.value.min)
			assert.are.equals(weightGroup.value.min, result.minWeight)
			-- the weighted stats, readable, in the query's order
			assert.are.equals(#weightGroup.filters, #result.weightedStats)
			for i, filter in ipairs(weightGroup.filters) do
				assert.are.equals(filter.id, result.weightedStats[i].id)
				assert.are.equals(filter.value.weight, result.weightedStats[i].weight)
				assert.is_string(result.weightedStats[i].text)
			end
		end)

		it("weights by the build's saved trade weights, else Full DPS and Effective Hit Pool as the Trader does", function()
			local result = helmetQuery()
			assert.are.same({
				{ stat = "FullDPS", label = "Full DPS", weight = 1 },
				{ stat = "TotalEHP", label = "Effective Hit Pool", weight = 0.5 },
			}, result.statWeights)
		end)

		it("names the league and links the search on the trade site", function()
			local result = helmetQuery()
			assert.are.equals("Forbidden Rites", result.league)
			local prefix = "https://www.pathofexile.com/trade2/search/poe2/Forbidden%20Rites/"
			assert.are.equals(prefix, result.link:sub(1, #prefix))
		end)

		it("leaves the Trader's choices and the build as they were", function()
			loadGrimPillars()
			local tradeQuery = build.itemsTab.tradeQuery
			tradeQuery.statSortSelectionList = { { label = "Life", stat = "Life", weightMult = 0.7 } }
			tradeQuery.pbLeague = "Standard"
			tradeQuery.tradeTypeIndex = 2
			local generator = tradeQuery.tradeQueryGenerator
			local popup = main.popups[1]
			local result = ok("trade_query", { slot = "Ring 1", league = "Hardcore", weights = { { stat = "TotalEHP", weight = 1 } }, maxPrice = 3, listingType = "any" })
			assert.are.equals("Hardcore", result.league)
			assert.are.same({ { label = "Life", stat = "Life", weightMult = 0.7 } }, tradeQuery.statSortSelectionList)
			assert.are.equals("Standard", tradeQuery.pbLeague)
			assert.are.equals(2, tradeQuery.tradeTypeIndex)
			assert.are.equals(generator, tradeQuery.tradeQueryGenerator)
			assert.is_false(build.modFlag)
			assert.are.equals(popup, main.popups[1])
			-- nothing was downloaded: the league was given
			assert.are.equals(0, #downloads)
		end)

		it("uses the Trader's league, listing type and the build's saved weights when none are given", function()
			loadGrimPillars()
			local tradeQuery = build.itemsTab.tradeQuery
			tradeQuery.statSortSelectionList = { { label = "Life", stat = "Life", weightMult = 0.7 } }
			tradeQuery.pbLeague = "Standard"
			tradeQuery.tradeTypeIndex = 2
			local result = ok("trade_query", { slot = "Ring 1" })
			assert.are.equals("Standard", result.league)
			assert.are.equals("available", result.query.query.status.option)
			assert.are.same({ { stat = "Life", label = "Life", weight = 0.7 } }, result.statWeights)
			assert.are.equals(0, #downloads)
		end)

		it("passes the Query Options dialog's choices into the search", function()
			loadGrimPillars()
			local result = ok("trade_query", {
				slot = "Helmet", league = "Standard", listingType = "any",
				maxPrice = 5, maxPriceCurrency = "divine", maxLevel = 60, sockets = 2, includeMirrored = false,
				required = { { stat = "+# to maximum Life", min = 50 } },
				blocked = { { stat = "explicit.stat_3299347043" } },
			})
			local query = result.query.query
			assert.are.equals("any", query.status.option)
			assert.are.same({ option = "divine", max = 5 }, query.filters.trade_filters.filters.price)
			assert.are.same({ max = 60 }, query.filters.req_filters.filters.lvl)
			assert.are.same({ min = 2 }, query.filters.equipment_filters.filters.rune_sockets)
			assert.is_false(query.filters.misc_filters.filters.mirrored)
			assert.are.same({ { id = "explicit.stat_3299347043", value = { min = 50 } } }, query.stats[2].filters)
			assert.are.equals("explicit.stat_3299347043", query.stats[3].filters[1].id)
		end)

		it("defaults to the Trader's last Query Options, and leaves them as they were", function()
			loadGrimPillars()
			local remembered = { lastMaxPrice = 7, lastMaxPriceTypeIndex = 4, lastIncludeMirrored = false, lastMaxLevel = 50, lastAugmentBehaviourIdx = 2 }
			build.itemsTab.tradeQuery.tradeQueryGenerator = remembered
			local before = copyTable(remembered)
			local result = ok("trade_query", { slot = "Helmet", league = "Standard" })
			local query = result.query.query
			assert.are.same({ option = "divine", max = 7 }, query.filters.trade_filters.filters.price)
			assert.are.same({ max = 50 }, query.filters.req_filters.filters.lvl)
			assert.is_false(query.filters.misc_filters.filters.mirrored)
			assert.are.equals("Keep", result.options.runeBehaviour)
			assert.are.equals(7, result.options.maxPrice)
			assert.are.same(before, remembered)
			-- what is given wins, and 0 clears a limit
			result = ok("trade_query", { slot = "Helmet", league = "Standard", maxPrice = 0, maxLevel = 0, includeMirrored = true })
			assert.is_nil(result.query.query.filters.trade_filters)
			assert.is_nil(result.query.query.filters.req_filters)
			assert.is_nil(result.query.query.filters.misc_filters)
			assert.are.same(before, remembered)
		end)

		it("refuses the options the dialog does not offer for the row, the first of them, saying where it does", function()
			loadGrimPillars()
			for _, case in ipairs({
				{ "Ring 1", { runeBehaviour = "Keep", sockets = 1 }, "'runeBehaviour' only for weapons, helmets, body armours, gloves and boots; leave it out for Ring 1." },
				{ "Ring 1", { sockets = 0, jewelType = "Base" }, "'sockets' only for weapons and armour" },
				{ "Socket #1", { sockets = 1 }, "'sockets' only for weapons and armour" },
				{ "Ring 1", { jewelType = "Base", jewelSocket = "Socket #1" }, "'jewelType' only for jewel sockets" },
				{ "Helmet", { jewelSocket = "Socket #1" }, "'jewelSocket' only for Megalomaniac, Heart of the Well, Against the Darkness and Pale Sovereign's Demand" },
				{ "Heart of the Well", { runeBehaviour = "Keep" }, "'runeBehaviour' only" },
				{ "Heart of the Well", { sockets = 1 }, "'sockets' only" },
				{ "Heart of the Well", { jewelType = "Base" }, "'jewelType' only" },
				{ "Heart of the Well", { required = { { stat = "x" } } }, "'required and blocked' only for slots, not for the unique rows" },
				{ "Heart of the Well", { blocked = { { stat = "x" } } }, "'required and blocked' only" },
			}) do
				local args = case[2]
				args.slot, args.league = case[1], "Standard"
				local message = fails("trade_query", args)
				assert.is_truthy(message:find(case[3], 1, true), message)
			end
		end)

		it("reports the options the dialog shows for the row, at its defaults, and no others", function()
			loadGrimPillars()
			local function options(slot)
				return ok("trade_query", { slot = slot, league = "Standard" }).options
			end
			local shared = { includeCorrupted = true, includeMirrored = true, maxPrice = 0, maxPriceCurrency = "exalted_equivalent", maxLevel = 0 }
			local function with(more)
				local expected = copyTable(shared)
				for key, value in pairs(more) do
					expected[key] = value
				end
				return expected
			end
			assert.are.same(shared, options("Ring 1"))
			assert.are.same(with({ runeBehaviour = "Copy Current", sockets = 0 }), options("Helmet"))
			assert.are.same(with({ jewelType = "Base" }), options("Socket #1"))
			assert.are.same(shared, options("Heart of the Well"))
		end)

		it("gives the generator the choices as the dialog's Execute button does", function()
			loadGrimPillars()
			local class = common.classes.TradeQueryGenerator
			local startQuery = class.StartQuery
			finally(function()
				class.StartQuery = startQuery
			end)
			local given
			class.StartQuery = function(self, slot, options)
				given = copyTable(options, true)
				return startQuery(self, slot, options)
			end
			ok("trade_query", { slot = "Helmet", league = "Standard", runeBehaviour = "Keep", maxPrice = 5, includeCorrupted = false })
			assert.is_true(given.includeRunes)
			assert.is_false(given.includeCorrupted)
			assert.are.equals(5, given.maxPrice)
			-- The trade site's own conversion is no currency
			assert.is_nil(given.maxPriceType)
			assert.is_nil(given.special)
			ok("trade_query", { slot = "Helmet", league = "Standard", runeBehaviour = "Remove" })
			assert.is_nil(given.includeRunes)
			assert.is_nil(given.maxPrice)
			-- A stat only base jewels can have
			ok("trade_query", { slot = "Socket #1", league = "Standard", jewelType = "Base", required = { { stat = "# to Maximum Rage", min = 1 } } })
			assert.are.same({ { tradeId = "explicit.stat_1181501418", value = 1 } }, given.requiredMods)
			local message = fails("trade_query", { slot = "Socket #1", league = "Standard", jewelType = "Radius", required = { { stat = "# to Maximum Rage" } } })
			assert.is_truthy(message:find("# to Maximum Rage", 1, true), message)
			ok("trade_query", { slot = "Heart of the Well", league = "Standard" })
			assert.are.same({ itemName = "Heart of the Well" }, given.special)
		end)

		it("takes stat weights as Adjust search weights does", function()
			loadGrimPillars()
			local result = ok("trade_query", { slot = "Helmet", league = "Standard", weights = { { stat = "Life", weight = 1 } } })
			assert.are.same({ { stat = "Life", label = "Life", weight = 1 } }, result.statWeights)
			local message = fails("trade_query", { slot = "Helmet", league = "Standard", weights = { { stat = "Nonsense", weight = 1 } } })
			assert.is_truthy(message:find("Nonsense", 1, true))
			assert.is_truthy(message:find("FullDPS", 1, true))
		end)

		it("refuses a slot the Trader does not list, naming the ones it does", function()
			loadGrimPillars()
			local message = fails("trade_query", { slot = "Ring 3" })
			assert.is_truthy(message:find("Helmet", 1, true))
			assert.is_truthy(message:find("Heart of the Well", 1, true))
		end)

		it("offers the jewel options, not the rune ones, for a jewel socket in a weapon", function()
			loadGrimPillars()
			local weapon = new("Item"):Item("Rarity: RARE\nTest Weapon\nWooden Club\nSockets: J")
			build.itemsTab:AddItem(weapon, true)
			build.itemsTab:EquipItemInSet(weapon, build.itemsTab.activeItemSetId)
			build.buildFlag = true
			runCallback("OnFrame")
			local result = ok("trade_query", { slot = "Weapon 1 Jewel Socket 1", league = "Standard" })
			assert.are.equals("jewel", result.query.query.filters.type_filters.filters.category.option)
			assert.are.equals("Base", result.options.jewelType)
			assert.is_nil(result.options.runeBehaviour)
			local message = fails("trade_query", { slot = "Weapon 1 Jewel Socket 1", league = "Standard", runeBehaviour = "Keep" })
			assert.is_truthy(message:find("runeBehaviour", 1, true))
		end)

		it("refuses a slot the Trader cannot weight", function()
			loadGrimPillars()
			local message = fails("trade_query", { slot = "Charm 1", league = "Standard" })
			assert.is_truthy(message:find("Charm 1", 1, true))
		end)

		it("refuses a required stat that is not offered for the slot", function()
			loadGrimPillars()
			local message = fails("trade_query", { slot = "Helmet", league = "Standard", required = { { stat = "no such stat" } } })
			assert.is_truthy(message:find("no such stat", 1, true))
		end)

		it("searches a jewel for a passive tree socket", function()
			loadGrimPillars()
			local result = ok("trade_query", { slot = "Socket #1", league = "Standard" })
			assert.are.equals("jewel", result.query.query.filters.type_filters.filters.category.option)
		end)

		it("searches one of the Trader's unique rows in a jewel socket", function()
			loadGrimPillars()
			local result = ok("trade_query", { slot = "Heart of the Well", jewelSocket = "Socket #1", league = "Standard" })
			assert.are.equals("Heart of the Well", result.query.query.name)
			assert.are.equals("Socket #1", result.jewelSocket)
		end)

		it("weights the passives a Megalomaniac can allocate, in a jewel socket", function()
			loadGrimPillars()
			local result = ok("trade_query", { slot = "Megalomaniac", league = "Standard" })
			assert.are.equals("Megalomaniac", result.query.query.name)
			assert.is_false(result.options.includeCorrupted)
			assert.is_true(#result.weightedStats > 0)
			assert.is_truthy(result.weightedStats[1].id:find("^enchant%."))
			local message = fails("trade_query", { slot = "Megalomaniac", league = "Standard", includeCorrupted = true })
			assert.is_truthy(message:find("already corrupted", 1, true))
		end)

		it("stops when the build changes while the weights are worked out", function()
			loadGrimPillars()
			local message = fails("trade_query", { slot = "Helmet", league = "Standard" }, function(frames)
				if frames == 0 then
					build.buildFlag = true
				end
			end)
			assert.is_truthy(message:find("run it again", 1, true))
		end)

		it("falls back to the first seasonal league on the trade site", function()
			loadGrimPillars()
			build.itemsTab.tradeQuery.pbLeague = nil
			local result = ok("trade_query", { slot = "Belt" })
			assert.are.equals("Forbidden Rites", result.league)
			assert.are.equals("https://www.pathofexile.com/api/trade2/data/leagues", downloads[1].url)
		end)
	end)

	describe("trade_search", function()
		local realApi

		-- Path of Building logged in to Path of Exile, with a stand-in token that is not about to expire.
		local function logIn()
			realApi = { authToken = main.api.authToken, refreshToken = main.api.refreshToken, tokenExpiry = main.api.tokenExpiry }
			main.api.authToken, main.api.refreshToken, main.api.tokenExpiry = "test-token", "test-refresh", os.time() + 3600
		end

		after_each(function()
			if realApi then
				main.api.authToken, main.api.refreshToken, main.api.tokenExpiry = realApi.authToken, realApi.refreshToken, realApi.tokenExpiry
				realApi = nil
			end
		end)

		-- The requests sent to the trade site's search or fetch endpoint.
		local function requested(kind)
			local list = { }
			for _, download in ipairs(downloads) do
				if download.url:find("/api/trade2/" .. kind .. "/", 1, true) then
					table.insert(list, download)
				end
			end
			return list
		end

		it("runs the Trader's weighted search and measures every listing on the build", function()
			loadGrimPillars()
			logIn()
			local result = ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites" })
			local searches = requested("search")
			assert.are.equals(1, #searches)
			assert.are.equals("https://www.pathofexile.com/api/trade2/search/poe2/Forbidden%20Rites", searches[1].url)
			assert.is_truthy(searches[1].params.header:find("Authorization: Bearer test-token", 1, true))
			local body = dkjson.decode(searches[1].params.body)
			assert.are.same({ ["statgroup.0"] = "desc" }, body.sort)
			assert.are.equals("weight", body.query.stats[1].type)
			-- two pages of ten, as the Trader's default
			assert.are.equals(2, #requested("fetch"))
			assert.are.equals("generated", result.searched)
			assert.are.equals("Forbidden Rites", result.league)
			assert.are.equals("https://www.pathofexile.com/trade2/search/poe2/Forbidden%20Rites/QID", result.link)
			assert.are.equals("stat_value", result.sortBy)
			assert.is_true(result.found > 10)
			assert.are.equals(result.found, #result.listings)
			local previous, whispered
			for rank, listing in ipairs(result.listings) do
				assert.are.equals(rank, listing.rank)
				assert.is_string(listing.item)
				assert.is_string(listing.seller)
				assert.is_string(listing.listed)
				assert.is_number(listing.price.amount)
				assert.is_number(listing.score)
				assert.are.equals(2, #listing.stats)
				if previous then
					assert.is_true(listing.score <= previous + 0.1)
				end
				previous = listing.score
				if listing.whisper then
					whispered = true
					assert.is_nil(listing.link)
				else
					assert.is_truthy(listing.link:find("^https://www%.pathofexile%.com/trade2/search/poe2/Forbidden%%20Rites/"))
				end
				-- regal orbs have a Currency Exchange rate; transmutation orbs have none
				if listing.price.currency == "regal" then
					assert.is_number(listing.divine)
					assert.is_number(listing.exalted)
				elseif listing.price.currency == "transmute" then
					assert.is_nil(listing.divine)
				end
			end
			assert.is_true(whispered)
		end)

		it("refuses without the Path of Exile login, before asking the trade site anything", function()
			loadGrimPillars()
			realApi = { authToken = main.api.authToken, refreshToken = main.api.refreshToken, tokenExpiry = main.api.tokenExpiry }
			main.api.authToken = nil
			local message = fails("trade_search", { slot = "Ring 1", league = "Forbidden Rites" })
			assert.is_truthy(message:find("Authorize with Path of Exile", 1, true))
			assert.are.equals(0, #downloads)
		end)

		it("runs a pasted trade link in the link's league, as Price Item does", function()
			loadGrimPillars()
			logIn()
			local code = tradeHelpers.B64GzipEncode(dkjson.encode({ status = { option = "securable" }, stats = { { type = "and", filters = { } } }, filters = { type_filters = { filters = { category = { option = "accessory.ring" } } } } }))
			local result = ok("trade_search", { slot = "Ring 1", link = "https://www.pathofexile.com/trade2/search/poe2/Forbidden%20Rites/" .. code })
			assert.are.equals("link", result.searched)
			assert.are.equals("Forbidden Rites", result.league)
			local searches = requested("search")
			assert.are.equals(1, #searches)
			assert.are.equals("https://www.pathofexile.com/api/trade2/search/poe2/Forbidden%20Rites", searches[1].url)
			local body = dkjson.decode(searches[1].params.body)
			assert.are.same({ price = "asc" }, body.sort)
			assert.are.equals("accessory.ring", body.query.filters.type_filters.filters.category.option)
			assert.is_true(#result.listings > 0)
		end)

		it("refuses Query Options with a link or a ready query", function()
			loadGrimPillars()
			logIn()
			local message = fails("trade_search", { slot = "Ring 1", query = { type = "Gold Ring" }, maxPrice = 3 })
			assert.is_truthy(message:find("maxPrice", 1, true))
			assert.are.equals(0, #downloads)
		end)

		it("runs a ready query sorted by price, and sorts by price when every currency has a rate", function()
			loadGrimPillars()
			logIn()
			-- the regal orb listings only
			search.ids = { }
			for _, entry in ipairs(LISTINGS) do
				if entry.listing.price.currency == "regal" then
					table.insert(search.ids, entry.id)
				end
			end
			local result = ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Lazuli Ring" }, sortBy = "price" })
			assert.are.equals(1, #requested("search"))
			local body = dkjson.decode(requested("search")[1].params.body)
			assert.are.same({ price = "asc" }, body.sort)
			assert.are.same({ type = "Lazuli Ring" }, body.query)
			assert.are.equals("query", result.searched)
			assert.are.equals("price", result.sortBy)
			assert.is_nil(result.notes)
			-- the listings Path of Building can read, cheapest first
			assert.is_true(result.found > 5 and result.found <= #search.ids)
			assert.are.equals(result.found, #result.listings)
			for rank = 2, #result.listings do
				assert.is_true(result.listings[rank].divine >= result.listings[rank - 1].divine)
			end
		end)

		it("fails at once, and lets the next search run, when the trade site returns gems Path of Building cannot read", function()
			loadGrimPillars()
			logIn()
			-- A gem listing, as the trade site returns one: no rarity, which Path of Building's reader writes first
			local gem = copyTable(LISTINGS[1])
			gem.id = "GEM"
			gem.item.rarity = nil
			gem.item.name = ""
			gem.item.typeLine = "Uul-Netol's Embrace"
			gem.item.baseType = "Uul-Netol's Embrace"
			LISTING_BY_ID.GEM = gem
			search.ids = { "GEM" }
			local message = fails("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { term = "Uul-Netol's Embrace" } })
			LISTING_BY_ID.GEM = nil
			assert.is_truthy(message:find("could not read the listings", 1, true))
			assert.is_truthy(message:find("rarity", 1, true))
			assert.is_nil(message:find("The trade site answered", 1, true))
			-- The search is over: the next one runs instead of waiting for it
			search.ids = LISTING_IDS
			ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Lazuli Ring" } })
		end)

		it("falls back to stat value as the Trader does when a currency has no rate", function()
			loadGrimPillars()
			logIn()
			local result = ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" }, sortBy = "price" })
			assert.are.equals("stat_value", result.sortBy)
			assert.is_truthy(result.notes[1]:find("no Currency Exchange rate", 1, true))
		end)

		it("fetches the pages asked for and returns the best listings asked for", function()
			loadGrimPillars()
			logIn()
			local result = ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" }, pages = 1, limit = 3 })
			assert.are.equals(1, #requested("fetch"))
			assert.is_true(result.found <= 10)
			assert.are.equals(3, #result.listings)
		end)

		it("gives up when the trade site asks to wait longer than it waits", function()
			loadGrimPillars()
			logIn()
			search.answer = { status = "429 Too Many Requests", header = "Retry-After: 600\n" .. RATE_LIMIT_HEADERS, body = "{}", error = "Response code: 429" }
			local message = fails("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" } })
			assert.is_truthy(message:find("try again in 600 seconds", 1, true))
		end)

		it("waits when the trade site asks for a short wait", function()
			loadGrimPillars()
			logIn()
			local realTime = os.time
			local now = realTime()
			finally(function()
				os.time = realTime
			end)
			-- a clock that moves a second every frame
			os.time = function(date)
				if date then
					return realTime(date)
				end
				return now
			end
			search.answer = { status = "429 Too Many Requests", header = "Retry-After: 3\n" .. RATE_LIMIT_HEADERS, body = "{}", error = "Response code: 429" }
			local result = ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" } }, function()
				now = now + 1
				if #requested("search") == 1 then
					search.answer = nil
				end
			end)
			assert.are.equals(2, #requested("search"))
			assert.is_true(#result.listings > 0)
		end)

		it("leaves the Trader's results, fetch count and the build as they were", function()
			loadGrimPillars()
			logIn()
			local tradeQuery = build.itemsTab.tradeQuery
			local fetchCount = tradeQuery.tradeQueryRequests.maxFetchPerSearch
			ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" }, pages = 3 })
			assert.are.equals(fetchCount, tradeQuery.tradeQueryRequests.maxFetchPerSearch)
			assert.are.same({ }, tradeQuery.resultTbl)
			assert.are.same({ }, tradeQuery.sortedResultTbl)
			assert.is_false(build.modFlag)
		end)

		-- The regal orb listings, which all have a Currency Exchange rate.
		local function regalListings()
			local ids = { }
			for _, entry in ipairs(LISTINGS) do
				if entry.listing.price.currency == "regal" then
					table.insert(ids, entry.id)
				end
			end
			return ids
		end

		it("sorts by stat value per price, and in the trade site's order, as the Trader's Sort By does", function()
			loadGrimPillars()
			logIn()
			search.ids = regalListings()
			local result = ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" }, sortBy = "stat_value_per_price" })
			assert.are.equals("stat_value_per_price", result.sortBy)
			assert.is_nil(result.notes)
			result = ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" }, sortBy = "weighted_sum" })
			assert.are.equals("weighted_sum", result.sortBy)
			-- the order the trade site gave, less the listings Path of Building cannot read
			local position = { }
			for index, id in ipairs(search.ids) do
				position[LISTING_BY_ID[id].listing.account.name] = index
			end
			for rank = 2, #result.listings do
				assert.is_true(position[result.listings[rank].seller] > position[result.listings[rank - 1].seller])
			end
		end)

		it("says how long ago each listing was listed", function()
			loadGrimPillars()
			logIn()
			local result = ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" } })
			for _, listing in ipairs(result.listings) do
				assert.is_truthy(listing.age:find("^%d+ days$") or listing.age:find("^%d+ hours$") or listing.age == "under an hour")
			end
		end)

		it("says how long ago a listing was listed in every time zone, as Windows' os.time answers there", function()
			loadGrimPillars()
			logIn()
			local realTime = os.time
			finally(function()
				os.time = realTime
			end)
			-- The fields as UTC, whatever zone this machine is in
			local machine = realTime(os.date("!*t", 86400)) - 86400
			local function utc(date)
				return realTime({ year = date.year, month = date.month, day = date.day + 1, hour = date.hour, min = date.min, sec = date.sec, isdst = false }) - 86400 - machine
			end
			local indexed = LISTINGS[1].listing.indexed
			local year, month, day, hour, min, sec = indexed:match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
			local now = utc({ year = year, month = month, day = day, hour = hour, min = min, sec = sec }) + 5 * 3600 + 60
			-- Hours east of UTC now and in 1970 (London was an hour ahead then), and whether it is summer there
			for _, zone in ipairs({ { east = 0, in1970 = 0 }, { east = 1, in1970 = 1 }, { east = 14, in1970 = 14 }, { east = -12, in1970 = -12 }, { east = 0, in1970 = 1 },
				{ east = 1, in1970 = 1, summer = true } }) do
				os.time = function(date)
					if not date then
						return now
					end
					local hoursEast = tonumber(date.year) < 1972 and zone.in1970 or zone.east
					-- Fields without isdst are what the clock showed: an hour ahead while daylight saving time holds
					if zone.summer and date.isdst == nil then
						hoursEast = hoursEast + 1
					end
					-- Windows gives no time for fields before 1970 in UTC, such as the epoch's own east of UTC
					local time = utc(date) - hoursEast * 3600
					return time >= 0 and time or nil
				end
				local result = ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" } })
				local age
				for _, listing in ipairs(result.listings) do
					age = listing.listed == indexed and listing.age or age
				end
				assert.are.equals("5 hours", age, "UTC" .. (zone.east < 0 and "" or "+") .. zone.east .. ", " .. zone.in1970 .. " in 1970" .. (zone.summer and ", in summer" or ""))
			end
		end)

		it("pages through the last search's listings without asking the trade site again", function()
			loadGrimPillars()
			logIn()
			local args = { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" }, limit = 5 }
			local first = ok("trade_search", args)
			assert.are.equals(5, #first.listings)
			assert.are.equals(5, first.next_offset)
			local requests = #downloads
			args.offset = first.next_offset
			local second = ok("trade_search", args)
			assert.are.equals(requests, #downloads)
			assert.are.equals(6, second.listings[1].rank)
			assert.are.equals(first.found, second.found)
			-- another search runs anew
			ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Gold Ring" }, offset = 5 })
			assert.is_true(#downloads > requests)
		end)

		it("refuses links it cannot read, before asking the trade site anything", function()
			loadGrimPillars()
			logIn()
			local message = fails("trade_search", { slot = "Ring 1", link = "https://www.pathofexile.com/trade2/search/poe2/Forbidden%20Rites/Ab3dE9fG" })
			assert.is_truthy(message:find("'query'", 1, true))
			message = fails("trade_search", { slot = "Ring 1", link = "https://www.pathofexile.com/trade2/search/xbox/Standard/Ab3dE9fG" })
			assert.is_truthy(message:find("realm", 1, true))
			message = fails("trade_search", { slot = "Ring 1", link = "https://www.pathofexile.com/trade/search/Standard/Ab3dE9fG" })
			assert.is_truthy(message:find("trade2/search/poe2", 1, true))
			message = fails("trade_search", { slot = "Ring 1", link = "https://www.pathofexile.com/trade2/search/poe2/Standard/x", query = { type = "Gold Ring" } })
			assert.is_truthy(message:find("not both", 1, true))
			assert.are.equals(0, #downloads)
		end)

		it("takes the Trader's Sort By and page count when none are given, and says when it fetches fewer pages", function()
			loadGrimPillars()
			logIn()
			local tradeQuery = build.itemsTab.tradeQuery
			tradeQuery.pbItemSortSelectionIndex, tradeQuery.maxFetchPages = 4, 8
			local result = ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" } })
			assert.are.equals("weighted_sum", result.sortBy)
			assert.are.equals("The Trader fetches 8 pages; this fetches at most 5.", result.notes[1])
		end)

		it("sends a ready query with its own order, and returns no listings when nothing matches", function()
			loadGrimPillars()
			logIn()
			search.ids, search.total = { }, 0
			local result = ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { query = { type = "Ruby Ring" }, sort = { indexed = "desc" } } })
			local body = dkjson.decode(requested("search")[1].params.body)
			assert.are.same({ query = { type = "Ruby Ring" }, sort = { indexed = "desc" } }, body)
			assert.are.equals(0, result.found)
			assert.are.equals(0, #result.listings)
		end)

		it("renews the login before it asks the trade site anything, and stops when that fails", function()
			loadGrimPillars()
			logIn()
			local answer
			main.api.ValidateAuth = function(_, callback)
				answer = callback
			end
			finally(function()
				main.api.ValidateAuth = nil
			end)
			local message = fails("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" } }, function(frames)
				if frames == 5 then
					assert.are.equals(0, #requested("search"))
					answer(false)
				end
			end)
			assert.is_truthy(message:find("login could not be renewed", 1, true), message)
			assert.are.equals(0, #requested("search"))
		end)

		it("waits for the Currency Exchange rates before it answers", function()
			loadGrimPillars()
			logIn()
			search.ids = regalListings()
			local download, held = launch.DownloadPage, nil
			launch.DownloadPage = function(self, url, callback, params)
				if url:find("currency-exchange", 1, true) then
					held = function()
						download(self, url, callback, params)
					end
					return
				end
				return download(self, url, callback, params)
			end
			local result = ok("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" } }, function(frames)
				if frames == 20 then
					held()
				end
			end)
			assert.is_number(result.listings[1].divine)
		end)

		it("measures an amulet with the build's anoint unless told otherwise, as the Query Options do", function()
			loadGrimPillars()
			logIn()
			local amulet = copyTable(LISTINGS[1])
			amulet.id, amulet.item.typeLine, amulet.item.baseType, amulet.item.implicitMods = "AMULET", "Solar Amulet", "Solar Amulet", nil
			LISTING_BY_ID.AMULET = amulet
			finally(function()
				LISTING_BY_ID.AMULET = nil
			end)
			search.ids = { "AMULET" }
			local copied = ok("trade_search", { slot = "Amulet", league = "Forbidden Rites" })
			assert.is_truthy(copied.listings[1].item:find("Allocates Barbaric Strength", 1, true), copied.listings[1].item)
			local removed = ok("trade_search", { slot = "Amulet", league = "Forbidden Rites", anointBehaviour = "Remove" })
			assert.is_nil(removed.listings[1].item:find("Allocates", 1, true))
		end)

		it("offers the anoint behaviour only for the amulet, as the dialog does", function()
			loadGrimPillars()
			logIn()
			local message = fails("trade_search", { slot = "Ring 1", league = "Forbidden Rites", anointBehaviour = "Remove" })
			assert.is_truthy(message:find("amulet", 1, true))
		end)

		it("stops when the build changes during the search", function()
			loadGrimPillars()
			logIn()
			local message = fails("trade_search", { slot = "Ring 1", league = "Forbidden Rites", query = { type = "Ruby Ring" } }, function(frames)
				if frames == 0 then
					build.buildFlag = true
				end
			end)
			assert.is_truthy(message:find("run it again", 1, true))
		end)
	end)

	describe("trade_price", function()
		local McpPricing = LoadModule("Modules/McpPricing")
		local realApi

		-- A rare ring as the game copies it (Ctrl+C), from one of the real listings.
		local RARE_RING = [[
Item Class: Rings
Rarity: Rare
Spirit Knot
Ruby Ring
--------
Requires: Level 44
--------
Item Level: 55
--------
+23% to Fire Resistance (implicit)
--------
7% increased Fire Damage
+67 to maximum Life
+101 to maximum Mana
+29% to Fire Resistance
+9% to Cold Resistance
51% increased Mana Regeneration Rate
]]
		local UNIQUE_AMULET = [[
Item Class: Amulets
Rarity: Unique
Astramentis
Stellar Amulet
--------
Requires: Level 64
--------
Item Level: 79
--------
+6 to all Attributes (implicit)
--------
+92 to all Attributes
-4 Physical Damage taken from Attack Hits
]]
		-- A unique on a runeforged base, copied with Ctrl+Alt+C (its ranges in the text)
		local RUNEFORGED_UNIQUE = [[
Item Class: One Hand Maces
Rarity: Unique
Trenchtimbre
Runeforged Spiked Club
--------
Quality: +20% (augmented)
Physical Damage: 85-142 (augmented)
Critical Hit Chance: 5.00%
Attacks per Second: 1.93 (augmented)
--------
Requires: Level 40, 72 Str
--------
Sockets: S S
--------
Item Level: 80
--------
Minions gain 20% of their Physical Damage as Extra Lightning Damage (rune)
--------
{ Unique Modifier — Damage, Physical, Attack }
Adds 15(13-15) to 25(22-25) Physical Damage
{ Unique Modifier — Attack, Speed }
29(20-30)% increased Attack Speed
{ Unique Modifier — Minion, Gem }
+2(1-2) to Level of all Minion Skills
{ Unique Modifier — Attack, Speed }
Increases and Reductions to Minion Attack Speed also affect you — Unscalable Value
--------
Ezomyte loyalty was not given to distant leaders.
It was earned by comrades in arms.
--------
Corrupted
]]
		local NORMAL_RING = [[
Item Class: Rings
Rarity: Normal
Prismatic Ring
--------
Requires: Level 35
--------
Item Level: 82
]]
		local EXALTED_ORB = [[
Item Class: Stackable Currency
Rarity: Currency
Exalted Orb
--------
Stack Size: 3/5000
--------
Augments a Rare item with a new random modifier
]]

		local LESSER_IRON_RUNE = [[
Item Class: Augment
Rarity: Currency
Lesser Iron Rune
--------
Stack Size: 2/10
--------
Martial Weapon: 15% increased Physical Damage
Armour: 10% increased Armour, Evasion and Energy Shield
]]
		local UNCUT_GEM = [[
Item Class: Uncut Skill Gems
Rarity: Currency
Uncut Skill Gem
--------
Level: 13
--------
Creates a Skill Gem or Level an existing gem to level 13
]]
		local UNKNOWN_CURRENCY = [[
Item Class: Stackable Currency
Rarity: Currency
Mystery Orb
--------
Stack Size: 1/10
]]

		local function logIn()
			realApi = { authToken = main.api.authToken, refreshToken = main.api.refreshToken, tokenExpiry = main.api.tokenExpiry }
			main.api.authToken, main.api.refreshToken, main.api.tokenExpiry = "test-token", "test-refresh", os.time() + 3600
		end

		after_each(function()
			if realApi then
				main.api.authToken, main.api.refreshToken, main.api.tokenExpiry = realApi.authToken, realApi.refreshToken, realApi.tokenExpiry
				realApi = nil
			end
		end)

		local function searchBodies()
			local bodies = { }
			for _, download in ipairs(downloads) do
				if download.url:find("/api/trade2/search/", 1, true) then
					table.insert(bodies, (dkjson.decode(download.params.body)))
				end
			end
			return bodies
		end

		local function filterFor(filters, key)
			for _, filter in ipairs(filters) do
				if filter.key == key then
					return filter
				end
			end
		end

		it("reads a pasted item and shows what drives its price, without the trade site", function()
			loadGrimPillars()
			local result = ok("trade_price", { item = RARE_RING, dryRun = true })
			assert.are.equals("Spirit Knot", result.item.name)
			assert.are.equals("Ruby Ring", result.item.base)
			-- maximum life first, at 80% of the item's
			assert.are.same({ key = "explicit.stat_3299347043", text = "# to maximum Life", line = "+67 to maximum Life", value = 67, min = 54, searched = true }, result.filters[1])
			local fireRes = filterFor(result.filters, "explicit.stat_3372524247")
			assert.are.equals(23, fireRes.min)
			assert.is_truthy(filterFor(result.filters, "implicit.stat_3372524247"))
			local query = result.query
			assert.are.equals("accessory.ring", query.filters.type_filters.filters.category.option)
			assert.are.equals("nonunique", query.filters.type_filters.filters.rarity.option)
			assert.are.equals("false", query.filters.misc_filters.filters.corrupted.option)
			assert.are.equals("3days", query.filters.trade_filters.filters.indexed.option)
			assert.are.equals("securable", query.status.option)
			assert.are.equals(math.min(#result.filters, McpPricing.MAX_FILTERS), #query.stats[1].filters)
			assert.are.equals(0, #downloads)
		end)

		it("finds a unique by name and searches its rolls", function()
			loadGrimPillars()
			local result = ok("trade_price", { item = UNIQUE_AMULET, dryRun = true })
			assert.are.equals("Astramentis", result.query.name)
			assert.are.equals("Stellar Amulet", result.query.type)
			assert.are.equals(1, #result.filters)
			assert.are.equals(83, result.filters[1].min)
			assert.is_truthy(result.filters[1].text:find("all Attributes", 1, true))
		end)

		it("prices a base to craft on by its base and item level", function()
			loadGrimPillars()
			local result = ok("trade_price", { item = NORMAL_RING, dryRun = true })
			assert.are.equals("Prismatic Ring", result.query.type)
			assert.are.same({ min = 82 }, result.query.filters.type_filters.filters.ilvl)
		end)

		it("prices currency Path of Building knows from the Currency Exchange's last hour, with no login", function()
			loadGrimPillars()
			realApi = { authToken = main.api.authToken, refreshToken = main.api.refreshToken, tokenExpiry = main.api.tokenExpiry }
			main.api.authToken = nil
			local result = ok("trade_price", { item = EXALTED_ORB, league = "Forbidden Rites" })
			assert.are.equals("bulk", result.verdict)
			assert.are.same({ name = "Exalted Orb", itemClass = "Stackable Currency", stack = 3 }, result.item)
			assert.are.equals("currency_exchange", result.source)
			assert.are.equals(1, result.price.each.exalted)
			assert.are.equals(3, result.price.stack.exalted)
			assert.are.equals("high", result.confidence)
			-- the trade site's names and the Currency Exchange, no search
			for _, download in ipairs(downloads) do
				assert.is_nil(download.url:find("/api/trade2/search/", 1, true))
				assert.is_nil(download.url:find("/api/trade2/exchange/", 1, true))
			end
		end)

		it("prices other bulk items from the trade site's currency exchange offers", function()
			loadGrimPillars()
			logIn()
			local result = ok("trade_price", { item = LESSER_IRON_RUNE, league = "Forbidden Rites" })
			assert.are.equals("trade_exchange", result.source)
			assert.are.same({ name = "Lesser Iron Rune", itemClass = "Augment", stack = 2 }, result.item)
			local exchanges = { }
			for _, download in ipairs(downloads) do
				if download.url:find("/api/trade2/exchange/", 1, true) then
					table.insert(exchanges, download)
				end
			end
			assert.are.equals(1, #exchanges)
			assert.are.equals("https://www.pathofexile.com/api/trade2/exchange/poe2/Forbidden%20Rites", exchanges[1].url)
			-- without the login, which the trade site's currency exchange refuses
			assert.is_nil(exchanges[1].params.header:find("Authorization", 1, true))
			assert.are.equals("test-token", main.api.authToken)
			assert.are.same({ "lesser-iron-rune" }, dkjson.decode(exchanges[1].params.body).query.want)
			-- offers of 1, 10, 30 and 150 exalted orbs a rune, with 3, 9, 2 and 1 in stock: by the stock, not the offers
			assert.are.equals(1, result.price.quickSale.each.exalted)
			assert.are.equals(10, result.price.fair.each.exalted)
			assert.are.equals(20, result.price.fair.stack.exalted)
			assert.are.equals(10, result.price.ceiling.each.exalted)
			assert.are.equals(4, #result.offers)
			assert.are.equals(1, result.offers[1].exalted)
			assert.are.equals("medium", result.confidence)
			assert.is_truthy(result.reasons[1]:find("4 offers online, 15 in stock", 1, true))
		end)

		it("names uncut gems with their level, as the trade site lists them", function()
			loadGrimPillars()
			logIn()
			ok("trade_price", { item = UNCUT_GEM, league = "Forbidden Rites" })
			for _, download in ipairs(downloads) do
				if download.url:find("/api/trade2/exchange/", 1, true) then
					assert.are.same({ "uncut-skill-gem-13" }, dkjson.decode(download.params.body).query.want)
				end
			end
		end)

		it("says so when no exchange lists a bulk item", function()
			loadGrimPillars()
			logIn()
			local result = ok("trade_price", { item = UNKNOWN_CURRENCY, league = "Forbidden Rites" })
			assert.are.equals("not priced", result.verdict)
			assert.is_nil(result.price)
			assert.is_truthy(result.reasons[1]:find("Mystery Orb", 1, true))
		end)

		it("asks the trade site's currency exchange with no login", function()
			loadGrimPillars()
			realApi = { authToken = main.api.authToken, refreshToken = main.api.refreshToken, tokenExpiry = main.api.tokenExpiry }
			main.api.authToken = nil
			local result = ok("trade_price", { item = LESSER_IRON_RUNE, league = "Forbidden Rites" })
			assert.are.equals("trade_exchange", result.source)
		end)

		it("fails when the Currency Exchange cannot be read", function()
			loadGrimPillars()
			routes["^https://web%.poecdn%.com/api/currency%-exchange/poe2/%d+$"] = function()
				return { status = "503 Service Unavailable", body = "", error = "Response code: 503" }
			end
			local message = fails("trade_price", { item = EXALTED_ORB, league = "Standard" })
			assert.is_truthy(message:find("Currency Exchange", 1, true))
			assert.is_truthy(message:find("Try again later", 1, true))
		end)

		it("reads the Currency Exchange again only after an hour", function()
			loadGrimPillars()
			local realTime = os.time
			local now = realTime()
			finally(function()
				os.time = realTime
			end)
			os.time = function(date)
				if date then
					return realTime(date)
				end
				return now
			end
			local function exchangeDownloads()
				local count = 0
				for _, download in ipairs(downloads) do
					if download.url:find("currency-exchange", 1, true) then
						count = count + 1
					end
				end
				return count
			end
			ok("trade_price", { item = EXALTED_ORB, league = "Forbidden Rites" })
			ok("trade_price", { item = EXALTED_ORB, league = "Forbidden Rites" })
			assert.are.equals(1, exchangeDownloads())
			now = now + 2 * 60 * 60
			ok("trade_price", { item = EXALTED_ORB, league = "Forbidden Rites" })
			assert.are.equals(2, exchangeDownloads())
		end)

		it("gives up when the trade site's currency exchange asks to wait too long", function()
			loadGrimPillars()
			logIn()
			routes["^https://www%.pathofexile%.com/api/trade2/exchange/poe2/(.+)$"] = function()
				return { status = "429 Too Many Requests", header = "Retry-After: 1800\nX-Rate-Limit-Policy: trade-exchange-request-limit", body = "{}", error = "Response code: 429" }
			end
			local message = fails("trade_price", { item = LESSER_IRON_RUNE, league = "Forbidden Rites" })
			assert.is_truthy(message:find("try again in 1800 seconds", 1, true))
		end)

		it("reads a bulk item without the trade site on a dry run", function()
			loadGrimPillars()
			local result = ok("trade_price", { item = LESSER_IRON_RUNE, dryRun = true })
			assert.are.same({ name = "Lesser Iron Rune", itemClass = "Augment", stack = 2 }, result.item)
			assert.are.equals(0, #downloads)
		end)

		it("refuses text it cannot read, naming the class of an item it does not price", function()
			loadGrimPillars()
			local message = fails("trade_price", { item = "hello" })
			assert.is_truthy(message:find("Ctrl+Alt+C", 1, true))
			message = fails("trade_price", { item = [[
Item Class: Tablet
Rarity: Unique
Cruel Hegemony
Overseer Tablet
--------
Item Level: 81
]] })
			assert.is_truthy(message:find("'Tablet'", 1, true))
		end)

		it("prices the item from the cheapest recent comparable listings, every currency converted", function()
			loadGrimPillars()
			logIn()
			local result = ok("trade_price", { item = RARE_RING, league = "Forbidden Rites" })
			local bodies = searchBodies()
			assert.are.equals(1, #bodies)
			assert.are.same({ price = "asc" }, bodies[1].sort)
			assert.are.equals("3days", bodies[1].query.filters.trade_filters.filters.indexed.option)
			assert.are.equals("Forbidden Rites", result.league)
			-- the Currency Exchange rates of Forbidden Rites, for transmutation and augmentation orbs too
			local rates = McpPricing.ExchangeRates(dkjson.decode(TRADE_STATIC), dkjson.decode(CURRENCY_EXCHANGE), "Forbidden Rites")
			assert.is_number(rates.byId.transmute)
			assert.is_number(rates.byId.aug)
			local prices = { }
			for _, entry in ipairs(LISTINGS) do
				table.insert(prices, entry.listing.price.amount * rates.byId[entry.listing.price.currency])
			end
			local summary = McpPricing.Summary(prices)
			assert.are.equals(math.floor(summary.fair * 100 + 0.5) / 100, result.price.fair.exalted)
			assert.are.equals(math.floor(summary.quickSale * 100 + 0.5) / 100, result.price.quickSale.exalted)
			assert.is_true(result.price.ceiling.exalted >= result.price.fair.exalted)
			assert.are.equals("cheap", result.verdict)
			assert.is_true(result.divineInExalted > 100)
			assert.are.equals(8, #result.listings)
			assert.is_string(result.listings[1].item)
			assert.is_string(result.listings[1].age)
			assert.are.equals("https://www.pathofexile.com/trade2/search/poe2/Forbidden%20Rites/QID", result.link)
			assert.are.equals(1, #result.searches)
		end)

		it("leaves out half the filters when nothing at all matches", function()
			loadGrimPillars()
			logIn()
			search.sequence = { { ids = { }, total = 0 }, { ids = LISTING_IDS, total = 150 } }
			local result = ok("trade_price", { item = RARE_RING, league = "Forbidden Rites" })
			assert.are.equals(2, #result.searches)
			assert.are.equals(math.ceil(#result.searches[1].filters / 2), #result.searches[2].filters)
		end)

		it("finds a unique's rolls on another base, and from the ranges the game copies", function()
			loadGrimPillars()
			local result = ok("trade_price", { item = RUNEFORGED_UNIQUE, dryRun = true })
			assert.are.equals("Trenchtimbre", result.query.name)
			local texts = { }
			for _, filter in ipairs(result.filters) do
				texts[filter.text] = filter.min
			end
			assert.are.equals(2, texts["+# to Level of all Minion Skills"] or texts["# to Level of all Minion Skills"])
			assert.are.equals(26, texts["#% increased Attack Speed"] or texts["#% increased Attack Speed (Local)"])
			assert.are.equals("true", result.query.filters.misc_filters.filters.corrupted.option)
		end)

		it("loosens the search when it finds few listings, leaving out the least important filter", function()
			loadGrimPillars()
			logIn()
			search.ids = { LISTING_IDS[1], LISTING_IDS[2] }
			local result = ok("trade_price", { item = RARE_RING, league = "Forbidden Rites" })
			assert.are.equals(3, #result.searches)
			assert.are.equals(#result.searches[1].filters - 1, #result.searches[2].filters)
			assert.are.equals(#result.searches[2].filters - 1, #result.searches[3].filters)
			assert.is_truthy(result.notes[1]:find("Loosened", 1, true))
			assert.are.equals("low", result.confidence)
			local bodies = searchBodies()
			assert.are.equals(#bodies[1].query.stats[1].filters - 1, #bodies[2].query.stats[1].filters)
		end)

		it("tightens the search when it matches many items", function()
			loadGrimPillars()
			logIn()
			search.total = 5000
			local result = ok("trade_price", { item = RARE_RING, league = "Forbidden Rites" })
			assert.are.equals(2, #result.searches)
			assert.are.equals(McpPricing.TIGHT, result.searches[2].share)
			assert.are.equals(64, filterFor(result.filters, "explicit.stat_3299347043").min)
			assert.is_truthy(result.notes[1]:find("Tightened", 1, true))
		end)

		it("keeps the search before a tightened one that finds too few", function()
			loadGrimPillars()
			logIn()
			search.sequence = { { ids = LISTING_IDS, total = 5000 }, { ids = { LISTING_IDS[1] }, total = 1 } }
			local result = ok("trade_price", { item = RARE_RING, league = "Forbidden Rites" })
			assert.are.equals(2, #result.searches)
			assert.are.equals(54, filterFor(result.filters, "explicit.stat_3299347043").min)
			assert.is_truthy(result.notes[2]:find("before it", 1, true))
		end)

		it("leaves out the filters asked, and refuses one the item does not have", function()
			loadGrimPillars()
			local result = ok("trade_price", { item = RARE_RING, dryRun = true, drop = { "explicit.stat_3299347043" } })
			assert.is_nil(filterFor(result.filters, "explicit.stat_3299347043"))
			local message = fails("trade_price", { item = RARE_RING, dryRun = true, drop = { "nothing" } })
			assert.is_truthy(message:find("explicit.stat_3299347043", 1, true))
		end)

		it("runs a ready query once", function()
			loadGrimPillars()
			logIn()
			search.ids = { LISTING_IDS[1], LISTING_IDS[2] }
			local result = ok("trade_price", { item = RARE_RING, league = "Forbidden Rites", query = { type = "Ruby Ring" } })
			assert.are.equals(1, #result.searches)
			assert.are.same({ type = "Ruby Ring" }, searchBodies()[1].query)
			assert.is_nil(result.filters)
		end)

		it("needs the Path of Exile login, but no build", function()
			loadGrimPillars()
			realApi = { authToken = main.api.authToken, refreshToken = main.api.refreshToken, tokenExpiry = main.api.tokenExpiry }
			main.api.authToken = nil
			local message = fails("trade_price", { item = RARE_RING, league = "Forbidden Rites" })
			assert.is_truthy(message:find("Authorize with Path of Exile", 1, true))
			assert.are.equals(0, #downloads)
			assert.is_false(registry.tools.find("trade_price").needsBuild)
		end)

		local MAGIC_RING = [[
Item Class: Rings
Rarity: Magic
Hale Sapphire Ring of the Lynx
--------
Requires: Level 30
--------
Item Level: 45
--------
+20% to Cold Resistance (implicit)
--------
+35 to maximum Life
+15 to Dexterity
]]
		local ES_HELMET = [[
Item Class: Helmets
Rarity: Rare
Onslaught Glance
Ancestral Tiara
--------
Energy Shield: 349 (augmented)
--------
Requires: Level 80
--------
Item Level: 81
--------
+61 to maximum Energy Shield
71% increased Energy Shield
+37 to maximum Life
+23% to Lightning Resistance
]]
		local BOW = [[
Item Class: Bows
Rarity: Rare
Death Song
Recurve Bow
--------
Requires: Level 30
--------
Item Level: 50
--------
Adds 10 to 20 Physical Damage
50% increased Physical Damage
+25% to Cold Resistance
]]
		local STAFF = [[
Item Class: Staves
Rarity: Rare
Grim Branch
Ashen Staff
--------
Requires: Level 10
--------
Item Level: 20
--------
Grants Skill: Level 5 Firebolt (implicit)
--------
+1 to Level of all Fire Spell Skills
]]

		it("prices a magic item by its stats", function()
			loadGrimPillars()
			local result = ok("trade_price", { item = MAGIC_RING, dryRun = true })
			assert.are.equals("MAGIC", result.item.rarity)
			assert.are.equals("explicit.stat_3299347043", result.filters[1].key)
			assert.are.equals(28, result.filters[1].min)
			assert.are.equals("accessory.ring", result.query.filters.type_filters.filters.category.option)
			assert.is_nil(result.query.type)
		end)

		it("searches armour by its defences, not the lines that make them", function()
			loadGrimPillars()
			local result = ok("trade_price", { item = ES_HELMET, dryRun = true })
			local es = filterFor(result.filters, "es")
			assert.is_truthy(es)
			-- Path of Building's own energy shield for the item, flat and increased lines included
			assert.is_true(es.value > 150)
			for _, filter in ipairs(result.filters) do
				assert.is_falsy(filter.text:find("(Local)", 1, true), filter.text)
			end
			-- life, then resistances, then the defences
			assert.are.equals("explicit.stat_3299347043", result.filters[1].key)
			assert.is_truthy(result.filters[2].text:find("Resistance", 1, true))
			assert.are.equals("es", result.filters[3].key)
			assert.are.equals("armour.helmet", result.query.filters.type_filters.filters.category.option)
		end)

		it("searches a weapon by its damage, and finds the category of caster weapons", function()
			loadGrimPillars()
			local result = ok("trade_price", { item = BOW, dryRun = true })
			assert.is_truthy(filterFor(result.filters, "pdps"))
			assert.are.equals("weapon.bow", result.query.filters.type_filters.filters.category.option)
			result = ok("trade_price", { item = STAFF, dryRun = true })
			assert.are.equals("weapon.staff", result.query.filters.type_filters.filters.category.option)
		end)

		it("finds the category of each kind of shield", function()
			loadGrimPillars()
			for base, option in pairs({
				["Hardwood Targe"] = "armour.targe",
				["Leather Buckler"] = "armour.buckler",
				["Blazon Crest Shield"] = "armour.crestshield",
				["Splintered Tower Shield"] = "armour.towershield",
			}) do
				local result = ok("trade_price", { item = "Rarity: RARE\nTest Shield\n" .. base .. "\nImplicits: 0\n+50 to maximum Life", dryRun = true })
				assert.are.equals(option, result.query.filters.type_filters.filters.category.option, base)
			end
		end)

		it("loosens a unique to its most important roll, then to its name", function()
			loadGrimPillars()
			logIn()
			search.sequence = { { ids = { LISTING_IDS[1] }, total = 1 }, { ids = { LISTING_IDS[2] }, total = 1 }, { ids = LISTING_IDS, total = 150 } }
			local result = ok("trade_price", { item = RUNEFORGED_UNIQUE, league = "Forbidden Rites" })
			assert.are.equals(3, #result.searches)
			assert.are.equals(3, #result.searches[1].filters)
			assert.are.same({ "# to Level of all Minion Skills" }, result.searches[2].filters)
			assert.are.equals(0, #result.searches[3].filters)
		end)

		it("prices a unique, by name alone when its rolls find too few", function()
			loadGrimPillars()
			logIn()
			search.sequence = { { ids = { LISTING_IDS[1] }, total = 1 }, { ids = LISTING_IDS, total = 150 } }
			local result = ok("trade_price", { item = UNIQUE_AMULET, league = "Forbidden Rites" })
			assert.are.equals(2, #result.searches)
			assert.are.equals(1, #result.searches[1].filters)
			assert.are.equals(0, #result.searches[2].filters)
			local bodies = searchBodies()
			assert.are.equals("Astramentis", bodies[2].query.name)
			assert.are.equals(0, #bodies[2].query.stats[1].filters)
			assert.is_truthy(result.notes[1]:find("name alone", 1, true))
		end)

		it("says so when nothing recent compares", function()
			loadGrimPillars()
			logIn()
			search.ids, search.total = { }, 0
			local result = ok("trade_price", { item = RARE_RING, league = "Forbidden Rites", maxSearches = 1 })
			assert.are.equals("not found", result.verdict)
			assert.is_nil(result.price)
			assert.are.equals("low", result.confidence)
		end)

		it("gives the listings cheapest first, by the Currency Exchange rates", function()
			loadGrimPillars()
			logIn()
			local result = ok("trade_price", { item = RARE_RING, league = "Forbidden Rites", listings = 20 })
			assert.are.equals(20, #result.listings)
			for rank = 2, #result.listings do
				assert.is_true(result.listings[rank].exalted >= result.listings[rank - 1].exalted)
			end
		end)

		it("prices with no build open", function()
			logIn()
			main:SetMode("LIST")
			runCallback("OnFrame")
			finally(function()
				loadGrimPillars()
			end)
			assert.are_not.equals("BUILD", main.mode)
			local result = ok("trade_price", { item = RARE_RING, league = "Forbidden Rites" })
			assert.are.equals("cheap", result.verdict)
		end)
	end)
end)

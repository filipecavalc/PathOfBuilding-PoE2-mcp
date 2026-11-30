local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")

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

-- The pages asked for, and the answers the stand-in site gives (url -> { body } or { error }).
local downloads, site
local realDownloadPage, realDeflate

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
		site = { ["https://www.pathofexile.com/api/trade2/data/leagues"] = { body = LEAGUES } }
		realDownloadPage = launch.DownloadPage
		launch.DownloadPage = function(self, url, callback, params)
			table.insert(downloads, { url = url, params = params })
			local answer = site[url]
			if not answer then
				return callback({ header = "HTTP/1.1 404 Not Found", body = "" }, "Response code: 404")
			end
			callback({ header = "HTTP/1.1 200 OK", body = answer.body or "" }, answer.error)
		end
		-- Headless, Deflate is a stub; stand in for it so links can be made.
		realDeflate = _G.Deflate
		_G.Deflate = function(text) return "Z" .. text end
	end)

	after_each(function()
		launch.DownloadPage = realDownloadPage
		_G.Deflate = realDeflate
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
end)

-- Path of Building
--
-- Module: MCP Pricing
-- Prices an item pasted from Path of Exile 2 on the trade site, for the trade_price tool: reads the item, picks what drives
-- its price, builds the searches for comparable items (looser or tighter), reads the Currency Exchange rates and sums up
-- the cheapest recent listings as a price. No requests: the tool sends them.
--
local tradeHelpers = LoadModule("Classes/TradeHelpers")
local buySimilar = LoadModule("Classes/CompareBuySimilar")

local t_insert = table.insert
local t_sort = table.sort
local m_floor = math.floor
local m_min = math.min
local m_max = math.max

local M = { }

-- At most this many filters for the item's stats, defences and damage go in a search
M.MAX_FILTERS = 6
-- Each stat at this share of the item's value or more; a tightened search asks for more
M.LOOSE = 0.8
M.TIGHT = 0.95
-- A unique's rolls at this share of the item's value or more
M.UNIQUE_ROLLS = 0.9
-- A search with fewer listings than this is loosened; one that finds more items than this is tightened
M.FEW_LISTINGS = 5
M.MANY_ITEMS = 300
M.MAX_SEARCHES = 3
-- The trade site's "Listed" filter: only listings this recent count
M.RECENT = "3days"
-- The cheapest listings a price is worked out from
M.PRICED_LISTINGS = 20
-- Below this many exalted orbs an item hardly sells
M.CHEAP_EXALTED = 1
-- A Currency Exchange rate is trusted this much when this many items were traded in its hour
M.TRADED_HIGH = 1000
M.TRADED_MEDIUM = 50

local EXALTED = "Metadata/Items/Currency/CurrencyAddModToRare"
local DIVINE = "Metadata/Items/Currency/CurrencyModValues"

-- Item classes the game copies for items traded in bulk, on the Currency Exchange (runes and soul cores are
-- "Augment"; Talismans are weapons).
local BULK_CLASSES = { "Currency", "Augment", "Socketable", "Omen", "Gem", "Fragment", "Essence", "Catalyst", "Splinter", "Distilled", "Wombgift" }

-- The trade site's stat texts by id, from the data Path of Building ships.
local statTexts
function M.StatText(id)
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

-- A bulk item as the game copies it: { name, itemClass, stack }. Uncut gems are named with their level, as the
-- trade site names them ("Uncut Skill Gem (Level 14)").
local function bulkItem(text, itemClass)
	local lines = { }
	for line in text:gmatch("[^\r\n]+") do
		t_insert(lines, line:match("^%s*(.-)%s*$"))
	end
	local name
	for index, line in ipairs(lines) do
		if line:match("^Rarity:") then
			name = lines[index + 1]
			break
		end
	end
	if not name or name == "" or name:match("^%-%-") then
		return nil
	end
	local level = text:match("\nLevel:%s*(%d+)")
	if level and name:match("^Uncut ") then
		name = string.format("%s (Level %d)", name, tonumber(level))
	end
	local stack = text:match("Stack Size:%s*([%d,%.]+)")
	stack = stack and tonumber((stack:gsub("[,%.]", ""))) or 1
	return { name = name, itemClass = itemClass, stack = stack }
end

--- Read a pasted item. Returns the item, or nil and why: "bulk" (with the bulk item: name, itemClass, stack) or
--- "unreadable" (with the item class the game copied, if any).
function M.ReadItem(text)
	local itemClass = text:match("Item Class:%s*([^\r\n]+)")
	if itemClass then
		for _, pattern in ipairs(BULK_CLASSES) do
			if itemClass:find(pattern, 1, true) and not itemClass:find("Charm", 1, true) then
				local bulk = bulkItem(text, itemClass)
				if not bulk then
					return nil, "unreadable", itemClass
				end
				return nil, "bulk", bulk
			end
		end
	end
	local ok, item = pcall(function()
		return new("Item"):Item(text)
	end)
	if not ok or not item.base then
		return nil, "unreadable", itemClass
	end
	return item
end

--- Whether an item is a unique (relics are uniques too).
function M.IsUnique(item)
	return item.rarity == "UNIQUE" or item.rarity == "RELIC"
end
local isUnique = M.IsUnique

--- The share of the item's values a first search asks each filter for.
function M.FirstShare(item)
	return isUnique(item) and M.UNIQUE_ROLLS or M.LOOSE
end

-- The slot whose trade category fits an item (TradeHelpers.getTradeCategory goes by slot; it reads weapons and
-- off-hands by their type in a weapon slot).
local SLOT_BY_TYPE = { Ring = "Ring 1", Amulet = "Amulet", Belt = "Belt", Helmet = "Helmet", ["Body Armour"] = "Body Armour", Gloves = "Gloves", Boots = "Boots", Jewel = "Jewel" }

-- The trade site's category for an item, or nil.
local function category(item)
	if item.type == "Charm" then
		-- the trade site's charm category (Path of Building's own mapping gives every flask for charms)
		return "flask.charm"
	elseif item.type == "Flask" then
		return item.base.subType == "Mana" and "flask.mana" or "flask.life"
	elseif item.type == "Targe" then
		-- Path of Building's own mapping gives focuses for targes
		return "armour.targe"
	end
	return (tradeHelpers.getTradeCategory(SLOT_BY_TYPE[item.type] or "Weapon 1", item))
end

-- How much a stat drives an item's price, 1 the most, in the order buyers filter by: life, resistances, skill levels
-- (and movement speed), weapon damage, defences, spirit; then the rest. Rune sockets come after these (7).
local PRIORITY_PATTERNS = {
	{ 1, "maximum life" }, { 2, "resistance" }, { 3, "level of all" }, { 3, "movement speed" },
	{ 4, "damage" }, { 4, "attack speed" }, { 4, "critical" }, { 4, "cast speed" },
	{ 5, "energy shield" }, { 5, "armour" }, { 5, "evasion" }, { 6, "spirit" },
}
local OTHER_PRIORITY = 8
local function statPriority(text)
	text = text:lower()
	for _, entry in ipairs(PRIORITY_PATTERNS) do
		if text:find(entry[2], 1, true) then
			return entry[1]
		end
	end
	return OTHER_PRIORITY
end

-- A modifier line that a defence or damage filter already covers.
local function coveredByEquipment(item, text)
	if not text:find("(Local)", 1, true) then
		return false
	end
	local lower = text:lower()
	if item.base.armour and (lower:find("armour", 1, true) or lower:find("evasion", 1, true) or lower:find("energy shield", 1, true)) then
		return true
	end
	return item.base.weapon and (lower:find("damage", 1, true) or lower:find("attack speed", 1, true)) or false
end

local ROLL_RANGE = "%(%-?[%d%.]+%-%-?[%d%.]+%)"

-- A unique in Path of Building's database: by name, else by title (a unique on another base, a runeforged one for
-- example, keeps its title).
local function databaseUnique(item)
	local list = main.uniqueDB and main.uniqueDB.list or { }
	if list[item.name] then
		return list[item.name]
	end
	local title = (item.title or item.name):gsub("^Foulborn%s+", "")
	for _, unique in pairs(list) do
		if unique.title == title then
			return unique
		end
	end
end

-- The lines of a unique that roll, as templates: those with a "(min-max)" in Path of Building's unique database (every
-- line there has a range value, rolling or not), and those the game copied with their range (Ctrl+Alt+C: "15(13-15)").
local function rollingTemplates(item, text)
	local templates = { }
	local unique = databaseUnique(item)
	for _, modLine in ipairs(unique and unique.explicitModLines or { }) do
		if modLine.line:find(ROLL_RANGE) then
			templates[tradeHelpers.modLineTemplate(itemLib.applyRange(modLine.line, 0.5, modLine.valueScalar))] = true
		end
	end
	for line in (text or ""):gmatch("[^\r\n]+") do
		if line:find(ROLL_RANGE) then
			templates[tradeHelpers.modLineTemplate((line:gsub(ROLL_RANGE, "")))] = true
		end
	end
	return templates
end

local function notRunes(lines)
	local kept = { }
	for _, modLine in ipairs(lines or { }) do
		if not modLine.rune then
			t_insert(kept, modLine)
		end
	end
	return kept
end

--- What drives an item's price, most important first: { key, kind = "stat" | "equipment", text, value, ... }, and the
--- item's lines the trade site has no stat for. text: the item as pasted, for the ranges the game copies.
function M.Drivers(item, text)
	local drivers, unmatched = { }, { }
	local function add(driver)
		driver.order = #drivers + 1
		t_insert(drivers, driver)
	end
	local sources
	if isUnique(item) then
		-- a unique is found by name; its rolls are what set it apart
		local templates = rollingTemplates(item, text)
		local rolling = { }
		for _, modLine in ipairs(item.explicitModLines) do
			local line = modLine.range and itemLib.applyRange(modLine.line, modLine.range, modLine.valueScalar) or modLine.line
			if templates[tradeHelpers.modLineTemplate(line)] then
				t_insert(rolling, modLine)
			end
		end
		sources = { { list = rolling, type = "explicit" } }
	else
		if item.base.armour and item.armourData then
			for _, defence in ipairs({ { "Armour", "ar", "Armour" }, { "Evasion", "ev", "Evasion Rating" }, { "EnergyShield", "es", "Energy Shield" } }) do
				local value = item.armourData[defence[1]]
				if value and value > 0 then
					add({ key = defence[2], kind = "equipment", text = defence[3], value = value, priority = 5 })
				end
			end
		end
		local weapon = item.weaponData and item.weaponData[1]
		if item.base.weapon and weapon then
			if (weapon.PhysicalDPS or 0) > 0 then
				add({ key = "pdps", kind = "equipment", text = "Physical DPS", value = weapon.PhysicalDPS, priority = 4 })
			end
			if (weapon.ElementalDPS or 0) > 0 then
				add({ key = "edps", kind = "equipment", text = "Elemental DPS", value = weapon.ElementalDPS, priority = 4 })
			end
		end
		if (item.spiritValue or 0) > 0 and item.base.spirit then
			add({ key = "spirit", kind = "equipment", text = "Spirit", value = item.spiritValue, priority = 6 })
		end
		sources = {
			{ list = notRunes(item.enchantModLines), type = "enchant" },
			{ list = item.implicitModLines, type = "implicit" },
			{ list = item.explicitModLines, type = "explicit" },
		}
	end
	for _, entry in ipairs(buySimilar.addModEntries(item, sources)) do
		local formatted = StripEscapes(entry.formattedLines[1] or "")
		if not entry.tradeIds[1] then
			t_insert(unmatched, formatted)
		else
			local text = M.StatText(entry.tradeIds[1]) or formatted
			-- (a unique has no defence or damage filters: its rolls are searched as they are)
			if isUnique(item) or not coveredByEquipment(item, text) then
				add({
					key = entry.tradeIds[1], kind = "stat", text = text, line = formatted, value = entry.value, invert = entry.invert,
					isOption = entry.isOption, tradeIds = entry.tradeIds, priority = statPriority(text),
				})
			end
		end
	end
	if not isUnique(item) and (item.itemSocketCount or 0) > 0 then
		add({ key = "rune_sockets", kind = "equipment", text = "Rune Sockets", value = item.itemSocketCount, priority = 7, exact = true })
	end
	t_sort(drivers, function(a, b)
		if a.priority ~= b.priority then
			return a.priority < b.priority
		end
		return a.order < b.order
	end)
	return drivers, unmatched
end

--- A driver's minimum at a share of the item's value, as the trade site's filter takes it.
function M.Minimum(driver, share)
	if driver.exact or not driver.value then
		return driver.value
	end
	-- rounded to the nearest, so a small roll keeps its value (+2 at 90% stays +2, not +1)
	local value = driver.value * share
	if driver.value == m_floor(driver.value) then
		return m_floor(value + 0.5)
	end
	return m_floor(value * 10 + 0.5) / 10
end

-- Whether an item is priced as a base to craft on: no rarity worth a filter, or no drivers.
local function isCraftBase(item, drivers)
	return item.rarity == "NORMAL" or (not isUnique(item) and not drivers[1])
end

--- The trade site query for an item with these drivers (the first MAX_FILTERS of them), for listings of the last days
--- (RECENT): options.status, options.share (of each value the filters ask for; default FirstShare). Fails when the
--- trade site has no category for the item.
function M.Query(item, drivers, options)
	local query = {
		status = { option = options.status or "securable" },
		stats = { { type = "and", filters = { } } },
		filters = { misc_filters = { filters = { corrupted = { option = item.corrupted and "true" or "false" } } } },
	}
	local filters = query.filters
	filters.trade_filters = { filters = { indexed = { option = M.RECENT } } }
	if isUnique(item) then
		query.name = (item.title or item.name):gsub("^Foulborn%s+", "")
		query.type = item.baseName
		if item.foulborn then
			filters.misc_filters.filters.foulborn_item = { option = "true" }
		end
	else
		local itemCategory = category(item)
		if not itemCategory then
			return nil
		end
		-- a white base is compared with white bases
		filters.type_filters = { filters = { category = { option = itemCategory }, rarity = { option = item.rarity == "NORMAL" and "normal" or "nonunique" } } }
		if isCraftBase(item, drivers) then
			query.type = item.baseName
			filters.type_filters.filters.ilvl = { min = item.itemLevel }
		end
	end
	local share = options.share or M.FirstShare(item)
	for index = 1, m_min(#drivers, M.MAX_FILTERS) do
		local driver = drivers[index]
		local minimum = M.Minimum(driver, share)
		if driver.kind == "equipment" then
			filters.equipment_filters = filters.equipment_filters or { filters = { } }
			filters.equipment_filters.filters[driver.key] = { min = minimum }
		else
			local function filter(tradeId)
				local entry = { id = tradeId }
				if driver.isOption then
					entry.value = { min = driver.value, max = driver.value }
				elseif minimum then
					entry.value = driver.invert and { max = -minimum } or { min = minimum }
				end
				return entry
			end
			if #driver.tradeIds == 1 then
				t_insert(query.stats[1].filters, filter(driver.tradeIds[1]))
			else
				-- a line several trade stats could be: any one of them
				local count = { type = "count", value = { min = 1 }, filters = { } }
				for _, tradeId in ipairs(driver.tradeIds) do
					t_insert(count.filters, filter(tradeId))
				end
				t_insert(query.stats, count)
			end
		end
	end
	return query
end

--- The Currency Exchange rates of a league, in exalted orbs, from the trade site's static data and an hour of the
--- Currency Exchange: byId = { [trade id] = exalted }, byMeta = { [item id] = exalted }, divine (exalted per divine),
--- traded = { [item id] = items traded in that hour }, and the names the rates can be found by: metaByName (lower case,
--- the items Path of Building names: Data.CurrencyNames) and idByName (lower case, every item the trade site's
--- exchange lists). Every market of the league counts, the most traded first, so currencies with no Chaos or Divine Orb
--- market have a rate too.
function M.ExchangeRates(static, exchange, league)
	local idByMeta, idByName, metaByName = { }, { }, { }
	local metaByText = { }
	for id, name in pairs(require("Data.CurrencyNames")) do
		metaByText[name] = id
		metaByName[name:lower()] = id
	end
	for _, category in ipairs(type(static) == "table" and static.result or { }) do
		for _, entry in ipairs(category.entries or { }) do
			if entry.id ~= "sep" and entry.text then
				idByName[entry.text:lower()] = entry.id
				if metaByText[entry.text] then
					idByMeta[metaByText[entry.text]] = entry.id
				end
			end
		end
	end
	local markets = { }
	local traded = { }
	for _, market in ipairs(type(exchange) == "table" and exchange.markets or { }) do
		local pair, ratio = market.market_pair, market.lowest_ratio
		if market.league == league and type(pair) == "table" and type(ratio) == "table" and (ratio[pair[1]] or 0) > 0 and (ratio[pair[2]] or 0) > 0 then
			local volume = market.volume_traded or { }
			market.volume = (volume[pair[1]] or 0) + (volume[pair[2]] or 0)
			for _, meta in ipairs(pair) do
				traded[meta] = (traded[meta] or 0) + (volume[meta] or 0)
			end
			t_insert(markets, market)
		end
	end
	t_sort(markets, function(a, b) return a.volume > b.volume end)
	local byMeta = { [EXALTED] = 1 }
	local found = true
	while found do
		found = false
		for _, market in ipairs(markets) do
			local a, b = market.market_pair[1], market.market_pair[2]
			local ratio = market.lowest_ratio
			-- ratio[a] of a trade for ratio[b] of b
			if byMeta[a] and not byMeta[b] then
				byMeta[b] = byMeta[a] * ratio[a] / ratio[b]
				found = true
			elseif byMeta[b] and not byMeta[a] then
				byMeta[a] = byMeta[b] * ratio[b] / ratio[a]
				found = true
			end
		end
	end
	if not byMeta[DIVINE] then
		return nil
	end
	local byId = { }
	for meta, value in pairs(byMeta) do
		if idByMeta[meta] then
			byId[idByMeta[meta]] = value
		end
	end
	return { byId = byId, byMeta = byMeta, divine = byMeta[DIVINE], traded = traded, metaByName = metaByName, idByName = idByName }
end

--- The offers of the trade site's currency exchange for an item (an exchange search's result), each item's price in
--- exalted orbs, cheapest first: { exalted, stock, seller, listed }. Offers in currencies with no rate are left out.
function M.ExchangeOffers(result, rates)
	local offers = { }
	for _, entry in pairs(type(result) == "table" and result or { }) do
		local listing = type(entry) == "table" and entry.listing or { }
		for _, offer in ipairs(listing.offers or { }) do
			local value = offer.exchange and rates.byId[offer.exchange.currency]
			if value and offer.exchange.amount and offer.item and (offer.item.amount or 0) > 0 then
				t_insert(offers, {
					exalted = offer.exchange.amount * value / offer.item.amount,
					stock = offer.item.stock,
					seller = listing.account and listing.account.name,
					listed = listing.indexed,
				})
			end
		end
	end
	t_sort(offers, function(a, b) return a.exalted < b.exalted end)
	return offers
end

--- How much a Currency Exchange rate can be trusted, by the items traded in its hour.
function M.TradedConfidence(traded)
	return traded >= M.TRADED_HIGH and "high" or traded >= M.TRADED_MEDIUM and "medium" or "low"
end

--- The price from the trade site's currency exchange offers (ExchangeOffers, cheapest first), by the items in stock
--- rather than by the offers, since a few offers at absurd prices are common there: quick sale is the cheapest offer, fair
--- the price below which half the items in stock are offered, ceiling the price below which three quarters are; with a
--- confidence and why.
function M.StockSummary(offers)
	local total = 0
	for _, offer in ipairs(offers) do
		total = total + m_max(offer.stock or 1, 1)
	end
	local function priceAt(share)
		local counted = 0
		for _, offer in ipairs(offers) do
			counted = counted + m_max(offer.stock or 1, 1)
			if counted >= total * share then
				return offer.exalted
			end
		end
		return offers[#offers].exalted
	end
	local summary = { quickSale = offers[1].exalted, fair = priceAt(0.5), ceiling = priceAt(0.75), reasons = { } }
	t_insert(summary.reasons, string.format("%d offers online, %d in stock between them.", #offers, total))
	if #offers >= M.FEW_LISTINGS and total >= 20 then
		summary.confidence = "high"
	elseif #offers >= 2 then
		summary.confidence = "medium"
	else
		summary.confidence = "low"
	end
	if summary.ceiling > summary.quickSale * 3 then
		t_insert(summary.reasons, string.format("Prices are spread out: %.3g to %.3g exalted orbs for most of the stock.", summary.quickSale, summary.ceiling))
		if summary.confidence == "high" then
			summary.confidence = "medium"
		end
	end
	return summary
end

local function median(values, from, to)
	local count = to - from + 1
	local middle = from + m_floor((count - 1) / 2)
	if count % 2 == 1 then
		return values[middle]
	end
	return (values[middle] + values[middle + 1]) / 2
end

local function percentile(values, share)
	local position = 1 + (#values - 1) * share
	local below = m_floor(position)
	local above = m_min(below + 1, #values)
	return values[below] + (values[above] - values[below]) * (position - below)
end

--- The price from the cheapest recent listings' prices in exalted orbs (any order): quick sale (the 2nd cheapest), fair
--- (the median of the cheapest 10) and ceiling (the 75th percentile), with a confidence and why, and the verdict.
function M.Summary(prices)
	local sorted = { }
	for _, price in ipairs(prices) do
		t_insert(sorted, price)
	end
	t_sort(sorted)
	while #sorted > M.PRICED_LISTINGS do
		table.remove(sorted)
	end
	local count = #sorted
	if count == 0 then
		return { verdict = "not found", confidence = "low", reasons = { "No recent listings of comparable items." } }
	end
	local summary = {
		quickSale = sorted[m_min(2, count)],
		fair = median(sorted, 1, m_min(10, count)),
		ceiling = percentile(sorted, 0.75),
		reasons = { },
	}
	local spread = summary.ceiling / m_max(summary.quickSale, 0.0001)
	if count < M.FEW_LISTINGS then
		summary.confidence = "low"
		t_insert(summary.reasons, string.format("Only %d recent listings of comparable items.", count))
	elseif count < 10 or spread > 3 then
		summary.confidence = "medium"
		if count < 10 then
			t_insert(summary.reasons, string.format("%d recent listings of comparable items.", count))
		end
	else
		summary.confidence = "high"
	end
	if spread > 3 then
		t_insert(summary.reasons, string.format("Prices are spread out: %.3g to %.3g exalted orbs among the cheapest.", sorted[1], sorted[count]))
		if summary.confidence == "high" then
			summary.confidence = "medium"
		end
	end
	summary.verdict = summary.fair < M.CHEAP_EXALTED and "cheap" or "priced"
	return summary
end

return M

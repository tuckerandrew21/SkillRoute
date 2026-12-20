-- Prices.lua: prices from TradeSkillMaster's published API (TSM_API.GetCustomPriceValue), shaped
-- the way the planner asks for them. Nothing here reads TradeSkillMaster's internals.
SkillRoute = SkillRoute or {}
local R = SkillRoute.Rules
local Prices = {}
SkillRoute.Prices = Prices

-- Vendor items TradeSkillMaster's list may not know yet (new in Forever): the client's list price.
local EXTRA_VENDOR = {
  [247786] = 10, -- Mote of Magic
  [5956] = 18,   -- Blacksmith Hammer: missing from TradeSkillMaster's Classic list
}

function Prices.ready()
  return type(TSM_API) == "table" and type(TSM_API.GetCustomPriceValue) == "function"
end

-- Auctionator's price is the lowest listing the last time this player saw the item on the
-- auction house. Trusted for a day; past that it is older than TradeSkillMaster's own data.
local AUCTIONATOR_DAYS = 1
local CALLER = "SkillRoute"

local function auctionator(item)
  local api = type(Auctionator) == "table" and Auctionator.API and Auctionator.API.v1
  if not api or type(api.GetAuctionPriceByItemID) ~= "function" then return nil end
  local ok, price = pcall(api.GetAuctionPriceByItemID, CALLER, item)
  if not ok or type(price) ~= "number" or price <= 0 then return nil end
  local okAge, age = pcall(api.GetAuctionAgeByItemID, CALLER, item)
  if not okAge or type(age) ~= "number" or age > AUCTIONATOR_DAYS then return nil end
  return price
end

local function value(key, item)
  if Prices.lookup then return Prices.lookup(key, item) end -- tests and replays answer from a case
  if key == "Auctionator" then return auctionator(item) end
  if key == "Book" then return SkillRoute.Depth and SkillRoute.Depth.book(item) end
  if key == "Deposit" then return Prices.deposit(item) end
  local ok, price = pcall(TSM_API.GetCustomPriceValue, key, "i:" .. item)
  if not ok then SkillRoute.Log.fail("price " .. key, price) end
  if ok and type(price) == "number" and price > 0 then return price end
end

-- The auction house deposit for posting one unit for 24 hours (duration 2, the plan's one-day sell
-- window), as the game itself works it out: C_AuctionHouse.CalculateCommodityDeposit(itemID,
-- duration, quantity), read while the auction house is open. Saved for the account in
-- SkillRouteDB.deposits, the latest read winning; the planner uses the stored rule (R.deposit) for
-- an item never read. Only reads: nothing is posted.
Prices.DEPOSIT_DURATION = 2
function Prices.readDeposit(item)
  local api = C_AuctionHouse
  if type(item) ~= "number" or type(api) ~= "table" or type(api.CalculateCommodityDeposit) ~= "function" then return nil end
  local ok, d = pcall(api.CalculateCommodityDeposit, item, Prices.DEPOSIT_DURATION, 1)
  if not ok then
    SkillRoute.Log.fail("deposit", d)
    return nil
  end
  if type(d) ~= "number" or d < 1 then return nil end
  SkillRouteDB = SkillRouteDB or {}
  SkillRouteDB.deposits = SkillRouteDB.deposits or {}
  SkillRouteDB.deposits[item] = d
  return d
end

-- The deposit read for an item, or nil when the game has not been asked yet.
function Prices.deposit(item)
  local d = SkillRouteDB and type(SkillRouteDB.deposits) == "table" and SkillRouteDB.deposits[item]
  if type(d) == "number" and d >= 1 then return d end
  return nil
end

-- At the auction house: the deposit of every item this session's plans sell there, and of any
-- item searched (the same search event Game/Depth.lua listens to).
function Prices.readPlanDeposits()
  local Run = SkillRoute.Run
  for _, plan in pairs(Run and Run.last or {}) do
    for _, l in ipairs(type(plan) == "table" and plan.average and plan.average.leftovers or {}) do
      if l.item and l.how == "sell on the auction house" then Prices.readDeposit(l.item) end
    end
  end
end

if CreateFrame then
  local frame = CreateFrame("Frame")
  pcall(frame.RegisterEvent, frame, "AUCTION_HOUSE_SHOW")
  pcall(frame.RegisterEvent, frame, "COMMODITY_SEARCH_RESULTS_UPDATED")
  frame:SetScript("OnEvent", function(_, event, item)
    local ok, problem = pcall(function()
      if event == "AUCTION_HOUSE_SHOW" then Prices.readPlanDeposits() else Prices.readDeposit(item) end
    end)
    if not ok then SkillRoute.Log.fail("deposit", problem) end
  end)
end

-- When TradeSkillMaster's desktop app made the price data loaded at login (the age its own tooltip
-- shows: "54 Min 15 Sec ago"). TradeSkillMaster_AppHelper hands each data set to the global
-- TSM_APPHELPER_LOAD_DATA with a downloadTime; TSM_API has no call for it, so the time is read as
-- the data passes (the hook only reads). Skill Route loads after TradeSkillMaster (a dependency)
-- and before the AppHelper, so the hook is in place in time; when it is not, the age is unknown.
Prices.tsmTimes = {}
function Prices.watchTSM()
  if Prices.watching or type(TSM_APPHELPER_LOAD_DATA) ~= "function" or type(hooksecurefunc) ~= "function" then return end
  Prices.watching = pcall(hooksecurefunc, "TSM_APPHELPER_LOAD_DATA", function(tag, _, data)
    if type(tag) ~= "string" or type(data) ~= "string" then return end
    local t = tonumber(data:sub(1, 80):match("downloadTime=(%d+)"))
    if t then Prices.tsmTimes[tag] = t end
  end)
end
Prices.watchTSM()

-- When TradeSkillMaster's realm prices (lowest listing, market value) were made, or nil if not seen.
function Prices.tsmTime()
  local newest
  for tag, t in pairs(Prices.tsmTimes) do
    if tag:find("^AUCTIONDB_") and tag:find("_DATA$") and (not newest or t > newest) then newest = t end
  end
  return newest
end

-- Where the auction house prices of a plan's buys came from, for the line at the top of the
-- route and shopping list: { total, fresh (Auctionator, seen in the last day), stale (TradeSkillMaster),
-- auctionator (installed) }.
function Prices.sources(market, buys)
  local out = { total = 0, fresh = 0, stale = 0, tsmTime = Prices.tsmTime() }
  local api = type(Auctionator) == "table" and Auctionator.API and Auctionator.API.v1
  out.auctionator = type(api) == "table" and type(api.GetAuctionPriceByItemID) == "function"
  for _, b in ipairs(buys or {}) do
    if b.how == "ah" then
      out.total = out.total + 1
      if market.from and market.from[b.item] == "Auctionator" then out.fresh = out.fresh + 1 else out.stale = out.stale + 1 end
    end
  end
  return out
end

-- A fresh set of price functions with their own cache: one per plan, so a plan is consistent
-- and a later plan sees new prices.
function Prices.market()
  local cache = {}
  local function cached(key, item)
    local c = cache[key]
    if not c then c = {} cache[key] = c end
    local v = c[item]
    if v == nil then
      v = value(key, item) or false
      c[item] = v
    end
    return v or nil
  end
  local m = { cache = cache } -- the cache is kept with the plan so a case can be replayed
  function m.listings(item) return cached("DBNumAuctions", item) or 0 end
  -- what a unit costs to buy now; nil if none listed. Auctionator's lowest listing when the player
  -- saw the item in the last day (the freshest figure there is, up or down); else the lower of the
  -- recent and the multi-day value, never below the lowest listing (nobody can pay less than that).
  -- Auctionator answering ends the search, so a case records no TradeSkillMaster price for it.
  m.from = {} -- where each buy price came from: "Auctionator" or "TradeSkillMaster"
  function m.ah(item)
    if m.listings(item) <= 0 then return nil end
    local seen = cached("Auctionator", item)
    m.from[item] = seen and "Auctionator" or "TradeSkillMaster"
    if seen then return seen end
    local recent, market = cached("DBRecent", item), cached("DBMarket", item)
    local p = recent and market and math.min(recent, market) or recent or market
    local low = cached("DBMinBuyout", item)
    if low and (not p or p < low) then p = low end
    return p
  end
  -- units sold per day on this auction house: TradeSkillMaster's region figure is already per house (#64)
  function m.dailyTrade(item) return cached("DBRegionSoldPerDay", item) or 0 end
  -- the cautious price: lowest of today's, the multi-day price here, and the region's sale average
  function m.resale(item)
    local best
    for _, p in ipairs({ m.ah(item) or false, cached("DBMarket", item) or false, cached("DBRegionSaleAvg", item) or false }) do
      if p and (not best or p < best) then best = p end
    end
    return best or 0
  end
  function m.vendor(item) return cached("VendorBuy", item) or EXTRA_VENDOR[item] end
  -- the order book Game/Depth.lua recorded in the last day ({ {unitPrice, quantity}, ... },
  -- cheapest first), or nil: then buying many is priced up the slope on the listings count
  function m.book(item) return cached("Book", item) end
  function m.destroy(item) return cached("Destroy", item) or 0 end
  -- the game's deposit for one unit for 24 hours, when read at the auction house; else nil
  function m.deposit(item) return cached("Deposit", item) end
  return m
end

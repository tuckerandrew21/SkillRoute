-- Depth.lua: what buying many really costs, from the commodity order book the auction house shows.
-- Only listens: whatever searches the house (the default UI, Auctionator, TradeSkillMaster) fills
-- it; Skill Route sends no searches. Auctionator's published API has no quantities and
-- TradeSkillMaster's DBNumAuctions counts auctions, not units, so this is the one source of depth.
-- A book is trusted for a day, the same window as Auctionator's price. Any error means no book:
-- the slope on the listings count prices the item, and the failure is logged once.
SkillRoute = SkillRoute or {}
local Depth = {}
SkillRoute.Depth = Depth

local BOOK_SECONDS = 86400
local KEEP_ROWS = SkillRoute.Rules.BOOK_ROWS -- a book this long may go on past its rows (Rules)
Depth.BOOK_SECONDS = BOOK_SECONDS

local function now() return time and time() or 0 end

-- Reads the order book for an item now on screen and keeps its cheapest rows, your own auctions
-- left out (they are not for you to buy). A search with nothing left to buy (sold out, or only your
-- own auctions) drops the item's earlier book, so no plan prices buys from rows that are gone.
-- Drops every book older than a day.
function Depth.record(item)
  local api = C_AuctionHouse
  local rows = {}
  for i = 1, api.GetNumCommoditySearchResults(item) or 0 do
    local info = api.GetCommoditySearchResultInfo(item, i)
    if info then
      local price, qty = info.unitPrice, (info.quantity or 0) - (info.numOwnerItems or 0)
      if type(price) == "number" and price > 0 and qty > 0 then rows[#rows + 1] = { price, qty } end
    end
  end
  table.sort(rows, function(a, b) return a[1] < b[1] end)
  while #rows > KEEP_ROWS do table.remove(rows) end
  SkillRouteDB = SkillRouteDB or {}
  SkillRouteDB.books = SkillRouteDB.books or {}
  local books, t = SkillRouteDB.books, now()
  for k, b in pairs(books) do
    if type(b) ~= "table" or type(b.t) ~= "number" or t - b.t > BOOK_SECONDS then books[k] = nil end
  end
  books[item] = #rows > 0 and { t = t, rows = rows } or nil
end

-- The rows { {unitPrice, quantity}, ... } cheapest first, or nil when no book from the last day.
function Depth.book(item)
  local books = SkillRouteDB and SkillRouteDB.books
  local b = books and books[item]
  if type(b) ~= "table" or type(b.t) ~= "number" or type(b.rows) ~= "table" then return nil end
  if now() - b.t > BOOK_SECONDS then return nil end
  local copy = {} -- a plan's case keeps its own copy, not the saved book itself
  for n, row in ipairs(b.rows) do copy[n] = { row[1], row[2] } end
  return copy
end

if CreateFrame then
  local frame = CreateFrame("Frame")
  pcall(frame.RegisterEvent, frame, "COMMODITY_SEARCH_RESULTS_UPDATED")
  frame:SetScript("OnEvent", function(_, _, item)
    if type(item) ~= "number" then return end
    local ok, problem = pcall(Depth.record, item)
    if not ok then SkillRoute.Log.fail("depth", problem) end
  end)
end

-- Rules.lua: the fixed numbers and game rules Skill Route plans with. No game calls.
-- Ported from tools/profession-leveling/plan.py, frozen at 0.9.0: rule changes now land here only (see SPEC.md).
SkillRoute = SkillRoute or {}
local R = {}
SkillRoute.Rules = R

R.INF = math.huge
R.AH_CUT = 0.05
R.MIN_LISTINGS = 20       -- a mat planned as an auction sale needs at least this many auctions
R.THIN_LISTINGS = 5         -- fewer auctions than this and a buy is flagged thin (plan.py's number)
R.BIG_BUY_SHARE = 0.5       -- a buy over this share of a day of trade is flagged big (plan.py's number)
R.BUFFER_Z = 1.28        -- "bring mats for" covers about 9 runs in 10 at the floor of the spare's cover
R.SPARE_MAX = 0.95        -- the spare's cover never passes 95 runs in 100, so leftovers stay modest
R.SPARE_CAP_SHARE = 0.15  -- a mat's pooled spare is never more than the larger of 1 unit and this share of its use
R.SHORT_TIMES = 9         -- running one unit short is priced at nine of that unit (the 9 in 10 floor)
R.DE_CONFIDENCE = 0.75    -- share of disenchant value counted when choosing recipes; a judgment call
R.MIN_CHANCE = 0.1        -- never plan a step needing more than 10 crafts per point
R.MIN_RECIPE_CRAFTS = 3   -- a recipe used for fewer crafts is dropped when that costs under SMALL_STEP_WORTH
R.SMALL_STEP_WORTH = 1000
R.CRAFT_MARGIN = 0.75     -- making a mat from mats to buy must save a quarter of buying it (time and a trip)
R.CRAFT_MARGIN_HELD = 1   -- making it from mats already held needs only to be cheaper
-- The route choice (#81, 2026-12-18): what a minute of crafting is worth when routes are
-- compared. Cheapest gives time no value (the planner as before 0.28.0). Balanced: 10s a minute.
-- Fastest: 1g a minute, ten times Balanced, so fewer crafts win over nearly any saving, and an
-- in-between mat that can be bought is bought, never made (buyMade). Time is the expected crafts
-- times each recipe's cast time (CAST_MS when the game gives none), plus the crafts of mats made
-- off the route.
R.CAST_MS = 3000
R.ROUTES = {
  cheapest = { label = "Cheapest", perMinute = 0 },
  balanced = { label = "Balanced", perMinute = 1000 },
  fastest = { label = "Fastest", perMinute = 10000, buyMade = true },
}
R.ROUTE_ORDER = { "cheapest", "balanced", "fastest" }
function R.routeChoice(choice) return R.ROUTES[choice] and choice or "cheapest" end
R.SELL_DAYS = 1.0        -- the sell window: days you keep a spare mat or dust listed (fixed, no setting)
R.SELL_SHARE = 0.25       -- never count on more than this share of a day's trade
-- The auction house deposit for posting `units` of an item for DEPOSIT_HOURS (the one-day sell
-- window) at one go: a share of the vendor sell price per unit, never under DEPOSIT_MIN for the
-- posting; 0 for no units. Warcraft Wiki, "Auction House", Deposits (read 2026-12-18): 15%, 30% and
-- 60% of the vendor sell price for 12, 24 and 48 hours, refunded when the auction sells, lost when
-- it does not. The 1c floor is Forever's (1c deposits seen in game, 2026-12-18). unit (optional)
-- is a unit deposit already known (the game's figure), used in place of the share.
R.DEPOSIT_HOURS = 24
R.DEPOSIT_RATE = 0.3
R.DEPOSIT_MIN = 1
function R.depositUnit(vendorSell)
  local v = type(vendorSell) == "number" and vendorSell > 0 and vendorSell or 0
  return R.DEPOSIT_RATE * v
end
function R.deposit(vendorSell, units, unit)
  if not units or units <= 0 then return 0 end
  return math.max(R.DEPOSIT_MIN, (unit or R.depositUnit(vendorSell)) * units)
end
R.DISENCHANT_SPELL = 13262
R.WEAPON, R.ARMOR = 2, 4
R.BASE_SOURCES = { auto = true, trainer = true }
-- Right-click conversions, only the direction a Forever source confirms: Greater Magic Essence -> 3 Lesser.
R.CONVERSIONS = { { from = 10939, to = 10938, yield = 3 } }
-- Runed Copper to Arcanite Rod tool kinds, in order: a higher rod does a lower one's job.
R.ROD_TIERS = { [373] = true, [374] = true, [375] = true, [376] = true, [377] = true }

-- Whether an owned tool kind does for a needed one. Enchanting rods go up in tiers (a Runed
-- Silver Rod does what a Copper one does); any other tool only stands for itself (a Blacksmith
-- Hammer is not an Arclight Spanner).
function R.toolCovers(have, need)
  return have == need or (R.ROD_TIERS[have] == true and R.ROD_TIERS[need] == true and have >= need)
end

-- A route step for a tool bought once (Blacksmith Hammer for Engineering), shaped like a recipe
-- so the ledger buys it. Its spell is the item number made negative, so it is never a real spell;
-- bought marks it for the view.
function R.boughtTool(item, name)
  return { spell = -item, name = "Buy a " .. name, learn = 0, source = "auto", yellow = 0, grey = 0,
    reagents = { { item, 1 } }, bought = item }
end

-- Chance of a skill point: certain below yellow, then a straight line down to zero at grey.
function R.chance(recipe, skill)
  if skill < recipe.yellow then return 1 end
  if skill >= recipe.grey then return 0 end
  return (recipe.grey - skill) / (recipe.grey - recipe.yellow)
end

-- Working Overtime: 4% more skill-up chance per rank (client data: spell 1225451, curve 97508 gives
-- 4, 8, 12, 16, 20 at ranks 1 to 5). A multiplier on the chance, not added points.
R.OVERTIME_STEP = 0.04
function R.overtime(rank)
  if type(rank) == "number" and rank >= 0 then return 1 + R.OVERTIME_STEP * rank end
  return 1
end

-- The chance the planner plans with: the plain chance times the odds multiplier on the slope
-- between yellow and grey, never above 1. Below yellow stays certain and grey stays impossible:
-- the odds are fitted on slope crafts only and say nothing about them.
function R.planChance(recipe, skill, odds)
  local p = R.chance(recipe, skill)
  if p > 0 and p < 1 then return math.min(1, (odds or 1) * p) end
  return p
end

-- Highest item level an enchanter can disenchant: 20 under skill 25, then 5 more per 25 skill.
function R.disenchantCap(enchanting)
  return 20 + 5 * math.floor(enchanting / 25)
end

-- How many of q listed units are expected to sell over `days` (the sell window): buyers take
-- `daily` a day, shared between your q and the `listings` already up in proportion, and never
-- more than SELL_SHARE of the window's trade. Each term is concave in q, so each further unit's
-- expected sale never rises and the route's one-pass greedy stays right.
function R.expectedSold(q, daily, listings, days)
  if not q or q <= 0 or not daily or daily <= 0 then return 0 end
  listings = listings or 0
  days = days or R.SELL_DAYS
  local trade = daily * days
  return math.min(q, trade * q / (q + listings), R.SELL_SHARE * trade)
end

-- The standard normal quantile (inverse normal) for 0 < p < 1: Acklam's rational approximation,
-- relative error under 1.2e-9, no iteration.
local QA = { -3.969683028665376e+01, 2.209460984245205e+02, -2.759285104469687e+02, 1.383577518672690e+02,
  -3.066479806614716e+01, 2.506628277459239e+00 }
local QB = { -5.447609879822406e+01, 1.615858368580409e+02, -1.556989798598866e+02, 6.680131188771972e+01,
  -1.328068155288572e+01 }
local QC = { -7.784894002430293e-03, -3.223964580411365e-01, -2.400758277161838e+00, -2.549732539343734e+00,
  4.374664141464968e+00, 2.938163982698783e+00 }
local QD = { 7.784695709041462e-03, 3.224671290700398e-01, 2.445134137142996e+00, 3.754408661907416e+00 }
function R.normalQuantile(p)
  local low = 0.02425
  if p < low then
    local q = math.sqrt(-2 * math.log(p))
    return (((((QC[1] * q + QC[2]) * q + QC[3]) * q + QC[4]) * q + QC[5]) * q + QC[6])
      / ((((QD[1] * q + QD[2]) * q + QD[3]) * q + QD[4]) * q + 1)
  elseif p > 1 - low then
    local q = math.sqrt(-2 * math.log(1 - p))
    return -(((((QC[1] * q + QC[2]) * q + QC[3]) * q + QC[4]) * q + QC[5]) * q + QC[6])
      / ((((QD[1] * q + QD[2]) * q + QD[3]) * q + QD[4]) * q + 1)
  end
  local q = p - 0.5
  local r = q * q
  return (((((QA[1] * r + QA[2]) * r + QA[3]) * r + QA[4]) * r + QA[5]) * r + QA[6]) * q
    / (((((QB[1] * r + QB[2]) * r + QB[3]) * r + QB[4]) * r + QB[5]) * r + 1)
end

-- How many runs in 100 a mat's spare covers: the newsvendor ratio Cu / (Cu + Co), where running one
-- unit short costs SHORT_TIMES of its price (Cu) and a spare left over loses its price less what it
-- still brings (Co, salvage: a vendor's or its held value). Between 9 in 10 and SPARE_MAX; 9 in 10
-- when the price is not a finite number above 0.
function R.spareCover(price, salvage)
  if type(price) ~= "number" or price <= 0 or price ~= price or price == math.huge then return 0.9 end
  local cu = R.SHORT_TIMES * price
  local co = math.max(0, price - (salvage or 0))
  return math.min(R.SPARE_MAX, math.max(0.9, cu / (cu + co)))
end

-- Round half to even, as the Python planner does.
function R.round(x)
  local floor = math.floor(x)
  local diff = x - floor
  if diff > 0.5 then return floor + 1 end
  if diff < 0.5 then return floor end
  return floor % 2 == 0 and floor or floor + 1
end

-- Buying many on the auction house. The first `listings` units cost the one-unit price (each
-- listed auction holds at least one); past them the per-unit price rises DEPTH_SLOPE for each
-- further `listings` units, and stops at DEPTH_MAX times the one-unit price. The per-unit price
-- never falls, so the route's one-pass greedy stays right. A judgment call: the desktop data has
-- no depth, and the order books Game/Depth.lua records are the data to tune these two later.
R.DEPTH_SLOPE = 0.1
R.DEPTH_MAX = 2

-- What q units cost on the slope, with no vendor.
local function slopeTotal(unit, L, q)
  if L <= 0 or q <= L then return unit * q end
  local top = L + (R.DEPTH_MAX - 1) * L / R.DEPTH_SLOPE
  if q <= top then return unit * (q + R.DEPTH_SLOPE * (q - L) ^ 2 / (2 * L)) end
  return slopeTotal(unit, L, top) + R.DEPTH_MAX * unit * (q - top)
end

local function vendorPrice(vendor)
  if type(vendor) == "number" and vendor > 0 then return vendor end
  return nil
end

-- What q units cost at the auction house, each unit no dearer than the vendor's price.
-- nil when there is no auction price.
function R.depthTotal(unit, L, q, vendor)
  if unit == nil then return nil end
  if q <= 0 then return 0 end
  L = L or 0
  vendor = vendorPrice(vendor)
  if vendor and vendor < R.DEPTH_MAX * unit then
    -- auction units while they cost less than the vendor, then the vendor
    local k = vendor <= unit and 0 or L + (vendor / unit - 1) * L / R.DEPTH_SLOPE
    if q > k then return slopeTotal(unit, L, k) + vendor * (q - k) end
  end
  return slopeTotal(unit, L, q)
end

-- The average price per unit of buying q; the one-unit price for q <= 0.
function R.depthPrice(unit, L, q, vendor)
  if unit == nil then return nil end
  if q > 0 then return R.depthTotal(unit, L, q, vendor) / q end
  vendor = vendorPrice(vendor)
  return vendor and math.min(unit, vendor) or unit
end

-- Game/Depth.lua keeps a book's BOOK_ROWS cheapest rows. A shorter book is all that is listed; a
-- book this long may go on past its rows.
R.BOOK_ROWS = 50

-- The units a book lists, when it is all that is listed; nil when it may go on past its rows.
function R.bookListed(rows)
  if #rows >= R.BOOK_ROWS then return nil end
  local n = 0
  for _, row in ipairs(rows) do n = n + row[2] end
  return n
end

-- What q units cost up a recorded order book ({ {unitPrice, quantity}, ... }), each unit no dearer
-- than the vendor; units past the book cost `past` each when given (Planner:buyTotal: the next way
-- to get them), else the dearest row's price. Called for every reagent at every skill point, so a
-- book already cheapest first (every book Game/Depth.lua records) is read as it is; only an
-- unsorted one is copied and sorted.
function R.bookTotal(rows, q, vendor, past)
  if q <= 0 then return 0 end
  local sorted = rows
  for n = 2, #rows do
    if rows[n][1] < rows[n - 1][1] then
      sorted = {}
      for k, row in ipairs(rows) do sorted[k] = row end
      table.sort(sorted, function(a, b) return a[1] < b[1] end)
      break
    end
  end
  local cap = vendorPrice(vendor) or math.huge
  local total, left = 0, q
  for _, row in ipairs(sorted) do
    local take = math.min(left, row[2])
    total = total + take * math.min(row[1], cap)
    left = left - take
    if left <= 0 then return total end
  end
  return total + left * (past or math.min(sorted[#sorted][1], cap))
end

function R.bookPrice(rows, q, vendor, past)
  if q > 0 then return R.bookTotal(rows, q, vendor, past) / q end
  local cheapest = math.huge
  for _, row in ipairs(rows) do cheapest = math.min(cheapest, row[1]) end
  return math.min(cheapest, vendorPrice(vendor) or math.huge)
end

function R.ceil(x)
  return math.ceil(x - 1e-9)
end

function R.money(copper)
  copper = R.round(copper)
  local sign = copper < 0 and "-" or ""
  copper = math.abs(copper)
  local gold, silver, rest = math.floor(copper / 10000), math.floor(copper % 10000 / 100), copper % 100
  if gold > 0 then return ("%s%dg %ds"):format(sign, gold, silver) end
  if silver > 0 then
    if rest > 0 then return ("%s%ds %dc"):format(sign, silver, rest) end
    return ("%s%ds"):format(sign, silver)
  end
  return ("%s%dc"):format(sign, rest)
end

-- Planner.lua: what things cost and are worth, and the cheapest route. No game calls: prices and
-- item facts arrive through opts. Ported function for function from plan.py's Planner class.
SkillRoute = SkillRoute or {}
local R = SkillRoute.Rules
local INF = R.INF

local Planner = {}
Planner.__index = Planner
SkillRoute.Planner = Planner

local function count(t, k) return t[k] or 0 end
local function add(t, k, v) t[k] = (t[k] or 0) + v end

-- opts:
--   professions  { name = { recipe, ... } }   every recipe we know of, in data order
--   order        { name, ... }                the professions in a fixed order
--   items        { [item] = { name, class, quality, ilvl, vendorSell, bonding, tool } }
--   disenchantable  optional { [item] = { name, class, quality, ilvl, vendorSell } }
--   market       { ah, listings, dailyTrade, resale, vendor }  functions of an item id
--   targets      { name = skill }             only these professions are planned
--   allowed      optional function(recipe) -> boolean; default: trainer and automatic recipes
--   disenchant   false = nobody disenchants
--   deCap        highest item level the enchanter takes; nil = no limit checked
--   deRows       optional { { mat, class, quality, lowLevel, highLevel, amount }, ... }
--   destroy      optional function(item) -> disenchant value, used when deRows is absent
--   deTable      optional rows shaped as deRows (Data/Disenchant.lua): which dust a disenchant gives,
--                for the ledger's money summary only; the route keeps valuing a disenchant at destroy
--   noDisenchant optional { [item] = true }
--   ownStock     { [item] = qty } mats priced at what selling them would bring while the qty lasts,
--                then at the buy price (Planner:heldExtra)
--   sellSpare    plan spare in-between mats as auction sales
--   odds         optional multiplier on the chance of a point between yellow and grey (R.planChance):
--                Working Overtime times the tally's base multiplier (Tally.planOdds); default 1
--   choice       optional route choice (R.ROUTES): "cheapest" (default), "balanced" or "fastest"
--   castTime     optional function(spell) -> milliseconds one cast takes; R.CAST_MS when it gives none
function Planner.new(opts)
  local self = setmetatable({}, Planner)
  self.choice = R.routeChoice(opts.choice)
  self.perMinute = R.ROUTES[self.choice].perMinute
  self.buyMade = R.ROUTES[self.choice].buyMade == true
  self.castTime = opts.castTime
  self.casts = {}
  self.odds = type(opts.odds) == "number" and opts.odds > 0 and opts.odds or 1
  self.market = opts.market
  self.sellSpare = opts.sellSpare or false
  self.items = opts.items
  self.extra = opts.disenchantable or {}
  self.ownStock = {}
  for k, v in pairs(opts.ownStock or {}) do self.ownStock[k] = v end
  self.hasStock = next(self.ownStock) ~= nil
  self.onHand = {}
  -- mats the player chose to buy rather than make (the panel's Buy instead): never made
  self.buyOnly = opts.buyOnly or {}
  self.deCap = opts.deCap
  self.banned = {}
  self.deConfidence = opts.deConfidence or R.DE_CONFIDENCE
  self.deRows = opts.deRows or {}
  self.deTable = opts.deTable or {}
  self.destroy = opts.destroy
  self.deMats = {}
  for _, row in ipairs(self.deRows) do self.deMats[row[1]] = true end
  self.noDisenchant = opts.noDisenchant or {}
  self.disenchant = opts.disenchant ~= false
  self.targets = opts.targets
  self.allRecipes = opts.professions
  self.order = opts.order
  self.reagentItems, self.toolItem, self.toolItems, self.tiers = {}, {}, {}, {}
  for _, prof in ipairs(self.order) do
    for _, r in ipairs(self.allRecipes[prof] or {}) do
      for _, mat in ipairs(r.reagents) do self.reagentItems[mat[1]] = true end
    end
  end
  for item, v in pairs(self.items) do
    if v[7] and v[7] ~= 0 then
      -- one item per tool kind, as plan.py's dict keeps: the highest item number wins
      if not self.toolItem[v[7]] then self.tiers[#self.tiers + 1] = v[7] end
      if not self.toolItem[v[7]] or item > self.toolItem[v[7]] then self.toolItem[v[7]] = item end
      self.toolItems[item] = true
    end
  end
  table.sort(self.tiers)
  local allowed = opts.allowed or function(r) return R.BASE_SOURCES[r.source] == true end
  self.recipes, self.makers = {}, {}
  for _, prof in ipairs(self.order) do
    local target = self.targets[prof] or 0
    local list = {}
    for _, r in ipairs(self.allRecipes[prof] or {}) do
      -- a craft with a long wait between uses (Mooncloth) cannot level anything
      if r.learn < target and allowed(r) and not r.cooldown then
        list[#list + 1] = r
        if r.creates then
          local m = self.makers[r.creates[1]] or {}
          self.makers[r.creates[1]] = m
          m[#m + 1] = r
        end
      end
    end
    self.recipes[prof] = list
  end
  self.memo = {}
  self.capped = {}
  return self
end

-- name, class, quality, item level, vendor sell: nil when we know nothing of the item.
function Planner:info(item)
  return self.items[item] or self.extra[item]
end

function Planner:name(item)
  local i = self:info(item)
  return i and i[1] or ("item " .. item)
end

function Planner:vendorSell(item)
  local i = self:info(item)
  return i and i[5] or 0
end

function Planner:tradeable(item)
  local i = self.items[item]
  return i ~= nil and (i[6] or 0) == 0
end

function Planner:soulbound(item)
  local i = self.items[item]
  return i ~= nil and i[6] == 1
end

-- What one held unit is worth: its resale after the auction house cut, never more than a vendor
-- would charge for it (you could buy it back for that). A held item with no price at all is 0.
function Planner:heldValue(item)
  local v = self.market.resale(item) * (1 - R.AH_CUT)
  local vendor = self.market.vendor(item)
  if type(vendor) == "number" and vendor > 0 then return math.min(v, vendor) end
  return v
end

-- The units a fresh order book lists, when that is all the auction house has of the item this
-- session; nil with no book (none, or over a day old) or one that may go on past its rows.
function Planner:listed(item)
  local book = self.market.book and self.market.book(item)
  if type(book) == "table" and #book > 0 then return R.bookListed(book) end
  return nil
end

-- What each unit past a whole book costs: the next way to get it (a vendor, making it), never
-- under the book's dearest row so the price per unit never falls; with no other way, DEPTH_MAX
-- times the dearest row (none are listed: wait for more, or pay up), so the route looks for
-- another recipe first.
function Planner:pastListed(item, book, vendor)
  local dearest = 0
  for _, row in ipairs(book) do dearest = math.max(dearest, row[1]) end
  dearest = math.min(dearest, vendor or INF)
  local other = (self:acquire(item, nil, nil, true))
  if other < INF then return math.max(other, dearest) end
  return R.DEPTH_MAX * dearest
end

-- What buying qty of an item at the auction house costs, each unit no dearer than a vendor's
-- price: up the recorded order book when the market has one, else up the slope on its listings.
-- A fresh book listing fewer than qty prices the rest at their next way (pastListed).
-- nil when it cannot be bought at the auction house.
function Planner:buyTotal(item, qty)
  local vendor = self.market.vendor(item)
  if not (type(vendor) == "number" and vendor > 0) then vendor = nil end
  local book = self.market.book and self.market.book(item)
  if type(book) == "table" and #book > 0 then
    local listed, past = qty > 0 and R.bookListed(book)
    if listed and qty > listed then past = self:pastListed(item, book, vendor) end
    return R.bookTotal(book, qty, vendor, past)
  end
  return R.depthTotal(self.market.ah(item), self.market.listings(item), qty, vendor)
end

-- The average price per unit of buying qty; the one-unit price for qty <= 0.
function Planner:buyPrice(item, qty)
  if qty > 0 then
    local total = self:buyTotal(item, qty)
    return total and total / qty
  end
  local vendor = self.market.vendor(item)
  if not (type(vendor) == "number" and vendor > 0) then vendor = nil end
  local book = self.market.book and self.market.book(item)
  if type(book) == "table" and #book > 0 then return R.bookPrice(book, qty, vendor) end
  return R.depthPrice(self.market.ah(item), self.market.listings(item), qty, vendor)
end

-- Cheapest way to get one unit: cost, how, detail. how is vendor, ah, convert, craft, stock or none.
-- noAuction = true: the cheapest way other than the auction house or held stock (for units past
-- what a fresh book lists), memoized apart.
function Planner:acquire(item, stack, useStock, noAuction)
  if useStock == false and self.hasStock then
    local stock, memo = self.ownStock, self.memo
    self.ownStock, self.memo, self.hasStock = {}, {}, false
    local cost, how, detail, minutes = self:acquire(item, nil, nil, noAuction)
    self.ownStock, self.memo, self.hasStock = stock, memo, true
    return cost, how, detail, minutes
  end
  if not noAuction and self.ownStock[item] ~= nil then
    return self:heldValue(item), "stock", nil, 0
  end
  -- the memo table travels with self.memo wherever a caller swaps that out
  local memo = self.memo
  if noAuction then
    memo = self.memo.noAuction or {}
    self.memo.noAuction = memo
  end
  local m = memo[item]
  if m then return m[1], m[2], m[3], m[5] or 0 end
  local top = stack == nil
  if top then stack = {} end
  local options = {}
  local vendor = self.market.vendor(item)
  if vendor and vendor ~= 0 then options[#options + 1] = { vendor, "vendor" } end
  local auction = self.market.ah(item)
  -- one unit's price: the auction price, capped by the vendor's (a capped tie still goes to the
  -- vendor, listed first), or a recorded book's cheapest row
  if auction and auction ~= 0 and not noAuction then options[#options + 1] = { self:buyPrice(item, 1), "ah" } end
  local was = stack[item]
  for _, conv in ipairs(R.CONVERSIONS) do
    if conv.to == item and not stack[conv.from] then
      stack[item] = true
      local cost, _, _, minutes = self:acquire(conv.from, stack)
      stack[item] = was
      if cost < INF then options[#options + 1] = { cost / conv.yield, "convert", conv, nil, (minutes or 0) / conv.yield } end
    end
  end
  if not was and not self.buyOnly[item] then
    for _, recipe in ipairs(self.makers[item] or {}) do
      stack[item] = true
      local cost, minutes = self:matsCost(recipe, stack)
      stack[item] = was
      if cost < INF then
        options[#options + 1] = { cost / recipe.creates[2], "craft", recipe, self:craftMargin(recipe),
          (self:castMinutes(recipe) + minutes) / recipe.creates[2] }
      end
    end
  end
  -- what an option weighs: its cost, plus its crafting time at the route choice's value of a minute
  -- (Cheapest: the cost alone)
  local perMinute = self.perMinute
  local function weight(o)
    if perMinute > 0 then return o[1] + perMinute * (o[5] or 0) end
    return o[1]
  end
  local bought
  for _, o in ipairs(options) do
    if (o[2] == "vendor" or o[2] == "ah") and (not bought or o[1] < bought) then bought = o[1] end
  end
  local best, bestWeight
  for _, o in ipairs(options) do
    -- Fastest never makes a mat that can be bought
    if not (bought and o[2] == "craft" and (self.buyMade or weight(o) > bought * (o[4] or R.CRAFT_MARGIN))) then
      local w = weight(o)
      if not best or w < bestWeight then best, bestWeight = o, w end
    end
  end
  best = best or { INF, "none" }
  if top then memo[item] = best end
  return best[1], best[2], best[3], best[5] or 0
end

-- Minutes one cast of a recipe takes: the game's cast time (castTime), else R.CAST_MS. A bought tool
-- takes none.
function Planner:castMinutes(recipe)
  if not recipe or recipe.bought then return 0 end
  local spell = recipe.spell
  local m = self.casts[spell]
  if m then return m end
  local ms = self.castTime and self.castTime(spell)
  if type(ms) ~= "number" or ms ~= ms or ms <= 0 then ms = R.CAST_MS end
  m = ms / 60000
  self.casts[spell] = m
  return m
end

-- The expected minutes of crafting a route takes: each point's crafts times its cast, plus the
-- crafts of in-between mats made off the route (a ledger's extraCrafts, by spell).
function Planner:routeMinutes(points, ledger)
  local minutes = 0
  for _, pt in ipairs(points or {}) do minutes = minutes + (pt.crafts or 0) * self:castMinutes(pt.recipe) end
  if ledger and ledger.extraCrafts then
    local bySpell = {}
    for _, list in pairs(self.allRecipes or {}) do
      for _, r in ipairs(list) do bySpell[r.spell] = r end
    end
    for spell, crafts in pairs(ledger.extraCrafts) do
      minutes = minutes + crafts * self:castMinutes(bySpell[spell] or { spell = spell })
    end
  end
  return minutes
end

-- What a route weighs for the route choice: its net cost, plus its minutes at the value of a minute.
-- Cheapest: the net alone.
function Planner:weigh(net, points, ledger)
  if self.perMinute > 0 then return net + self.perMinute * self:routeMinutes(points, ledger) end
  return net
end

-- How much cheaper than buying making a mat must be: a quarter when its mats must be bought first
-- (the crafting time and the extra trip), any saving when every mat is already held.
function Planner:craftMargin(recipe)
  for _, mat in ipairs(recipe.reagents) do
    if self.ownStock[mat[1]] == nil and (self.onHand[mat[1]] or 0) <= 0 then return R.CRAFT_MARGIN end
  end
  return R.CRAFT_MARGIN_HELD
end

-- The mats of one craft: their cost, and the minutes of making the ones made (0 when all are bought).
function Planner:matsCost(recipe, stack)
  local total, minutes = 0, 0
  for _, mat in ipairs(recipe.reagents) do
    local cost, _, _, m = self:acquire(mat[1], stack)
    total = total + cost * mat[2]
    minutes = minutes + (m or 0) * mat[2]
  end
  return total, minutes
end

-- Expected disenchant output from a set of rows as a list of { mat, amount }, one per mat in row
-- order (a later row for the same mat replaces the amount); empty if it cannot be disenchanted.
local function yieldFrom(self, rows, item)
  local i = self:info(item)
  if not i or self.noDisenchant[item] then return {} end
  local out, at = {}, {}
  for _, row in ipairs(rows) do
    if row[2] == i[2] and row[3] == i[3] and row[4] <= i[4] and i[4] <= row[5] then
      if at[row[1]] then
        out[at[row[1]]][2] = row[6]
      else
        out[#out + 1] = { row[1], row[6] }
        at[row[1]] = #out
      end
    end
  end
  return out
end

-- Expected disenchant output from the results table (deRows): what the route values and stocks.
function Planner:deYield(item) return yieldFrom(self, self.deRows, item) end

-- Expected disenchant output from the shipped in-game table (deTable, Data/Disenchant.lua): which
-- dust a disenchant gives and how much, for the ledger's money summary only.
function Planner:deTableYield(item) return yieldFrom(self, self.deTable, item) end

function Planner:tableValue(item)
  local total = 0
  for _, y in ipairs(self:deYield(item)) do total = total + y[2] * self.market.resale(y[1]) end
  return total
end

-- Disenchant output the totals count: the table's, scaled down where the market disagrees.
function Planner:deYieldCounted(item)
  local yields = self:deYield(item)
  local tableValue = self:tableValue(item)
  if tableValue == 0 then return {} end
  local factor = math.min(1, self:deValue(item) / tableValue)
  local out = {}
  for n, y in ipairs(yields) do out[n] = { y[1], y[2] * factor } end
  return out
end

-- What disenchanting one is worth. Never more than the item itself sells for when plenty are
-- listed: if it were really worth more disenchanted, enchanters would have bought those listings.
function Planner:deValue(item)
  local total
  if #self.deRows > 0 or not self.destroy then
    total = self:tableValue(item)
  else
    local i = self:info(item)
    local takes = i and (i[2] == R.WEAPON or i[2] == R.ARMOR) and i[3] >= 2 and not self.noDisenchant[item]
    total = takes and self.destroy(item) or 0
  end
  local price = self.market.ah(item)
  if total ~= 0 and price and price ~= 0 and price < total and self.market.listings(item) >= R.MIN_LISTINGS then
    self.capped[item] = { total, price }
    return price
  end
  return total
end

-- The auction house deposit for posting one unit for a day, before the per-posting floor: the
-- game's own figure when Game/Prices.lua has read one at the auction house, else the stored rule.
function Planner:depositUnit(item)
  local seen = self.market.deposit and self.market.deposit(item)
  if type(seen) == "number" and seen >= R.DEPOSIT_MIN then return seen end
  return R.depositUnit(self:vendorSell(item))
end

-- The deposit lost on `units` of an item posted together that do not sell (a sale gets its
-- deposit back): the unit deposit times the units, at least 1c for the posting; 0 for none.
function Planner:depositLost(item, units)
  return R.deposit(self:vendorSell(item), units, self:depositUnit(item))
end

-- What one spare mat brings on the auction house at a cautious price after the cut, or 0 when it
-- is not planned as a sale: not a mat other recipes use, bound, or thinly listed. Its deposit
-- comes back when it sells.
function Planner:saleValue(item)
  if not self.sellSpare or not self.reagentItems[item] or not self:tradeable(item) then return 0 end
  if self.market.listings(item) < R.MIN_LISTINGS then return 0 end
  return self.market.resale(item) * (1 - R.AH_CUT)
end

-- How many of qty listed units of an item are expected to sell over the sell window: your share
-- of its day of trade against the auctions already up (R.expectedSold). Auctions, not units, as
-- for buying; 0 when the market has no day of trade.
function Planner:expectedSold(item, qty)
  return R.expectedSold(qty, self.market.dailyTrade(item), self.market.listings(item), R.SELL_DAYS)
end

function Planner:mailable(item)
  if self.deCap == nil then return true end
  local i = self:info(item)
  return not self:soulbound(item) and i ~= nil and i[4] <= self.deCap
end

-- What a finished product is worth to you: value, then "disenchant", "sell" or "vendor". A sale
-- is chosen only when it beats the best fallback (disenchant or vendor); sell = false asks for
-- that fallback alone.
function Planner:recovery(item, sell)
  local rest, restHow = self:vendorSell(item), "vendor"
  if self.disenchant and self:mailable(item) then
    local value = self:deValue(item) * self.deConfidence
    if value > rest then rest, restHow = value, "disenchant" end
  end
  if sell ~= false then
    local sale = self:saleValue(item)
    if sale > rest then return sale, "sell" end
  end
  return rest, restHow
end

local function tupleLess(a, b)
  for n = 1, #a do
    if a[n] ~= b[n] then return a[n] < b[n] end
  end
  return false
end

-- Items worth buying (or making) just to disenchant: { net, table net, item, ilvl }, cheapest first.
function Planner:deCandidates()
  if not self.candidates then
    local found, seen = {}, {}
    local function consider(item, i)
      if seen[item] then return end
      seen[item] = true
      if #self:deYield(item) == 0 then return end
      local cost, how = self:acquire(item)
      if cost == INF or (how == "ah" and self.market.listings(item) < R.MIN_LISTINGS) then return end
      found[#found + 1] = { cost - self:deValue(item) * self.deConfidence, cost - self:tableValue(item), item, i[4] }
    end
    for item, i in pairs(self.items) do consider(item, i) end
    for item, i in pairs(self.extra) do consider(item, i) end
    table.sort(found, tupleLess)
    self.candidates = found
  end
  return self.candidates
end

function Planner:bestDisenchant(enchanting)
  local cap = R.disenchantCap(enchanting)
  for _, c in ipairs(self:deCandidates()) do
    if c[4] <= cap then return c[1], c[3] end
  end
  return INF, nil
end

-- What one point of a recipe costs on top of its one-unit mats price, because the route has
-- already planned to buy `bought` of its auction house mats: each such mat's next units at
-- their marginal price (already capped unit by unit by the vendor), less the one-unit price.
local DEPTH_NOISE = 1e-6
function Planner:depthExtra(recipe, chance, bought)
  local extra = 0
  for _, mat in ipairs(recipe.reagents) do
    local item, n = mat[1], mat[2]
    local one, how = self:acquire(item)
    if how == "ah" and n > 0 then -- a reagent listed with no count buys nothing
      local units = n / chance
      local have = bought[item] or 0
      local marginal = (self:buyTotal(item, have + units) - self:buyTotal(item, have)) / units
      -- the marginal price never falls below the one-unit price; a difference under a millionth
      -- of a copper is rounding in the subtraction, and counting it would break ties at random
      if marginal - one > DEPTH_NOISE then extra = extra + (marginal - one) * n end
    end
  end
  return extra
end

-- What one point of a recipe costs on top of its mats price for the held mats it uses: matsCost
-- prices a held mat at its held value, but once the route has used `usedHeld` of it the rest is
-- bought (at the auction house up from the `bought` units the route already buys, else at its
-- cheapest other way). INF when a held mat that has run out cannot be got at all.
function Planner:heldExtra(recipe, chance, usedHeld, bought)
  local extra = 0
  for _, mat in ipairs(recipe.reagents) do
    local item, n = mat[1], mat[2]
    if self.ownStock[item] and n > 0 then
      local u = n / chance
      local a = math.min(u, math.max(0, self.ownStock[item] - (usedHeld[item] or 0)))
      local rest = u - a
      if rest > 0 then
        local one, how = self:acquire(item, nil, false)
        local price = one
        if how == "ah" then
          local b = bought[item] or 0
          price = (self:buyTotal(item, b + rest) - self:buyTotal(item, b)) / rest
        end
        if price == INF then return INF end
        extra = extra + n * rest / u * (price - self:heldValue(item))
      end
    end
  end
  return extra
end

-- The chance of a point this planner plans with (R.planChance at its odds).
function Planner:chance(recipe, skill)
  return R.planChance(recipe, skill, self.odds)
end

local THEN_RANK = { [false] = 0, [true] = 1 }

-- One point per skill point from start to target. Returns the list, or nil and why.
function Planner:route(prof, start, target, toolCap, caps)
  caps = caps or {}
  local recipes = self.recipes[prof]
  local deRecipe
  for _, r in ipairs(self.allRecipes.Enchanting or {}) do
    if r.spell == R.DISENCHANT_SPELL then deRecipe = r break end
  end
  local intermediates = {}
  for _, r in ipairs(recipes) do
    for _, mat in ipairs(r.reagents) do
      if self.makers[mat[1]] then intermediates[mat[1]] = true end
    end
  end
  local made, sold, bought, usedHeld, ownedTools, points = {}, {}, {}, {}, {}, {}
  local skill, guard = start, 0
  while skill < target do
    guard = guard + 1
    if SkillRoute.tick then SkillRoute.tick() end -- lets the game spread a long search over frames
    if guard > 5 * (target - start) + 50 then return nil, prof .. ": no way to gain skill at " .. skill end
    local best, bestKey, last, lastKey
    for _, r in ipairs(recipes) do
      local option
      local skip = r.learn > skill or (r.creates and self.toolItems[r.creates[1]]) or self.banned[r.spell]
        or (r.tool and toolCap ~= nil and r.tool > toolCap)
      if not skip then
        if r.spell == R.DISENCHANT_SPELL then
          if self.disenchant then
            local net, item = self:bestDisenchant(skill)
            local chance = self:chance(r, skill)
            if item ~= nil and chance > 0 then
              option = { recipe = r, chance = chance, net = net, input = item, ["then"] = "disenchant",
                minutes = self:castMinutes(r) }
            end
          end
        else
          local chance = self:chance(r, skill)
          local mats, matsMinutes = self:matsCost(r)
          local minutes = self:castMinutes(r) + matsMinutes
          if mats ~= INF then
            local what, value = "use", 0
            if r.creates then
              local product, n = r.creates[1], r.creates[2]
              if intermediates[product] and count(made, product) < (caps[product] or INF) then
                local unit, _, _, productMinutes = self:acquire(product)
                value, what = unit * n, "later step"
                -- making it here saves making it off the route for the step that uses it
                minutes = math.max(0, minutes - (productMinutes or 0) * n)
              else
                local unit, how = self:recovery(product)
                if how == "sell" and chance > 0 then
                  -- only the share of this point's products the market is expected to take sells;
                  -- the rest is worth its fallback (disenchant or vendor)
                  local units, have = n / chance, count(sold, product)
                  local f = (self:expectedSold(product, have + units) - self:expectedSold(product, have)) / units
                  local restUnit, restHow = self:recovery(product, false)
                  if f <= 1e-9 then
                    unit, how = restUnit, restHow -- the market is full of yours
                  else
                    -- every unit is posted once: the share that does not sell loses its deposit
                    -- (the unit deposit, no floor: the floor is once per item, in the ledger)
                    unit = f * unit + (1 - f) * (restUnit - self:depositUnit(product))
                  end
                end
                value, what = unit * n, how
                -- disenchanting your own product is a second roll at a skill point
                if how == "disenchant" and prof == "Enchanting" and deRecipe
                  and self:info(product)[4] <= R.disenchantCap(skill) then
                  chance = chance + self:chance(deRecipe, skill) * n
                end
              end
            end
            -- a held mat that has run out and cannot be got any other way ends the option
            local extra = chance > 0 and self.hasStock and self:heldExtra(r, chance, usedHeld, bought) or 0
            if chance > 0 and extra < INF then
              extra = extra + self:depthExtra(r, chance, bought)
              option = { recipe = r, chance = chance, net = mats + extra - value, input = nil, ["then"] = what, minutes = minutes }
            end
          end
        end
      end
      if option then
        -- a craft that pays for itself still counts as free, not as a reason to grind it;
        -- among free crafts, the ones a later step needs anyway come first
        local later = option["then"] == "later step"
        -- the route choice adds each craft's minutes at the value of a minute (Cheapest: none)
        local weight = math.max(option.net, 0)
        if self.perMinute > 0 then weight = weight + self.perMinute * (option.minutes or 0) end
        local key = { weight / option.chance, THEN_RANK[not later], -option.chance, option.net }
        if option.chance < R.MIN_CHANCE and not later then
          if not last or tupleLess(key, lastKey) then last, lastKey = option, key end
        elseif not best or tupleLess(key, bestKey) then
          best, bestKey = option, key
        end
      end
    end
    best = best or last
    if not best then return nil, prof .. ": nothing gives skill at " .. skill end
    local r = best.recipe
    local need = r.tool
    local hasTool = false
    if need then
      for t in pairs(ownedTools) do if R.toolCovers(t, need) then hasTool = true end end
    end
    local tool = need and self.toolItem[need]
    -- a tool already held (bags, bank, mail or another character) is not bought or made again
    if need and not hasTool and self.hasStock then
      for item in pairs(self.toolItems) do
        local kind = self:info(item) and self:info(item)[7]
        if kind and count(self.ownStock, item) > 0 and R.toolCovers(kind, need) then
          ownedTools[kind], hasTool = true, true
        end
      end
    end
    local toolMakers = tool and self.makers[tool] or {}
    local rod
    if need and not hasTool then
      for _, x in ipairs(toolMakers) do
        if x.learn <= skill then rod = x break end
      end
    end
    if need and not hasTool and not rod and #toolMakers == 0 then
      -- a tool no recipe here makes (Blacksmith Hammer for Engineering): buy one, once
      local cost = tool and self:acquire(tool) or INF
      if cost == INF then return nil, prof .. ": " .. r.name .. " needs a tool that cannot be bought" end
      ownedTools[need] = true
      points[#points + 1] = { recipe = R.boughtTool(tool, self:name(tool)), skill = skill, crafts = 1, var = 0, gain = 0,
        input = nil, ["then"] = "keep", net = cost }
    elseif need and not hasTool then
      if not rod then return nil, prof .. ": " .. r.name .. " needs a tool that cannot be made at " .. skill end
      ownedTools[need] = true
      local gain = R.chance(rod, skill) >= 1 and 1 or 0
      points[#points + 1] = { recipe = rod, skill = skill, crafts = 1, var = 0, gain = gain,
        input = nil, ["then"] = "keep", net = self:matsCost(rod) }
      skill = skill + gain
    else
      local p = math.min(best.chance, 1)
      local crafts = 1 / best.chance
      points[#points + 1] = { recipe = r, skill = skill, crafts = crafts, var = (1 - p) / (p * p), gain = 1,
        input = best.input, ["then"] = best["then"], net = best.net }
      if r.creates then
        add(made, r.creates[1], crafts * r.creates[2])
        if best["then"] == "sell" then add(sold, r.creates[1], crafts * r.creates[2]) end
      end
      if not best.input then
        for _, mat in ipairs(r.reagents) do
          local item, u = mat[1], crafts * mat[2]
          if self.ownStock[item] then
            -- held units first, while they last; the rest is bought
            local a = math.min(u, math.max(0, self.ownStock[item] - count(usedHeld, item)))
            add(usedHeld, item, a)
            if u - a > 0 and select(2, self:acquire(item, nil, false)) == "ah" then add(bought, item, u - a) end
          elseif select(2, self:acquire(item)) == "ah" then
            add(bought, item, u)
          end
        end
      end
      skill = skill + 1
    end
  end
  return self:makeAlong(prof, points)
end

-- Making an in-between item gives skill too. A step that uses one this profession would make off
-- the route (Rough Blasting Powder for Rough Dynamite) gets it made on the route first, as its own
-- step, while making it still gives points: those crafts happen anyway, and their points come off
-- the step that uses them. Without this the route counts the using step's crafts from a skill the
-- player has already passed by making its mats.
function Planner:makeAlong(prof, points)
  local mine = {}
  for _, r in ipairs(self.recipes[prof] or {}) do mine[r] = true end
  local have = {} -- units in hand along the route: held, plus made on the route, less used
  for item, n in pairs(self.ownStock or {}) do have[item] = n end
  local out = {}
  local function emit(pt)
    out[#out + 1] = pt
    local r = pt.recipe
    if not pt.input then
      for _, mat in ipairs(r.reagents or {}) do
        if have[mat[1]] then have[mat[1]] = math.max(0, have[mat[1]] - pt.crafts * mat[2]) end
      end
    end
    if pt["then"] == "later step" and r.creates then add(have, r.creates[1], pt.crafts * r.creates[2]) end
  end
  local i = 1
  while i <= #points do
    local pt = points[i]
    local r = pt.recipe
    local j = i
    while j < #points and points[j + 1].recipe == r and points[j + 1].input == pt.input
      and points[j + 1]["then"] == pt["then"] do
      j = j + 1
    end
    local maker, item, per
    if not pt.input and pt["then"] ~= "keep" and (pt.gain or 1) > 0 then
      for _, mat in ipairs(r.reagents or {}) do
        local _, how, m = self:acquire(mat[1])
        if how == "craft" and m and m ~= r and mine[m] and not m.tool and not self.banned[m.spell]
          and m.learn <= pt.skill and self:chance(m, pt.skill) > 0 then
          maker, item, per = m, mat[1], mat[2]
          break
        end
      end
    end
    local k = i
    if maker then
      local function need(from)
        local n = 0
        for q = from, j do n = n + points[q].crafts * per end
        return n
      end
      local made, skill, unit = count(have, item), pt.skill, (self:acquire(item))
      while k <= j and made < need(k) - 1e-6 do
        local chance = self:chance(maker, skill)
        if chance <= 0 then break end
        local p = math.min(chance, 1)
        local crafts = 1 / chance
        emit({ recipe = maker, skill = skill, crafts = crafts, var = (1 - p) / (p * p), gain = 1, input = nil,
          ["then"] = "later step", net = self:matsCost(maker) - unit * maker.creates[2] })
        made, skill, k = made + crafts * maker.creates[2], skill + 1, k + 1
      end
    end
    for q = k, j do emit(points[q]) end
    i = j + 1
  end
  return out
end

-- Try tool tiers and cap how many in-between items count as needed; keep the cheapest (by the route
-- choice's weight: the net, plus time at its value of a minute).
-- Returns { cost, points, tier }, or nil when nothing reaches the target.
function Planner:search(prof, start, target)
  local tiers = { false }
  if prof == "Enchanting" then
    tiers = {}
    for n, t in ipairs(self.tiers) do tiers[n] = t end
  end
  local best
  for _, tier in ipairs(tiers) do
    local caps = {}
    for _ = 1, 12 do
      local points = self:route(prof, start, target, tier or nil, caps)
      if not points then break end
      local ledger = SkillRoute.Ledger.ledger(self, points)
      local cost = self:weigh(ledger.net, points, ledger)
      -- a tie goes to the later round: its caps are truer, so its "keep" and "sell" labels are too
      if not best or cost < best[1] - 0.5 or (tier == best[3] and cost < best[1] + 0.5) then
        best = { cost, points, tier }
      end
      local used, crafted = {}, {}
      for _, pt in ipairs(points) do
        for _, mat in ipairs(pt.recipe.reagents) do add(used, mat[1], pt.crafts * mat[2]) end
        if pt["then"] == "later step" then
          add(crafted, pt.recipe.creates[1], pt.crafts * pt.recipe.creates[2])
        end
      end
      -- keep every cap found so far: replacing them each round swings between two bad routes
      local changed = false
      local newCaps = {}
      for k, v in pairs(caps) do newCaps[k] = v end
      for item, n in pairs(crafted) do
        if n > count(used, item) + 1e-6 then
          local cap = math.min(count(used, item), caps[item] or INF)
          if newCaps[item] ~= cap then changed = true end
          newCaps[item] = cap
        end
      end
      if not changed then break end
      caps = newCaps
    end
  end
  return best
end

-- The plan's net for a route as Plan.build's ledger counts it: held mats as owned units (onHand),
-- each one used counted at its held value, none of them priced into the route. Weighed for the route
-- choice (Planner:weigh): plus the route's time value, none for Cheapest.
function Planner:heldNet(points)
  local stock, onHand, memo, has, candidates = self.ownStock, self.onHand, self.memo, self.hasStock, self.candidates
  local held = {}
  for k, v in pairs(onHand) do held[k] = v end
  for k, v in pairs(stock) do held[k] = (held[k] or 0) + v end
  self.ownStock, self.onHand, self.memo, self.hasStock, self.candidates = {}, held, {}, false, nil
  local ledger = SkillRoute.Ledger.ledger(self, points)
  local net = self:weigh(ledger.net, points, ledger)
  self.ownStock, self.onHand, self.memo, self.hasStock, self.candidates = stock, onHand, memo, has, candidates
  return net
end

-- search, then once more when the route uses more of a held mat than is held: the route search
-- prices a held mat at its held value while the held units last, so the earliest points that use it
-- look cheaper than they are when the route needs more of it than you have. The second search
-- prices each such mat at its buy price for every unit; the cheaper of the two routes by the plan's
-- net is kept. One bounded extra pass, never a loop.
function Planner:heldSearch(prof, start, target)
  local best = self:search(prof, start, target)
  if not best or not self.hasStock then return best end
  local used = {}
  for _, pt in ipairs(best[2]) do
    if not pt.input then
      for _, mat in ipairs(pt.recipe.reagents) do add(used, mat[1], pt.crafts * mat[2]) end
    end
  end
  local fewer, short = {}, false
  for item, qty in pairs(self.ownStock) do
    if count(used, item) > qty + 1e-6 then short = true else fewer[item] = qty end
  end
  if not short then return best end
  local stock, memo, candidates = self.ownStock, self.memo, self.candidates
  self.ownStock, self.memo, self.candidates, self.hasStock = fewer, {}, nil, next(fewer) ~= nil
  local trial = self:search(prof, start, target)
  self.ownStock, self.memo, self.candidates, self.hasStock = stock, memo, candidates, true
  if trial and self:heldNet(trial[2]) < self:heldNet(best[2]) - 0.5 then
    -- the cost search compares is the one it would have with every held mat, as best's is
    local ledger = SkillRoute.Ledger.ledger(self, trial[2])
    trial[1] = self:weigh(ledger.net, trial[2], ledger)
    return trial
  end
  return best
end

-- The cheapest route, then without any recipe it would only use for a craft or two.
function Planner:bestRoute(prof, start, target)
  local best = self:heldSearch(prof, start, target)
  if not best then return nil, prof .. ": no route from " .. start .. " to " .. target end
  for _ = 1, 5 do
    local crafts, spells, mats = {}, {}, {}
    for _, pt in ipairs(best[2]) do
      if pt["then"] ~= "keep" and pt.recipe.source ~= "auto" then
        local spell = pt.recipe.spell
        if not crafts[spell] then spells[#spells + 1] = spell mats[spell] = {} end
        add(crafts, spell, pt.crafts)
        if not pt.input then
          for _, mat in ipairs(pt.recipe.reagents) do add(mats[spell], mat[1], pt.crafts * mat[2]) end
        end
      end
    end
    -- a short step whose mats are all held is kept (#74): they are in hand, often bought for it
    local function allHeld(spell)
      if not self.hasStock then return false end
      for item, n in pairs(mats[spell]) do
        if n > count(self.ownStock, item) + 1e-6 then return false end
      end
      return next(mats[spell]) ~= nil
    end
    local small = {}
    for _, spell in ipairs(spells) do
      if crafts[spell] < R.MIN_RECIPE_CRAFTS and not self.banned[spell] and not allHeld(spell) then small[#small + 1] = spell end
    end
    if #small == 0 then break end
    for _, spell in ipairs(small) do self.banned[spell] = true end
    local trial = self:heldSearch(prof, start, target)
    if not trial or trial[1] > best[1] + R.SMALL_STEP_WORTH * #small then
      for _, spell in ipairs(small) do self.banned[spell] = nil end
      break
    end
    best = trial
  end
  return self:disenchantWhereItPays(best[2])
end

-- Once the route is chosen, a product headed for the vendor is disenchanted instead when the
-- full value, after the auction cut, beats the vendor. Choosing recipes counts only
-- DE_CONFIDENCE of it; what to do with a product you are making anyway uses the average.
function Planner:disenchantWhereItPays(points)
  if not self.disenchant then return points end
  for _, pt in ipairs(points) do
    local r = pt.recipe
    if pt["then"] == "vendor" and not pt.input and r.creates then
      local product, n = r.creates[1], r.creates[2]
      local gain = self:deValue(product) * (1 - R.AH_CUT) - self:vendorSell(product)
      if self:mailable(product) and gain > 0 then
        pt["then"] = "disenchant"
        pt.net = pt.net - gain * n
      end
    end
  end
  return points
end

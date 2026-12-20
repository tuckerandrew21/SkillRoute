-- Ledger.lua: turns a route's points into steps, and adds up what it buys, makes and leaves over.
-- No game calls. Ported from merge_steps, ledger, kept_for_later and sells_the_rest in plan.py.
SkillRoute = SkillRoute or {}
local R = SkillRoute.Rules
local Ledger = {}
SkillRoute.Ledger = Ledger

-- A counter that remembers the order keys were first added, as Python's does.
local function counter(from)
  local c = { keys = {}, v = {} }
  for k, v in pairs(from or {}) do
    c.keys[#c.keys + 1] = k
    c.v[k] = v
  end
  table.sort(c.keys)
  return c
end
local function add(c, k, v)
  if c.v[k] == nil then
    c.keys[#c.keys + 1] = k
    c.v[k] = 0
  end
  c.v[k] = c.v[k] + v
end
local function get(c, k) return c.v[k] or 0 end

-- A sort that keeps equal lines in the order they arrived.
local function sortByTotal(lines)
  for i = 2, #lines do
    local line, j = lines[i], i - 1
    while j >= 1 and lines[j].total < line.total do
      lines[j + 1] = lines[j]
      j = j - 1
    end
    lines[j + 1] = line
  end
end

-- A step's mats as { item, per craft }: a disenchant step's input counts as one a craft.
local function stepMats(step)
  if step.input then return { { step.input, 1 } } end
  return step.recipe.reagents
end

-- Sizes each step's bring (crafts to bring mats for). The spare is pooled per mat across the route:
-- its variance is the sum over the steps that use it, its cover is set per mat by the newsvendor
-- rule (R.spareCover, 9 in 10 to SPARE_MAX), and it is never more than the larger of 1 unit and
-- SPARE_CAP_SHARE of the mat's expected use. Each step takes the share of the spare its variance
-- gives, walked in order on a running total, so the steps' brings add up to the pooled need;
-- rounding to whole crafts never lets them pass it (the last steps above their average give back).
-- "later step" steps and steps that cannot miss bring their average. planner is optional: without
-- one every cover is 9 in 10.
function Ledger.spares(planner, steps)
  local V, mean, keys = {}, {}, {}
  for _, step in ipairs(steps) do
    if step["then"] ~= "later step" then
      for _, mat in ipairs(stepMats(step)) do
        local m, n = mat[1], mat[2]
        if n > 0 then
          if not V[m] then
            V[m], mean[m] = 0, 0
            keys[#keys + 1] = m
          end
          V[m] = V[m] + n * n * step.var
          mean[m] = mean[m] + step.crafts * n
        end
      end
    end
  end
  local z, sd = {}, {}
  for _, m in ipairs(keys) do
    if V[m] > 0 then
      local c = 0.9
      if planner then
        local price = (planner:acquire(m, nil, false))
        c = R.spareCover(price, math.max(planner:vendorSell(m), planner:heldValue(m)))
      end
      sd[m] = math.sqrt(V[m])
      local zm = c <= 0.9 and R.BUFFER_Z or R.normalQuantile(c)
      local cap = math.max(1, R.SPARE_CAP_SHARE * mean[m])
      z[m] = math.min(zm, cap / sd[m])
    end
  end
  -- never fewer crafts than expected, rounded up: 3.3 expected crafts bring mats for 4, as the
  -- docked panel's "the N that reach" count does (a rounded-down average left the step 1 short)
  local function base(step) return math.max(step.avg, R.ceil(step.crafts - 1e-9)) end
  local C = {}
  for _, step in ipairs(steps) do
    step.bring = base(step)
    if step["then"] ~= "later step" then
      for _, mat in ipairs(stepMats(step)) do
        local m, n = mat[1], mat[2]
        if n > 0 and V[m] > 0 then
          local before = C[m] or 0
          C[m] = before + step.crafts * n + z[m] * n * n * step.var / sd[m]
          if step.var > 0 then
            local units = R.ceil(C[m]) - R.ceil(before)
            step.bring = math.max(step.bring, R.ceil(units / n))
          end
        end
      end
    end
  end
  -- rounding up to whole crafts (or a step taking the largest of several mats' shares) can pass
  -- the pooled need: the last steps above their average give it back, so the earliest keep theirs
  for _, m in ipairs(keys) do
    if V[m] > 0 then
      local users, sum, avgSum = {}, 0, 0
      for _, step in ipairs(steps) do
        if step["then"] ~= "later step" then
          for _, mat in ipairs(stepMats(step)) do
            if mat[1] == m and mat[2] > 0 then
              users[#users + 1] = { step, mat[2] }
              sum = sum + step.bring * mat[2]
              avgSum = avgSum + base(step) * mat[2]
            end
          end
        end
      end
      local limit = math.max(avgSum, R.ceil(mean[m] + z[m] * sd[m]))
      local i = #users
      while sum > limit and i >= 1 do
        local step, n = users[i][1], users[i][2]
        if step.bring > base(step) then
          step.bring = step.bring - 1
          sum = sum - n
        else
          i = i - 1
        end
      end
    end
  end
  return steps
end

-- Join consecutive skill points that use the same recipe the same way. planner (optional) sets
-- each mat's spare cover (Ledger.spares).
function Ledger.mergeSteps(points, planner)
  local steps = {}
  for _, pt in ipairs(points) do
    local last = steps[#steps]
    if last and last.recipe.spell == pt.recipe.spell and last.input == pt.input and last["then"] == pt["then"] then
      last.to = pt.skill + pt.gain
      last.crafts = last.crafts + pt.crafts
      last.var = last.var + pt.var
    else
      steps[#steps + 1] = { recipe = pt.recipe, from = pt.skill, to = pt.skill + pt.gain, crafts = pt.crafts,
        var = pt.var, input = pt.input, ["then"] = pt["then"] }
    end
  end
  for _, step in ipairs(steps) do
    step.avg = math.max(1, R.round(step.crafts))
  end
  -- a "later step" brings its average: running short only means making more of what you need anyway
  return Ledger.spares(planner, steps)
end

-- Sets spare on each line of the buffered shopping list: how many are expected to be left over if
-- the route goes as expected (its qty less the average list's for the same item and source).
function Ledger.markSpare(total, average)
  local avgQty = {}
  for _, l in ipairs(average.buys) do avgQty[l.item .. ":" .. l.how] = l.qty end
  for _, l in ipairs(total.buys) do l.spare = l.qty - (avgQty[l.item .. ":" .. l.how] or 0) end
end

-- buffered = true sizes purchases for the "bring mats for" counts; what comes back always uses
-- the average, so the spare is never counted as income.
function Ledger.ledger(planner, points, buffered)
  local steps = Ledger.mergeSteps(points, planner)
  local need, stock = counter(), counter(planner.ownStock)
  local deMoney = 0 -- disenchant value with no table to say which dust it is
  -- In game (no results table) the shipped table (deTable) says which dust a disenchant gives and
  -- how much. TradeSkillMaster's Destroy value, what the route chose on, is split between them by
  -- their cautious prices, so the whole is still n x Destroy after the cut; each dust then sells
  -- only its share of the market. Kept apart from stock: no later step is credited with it.
  local tableDust = { keys = {}, qty = {}, worth = {} }
  local restWhole = 0 -- table dust from a sale's unsold rest: that sale already counts whole
  -- from: nil for a step's disenchants (counted in deMoney when the table cannot say), "rest" for a
  -- sale's unsold rest or "leftover" for a leftover sent to disenchant (the caller writes its own
  -- line when the table cannot say). Returns true when the table took the item (in game only).
  local function disenchanted(item, n, from)
    local rest = from == "rest"
    local yields = planner:deYieldCounted(item)
    for _, y in ipairs(yields) do add(stock, y[1], n * y[2]) end
    if #yields > 0 or #planner.deRows > 0 then return false end
    local value = planner:deValue(item)
    local ty, T = {}, 0
    if value > 0 then
      ty = planner:deTableYield(item)
      for _, y in ipairs(ty) do T = T + y[2] * planner.market.resale(y[1]) end
    end
    if #ty > 0 and T > 0 then
      local k = value / T
      for _, y in ipairs(ty) do
        local mat = y[1]
        if not tableDust.qty[mat] then
          tableDust.keys[#tableDust.keys + 1] = mat
          tableDust.qty[mat], tableDust.worth[mat] = 0, 0
        end
        local worth = n * y[2] * planner.market.resale(mat) * k * (1 - R.AH_CUT)
        tableDust.qty[mat] = tableDust.qty[mat] + n * y[2]
        tableDust.worth[mat] = tableDust.worth[mat] + worth
        if rest then restWhole = restWhole + worth end
      end
      return true
    end
    if not from then deMoney = deMoney + n * value * (1 - R.AH_CUT) end
    return false
  end
  for _, step in ipairs(steps) do
    local r = step.recipe
    local buy = buffered and step.bring or step.crafts
    if step.input then
      add(need, step.input, buy)
      disenchanted(step.input, step.crafts)
    else
      for _, mat in ipairs(r.reagents) do add(need, mat[1], buy * mat[2]) end
      if r.creates and step["then"] ~= "keep" then
        if step["then"] == "disenchant" then
          disenchanted(r.creates[1], step.crafts * r.creates[2])
        else
          add(stock, r.creates[1], step.crafts * r.creates[2])
        end
      end
    end
  end
  local buys, buyKeys, extraCrafts, missing = {}, {}, {}, {}
  local onHand, ownUsed = {}, counter()
  for k, v in pairs(planner.onHand) do onHand[k] = v end
  local order, pending = {}, {}
  for _, item in ipairs(need.keys) do
    order[#order + 1] = item
    pending[item] = need.v[item]
  end
  local ahTaken, short = {}, {} -- auction units taken so far; { listed, how, qty } past a short book
  local function buyLine(item, how, qty)
    local key = item .. ":" .. how
    if not buys[key] then
      buys[key] = { item = item, how = how, qty = 0 }
      buyKeys[#buyKeys + 1] = key
    end
    buys[key].qty = buys[key].qty + qty
  end
  local function push(item, qty)
    if pending[item] == nil then
      order[#order + 1] = item
      pending[item] = 0
    end
    pending[item] = pending[item] + qty
  end
  while #order > 0 do
    local item = table.remove(order)
    local qty = pending[item]
    pending[item] = nil
    local used = math.min(get(stock, item), qty)
    if stock.v[item] then stock.v[item] = stock.v[item] - used end
    qty = qty - used
    used = math.min(onHand[item] or 0, qty)
    if used > 1e-9 then
      onHand[item] = onHand[item] - used
      add(ownUsed, item, used)
      qty = qty - used
    end
    if qty > 1e-9 then
      local _, how, detail = planner:acquire(item, nil, false)
      if how == "ah" then
        -- a fresh book listing fewer than wanted: the auction house supplies what is listed, the
        -- rest goes to the next way to get it; with none, it stays an auction buy, marked short
        local listed = planner:listed(item)
        local room = listed and math.max(0, listed - (ahTaken[item] or 0))
        if room and qty > room + 1e-9 then
          local s = short[item] or { listed = listed, qty = 0 }
          short[item] = s
          local _, otherHow, otherDetail = planner:acquire(item, nil, false, true)
          if otherHow ~= "none" then
            if room > 1e-9 then buyLine(item, "ah", room) end
            s.how, s.qty = otherHow, s.qty + qty - room
            ahTaken[item] = listed
            qty, how, detail = qty - room, otherHow, otherDetail
          end
        end
        if how == "ah" then ahTaken[item] = (ahTaken[item] or 0) + qty end
      end
      if how == "ah" or how == "vendor" then
        buyLine(item, how, qty)
      elseif how == "convert" then
        push(detail.from, qty / detail.yield)
      elseif how == "craft" then
        extraCrafts[detail.spell] = (extraCrafts[detail.spell] or 0) + qty / detail.creates[2]
        for _, sub in ipairs(detail.reagents) do push(sub[1], qty / detail.creates[2] * sub[2]) end
      else
        missing[#missing + 1] = item
      end
    end
  end
  local lines = {}
  for _, key in ipairs(buyKeys) do
    local b = buys[key]
    local qty = R.ceil(b.qty)
    local unit, total
    if b.how == "ah" then
      -- the whole quantity at depth: each unit dearer past the listings, none dearer than a vendor
      total = planner:buyTotal(b.item, qty)
      unit = total / qty
    else
      unit = planner.market.vendor(b.item)
      total = qty * unit
    end
    local line = { item = b.item, how = b.how, qty = qty, unit = unit, total = total,
      listings = planner.market.listings(b.item) }
    local s = b.how == "ah" and short[b.item]
    if s then
      -- short: units listed; rest: how the rest is got (nil: it stays here), restQty of them at restUnit
      line.short, line.rest, line.restQty = s.listed, s.how, s.how and s.qty
      line.restUnit = s.how and (planner:acquire(b.item, nil, false, true))
    end
    lines[#lines + 1] = line
  end
  sortByTotal(lines)
  local leftovers, restDisenchanted = {}, {}
  local backIfAllSells = 0 -- every sale and dust line counted whole at its sale price
  -- Auction house deposits lost: every unit of an item expected to sell there is posted once; the
  -- ones expected to sell get their deposit back, the rest lose it (Planner:depositLost, the 1c
  -- floor once per item). An item with no expected sale is not posted. None if it all sells.
  -- Vendor and disenchant lines pay none.
  local deposits = 0
  local function posted(item, qty, sold)
    if sold > 0 then deposits = deposits + planner:depositLost(item, qty - sold) end
  end
  for _, item in ipairs(stock.keys) do
    local qty = stock.v[item]
    if qty >= 0.05 then
      local vendor = planner:vendorSell(item)
      local saleUnit
      if planner.deMats[item] then
        saleUnit = planner.market.resale(item) * (1 - R.AH_CUT)
      elseif select(2, planner:recovery(item)) == "sell" then
        -- the line's money is after the cut; the deposit is counted apart (posted)
        saleUnit = planner.market.resale(item) * (1 - R.AH_CUT)
      end
      if saleUnit then
        backIfAllSells = backIfAllSells + qty * saleUnit
        -- only what the market is expected to take sells; the rest goes where a plan step for it
        -- would send it (dust is never disenchanted)
        local sold = math.min(qty, planner:expectedSold(item, qty))
        if qty - sold < 0.05 then sold = qty end -- a crumb of a rest is not worth a line
        if sold < 0.05 then sold = 0 end
        posted(item, qty, sold)
        if sold > 0 then
          leftovers[#leftovers + 1] = { item = item, qty = sold, unit = saleUnit, total = sold * saleUnit,
            how = "sell on the auction house" }
        end
        local rest = qty - sold
        if rest >= 0.05 then
          local deUnit = planner:deValue(item) * (1 - R.AH_CUT)
          local restHow = not planner.deMats[item] and select(2, planner:recovery(item, false))
          if not planner.deMats[item] and (restHow == "disenchant"
            or (planner.disenchant and planner:mailable(item) and deUnit > vendor)) then
            -- in game the rest joins the table's dust (split and capped below); else a money line
            if #planner.deRows == 0 and disenchanted(item, rest, "rest") then
              restDisenchanted[item] = rest
            else
              leftovers[#leftovers + 1] = { item = item, qty = rest, unit = deUnit, total = rest * deUnit, how = "disenchant" }
            end
          else
            leftovers[#leftovers + 1] = { item = item, qty = rest, unit = vendor, total = rest * vendor, how = "vendor" }
          end
        end
      elseif select(2, planner:recovery(item)) == "disenchant" then
        -- a later step's surplus or a bought spare worth more disenchanted: the same disenchant
        -- line a sale's unsold rest gets (in game, the same dust split and cap)
        if not (#planner.deRows == 0 and disenchanted(item, qty, "leftover")) then
          local deUnit = planner:deValue(item) * (1 - R.AH_CUT)
          leftovers[#leftovers + 1] = { item = item, qty = qty, unit = deUnit, total = qty * deUnit, how = "disenchant" }
          backIfAllSells = backIfAllSells + qty * deUnit
        end
      else
        leftovers[#leftovers + 1] = { item = item, qty = qty, unit = vendor, total = qty * vendor, how = "vendor" }
        backIfAllSells = backIfAllSells + qty * vendor
      end
    end
  end
  local deBack, deBackIfAllSells = deMoney, deMoney
  if deMoney > 0 then
    leftovers[#leftovers + 1] = { qty = 1, unit = deMoney, total = deMoney, how = "disenchant" }
    backIfAllSells = backIfAllSells + deMoney
  end
  -- the table's dust, item by item: its share of the market sells, the rest goes to the vendor
  table.sort(tableDust.keys)
  for _, mat in ipairs(tableDust.keys) do
    local qty, worth = tableDust.qty[mat], tableDust.worth[mat]
    local unit = worth / qty
    local sold = unit > 0 and math.min(qty, planner:expectedSold(mat, qty)) or 0
    if qty - sold < 0.05 and sold > 0 then sold = qty end -- a crumb of a rest is not worth a line
    if sold < 0.05 then sold = 0 end
    if unit > 0 then posted(mat, qty, sold) end
    if sold > 0 then
      leftovers[#leftovers + 1] = { item = mat, qty = sold, unit = unit, total = sold * unit, how = "sell on the auction house" }
      deBack = deBack + sold * unit
    end
    local rest = qty - sold
    if rest >= 0.05 then
      local vendor = planner:vendorSell(mat)
      leftovers[#leftovers + 1] = { item = mat, qty = rest, unit = vendor, total = rest * vendor, how = "vendor" }
      deBack = deBack + rest * vendor
    end
    deBackIfAllSells = deBackIfAllSells + worth
    backIfAllSells = backIfAllSells + worth
  end
  backIfAllSells = backIfAllSells - restWhole
  sortByTotal(leftovers)
  local own = {}
  for _, item in ipairs(ownUsed.keys) do
    local unit = planner:heldValue(item)
    own[#own + 1] = { item = item, qty = ownUsed.v[item], unit = unit, total = ownUsed.v[item] * unit }
  end
  sortByTotal(own)
  local spend, back, ownValue = 0, 0, 0
  for _, l in ipairs(lines) do spend = spend + l.total end
  for _, l in ipairs(leftovers) do back = back + l.total end
  for _, l in ipairs(own) do ownValue = ownValue + l.total end
  return { steps = steps, buys = lines, leftovers = leftovers, extraCrafts = extraCrafts, own = own,
    missing = missing, spend = spend, back = back, ownValue = ownValue, net = spend - back + ownValue + deposits,
    backIfAllSells = backIfAllSells, netIfAllSells = spend - backIfAllSells + ownValue, deposits = deposits,
    deBack = deBack, deBackIfAllSells = deBackIfAllSells, restDisenchanted = restDisenchanted }
end

-- Per step index, how its products split between a sale and the rest: { units, sold, saleUnit,
-- restUnit, restHow }, from the same quantities the ledger sold. Only "sell" and "vendor" steps
-- that make an item with leftover lines get an entry. An item's leftovers (U units, S of them
-- sold) are shared over those steps in proportion to what each makes; S goes to the "sell" steps
-- first, in step order, then to the "vendor" steps. So the steps add up to the item's leftovers.
function Ledger.stepSales(planner, steps, ledger)
  local byItem = {}
  for _, l in ipairs(ledger.leftovers) do
    if l.item then
      local e = byItem[l.item] or { U = 0, S = 0 }
      byItem[l.item] = e
      e.U = e.U + l.qty
      if l.how == "sell on the auction house" then
        e.S, e.saleUnit = e.S + l.qty, l.unit
      else
        e.restUnit, e.restHow = l.unit, l.how
      end
    end
  end
  -- a sale's unsold rest that went into the table's dust (in game) has no line of its own: it
  -- brings its destroy value after the cut, scaled as the dust's expected money is to its whole
  local deBack, deWhole = ledger.deBack or 0, ledger.deBackIfAllSells or 0
  for item, rest in pairs(ledger.restDisenchanted or {}) do
    local e = byItem[item] or { U = 0, S = 0 }
    byItem[item] = e
    e.U = e.U + rest
    local unit = planner:deValue(item) * (1 - R.AH_CUT)
    if deWhole > 0 then unit = unit * deBack / deWhole end
    e.restUnit, e.restHow = unit, "disenchant"
  end
  local makers = {}
  for index, step in ipairs(steps) do
    local r = step.recipe
    local what = step["then"]
    if not step.input and r.creates and (what == "sell" or what == "vendor") and byItem[r.creates[1]] then
      local item = r.creates[1]
      local m = makers[item] or { made = 0, list = {} }
      makers[item] = m
      m.made = m.made + step.crafts * r.creates[2]
      m.list[#m.list + 1] = index
    end
  end
  local out = {}
  for item, m in pairs(makers) do
    local e = byItem[item]
    local restUnit, restHow = e.restUnit, e.restHow
    if not restUnit then restUnit, restHow = planner:vendorSell(item), "vendor" end
    for _, index in ipairs(m.list) do
      local step = steps[index]
      local units = m.made > 0 and e.U * step.crafts * step.recipe.creates[2] / m.made or 0
      out[index] = { units = units, sold = 0, saleUnit = e.saleUnit or 0, restUnit = restUnit, restHow = restHow }
    end
    local left = e.S
    for _, pass in ipairs({ "sell", "vendor" }) do
      for _, index in ipairs(m.list) do
        if steps[index]["then"] == pass then
          local take = math.min(left, out[index].units)
          out[index].sold = take
          left = left - take
        end
      end
    end
  end
  return out
end

-- { step index = how many of its product later steps need }, for products the step would otherwise
-- vendor or sell, and for "later step" steps that make clearly more than later steps use.
-- Second: { step index = true } for "later step" steps whose product no later step uses at all
-- (a route search round can leave that label on; what they make is a leftover).
function Ledger.keptForLater(steps)
  local keep, unused = {}, {}
  for index, step in ipairs(steps) do
    local r = step.recipe
    local what = step["then"]
    if (what == "vendor" or what == "sell" or what == "later step") and r.creates then
      local need = 0
      for later = index + 1, #steps do
        local s = steps[later]
        if not s.input then
          for _, mat in ipairs(s.recipe.reagents) do
            if mat[1] == r.creates[1] then need = need + s.bring * mat[2] end
          end
        end
      end
      local allUsed = what == "later step" and need > step.crafts * r.creates[2] - 1
      if not allUsed and need > 0 then keep[index] = R.ceil(need / r.creates[2]) end
      if what == "later step" and need == 0 then unused[index] = true end
    end
  end
  return keep, unused
end

-- Whether what a step makes beyond later needs goes to the auction house, not a vendor.
function Ledger.sellsTheRest(planner, step)
  local product = step.recipe.creates[1]
  return step["then"] == "sell"
    or (step["then"] == "later step" and planner:saleValue(product) > planner:vendorSell(product))
end

-- Whether an auction house buy is worth a warning: "short" when a fresh book lists fewer than the
-- route wants (line.short), "thin" when few are listed (the price climbs fast), "big" when it is
-- over half a day of trade (buy in batches). Past short, nil when a vendor sells the item (the
-- price cannot climb past his), for a vendor line, or when a figure is missing.
-- Called by the view, not by the ledger, so planning asks no new price.
function Ledger.buyWarning(planner, line)
  if line.how ~= "ah" then return nil end
  if line.short then return "short" end
  local vendor = planner.market.vendor(line.item)
  if type(vendor) == "number" and vendor > 0 then return nil end
  if line.listings < R.THIN_LISTINGS then return "thin" end
  local daily = planner.market.dailyTrade(line.item)
  if daily > 0 and line.qty > R.BIG_BUY_SHARE * daily then return "big" end
  return nil
end

-- The auction house part of a shopping list as a TradeSkillMaster Shopping search:
-- "i:<item id>/x<quantity>" joined by ";". By item id, not name: the auction house matches a name
-- word by word, so "Heavy Stone" also brought up Heavy Weightstone. nil when nothing is bought there.
function Ledger.searchString(planner, buys)
  local parts = {}
  for _, l in ipairs(buys) do
    if l.how == "ah" then parts[#parts + 1] = ("i:%d/x%d"):format(l.item, l.qty) end
  end
  if #parts == 0 then return nil end
  return table.concat(parts, ";")
end

-- Patterns.lua: the cheapest plan counting what patterns cost. No game calls.
-- Mirrors pattern_price and plan_with_patterns in plan.py.
SkillRoute = SkillRoute or {}
local R = SkillRoute.Rules
local Patterns = {}
SkillRoute.Patterns = Patterns

local CLOSE = 0.5 -- copper: plans this close count as equal, and the one with fewer patterns wins

-- The cheapest known way to get a recipe's pattern: { price, how = "vendor" or "ah", item }, or nil.
-- Vendor: the game's list price, for recipes our data says a vendor sells (which vendor, its
-- stock and any reputation needed are not in the data). Auction: only patterns that do not bind
-- when picked up, and only when one is listed.
function Patterns.price(items, market, recipe)
  local best
  for _, p in ipairs(recipe.patterns or {}) do
    local item, list = p[1], p[2]
    if recipe.source == "vendor" and list > 0 and (not best or list < best.price) then
      best = { price = list, how = "vendor", item = item }
    end
    local info, ah = items[item], market.ah(item)
    if info and info[6] == 0 and ah and (not best or ah < best.price) then
      best = { price = ah, how = "ah", item = item }
    end
  end
  return best
end

-- opts: everything Plan.build takes, plus
--   leftOut  { [spell] = true }: recipes the player does not want, never offered as patterns
--   faction  "Alliance" or "Horde": recipes marked for the other one are skipped
--   unlearned  { [spell] = true }: trainer recipes this character has not learned yet
--   fees  { [spell] = copper }: the fee a trainer last showed for some of those
-- First plans with every priced pattern allowed for free, which shows the few worth having.
-- Then tries the plan without each of those, dearest first, and drops a pattern whenever the
-- plan without it is no dearer once its price is counted. Last, checks the result against
-- using no patterns at all. Returns the plan with
--   plan.patterns  { { recipe, price, how, item } } to get, dearest first
--   plan.money.patterns  their total;  plan.plainNet  the net cost with no patterns (nil: no such route)
--   plan.skipped  spells kept out because the whole plan is cheaper without reselling their crafts
--   plan.patternCounts  { priced, unpriced }: how many patterns in range had a price, and how many had none
--   plan.money.fees  trainer fees for the unlearned recipes the route uses (also in money.net)
--   plan.fees  { { recipe, fee } } those recipes, dearest first;  plan.feeUnknown  how many used have no fee seen
-- A trainer recipe with a fee is dropped like a pattern when the route is no dearer without it.
function Patterns.build(opts)
  local base = opts.allowed or function(r) return R.BASE_SOURCES[r.source] == true end
  local leftOut = opts.leftOut or {}
  local fees, unlearned = opts.fees or {}, opts.unlearned or {}
  local bySpell = {}
  for _, r in ipairs(opts.professions[opts.profession]) do bySpell[r.spell] = r end
  local candidates, all, priced, unpriced = {}, {}, 0, 0
  for _, r in ipairs(opts.professions[opts.profession]) do
    if not R.BASE_SOURCES[r.source] and not base(r) and not leftOut[r.spell] and not r.cooldown
      and not (r.faction and r.faction ~= opts.faction)
      and r.learn < opts.target and r.grey > math.max(opts.start, r.learn) and r.grey > r.yellow then
      local price = Patterns.price(opts.items, opts.market, r)
      if price then
        price.recipe = r
        candidates[r.spell], all[r.spell], priced = price, true, priced + 1
      else
        unpriced = unpriced + 1
      end
    end
  end

  local function run(banned, skipped)
    skipped = skipped or {}
    local o = {}
    for k, v in pairs(opts) do o[k] = v end
    o.allowed = function(r)
      return (base(r) or candidates[r.spell] ~= nil) and not banned[r.spell] and not skipped[r.spell]
    end
    local plan, err = SkillRoute.Plan.build(o)
    if not plan then return nil, err end
    local seen, used, cost, resold = {}, {}, 0, {}
    for _, step in ipairs(plan.average.steps) do
      if step.recipe then
        seen[step.recipe.spell] = true
        if step["then"] == "sell" then resold[#resold + 1] = step.recipe.spell end
      end
    end
    for spell in pairs(plan.average.extraCrafts) do seen[spell] = true end
    for spell in pairs(seen) do
      if candidates[spell] and not banned[spell] then
        used[#used + 1] = spell
        cost = cost + candidates[spell].price
      end
    end
    table.sort(used, function(a, b)
      local pa, pb = candidates[a].price, candidates[b].price
      if pa ~= pb then return pa > pb end
      return a < b
    end)
    -- trainer fees for the unlearned recipes this route uses, counted once in the net
    local feeUsed, feeUnknown, feeSum = {}, 0, 0
    for spell in pairs(seen) do
      if unlearned[spell] then
        local fee = fees[spell]
        if type(fee) == "number" then
          feeUsed[#feeUsed + 1] = { recipe = bySpell[spell], fee = fee }
          feeSum = feeSum + fee
        else
          feeUnknown = feeUnknown + 1
        end
      end
    end
    table.sort(feeUsed, function(a, b)
      if a.fee ~= b.fee then return a.fee > b.fee end
      return a.recipe.spell < b.recipe.spell
    end)
    if next(unlearned) then
      plan.money.fees = feeSum
      plan.money.net = plan.money.net + feeSum
      if plan.money.netIfAllSells then plan.money.netIfAllSells = plan.money.netIfAllSells + feeSum end
    end
    -- the route choice weighs time too: plans of one choice compare on their net plus time value
    local total = plan.money.net + cost
    if (plan.timeValue or 0) > 0 then total = total + plan.timeValue end
    return { plan = plan, used = used, cost = cost, total = total, banned = banned, resold = resold,
      feeUsed = feeUsed, feeUnknown = feeUnknown }
  end

  -- Tries the route without each pattern it uses (at its price) and each trainer recipe with a fee
  -- (at its fee), dearest first, and drops one whenever the route is no dearer without it, until none
  -- pays to drop. A fee'd recipe that fails is not tried again, except once more after the first
  -- successful drop. With no fees this is the pattern drop alone.
  local function drop(best, banned)
    local tried, retried = {}, false
    while best do
      local list = {}
      for _, spell in ipairs(best.used) do list[#list + 1] = { spell = spell, price = candidates[spell].price } end
      for _, f in ipairs(best.feeUsed) do
        if f.fee > 0 and not tried[f.recipe.spell] then list[#list + 1] = { spell = f.recipe.spell, price = f.fee, fee = true } end
      end
      if #list == 0 then break end
      table.sort(list, function(a, b)
        if a.price ~= b.price then return a.price > b.price end
        return a.spell < b.spell
      end)
      local dropped = false
      for _, c in ipairs(list) do
        local without = { [c.spell] = true }
        for s in pairs(banned) do without[s] = true end
        local trial = run(without)
        if trial and trial.total <= best.total + CLOSE then
          banned, best, dropped = without, trial, true
          break
        end
        if c.fee then tried[c.spell] = true end
      end
      if not dropped then break end
      if not retried then tried, retried = {}, true end
    end
    return best, banned
  end

  local plain, err = run(all)
  plain = drop(plain, all)
  local banned = {}
  local best = plain
  if next(candidates) then best, banned = drop(run(banned), banned) end
  if plain and (not best or plain.total <= best.total + CLOSE) then best = plain end
  if not best then return nil, err end
  -- The route is chosen a point at a time, where a craft made to resell looks nearly free. The
  -- full sums can disagree (more made than a day of trade takes). So try the plan without each
  -- recipe whose crafts are sold on, and keep it out when the whole plan is cheaper that way.
  local skipped, skippedList = {}, {}
  while true do
    local dropped = false
    for _, spell in ipairs(best.resold) do
      local without = { [spell] = true }
      for s in pairs(skipped) do without[s] = true end
      local trial = run(best.banned, without)
      if trial and trial.total < best.total - CLOSE then
        skipped, best, dropped = without, trial, true
        skippedList[#skippedList + 1] = spell
        break
      end
    end
    if not dropped then break end
  end
  table.sort(skippedList)
  local plan = best.plan
  plan.skipped = skippedList
  plan.patterns = {}
  for _, spell in ipairs(best.used) do plan.patterns[#plan.patterns + 1] = candidates[spell] end
  plan.money.patterns = best.cost
  plan.plainNet = plain and plain.plan.money.net or nil
  plan.patternCounts = { priced = priced, unpriced = unpriced } -- recipes in range that are not from a trainer
  plan.fees, plan.feeUnknown = best.feeUsed, best.feeUnknown
  -- patterns bought on the auction house join the search to paste into TradeSkillMaster
  for _, p in ipairs(plan.patterns) do
    local info = opts.items[p.item]
    if p.how == "ah" and info then
      plan.search = (plan.search and plan.search ~= "" and (plan.search .. ";") or "") .. "i:" .. p.item .. "/x1"
    end
  end
  return plan
end

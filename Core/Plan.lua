-- Plan.lua: one profession's whole plan (route, shopping list, money) from a set of inputs.
-- No game calls. Mirrors the single-profession branch of plan_all and step_rows in plan.py.
SkillRoute = SkillRoute or {}
local R = SkillRoute.Rules
local Planner, Ledger = SkillRoute.Planner, SkillRoute.Ledger
local Plan = {}
SkillRoute.Plan = Plan

local THEN_TEXT = {
  vendor = "Vendor", keep = "Keep (tool)", use = "Cast on your own gear",
  ["later step"] = "Keep for later steps", sell = "Sell on the auction house",
}

-- opts: everything Planner.new takes (without targets and ownStock; choice and castTime included), plus
--   profession, start, target, onHand { [item] = qty already owned }, enchanterName (optional).
-- Returns the plan, or nil and why.
function Plan.build(opts)
  local function planner(ownStock)
    local o = {}
    for k, v in pairs(opts) do o[k] = v end
    o.targets = { [opts.profession] = opts.target }
    o.ownStock = ownStock
    return Planner.new(o)
  end
  local base = planner()
  for k, v in pairs(opts.onHand or {}) do base.onHand[k] = v end
  local points = {}
  if opts.route then
    -- a kept route recounted (Run.kept): the same points, from the skill reached
    for _, pt in ipairs(opts.route) do
      if pt.skill >= opts.start then points[#points + 1] = pt end
    end
  elseif opts.start < opts.target then
    -- held mats are priced at their held value while they last and at the buy price after,
    -- inside the one route search (Planner:heldExtra)
    local held = {}
    for k, v in pairs(opts.onHand or {}) do held[k] = v end
    local p = next(held) and planner(held) or base
    local err
    points, err = p:bestRoute(opts.profession, opts.start, opts.target)
    if not points then return nil, err end
  end
  local total = Ledger.ledger(base, points, true)
  local average = Ledger.ledger(base, points)
  Ledger.markSpare(total, average)
  local plan = { planner = base, points = points, steps = total.steps, total = total, average = average,
    profession = opts.profession, start = opts.start, target = opts.target }
  plan.stepSales = Ledger.stepSales(base, total.steps, average)
  plan.rows = Plan.rows(base, total, opts.enchanterName, average, plan.stepSales)
  plan.search = Ledger.searchString(base, total.buys)
  local vendorBack, otherBack = 0, 0
  for _, l in ipairs(average.leftovers) do
    if l.how == "vendor" then vendorBack = vendorBack + l.total else otherBack = otherBack + l.total end
  end
  plan.money = { buy = total.spend, average = average.spend, vendorBack = vendorBack, otherBack = otherBack,
    own = average.ownValue, deposits = average.deposits, net = average.net, netIfAllSells = average.netIfAllSells }
  -- the route choice (#81) and the expected minutes of crafting; timeValue is those minutes at the
  -- choice's value of a minute (0 for Cheapest), which routes of the same choice are compared on
  plan.choice = base.choice
  plan.minutes = base:routeMinutes(points, average)
  plan.timeValue = base.perMinute > 0 and base.perMinute * plan.minutes or 0
  return plan
end

-- One display row per step. average is the average ledger: an auction house mat is priced at
-- its line's depth-aware price per unit, so the steps' costs add up to the plan's money.
-- stepSales (optional, Ledger.stepSales): a selling step most of whose crafts will not sell says
-- how they split.
function Plan.rows(planner, total, enchanterName, average, stepSales)
  local rows = {}
  local keep, unused = Ledger.keptForLater(total.steps)
  local unitOf = {}
  for _, line in ipairs(average and average.buys or {}) do
    -- a short book's line: its rest, got another way, counts at that way's price
    if line.how == "ah" then
      local rest = line.restQty or 0
      unitOf[line.item] = (line.total + rest * (line.restUnit or 0)) / (line.qty + rest)
    end
  end
  local function price(item)
    return unitOf[item] or (planner:acquire(item, nil, false))
  end
  for index, step in ipairs(total.steps) do
    local r = step.recipe
    local row = { from = step.from, to = step.to, spell = r.spell, avg = step.avg, bring = step.bring,
      exact = step.var == 0, far = r.far, learn = r.learn, source = r.source, mats = {},
      icon = step.input or (r.creates and r.creates[1]) or r.bought, bought = r.bought }
    local unit
    if step.input then
      unit = price(step.input)
      row.name = "Disenchant: buy " .. planner:name(step.input)
      row.mats[1] = { item = step.input, count = 1, name = planner:name(step.input) }
      row.what = "Keep the dust and essence"
    else
      unit = 0
      for n, mat in ipairs(r.reagents) do
        unit = unit + price(mat[1]) * mat[2]
        row.mats[n] = { item = mat[1], count = mat[2], name = planner:name(mat[1]) }
      end
      row.name = r.name
      if step["then"] == "disenchant" then
        row.what = enchanterName and ("Mail to " .. enchanterName .. " to disenchant") or "Disenchant"
      else
        row.what = THEN_TEXT[step["then"]]
      end
      local split = step["then"] == "sell" and stepSales and stepSales[index]
      if split and split.units > 0 and split.sold / split.units < 0.5 then
        local de = split.restHow == "disenchant"
        if R.round(split.sold) == 0 then
          row.what = de and (enchanterName and ("Mail to " .. enchanterName .. " to disenchant") or "Disenchant") or THEN_TEXT.vendor
        else
          row.what = ("Sell about %d on the auction house, %s the rest"):format(R.round(split.sold), de and "disenchant" or "vendor")
        end
      end
      if step["then"] == "later step" then
        local extra = total.extraCrafts[r.spell] or 0
        if extra > 0 then row.what = ("Keep. Make all %d you need now"):format(R.ceil(step.crafts + extra)) end
      end
      if unused[index] then
        -- nothing later uses it: it is a leftover, sold or vendored like the shopping list's leftovers
        row.what = Ledger.sellsTheRest(planner, step) and THEN_TEXT.sell or THEN_TEXT.vendor
      end
      if keep[index] then
        row.what = ("Keep %d for later steps, %s"):format(keep[index],
          Ledger.sellsTheRest(planner, step) and "sell the rest on the auction house" or "vendor the rest")
      end
    end
    row["then"] = step["then"]
    -- per craft: the mats' cost, and what the craft fetches (its product sold, vendored or
    -- disenchanted; usedLater when a later step takes it instead)
    if not r.bought then
      row.unit = unit
      if step.input then
        row.value, row.valueHow = planner:deValue(step.input) * (planner.deConfidence or 1), "disenchant"
      elseif r.creates then
        local product, n = r.creates[1], r.creates[2] or 1
        -- what the product fetches (sold, vendored or disenchanted), even when a later step uses it:
        -- counting it at its own cost would show no profit at all
        local value, how = planner:recovery(product)
        row.value, row.valueHow = value * n, how
        row.usedLater = step["then"] == "later step" and not unused[index]
      end
    end
    -- nil: counted in later rows (an unused "later step" has no later row, so it shows its own)
    row.cost = (step["then"] ~= "later step" or unused[index]) and unit * step.crafts or nil
    rows[#rows + 1] = row
  end
  return rows
end

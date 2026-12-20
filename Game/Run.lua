-- Run.lua: gathers what the planner needs from the game and runs it a slice per frame, so a
-- long search does not freeze the screen.
SkillRoute = SkillRoute or {}
local R = SkillRoute.Rules
local Run = {}
SkillRoute.Run = Run

local SLICE_MS = 8
local ORDER = { "Tailoring", "Enchanting", "Leatherworking", "Engineering", "Alchemy" } -- plan.py's PLAN_ORDER
local job = 0

-- The route choice the player set (UI/Settings.lua, #81): "cheapest", "balanced" or "fastest".
function Run.choice()
  local S = SkillRoute.Settings
  local ok, v = pcall(function() return S and S.get and S.get("route") end)
  return R.routeChoice(ok and v or nil)
end

-- The newest finished plan per profession this session, for the vendor button (UI/Vendor.lua)
Run.last = {}

-- Everything Plan.build takes, for one profession of the played character. nil and why if it cannot plan.
function Run.inputs(name, target)
  local Character, Prices = SkillRoute.Character, SkillRoute.Prices
  if not Prices.ready() then return nil, "TradeSkillMaster is not loaded. Skill Route gets its prices from it." end
  local prof = Character.profession(name)
  if not prof then return nil, "This character does not have " .. tostring(name) .. "." end
  local leftOut, known = Character.leftOut(), {}
  local recipes = SkillRoute.Data.professions[name]
  for _, r in ipairs(recipes) do
    if not R.BASE_SOURCES[r.source] and Character.knows(r.spell) then known[r.spell] = true end
  end
  local reagents = {}
  for _, r in ipairs(recipes) do
    if (R.BASE_SOURCES[r.source] or known[r.spell]) and r.learn < target then
      for _, mat in ipairs(r.reagents) do reagents[mat[1]] = true end
    end
  end
  -- tools the recipes in range need, so one already held is counted and not bought again
  local kinds = {}
  for _, r in ipairs(recipes) do
    if r.tool and (R.BASE_SOURCES[r.source] or known[r.spell]) and r.learn < target then kinds[r.tool] = true end
  end
  if next(kinds) then
    for item, v in pairs(SkillRoute.Data.items) do
      if v[7] and v[7] ~= 0 then
        for need in pairs(kinds) do
          if R.toolCovers(v[7], need) then reagents[item] = true end
        end
      end
    end
  end
  -- trainer recipes this character has not learned yet, and the fee a trainer last showed for each
  local fees, unlearned, Trainer = {}, {}, SkillRoute.Trainer
  for _, r in ipairs(recipes) do
    if r.source == "trainer" and r.learn < target and not leftOut[r.spell] and not Character.knows(r.spell)
      and not (Trainer and Trainer.trained(r.spell)) then
      unlearned[r.spell] = true
      fees[r.spell] = Trainer and Trainer.fee(r.spell) or nil
    end
  end
  local market = Prices.market()
  local enchanter = SkillRoute.Enchanter.get()
  -- the odds multiplier planning uses (Working Overtime and the tally's fit); x1 when unknown
  local parts = { k = 1, w = 1, b = 1, applied = false, fit = "all", n = 0 }
  if SkillRoute.Tally and SkillRoute.Tally.planOdds then
    local ok, got = pcall(SkillRoute.Tally.planOdds)
    if ok and type(got) == "table" and type(got.k) == "number" then parts = got end
  end
  return {
    odds = parts.k, oddsParts = parts,
    professions = SkillRoute.Data.professions, order = ORDER, items = SkillRoute.Data.items,
    disenchantable = SkillRoute.Data.disenchantable, market = market, destroy = market.destroy,
    deTable = SkillRoute.Data.deTable, noDisenchant = SkillRoute.Data.noDisenchant,
    profession = name, start = prof.skill, target = target, cap = prof.cap,
    disenchant = enchanter ~= nil, deCap = enchanter and R.disenchantCap(enchanter.skill) or nil,
    enchanterName = enchanter and (enchanter.how == "alt" and enchanter.name or enchanter.how == "hand" and "your enchanter") or nil,
    sellSpare = true, onHand = SkillRoute.Stock.onHand(reagents), reagents = reagents, enchanter = enchanter,
    choice = Run.choice(), castTime = Character.castTime,
    leftOut = leftOut, fees = fees, unlearned = unlearned, buyOnly = Run.choices[name] or {}, faction = UnitFactionGroup and UnitFactionGroup("player") or nil,
    allowed = function(r) return (R.BASE_SOURCES[r.source] == true or known[r.spell] == true) and not leftOut[r.spell] end,
  }
end

-- One log line for a finished plan: what was asked, what came out, how long it took, and how
-- many mats had no price at all (the gaps worth fixing in the data).
local function record(opts, plan, ms, slices)
  local crafts, priced, unpriced = 0, 0, {}
  for _, pt in ipairs(plan.points or {}) do crafts = crafts + (pt.crafts or 0) end
  for item in pairs(opts.reagents) do
    priced = priced + 1
    if not opts.market.ah(item) and not opts.market.vendor(item) then unpriced[#unpriced + 1] = item end
  end
  table.sort(unpriced)
  local gaps = #unpriced .. " of " .. priced .. " mats unpriced"
  if #unpriced > 0 then gaps = gaps .. " (" .. table.concat(unpriced, ",", 1, math.min(#unpriced, 12)) .. ")" end
  local owned = 0
  for _ in pairs(opts.onHand) do owned = owned + 1 end
  local learned, learnable = 0, 0
  for _, r in ipairs(opts.professions[opts.profession]) do
    if R.BASE_SOURCES[r.source] and r.learn <= opts.start then
      learnable = learnable + 1
      if SkillRoute.Character.knows(r.spell) then learned = learned + 1 end
    end
  end
  gaps = gaps .. (", game says %d of %d trainer recipes up to this skill are learned"):format(learned, learnable)
  if plan.prices then
    gaps = gaps .. (", %d of %d auction house prices from Auctionator today"):format(plan.prices.fresh, plan.prices.total)
    local t = plan.prices.tsmTime
    gaps = gaps .. (t and time and (", TradeSkillMaster data from %d min ago"):format(math.floor((time() - t) / 60))
      or ", TradeSkillMaster data time not seen")
  end
  local e = opts.enchanter
  local patterns = ("%d patterns for %s, trainer recipes only %s, %d resale recipes kept out"):format(#(plan.patterns or {}),
    R.money(plan.money.patterns or 0), plan.plainNet and R.money(plan.plainNet) or "has no route", #(plan.skipped or {}))
    .. (", trainer fees %s for %d recipes, %d more to learn with no fee seen"):format(R.money(plan.money.fees or 0),
      #(plan.fees or {}), plan.feeUnknown or 0)
  SkillRoute.Log.add("plan", ("%s %d to %d: %d steps, %d crafts, buy %s, net %s, %s, %d ms in %d slices, enchanter %s, %d owned mats from %s, %s, odds x%.2f, route %s, %d min crafting")
    :format(opts.profession, opts.start, opts.target, #(plan.rows or {}), crafts, R.money(plan.money.buy), R.money(plan.money.net),
      patterns, ms, slices, e and (e.how .. " " .. tostring(e.skill)) or "none", owned, SkillRoute.Stock.source(), gaps, opts.odds or 1,
      R.ROUTES[R.routeChoice(opts.choice)].label, R.round(plan.minutes or 0)))
end

-- The whole of a plan's inputs (every price it looked up, the mats held, the recipes allowed) and
-- its answer, so tests/replay.py can run the same plan again outside the game. Newest last.
local CASES = 5
local CASE_VERSION = 16 -- raise when the planning rules change: tests/replay.py only holds a case to the rules that made it
local function case(opts, plan, problem)
  local allowed, steps, leftOut, patterns = {}, nil, {}, nil
  for spell in pairs(opts.leftOut or {}) do leftOut[#leftOut + 1] = spell end
  for _, r in ipairs(opts.professions[opts.profession]) do
    if opts.allowed(r) then allowed[#allowed + 1] = r.spell end
  end
  if plan then
    steps = {}
    for _, s in ipairs(plan.total.steps) do
      steps[#steps + 1] = { s.recipe.spell, s.from, s.to, s.avg, s.bring, s["then"] }
    end
    patterns = {}
    for _, p in ipairs(plan.patterns or {}) do patterns[#patterns + 1] = { p.recipe.spell, p.price, p.how } end
  end
  local odds
  local parts = opts.oddsParts
  if type(parts) == "table" then
    odds = { k = parts.k, w = parts.w, b = parts.b, applied = parts.applied, rank = parts.rank, fit = parts.fit }
  end
  local unlearned = {}
  for spell in pairs(opts.unlearned or {}) do unlearned[#unlearned + 1] = spell end
  table.sort(unlearned)
  -- the cast times the game gave (milliseconds by spell), so the replay weighs time as the game did
  local casts = {}
  if opts.castTime then
    for _, r in ipairs(opts.professions[opts.profession]) do
      local ok, ms = pcall(opts.castTime, r.spell)
      if ok and type(ms) == "number" then casts[r.spell] = ms end
    end
    for _, r in ipairs(opts.professions.Enchanting or {}) do
      if r.spell == R.DISENCHANT_SPELL then
        local ok, ms = pcall(opts.castTime, r.spell)
        if ok and type(ms) == "number" then casts[r.spell] = ms end
      end
    end
  end
  SkillRouteDB = SkillRouteDB or {}
  local cases = SkillRouteDB.cases or {}
  SkillRouteDB.cases = cases
  cases[#cases + 1] = { t = time and time() or 0, profession = opts.profession, start = opts.start, target = opts.target,
    cap = opts.cap, disenchant = opts.disenchant, deCap = opts.deCap, onHand = opts.held, allowed = allowed,
    version = CASE_VERSION, leftOut = leftOut, fees = opts.fees,
    learnAt = SkillRoute.Trainer and next(SkillRoute.Trainer.learnAt()) and SkillRoute.Trainer.learnAt() or nil, unlearned = unlearned, faction = opts.faction, patterns = patterns,
    prices = opts.market.cache, steps = steps, odds = odds, money = plan and plan.money or nil, problem = problem and tostring(problem) or nil,
    -- the route choice (0.28.0); a case without one (every case before it) replays as Cheapest
    choice = R.routeChoice(opts.choice), casts = casts }
  while #cases > CASES do table.remove(cases, 1) end
end

-- What the amounts of a plan were counted from: the skill and every mat held.
local routes = 0

local function heldKey(skill, held, buyOnly)
  local items, bought = {}, {}
  for item, n in pairs(held or {}) do items[#items + 1] = item .. "=" .. n end
  for item in pairs(buyOnly or {}) do bought[#bought + 1] = tostring(item) end
  table.sort(items)
  table.sort(bought)
  return skill .. ":" .. table.concat(items, ",") .. "|buy:" .. table.concat(bought, ",")
end

-- Mats the player chose to buy rather than make, by profession, for the session (the docked
-- panel's Buy instead and Make instead). how "buy" adds one, anything else takes it off.
Run.choices = {}
function Run.choose(name, item, how)
  local set = Run.choices[name] or {}
  Run.choices[name] = set
  set[item] = how == "buy" or nil
end
function Run.chose(name, item)
  return Run.choices[name] ~= nil and Run.choices[name][item] == true
end

-- The kept route's amounts brought up to date: the same steps from the skill reached, with the mats
-- held now, so a shopping list stops asking for what was bought or used since it was planned.
-- No new search, so the steps do not change. Returns the new plan, or nil when nothing changed.
function Run.recount(plan)
  local opts = Run.inputs(plan.profession, plan.target)
  if not opts then return nil end
  local key = heldKey(opts.start, opts.onHand, opts.buyOnly)
  if plan.heldKey == key then return nil end
  opts.route = plan.points
  opts.held = {}
  for item, qty in pairs(opts.onHand) do opts.held[item] = qty end
  local fresh = SkillRoute.Plan.build(opts)
  if not fresh then return nil end
  -- what the search found once stays as found: patterns, trainer fees and the plain net
  fresh.patterns, fresh.plainNet, fresh.skipped = plan.patterns, plan.plainNet, plan.skipped
  fresh.patternCounts, fresh.fees, fresh.feeUnknown = plan.patternCounts, plan.fees, plan.feeUnknown
  fresh.money.patterns = plan.money and plan.money.patterns
  if plan.money and plan.money.fees then
    fresh.money.fees = plan.money.fees
    fresh.money.net = fresh.money.net + plan.money.fees
    if fresh.money.netIfAllSells then fresh.money.netIfAllSells = fresh.money.netIfAllSells + plan.money.fees end
  end
  fresh.start, fresh.plannedAt = opts.start, plan.plannedAt or plan.start
  fresh.inputs, fresh.heldKey, fresh.routeId = opts, key, plan.routeId
  fresh.prices = SkillRoute.Prices.sources(opts.market, fresh.total and fresh.total.buys)
  fresh.bagsAt = {}
  for _, b in ipairs(fresh.total and fresh.total.buys or {}) do
    if b.how == "vendor" then fresh.bagsAt[b.item] = GetItemCount and GetItemCount(b.item) or 0 end
  end
  Run.last[plan.profession] = fresh
  if SkillRoute.Vendor and SkillRoute.Vendor.save then pcall(SkillRoute.Vendor.save, plan.profession, fresh) end
  -- and, a frame later and in slices, a fresh search to see whether a better route is there now
  local scouted, problem = pcall(Run.scout, fresh)
  if not scouted then SkillRoute.Log.fail("better route", problem) end
  return fresh
end

-- A better route (#75). A kept route never changes by itself, but prices move and mats come in, so
-- each recount also searches afresh in the background. When that route's remaining cost beats the
-- kept one's by at least BETTER_SHARE of it and BETTER_MIN, the panels say so; Refresh switches.
local BETTER_SHARE, BETTER_MIN = 0.25, 5000 -- 25% and 50s
local scoutJob = 0
-- per profession: { routeId, target, saving } for the kept route it was found against
Run.better = {}

-- What is left to pay on a plan from here: its net, plus the patterns and trainer fees it still
-- needs. A kept route's patterns and fees were counted when it was planned; the ones since learned
-- are paid already. unlearned { [spell] = true } and knows(spell) say what is still to learn.
local function remaining(plan, unlearned, knows, kept)
  local m = plan.money or {}
  local net = m.net or 0
  if not kept then return net + (m.patterns or 0) end
  net = net - (m.fees or 0)
  for _, f in ipairs(plan.fees or {}) do
    if f.recipe and unlearned[f.recipe.spell] then net = net + (f.fee or 0) end
  end
  for _, p in ipairs(plan.patterns or {}) do
    if not (p.recipe and knows(p.recipe.spell)) then net = net + (p.price or 0) end
  end
  return net
end

-- How much better from here found is than kept, or nil when it is not better by both thresholds.
-- Both are weighed as the route choice weighs them (#81): the cost left, plus the time value of the
-- crafting left (plan.timeValue, 0 for Cheapest).
function Run.saving(kept, found, unlearned, knows)
  if not (kept and found) then return nil end
  unlearned = unlearned or {}
  knows = knows or function() return false end
  local was = remaining(kept, unlearned, knows, true) + (kept.timeValue or 0)
  local now = remaining(found, unlearned, knows, false) + (found.timeValue or 0)
  local saving = was - now
  if saving < BETTER_MIN or saving < BETTER_SHARE * was then return nil end
  return saving
end

-- The line the panels show under a kept route when a better one was found, or nil.
function Run.betterText(plan)
  local b = plan and plan.routeId and Run.better[plan.profession]
  if not (b and b.routeId == plan.routeId and b.target == plan.target) then return nil end
  local about = math.floor(b.saving / 100 + 0.5) * 100
  local choice = R.routeChoice(plan.choice)
  if choice ~= "cheapest" then
    return ("A better route is available: about %s better from here, counting your time (%s). Refresh to switch."):format(
      R.money(about), R.ROUTES[choice].label)
  end
  return ("A better route is available: about %s cheaper from here. Refresh to switch."):format(R.money(about))
end

-- Searches afresh for kept's profession and target with today's skill, mats and prices, a slice
-- per frame like Run.plan, and records the result in Run.better. Never touches Run.last: the kept
-- route stays as it is. A newer scout, a new route or Run.plan cancels an older one.
function Run.scout(kept)
  if not (kept and kept.routeId and kept.profession) then return end
  scoutJob = scoutJob + 1
  local mine, name = scoutJob, kept.profession
  local opts = Run.inputs(name, kept.target)
  if not opts or opts.start >= opts.target then return end
  opts.held = {}
  for item, qty in pairs(opts.onHand) do opts.held[item] = qty end
  local co = coroutine.create(function() return SkillRoute.Patterns.build(opts) end)
  local clock = debugprofilestop or function() return 0 end
  local function step()
    if mine ~= scoutJob then return end
    local now = Run.last[name]
    if not (now and now.routeId == kept.routeId) then return end
    local started = clock()
    SkillRoute.tick = function()
      if clock() - started > SLICE_MS then coroutine.yield() end
    end
    local ok, found = coroutine.resume(co)
    SkillRoute.tick = nil
    if not ok then return SkillRoute.Log.fail("better route", found) end
    if coroutine.status(co) ~= "dead" then
      if C_Timer and C_Timer.After then C_Timer.After(0, step) else step() end
      return
    end
    local Character = SkillRoute.Character
    local saving = Run.saving(now, found, opts.unlearned, Character and Character.knows)
    local before = Run.betterText(now) and Run.better[name] or nil
    Run.better[name] = saving and { routeId = now.routeId, target = now.target, saving = saving } or nil
    if (saving ~= nil) ~= (before ~= nil) or (saving and before and math.abs(saving - before.saving) >= 100) then
      SkillRoute.Log.add("better", ("%s %d to %d: %s"):format(name, opts.start, opts.target,
        saving and ("a fresh route is about %s cheaper from here, Refresh to switch"):format(R.money(math.floor(saving / 100 + 0.5) * 100)) or "no better route now"))
      for _, ui in ipairs({ SkillRoute.Dock, SkillRoute.Window }) do
        if ui and ui.shown and ui.redraw and ui.shown() then pcall(ui.redraw) end
      end
    end
  end
  -- a frame later: the recount that asked for it finishes and draws first
  if C_Timer and C_Timer.After then C_Timer.After(0, step) else step() end
end

-- The kept route across a /reload or logout (0.25.0, #80). Each new route is saved for this character
-- in SkillRouteDB.keptRoutes[character][profession]: its steps as found (one short list per point),
-- what the search found once (patterns, trainer fees, the plain net) and what it was made for. No
-- plan object, no functions: the rest is counted again from the skill, bags and prices of now.
-- A saved route is dropped when the planning rules (CASE_VERSION) or the profession's recipe data
-- changed, the profession is gone, its target is reached, or the saved data is damaged.
local function keptStore(create)
  if type(SkillRouteDB) ~= "table" then
    if not create then return nil end
    SkillRouteDB = {}
  end
  if type(SkillRouteDB.keptRoutes) ~= "table" then
    if not create then return nil end
    SkillRouteDB.keptRoutes = {}
  end
  local key = SkillRoute.Character.key()
  if type(SkillRouteDB.keptRoutes[key]) ~= "table" then
    if not create then return nil end
    SkillRouteDB.keptRoutes[key] = {}
  end
  return SkillRouteDB.keptRoutes[key]
end

-- A number for a profession's recipe data: a saved route made against other recipes is not used.
-- Learn levels are left out (a trainer can correct one, Game/Trainer.lua); they do not change a route.
local function dataSig(name)
  local h = 0
  local function add(x)
    local s = tostring(x)
    for i = 1, #s do h = (h * 31 + s:byte(i)) % 2147483647 end
    h = (h * 31 + 59) % 2147483647
  end
  for _, r in ipairs(SkillRoute.Data.professions[name] or {}) do
    add(r.spell) add(r.yellow) add(r.grey) add(r.source) add(r.tool) add(r.cooldown)
    for _, m in ipairs(r.reagents or {}) do add(m[1]) add(m[2]) end
    if r.creates then add(r.creates[1]) add(r.creates[2]) end
  end
  return h
end

-- Saves a new route for this character. false stands for nil inside a list.
function Run.save(plan)
  local points = {}
  for i, pt in ipairs(plan.points or {}) do
    points[i] = { pt.recipe.spell, pt.skill, pt.crafts, pt.var, pt.gain, pt.input or false, pt["then"] or false, pt.net or false }
  end
  local patterns, fees, skipped = {}, {}, {}
  for _, p in ipairs(plan.patterns or {}) do patterns[#patterns + 1] = { p.recipe.spell, p.price, p.how or false, p.item or false } end
  for _, f in ipairs(plan.fees or {}) do fees[#fees + 1] = { f.recipe.spell, f.fee } end
  for _, spell in ipairs(plan.skipped or {}) do skipped[#skipped + 1] = spell end
  local counts = plan.patternCounts
  keptStore(true)[plan.profession] = {
    version = CASE_VERSION, data = dataSig(plan.profession), target = plan.target, plannedAt = plan.plannedAt or plan.start,
    choice = R.routeChoice(plan.choice),
    points = points, patterns = patterns, fees = fees, feeUnknown = plan.feeUnknown, skipped = skipped,
    patternCounts = counts and { priced = counts.priced, unpriced = counts.unpriced } or nil, plainNet = plan.plainNet,
    money = { patterns = plan.money and plan.money.patterns, fees = plan.money and plan.money.fees },
  }
end

local function num(x) return type(x) == "number" and x == x end

-- The saved route as a plan shaped for Run.recount, or nil and why it no longer fits.
local function rebuild(name, s)
  if type(s) ~= "table" then return nil, "damaged" end
  if s.version ~= CASE_VERSION then return nil, "made by older planning rules" end
  if s.data ~= dataSig(name) then return nil, "the recipe data changed" end
  -- a route saved before 0.28.0 has no choice: it was made as Cheapest
  if R.routeChoice(s.choice) ~= Run.choice() then return nil, "made for another route choice" end
  local prof = SkillRoute.Character.profession(name)
  if not prof then return nil, "the profession is not learned" end
  if not num(s.target) then return nil, "damaged" end
  if prof.skill >= s.target then return nil, "its target is reached" end
  local bySpell = {}
  for _, r in ipairs(SkillRoute.Data.professions[name] or {}) do bySpell[r.spell] = r end
  local function recipe(spell)
    if not num(spell) then return nil end
    if spell < 0 then
      local info = SkillRoute.Data.items[-spell]
      return info and R.boughtTool(-spell, info[1]) or nil
    end
    return bySpell[spell]
  end
  if type(s.points) ~= "table" or #s.points == 0 then return nil, "damaged" end
  local points = {}
  for i, p in ipairs(s.points) do
    if type(p) ~= "table" then return nil, "damaged" end
    local r = recipe(p[1])
    if not r then return nil, "a step's recipe is gone" end
    local input, what = p[6] or nil, p[7] or nil
    if not (num(p[2]) and num(p[3]) and num(p[4]) and num(p[5])) or (input ~= nil and not num(input))
      or (what ~= nil and type(what) ~= "string") then
      return nil, "damaged"
    end
    points[i] = { recipe = r, skill = p[2], crafts = p[3], var = p[4], gain = p[5], input = input, ["then"] = what,
      net = num(p[8]) and p[8] or nil }
  end
  local function list(t) return type(t) == "table" and t or {} end
  local patterns, fees, skipped = {}, {}, {}
  for _, p in ipairs(list(s.patterns)) do
    local r = type(p) == "table" and recipe(p[1])
    if not (r and num(p[2])) then return nil, "damaged" end
    patterns[#patterns + 1] = { recipe = r, price = p[2], how = type(p[3]) == "string" and p[3] or nil, item = num(p[4]) and p[4] or nil }
  end
  for _, f in ipairs(list(s.fees)) do
    local r = type(f) == "table" and recipe(f[1])
    if not (r and num(f[2])) then return nil, "damaged" end
    fees[#fees + 1] = { recipe = r, fee = f[2] }
  end
  for _, spell in ipairs(list(s.skipped)) do
    if not num(spell) then return nil, "damaged" end
    skipped[#skipped + 1] = spell
  end
  local counts, money = s.patternCounts, list(s.money)
  routes = routes + 1
  return { profession = name, target = s.target, points = points, patterns = patterns, fees = fees, skipped = skipped,
    feeUnknown = num(s.feeUnknown) and s.feeUnknown or 0, plainNet = num(s.plainNet) and s.plainNet or nil,
    patternCounts = type(counts) == "table" and num(counts.priced) and num(counts.unpriced) and { priced = counts.priced, unpriced = counts.unpriced } or nil,
    money = { patterns = num(money.patterns) and money.patterns or nil, fees = num(money.fees) and money.fees or nil },
    plannedAt = num(s.plannedAt) and s.plannedAt or nil, start = num(s.plannedAt) and s.plannedAt or nil, routeId = routes }
end

-- This session's route for the profession, else the one saved for this character, counted again
-- from the skill, bags and prices of now (Run.recount, as a skill-up does). nil when there is none,
-- prices are not ready yet (it waits), or the saved one no longer fits (it is dropped). Never errors.
function Run.restore(name)
  if Run.last[name] then return Run.last[name] end
  local okStore, mine = pcall(keptStore)
  local s = okStore and mine and mine[name]
  if s == nil or s == false then return nil end
  if not (SkillRoute.Prices and SkillRoute.Prices.ready()) then return nil end
  local ok, plan, why = pcall(rebuild, name, s)
  local fresh
  if ok and plan then
    Run.better[name] = nil
    local counted, got = pcall(Run.recount, plan)
    if counted and got then fresh = got else why = counted and "it could not be counted again" or got end
  elseif not ok then
    why = plan
  end
  if not fresh then
    mine[name] = nil
    SkillRoute.Log.add("kept", ("%s: the saved route is dropped (%s), a new one is made"):format(name, tostring(why)))
    return nil
  end
  SkillRoute.Log.add("kept", ("%s %d to %d: the route saved at %s is used again"):format(name, fresh.start or 0, fresh.target or 0,
    tostring(fresh.plannedAt)))
  return fresh
end

-- The route is kept once made (0.18.0): this session's plan for the profession and target, or nil.
-- Skill-ups and reopening the window reuse it; only Refresh, a new target, leaving a recipe out or
-- putting one back plan again, so the steps never change under mats already bought. Its amounts
-- follow the mats held and the skill reached (Run.recount). Since 0.25.0 a /reload or login brings
-- back the route saved for this character (Run.restore).
function Run.kept(name, target)
  if not Run.last[name] then
    local ok, got = pcall(Run.restore, name)
    if ok and got and got.target == target then return got end
  end
  local plan = Run.last[name]
  if not (plan and plan.profession == name and plan.target == target) then return nil end
  -- a route made for another route choice is not kept: the choice changed, so a new one is made
  if R.routeChoice(plan.choice) ~= Run.choice() then return nil end
  local ok, fresh = pcall(Run.recount, plan)
  if not ok then
    SkillRoute.Log.fail("recount", fresh)
    return plan
  end
  return fresh or plan
end

-- Plans, then calls done(plan) or done(nil, why). A newer call cancels an older one still running.
function Run.plan(name, target, done)
  job = job + 1
  scoutJob = scoutJob + 1 -- a new route is coming: a better-route search against the old one is moot
  local mine = job
  local opts, why = Run.inputs(name, target)
  if not opts then
    SkillRoute.Log.add("blocked", why)
    return done(nil, why)
  end
  opts.held = {}
  for item, qty in pairs(opts.onHand) do opts.held[item] = qty end
  local co = coroutine.create(function() return SkillRoute.Patterns.build(opts) end)
  local clock = debugprofilestop or function() return 0 end
  local began, slices = clock(), 0
  local function step()
    if mine ~= job then return end
    slices = slices + 1
    local started = clock()
    SkillRoute.tick = function()
      if clock() - started > SLICE_MS then coroutine.yield() end
    end
    local ok, plan, err = coroutine.resume(co)
    SkillRoute.tick = nil
    if not ok then
      SkillRoute.Log.add("error", ("%s %d to %d: %s"):format(opts.profession, opts.start, opts.target, tostring(plan)))
      pcall(case, opts, nil, plan)
      return done(nil, "Skill Route hit an error: " .. tostring(plan) .. " (/skillroute log has the details to send)")
    end
    if coroutine.status(co) == "dead" then
      if plan then
        plan.inputs = opts
        plan.plannedAt, plan.heldKey = opts.start, heldKey(opts.start, opts.onHand, opts.buyOnly)
        plan.prices = SkillRoute.Prices.sources(opts.market, plan.total and plan.total.buys)
        routes = routes + 1
        plan.routeId = routes -- a recount keeps it; only a new search gives a new one
        -- what this character carried of each vendor item when planned: anything more later was bought since
        plan.bagsAt = {}
        for _, b in ipairs(plan.total and plan.total.buys or {}) do
          if b.how == "vendor" then plan.bagsAt[b.item] = GetItemCount and GetItemCount(b.item) or 0 end
        end
        Run.last[opts.profession] = plan
        Run.better[opts.profession] = nil
        -- kept across a /reload or logout, for this character
        local kept, keepProblem = pcall(Run.save, plan)
        if not kept then SkillRoute.Log.fail("kept route", keepProblem) end
        -- its vendor list, saved for this character: the next session's first vendor shows it at once
        if SkillRoute.Vendor and SkillRoute.Vendor.save then
          local saved, saveProblem = pcall(SkillRoute.Vendor.save, opts.profession, plan)
          if not saved then SkillRoute.Log.fail("vendor list", saveProblem) end
        end
        -- what the route really costs, against its first plan (Game/Spend.lua): never blocks the plan
        if SkillRoute.Spend then
          local tracked, trackProblem = pcall(SkillRoute.Spend.plan, opts, plan)
          if not tracked then SkillRoute.Log.fail("spend", trackProblem) end
        end
        local logged, problem = pcall(record, opts, plan, clock() - began, slices)
        if not logged then SkillRoute.Log.fail("log", problem) end
        logged, problem = pcall(case, opts, plan)
        if not logged then SkillRoute.Log.fail("case", problem) end
      else
        pcall(case, opts, nil, err)
        SkillRoute.Log.add("no plan", ("%s %d to %d: %s"):format(opts.profession, opts.start, opts.target, tostring(err)))
      end
      return done(plan, err)
    end
    if C_Timer and C_Timer.After then C_Timer.After(0, step) else step() end
  end
  step()
end

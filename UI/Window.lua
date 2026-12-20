-- Window.lua: the Skill Route window. Turns a plan into lines (View, no game calls) and draws
-- them in a window dressed in the game's own frame art (the rest).
SkillRoute = SkillRoute or {}
local R = SkillRoute.Rules
local View = {}
SkillRoute.View = View

local PREFIX = "|cff66ccffSkill Route:|r "
local GOLD, GREY, GREEN, RED, WHITE = "|cffffd100", "|cff999999", "|cff40ff40", "|cffff6060", "|cffffffff"
-- The game's recipe difficulty colours, as its profession window shows them.
local DIFFICULTY = {
  orange = { 1, 0.50, 0.25 }, yellow = { 1, 1, 0 }, green = { 0.25, 0.75, 0.25 }, grey = { 0.50, 0.50, 0.50 },
}
-- The rank trained at each cap: from which skill, at which level, and the cap it gives.
local RANKS = {
  [75] = { name = "Journeyman", from = 50, level = 10, cap = 150 },
  [150] = { name = "Expert", from = 125, level = 20, cap = 225 },
  [225] = { name = "Artisan", from = 200, level = 35, cap = 300 },
}
local HELP = {
  "How Skill Route plans",
  "Each step is the recipe with the lowest expected cost per skill point: materials, less what the craft gives back, divided by the chance of a point.",
  "Crafts are vendored, or disenchanted when your enchanter can take them and it pays. Crafted gear is never counted as an auction sale.",
  "Only 75% of disenchant value counts when choosing recipes. Disenchant value is TradeSkillMaster's figure.",
  "Spare in-between mats are sold at a cautious price (the lowest of today's, the multi-day and the region price) less the 5% cut. Only your share of a day's trade against the auctions already up is counted as sold, at most a quarter of it; the rest is disenchanted or vendored. What you post and does not sell loses its deposit; a sale gets it back.",
  "Your own mats are used first and charged at what selling them would bring.",
  "\"Bring\" covers about 9 runs in 10 on steps that can miss a point.",
  "Trainer fees count for recipes you have not learned, at the price a trainer last showed you. Not counted: training a new rank, postage and your time.",
  "Patterns are counted at their price: a vendor's list price where a vendor sells one, else the auction price. A pattern is used only when the plan is cheaper with it, price included. Patterns that bind when picked up and are not sold by a vendor are never suggested.",
  "Click a step to see it on the right. Right-click a step to leave its recipe out.",
}

local function hex(rgb)
  return ("|cff%02x%02x%02x"):format(rgb[1] * 255, rgb[2] * 255, rgb[3] * 255)
end

-- The spend run of a plan's profession as its two money texts (spent, sold), when it has something
-- spent or sold (Game/Spend.lua). nil otherwise, and nil on any error: tracking never breaks the window.
function View.spend(plan)
  local Spend = SkillRoute.Spend
  if not (Spend and plan and plan.profession) then return nil end
  local ok, spent, sold = pcall(function()
    local run = Spend.run(plan.profession)
    if Spend.shows(run) then return Spend.spentText(run), Spend.soldText(run) end
  end)
  if ok and spent then return spent, sold end
end

-- "54 min", "3 h 10 min", "2 days": how long ago, for the price line.
function View.ago(seconds)
  local m = math.floor(math.max(0, seconds) / 60)
  if m < 1 then return "under a minute" end
  if m < 60 then return m .. " min" end
  if m < 48 * 60 then
    local h, rest = math.floor(m / 60), m % 60
    return rest > 0 and ("%d h %d min"):format(h, rest) or (h .. " h")
  end
  return math.floor(m / 1440) .. " days"
end

-- The line at the top of the route and the shopping list: where the auction house prices came
-- from and how old they are, with what to do when they are not today's scan (2026-12-15).
-- now: the time, for the age of TradeSkillMaster's data (the caller passes time()).
local TSM_OLD = 2 * 3600 -- older than this, the line is gold
function View.priceLine(plan, now)
  local p = plan and plan.prices
  if not p then return nil end
  local tsm = "TradeSkillMaster's data"
  local old = true
  if p.tsmTime and now then
    local age = now - p.tsmTime
    tsm = tsm .. ", updated " .. View.ago(age) .. " ago"
    old = age > TSM_OLD
  else
    tsm = tsm .. " (its age is not known here)"
  end
  local text
  if p.total == 0 then
    text = GREY .. "Prices: nothing to buy at the auction house.|r"
  elseif p.stale == 0 then
    text = GREY .. ("Prices: all %d auction house mats from your Auctionator scan today.|r"):format(p.total)
  else
    local scan = p.auctionator and "Scan at the auction house for live prices, then Refresh."
      or "Auctionator gives live prices: scan at the auction house, then Refresh."
    local head = p.fresh > 0 and ("Prices: %d of %d auction house mats from %s."):format(p.stale, p.total, tsm)
      or ("Prices: from %s."):format(tsm)
    text = (old and GOLD or WHITE) .. head .. "|r " .. GREY
      .. (p.fresh > 0 and ("%d from your Auctionator scan today. "):format(p.fresh) or "") .. scan .. "|r"
  end
  return { kind = "text", small = true, left = text, priceLine = true }
end

-- A plan as display lines: { kind, left, right, panel, spell, tip, item, ... }. The chat
-- fallback prints them; the window takes the extra fields (row, recipe, pattern, buy, own).
function View.lines(plan, state)
  local lines, panel = {}, "route"
  local function add(kind, left, right, extra)
    local line = extra or {}
    line.kind, line.left, line.right, line.panel = kind, left, right or "", panel
    lines[#lines + 1] = line
    return line
  end
  local planner = plan.planner
  add("head", GOLD .. "Route|r", "")
  if #plan.rows == 0 then
    add("text", plan.start >= plan.target and "Nothing to do: you are at this target. Pick a higher one above." or "No route found.")
  end
  local noted, needs = {}, {}
  for _, p in ipairs(plan.patterns or {}) do needs[p.recipe.spell] = p end
  for index, row in ipairs(plan.rows) do
    for _, cap in ipairs(SkillRoute.Character.RANK_CAPS) do
      local rank = RANKS[cap]
      if rank and not noted[cap] and (state.cap or 300) <= cap and row.to > cap then
        noted[cap] = true
        add("text", RED .. ("Train %s (from skill %d, needs level %d) to go past %d"):format(rank.name, rank.from, rank.level, cap) .. "|r",
          "", { rank = cap })
      end
    end
    local times = row.exact and ("x%d"):format(row.avg) or ("about %d, bring %d"):format(row.avg, row.bring)
    local left = ("%d to %d  %s  %s%s|r"):format(row.from, row.to, row.name, GREY, times)
    -- where to learn it only matters until it is learned
    local far = row.far and not (state.knows and state.knows(row.spell)) and row.far or nil
    if far then left = left .. "  " .. RED .. far .. "|r" end
    if needs[row.spell] then left = left .. "  " .. GOLD .. "needs pattern|r" end
    local tip = { row.name }
    local extra = { tip = tip, item = row.icon, row = row, index = index, recipe = plan.steps[index] and plan.steps[index].recipe,
      far = far, needsPattern = needs[row.spell] ~= nil }
    if row.bought then
      -- a tool no recipe makes: bought once, not a recipe that can be left out
      tip[#tip + 1] = "A tool the next recipes need. No recipe here makes it, so it is bought once."
      tip[#tip + 1] = "Cost: " .. R.money(row.cost or 0)
      add("step", left, row.what, extra)
    else
      if row.source ~= "auto" then
        tip[#tip + 1] = ("Learn at %d%s"):format(row.learn, far and (", only from the " .. far) or (", " .. row.source))
      end
      for _, mat in ipairs(row.mats) do tip[#tip + 1] = ("%d %s"):format(mat.count, mat.name) end
      tip[#tip + 1] = row.cost and ("Mats for this step: " .. R.money(row.cost)) or "Mats counted in later steps"
      tip[#tip + 1] = "Right-click to leave this recipe out"
      extra.spell = row.spell
      add("step", left, row.what, extra)
    end
  end
  for _, spell in ipairs(plan.skipped or {}) do
    local name = state.recipeName and state.recipeName(spell) or tostring(spell)
    add("text", ("%sNot used: %s (cheaper without it)|r"):format(GREY, name), "", { tip = { "Not used: " .. name,
      "It looked cheap a point at a time, but the whole plan is cheaper without reselling its crafts." } })
  end
  -- how the planner's skill-up odds compare with the player's own crafts, and what planning used
  -- (Tally.planOdds: Working Overtime times the fitted multiplier once its range excludes 1)
  local okOdds, o, okPlan, po = false, nil, false, nil
  if SkillRoute.Tally then
    okOdds, o = pcall(SkillRoute.Tally.odds)
    okPlan, po = pcall(SkillRoute.Tally.planOdds)
  end
  if okOdds and okPlan and type(o) == "table" and type(po) == "table" then
    if o.n > 0 then
      local verdict, gained, expected = "", 0, 0
      local third = "The planner's odds hold."
      for _, r in ipairs(o.ranks) do gained, expected = gained + r.gains, expected + r.expected end
      if po.applied then
        verdict = (": planned with points about %d%% %s often"):format(R.round(math.abs(1 - po.b) * 100), po.b < 1 and "less" or "more")
        third = "The planner plans with these odds."
      elseif type(po.rank) == "number" and o.differs and o.base and o.base.n == 0 then
        -- only rank-less cells, which may hide the talent read now: shown, never planned with
        verdict = (": points come about %d%% %s often than planned"):format(R.round(math.abs(1 - o.m) * 100), o.m < 1 and "less" or "more")
        third = "The planner still plans with its own odds."
      end
      add("text", GREY .. "Odds checked against " .. o.n .. " of your crafts" .. verdict .. "|r", "", { odds = true, tip = {
        "Skill-up odds",
        ("Compared with %d of your crafts between yellow and grey: %d points gained against %.1f expected."):format(o.n, gained, expected),
        third } })
    end
    if type(po.rank) == "number" and po.rank > 0 then
      add("text", GREY .. ("Working Overtime rank %d: points %d%% more often"):format(po.rank, R.round((po.w - 1) * 100)) .. "|r", "", { odds = true,
        tip = { "Working Overtime", "Counted as 4% more often per rank, from the game's data.", "Your own crafts check it: see /skillroute log." } })
    end
  end
  panel = "patterns"
  if plan.patterns and #plan.patterns > 0 then
    add("gap", "")
    add("head", GOLD .. "Patterns to get first|r", R.money(plan.money.patterns or 0))
    for _, p in ipairs(plan.patterns) do
      local info = planner.items and planner.items[p.item]
      local name = info and info[1] or ("Pattern: " .. p.recipe.name)
      local where = p.how == "vendor" and "Vendor" or "Auction house"
      local tip = { name, ("Teaches %s, learned at %d"):format(p.recipe.name, p.recipe.learn) }
      if p.how == "vendor" then
        tip[#tip + 1] = "Sold by a vendor at this list price. Which vendor, its stock and any reputation needed are not in Skill Route's data."
      else
        tip[#tip + 1] = "Lowest recent auction price. It is in the search to copy."
      end
      tip[#tip + 1] = "Cannot get it? Right-click its step in the route to leave it out."
      add("pattern", ("%s  %s%s, learn at %d|r"):format(name, GREY, where, p.recipe.learn), R.money(p.price),
        { tip = tip, item = p.item, pattern = p, name = name, where = where })
    end
  end
  local counts = plan.patternCounts
  if counts and counts.priced + counts.unpriced > 0 and #plan.rows > 0 then
    if #(plan.patterns or {}) == 0 then
      add("gap", "")
      add("head", GOLD .. "Patterns|r", "")
      add("text", GREY .. "No pattern makes this cheaper once its price is counted.|r")
    end
    add("text", ("%s%d patterns priced, %d with no price (not used)|r"):format(GREY, counts.priced, counts.unpriced), "", { tip = {
      "Patterns in range",
      "A pattern has a price when a vendor sells it, or when it can be traded and one is on the auction house.",
      "The rest bind when picked up and come from drops or quests, or have none listed right now. Skill Route never plans around those.",
    } })
  end
  panel = "shop"
  add("gap", "")
  add("head", GOLD .. "Shopping list (with spare)|r", R.money(plan.money.buy))
  if #plan.total.buys == 0 then add("text", "Nothing to buy.") end
  for _, l in ipairs(plan.total.buys) do
    local where = l.how == "vendor" and "Vendor" or "Auction house"
    local vendor = l.how == "ah" and planner.market.vendor(l.item)
    if vendor then where = where .. ", or a vendor at " .. R.money(vendor) end -- the price cannot climb past that
    add("buy", ("%d %s  %s%s at %s|r"):format(l.qty, planner:name(l.item), GREY, where, R.money(l.unit)), R.money(l.total),
      { item = l.item, buy = l, vendor = vendor })
    if l.spare and l.spare >= 1 then
      add("text", GREY .. ("about %d left over if the route goes as expected"):format(l.spare) .. "|r", "",
        { spare = l.spare, item = l.item })
    end
    local warn = SkillRoute.Ledger.buyWarning(planner, l)
    if warn then
      local text = warn == "thin" and ("only " .. l.listings .. " listed") or "big buy: get it in batches"
      if warn == "short" then
        text = ("only %d listed"):format(l.short)
        local rest = R.ceil(l.restQty or 0)
        if l.rest == "craft" then text = text .. (", make the other %d"):format(rest)
        elseif l.rest == "vendor" then text = text .. (", buy the other %d from a vendor"):format(rest)
        elseif l.rest == "convert" then text = text .. (", convert the other %d"):format(rest) end
      end
      add("text", RED .. text .. "|r", "", { warn = warn, item = l.item })
    end
  end
  for _, item in ipairs(plan.total.missing) do
    add("text", RED .. "No price found for " .. planner:name(item) .. "|r", "", { missing = item })
  end
  if #plan.total.own > 0 then
    add("gap", "")
    add("head", GOLD .. "Already owned (used first)|r", "")
    for _, l in ipairs(plan.total.own) do
      local who = state.holders and state.holders(l.item) or ""
      add("own", ("%d %s  %s%s|r"):format(R.ceil(l.qty), planner:name(l.item), GREY, who), R.money(l.total), { item = l.item, own = l, who = who })
    end
  end
  panel = "money"
  add("gap", "")
  add("head", GOLD .. "Money|r", "")
  local m = plan.money
  add("money", "To buy everything, with spare", R.money(m.buy))
  add("money", "Average spend", R.money(m.average))
  add("money", "Back: crafts and leftovers to vendor", GREEN .. R.money(m.vendorBack) .. "|r")
  add("money", "Back: disenchanting and spare mats, expected to sell", GREEN .. R.money(m.otherBack) .. "|r")
  if (m.deposits or 0) > 0 then add("money", "Deposits on unsold listings", R.money(m.deposits)) end
  if m.own > 0 then add("money", "Your own mats used, at what they would sell for", R.money(m.own)) end
  if (m.patterns or 0) > 0 then add("money", "Patterns", R.money(m.patterns)) end
  if (m.fees or 0) > 0 then add("money", "Trainer fees", R.money(m.fees)) end
  local unseen = plan.feeUnknown or 0
  if unseen > 0 then
    add("money", GREY .. ("Trainer fees not seen yet for %d %s|r"):format(unseen, unseen == 1 and "recipe" or "recipes"), "")
  end
  add("money", "Average net cost", GOLD .. R.money(m.net + (m.patterns or 0)) .. "|r")
  if m.netIfAllSells and R.round(m.netIfAllSells) ~= R.round(m.net) then
    add("money", GREY .. "Net cost if it all sells|r", GREY .. R.money(m.netIfAllSells + (m.patterns or 0)) .. "|r")
  end
  local routeText = View.routeText(plan)
  if routeText then add("money", "Route", routeText) end
  local spent, sold = View.spend(plan)
  if spent then
    add("money", "Spent so far on this route", spent)
    add("money", "Sold so far", sold)
  end
  if plan.patterns and #plan.patterns > 0 then
    add("money", GREY .. "With trainer recipes only|r", GREY .. (plan.plainNet and R.money(plan.plainNet) or "no route") .. "|r")
  end
  local out = {}
  for spell in pairs(state.leftOut or {}) do out[#out + 1] = spell end
  if #out > 0 then
    table.sort(out)
    panel = "out"
    add("gap", "")
    add("head", GOLD .. "Left out (click to put back)|r", "")
    for _, spell in ipairs(out) do
      add("out", state.recipeName and state.recipeName(spell) or tostring(spell), GREY .. "put back|r", { spell = spell })
    end
  end
  return lines
end

-- The Route group's heading (0.28.2): its steps and crafts, short enough for the docked panel. The
-- route choice has its own line inside the group (View.choiceLine).
function View.routeHead(plan, crafts)
  local n = plan and plan.rows and #plan.rows or 0
  return ("%d step%s, %d crafts"):format(n, n == 1 and "" or "s", R.round(crafts or 0))
end

-- What each route choice means, for the choice line (one line in the docked list: keep them short)
local CHOICE_NOTE = {
  cheapest = "lowest gold",
  balanced = "your time at 10s a minute",
  fastest = "your time at 1g a minute, buys in-between mats",
}

-- The first line inside the Route group (#81, 0.28.2): which route choice made the plan, what it
-- means and the crafting time it plans for. Gold label, white value. where = "dock" for the docked
-- panel, whose Settings is in the ... menu.
function View.choiceLine(plan, where)
  local choice = R.routeChoice(plan and plan.choice)
  local text = ("%sRoute choice:|r %s%s  (%s)"):format(GOLD, WHITE, R.ROUTES[choice].label, CHOICE_NOTE[choice])
  if plan and plan.minutes then text = text .. ("  about %d min"):format(math.max(1, R.round(plan.minutes))) end
  return { kind = "text", left = text .. "|r", small = true,
    tip = { "Route choice", where == "dock" and "Change it in Settings (... menu)." or "Change it in Settings." } }
end

-- The route choice (#81) for the money summary, with the crafting time it plans for, or nil for a
-- Cheapest route (the default: nothing new to say).
function View.routeText(plan)
  local choice = R.routeChoice(plan and plan.choice)
  if choice == "cheapest" then return nil end
  return ("%s, about %d min crafting"):format(R.ROUTES[choice].label, R.round(plan.minutes or 0))
end

-- A recipe's colour at a skill, as the game shows it: orange, yellow, green or grey. nil when it
-- has no colours (a bought tool).
-- Per craft, like the profession window's own columns: what the mats cost, the profit (what the
-- plan counts the craft as worth, less the mats), that as a share of the mats, and the chance of a
-- point at the skill you are at (or the step's start, before you reach it).
View.CRAFT_COLS = { { "Each", 48 }, { "Profit", 54 }, { "%", 36 }, { "Chance", 42 } }
function View.craftCells(row, recipe, skill, planner)
  local w = View.CRAFT_COLS
  if row.bought or not row.unit then
    return { { "", w[1][2] }, { "", w[2][2] }, { "", w[3][2] }, { "", w[4][2] } }
  end
  local each = row.unit
  local profit = (row.value or 0) - each
  local col = profit >= 0 and GREEN or RED
  local pct = each > 0 and (R.round(100 * profit / each) .. "%") or ""
  local at = math.min(math.max(skill or row.from, row.from), math.max(row.from, row.to - 1))
  local chance = recipe and planner and planner.chance and planner:chance(recipe, at)
  return { { R.money(each), w[1][2] }, { col .. R.money(profit) .. "|r", w[2][2] }, { col .. pct .. "|r", w[3][2] },
    { chance and (R.round(100 * chance) .. "%") or "", w[4][2] } }
end
-- The same per craft, as lines for the step beside the route: mats cost, worth and profit (the
-- chance is in the route's column).
function View.craftMoney(row, recipe, skill, planner)
  if row.bought or not row.unit then return "" end
  local each, worth = row.unit, row.value or 0
  local profit = worth - each
  local col = profit >= 0 and GREEN or RED
  local pct = each > 0 and (" (" .. R.round(100 * profit / each) .. "% ROI)") or ""
  -- as the profession window's Buy for, Sell for and Profit, but at what the plan does with the craft
  local sellLabel, note = "Sell for:", ({ sell = "auction house, after the 5% cut", vendor = "to a vendor",
    disenchant = "disenchanted" })[row.valueHow]
  -- a product a later step uses still shows what it would fetch, with a note that it is kept
  if row.usedLater then note = (note and (note .. "; ") or "") .. "a later step uses it" end
  local out = {
    GOLD .. "Buy for:|r " .. R.money(each) .. GREY .. "  (the mats)|r",
    GOLD .. sellLabel .. "|r " .. R.money(worth) .. (note and (GREY .. "  (" .. note .. ")|r") or ""),
    GOLD .. "Profit:|r " .. col .. (profit > 0 and "+" or "") .. R.money(profit) .. pct .. "|r",
  }
  return table.concat(out, "\n")
end

function View.craftHeads(lead)
  local cells = { lead }
  for _, c in ipairs(View.CRAFT_COLS) do cells[#cells + 1] = { GREY .. c[1] .. "|r", c[2] } end
  return cells
end

function View.difficulty(recipe, skill)
  if not (recipe and recipe.yellow and recipe.grey and recipe.grey > 0) then return nil end
  local mid = math.floor((recipe.yellow + recipe.grey) / 2)
  if skill < recipe.yellow then return "orange" end
  if skill < mid then return "yellow" end
  if skill < recipe.grey then return "green" end
  return "grey"
end

-- A step the skill is already past. A bought tool (no skill gained) is done once the skill moves on.
function View.done(row, skill)
  if row.to > row.from then return row.to <= skill end
  return skill > row.to
end

-- The step the window shows first: the first one not done, else the last.
function View.firstOpen(rows, skill)
  for i, row in ipairs(rows) do
    if not View.done(row, skill) then return i end
  end
  return #rows > 0 and #rows or nil
end

-- The one most important next thing, or nil: train the next rank when the route passes the
-- current cap, else the patterns to get first.
function View.banner(plan, state)
  local cap, rank = state.cap, RANKS[state.cap or 0]
  if rank and plan.target > cap then
    for _, row in ipairs(plan.rows) do
      if row.to > cap then
        return { kind = "train", icon = "Interface\\Icons\\INV_Misc_Book_09",
          text = ("%sTrain %s %s|r before %d, or skill stops there. From skill %d, needs level %d."):format(GOLD, rank.name,
            state.profession or "", cap, rank.from, rank.level) }
      end
    end
  end
  local patterns = plan.patterns or {}
  if #patterns > 0 then
    local names = {}
    for _, p in ipairs(patterns) do
      local info = plan.planner.items and plan.planner.items[p.item]
      names[#names + 1] = ("%s (%s %s)"):format(info and info[1] or p.recipe.name, p.how == "vendor" and "vendor" or "auction", R.money(p.price))
    end
    return { kind = "patterns", icon = "Interface\\Icons\\INV_Scroll_03",
      text = ("%sGet %d pattern%s first:|r %s"):format(GOLD, #patterns, #patterns == 1 and "" or "s", table.concat(names, ", ")) }
  end
  return nil
end

-- What one step's mats look like against what is held: { item, name, count, need, have, buy, made }.
-- Held mats go to the earliest steps first; a mat an earlier step makes is not bought.
function View.mats(plan, index, held)
  local avail, made = {}, {}
  for k, v in pairs(held or {}) do avail[k] = v end
  for i, row in ipairs(plan.rows) do
    local mats = {}
    for _, mat in ipairs(row.mats) do
      local need = row.bring * mat.count
      local have = math.min(avail[mat.item] or 0, need)
      avail[mat.item] = (avail[mat.item] or 0) - have
      local short = need - have
      mats[#mats + 1] = { item = mat.item, name = mat.name, count = mat.count, need = need, have = have,
        made = made[mat.item] == true and short > 0, buy = made[mat.item] and 0 or R.ceil(short) }
    end
    if i == index then return mats end
    local step = plan.steps[i]
    local creates = step and not step.input and step.recipe.creates
    if creates then made[creates[1]] = true end
  end
  return {}
end

-- Expected crafts to go from one skill to another on a recipe: one over the chance of a point at
-- each skill on the way, at the plan's odds (R.planChance; nil is the plain chance). Stops counting
-- where the recipe turns grey.
function View.craftsLeft(recipe, from, stop, odds)
  if not recipe then return 0 end
  local n = 0
  for s = from, stop - 1 do
    local p = R.planChance(recipe, s, odds)
    if p <= 0 then break end
    n = n + 1 / p
  end
  return R.ceil(n)
end

-- The one thing to do now for the step the player is on, for the docked panel's action line and
-- Craft buttons. c = { row, recipe, skill, cap, profession, learned, open, bags = fn(item), inForm, odds }.
-- In order: done, a tool to get, the rank cap, not learned, the wrong profession window, short on
-- mats, ready. Never crafts past the rank cap, where no point can come.
-- Returns { kind, text, craft, count, all, can, spell }.
function View.action(c)
  local row = c.row
  if not row then return { kind = "none", text = "" } end
  if View.done(row, c.skill) then
    return { kind = "done", text = GREEN .. "Route done.|r Pick a higher target." }
  end
  if row.bought then
    return { kind = "tool", text = ("Get the tool first: %s. It is on the Shopping tab."):format(row.name) }
  end
  local rank, stop = RANKS[c.cap or 0], row.to
  if rank and c.cap < stop then stop = c.cap end
  if rank and c.skill >= c.cap and row.to > c.cap then
    return { kind = "train", text = ("%sAt %d, the cap.|r Train %s %s next (from skill %d, level %d)."):format(GOLD, c.cap, rank.name,
      c.profession or "", rank.from, rank.level) }
  end
  if not c.learned then
    return { kind = "learn", text = ("Not learned yet. Learn it at %d (%s)."):format(row.learn or 0, row.far or row.source or "trainer") }
  end
  if c.open ~= c.profession then
    return { kind = "wrong", text = ("Open %s to craft. The open window is %s."):format(c.profession or "", c.open or "another profession") }
  end
  local left = View.craftsLeft(c.recipe, math.max(c.skill, row.from), stop, c.odds)
  local can, short = math.huge, nil
  for _, mat in ipairs(row.mats or {}) do
    local have = c.bags(mat.item) or 0
    can = math.min(can, math.floor(have / mat.count))
    local missing = left * mat.count - have
    if missing > 0 then
      short = short or {}
      -- held outside the bags (an auction house buy still in the mail): say where
      local where = c.elsewhere and c.elsewhere(mat.item)
      short[#short + 1] = ("%d %s%s"):format(R.ceil(missing), mat.name, where and (" (" .. where .. ")") or "")
    end
  end
  if can == math.huge then can = left end
  -- a short mat this profession can make (Rough Blasting Powder for Rough Dynamite): making it is a
  -- choice, never a must. Both ways are shown, what making saves and how long it takes against what
  -- buying costs, with one recommended: make it when the bags hold its mats or it still gives points,
  -- else only when it saves a quarter of buying (R.CRAFT_MARGIN). Buy instead takes it off for the route.
  if short and c.maker then
    for _, mat in ipairs(row.mats or {}) do
      local missing = R.ceil(left * mat.count - (c.bags(mat.item) or 0))
      local m = missing > 0 and c.maker(mat.item)
      if m then
        local makes = m.makes or 1
        local need = R.ceil(missing / makes)
        local fits = math.huge
        for _, r in ipairs(m.reagents or {}) do fits = math.min(fits, math.floor((c.bags(r[1]) or 0) / r[2])) end
        local n = math.min(need, fits)
        local buy = m.buy and m.buy(missing)
        local saves = buy and m.cost and (buy - m.cost * missing) or nil
        local makeIt = fits >= need or m.points == true or (buy ~= nil and saves ~= nil and saves >= buy * (1 - R.CRAFT_MARGIN))
        local how = fits >= need and "from your bags" or n > 0 and ("%d from your bags, the rest from mats to buy"):format(n)
          or "from mats to buy (Shopping tab)"
        local parts = { how }
        if saves and saves > 0 then parts[#parts + 1] = "saves about " .. R.money(saves) end
        if m.cast and m.cast > 0 then
          local minutes = need * m.cast / 60000
          parts[#parts + 1] = minutes < 1 and "under a minute" or ("about %d min"):format(math.floor(minutes + 0.5))
        end
        if m.points then parts[#parts + 1] = "and it gives points" end
        local mine = ("Make %d %s: %s%s."):format(need * makes, m.name, table.concat(parts, ", "), makeIt and " (recommended)" or "")
        local other = buy and ("Or buy them for %s%s."):format(R.money(buy), makeIt and "" or " (recommended)")
          or "Or buy them (Buy instead)."
        local text = ("%sShort %d %s.|r %s %s"):format(RED, missing, mat.name, mine, other)
        if n > 0 then
          return { kind = "craft", text = text, craft = true, count = n, all = n, can = n, left = left, stop = stop,
            spell = m.spell, make = true, choice = { item = mat.item, to = "buy" }, recommend = makeIt and "make" or "buy" }
        end
        return { kind = "short", text = text, craft = false, count = 0, all = 0, can = 0, left = left, stop = stop,
          spell = row.spell, choice = { item = mat.item, to = "buy" }, recommend = makeIt and "make" or "buy" }
      end
    end
  end
  -- a short mat the player chose to buy: say so, and offer to make it again
  local chosen
  if short and c.chose then
    for _, mat in ipairs(row.mats or {}) do
      if left * mat.count > (c.bags(mat.item) or 0) and c.chose(mat.item) then chosen = mat break end
    end
  end
  local count = math.min(can, left)
  -- Craft All: what the bags make, up to the step's spare share ("bring" over the expected crafts)
  local spare = row.avg and row.avg > 0 and row.bring and row.bring / row.avg or 1
  local all = math.min(can, R.ceil(left * spare))
  local text
  if short then
    text = ("%sShort %s.|r Mats for %d of the %d that reach %d."):format(RED, table.concat(short, ", "), count, left, stop)
  else
    text = ("Mats in bags for the %d crafts that reach %d."):format(left, stop)
  end
  if stop < row.to then text = text .. (" Stops at %d: train next."):format(stop) end
  if c.inForm and count > 0 then text = text .. GREY .. " Leaves your form first.|r" end
  if chosen then text = text .. (" You chose to buy the %s."):format(chosen.name) end
  return { kind = count > 0 and "craft" or "short", text = text, craft = count > 0, count = count, all = math.max(all, count),
    can = can, left = left, stop = stop, spell = row.spell, choice = chosen and { item = chosen.item, to = "make" } or nil }
end

-- Roughly what one step's crafts bring back, by what is done with them. A selling or vendoring
-- step with a share of its item's leftovers (plan.stepSales) brings what the ledger counted:
-- the expected sales at the sale price, the rest at its fallback.
function View.back(plan, index)
  local step, planner = plan.steps[index], plan.planner
  if not step or step.input or not step.recipe.creates then return 0 end
  local item, n = step.recipe.creates[1], step.crafts * step.recipe.creates[2]
  local what = step["then"]
  local ok, value = pcall(function()
    local split = (what == "sell" or what == "vendor") and plan.stepSales and plan.stepSales[index]
    if split then return split.sold * split.saleUnit + (split.units - split.sold) * split.restUnit end
    if what == "vendor" then return n * planner:vendorSell(item) end
    if what == "sell" then return n * planner:saleValue(item) end
    if what == "disenchant" then
      -- in game the dust is capped by its market: every disenchant shares the same dust, so one ratio
      local whole, av = n * planner:deValue(item) * (1 - R.AH_CUT), plan.average
      if av and (av.deBackIfAllSells or 0) > 0 then return whole * av.deBack / av.deBackIfAllSells end
      return whole
    end
    return 0
  end)
  return ok and (value or 0) or 0
end

-- Drawing -------------------------------------------------------------------
-- Layout (chosen 2026-12-14): the game's portrait window with our
-- icon, red buttons under the title, the skill bar, a banner with the next thing to do, the route
-- grouped on the left, and on the right either the chosen step or the shopping list.
-- Every piece of art is the game's own, asked for by atlas name and checked first; when one is
-- missing on this client the piece is drawn plainly instead, so nothing shows a missing texture.

local W = {}
SkillRoute.Window = W
local frame, title, status, copy, targets, stepButton, shopButton, better
local list, paneList, leftInset, rightInset, head, footer, banner, bar
local state = { collapsed = {}, view = "shop" }
local DEFAULT_W, DEFAULT_H, MIN_W, MIN_H, MAX_W, MAX_H = 940, 600, 780, 440, 1600, 1100
-- The size it opens at with none remembered (0.24.1): most of the screen, as sized by
-- hand in play (about four fifths of the screen's height), so the route and the shopping list fit without
-- scrolling. 940 by 600 when the screen's size cannot be read.
local SCREEN_W, SCREEN_H = 0.78, 0.82
local function defaultSize()
  local pw = UIParent and UIParent.GetWidth and UIParent:GetWidth()
  local ph = UIParent and UIParent.GetHeight and UIParent:GetHeight()
  if type(pw) ~= "number" or type(ph) ~= "number" or pw <= 0 or ph <= 0 then return DEFAULT_W, DEFAULT_H end
  return math.floor(math.max(MIN_W, math.min(MAX_W, pw * SCREEN_W))), math.floor(math.max(MIN_H, math.min(MAX_H, ph * SCREEN_H)))
end
local SIZE_VERSION = 2 -- sizes remembered before 0.24.1 were mostly too short: forgotten once
local ROW = 22
local HEAD_H, FOOT_H = 112, 34
local BRONZE, BRONZE_DIM, INK = { 0.79, 0.64, 0.35 }, { 0.43, 0.32, 0.15 }, { 0, 0, 0 }

-- Atlases ------------------------------------------------------------------
local art = { used = {}, fell = {} } -- what was drawn from the game's art and what fell back (tests read it)
W.art = art
local atlasKnown = {}
local function hasAtlas(name)
  if atlasKnown[name] == nil then
    local ok, info = false, nil
    if C_Texture and C_Texture.GetAtlasInfo then ok, info = pcall(C_Texture.GetAtlasInfo, name) end
    atlasKnown[name] = (ok and info ~= nil) and true or false
  end
  return atlasKnown[name]
end

-- Puts an atlas on a texture, or a plain colour when this client lacks it. True when the art is used.
local function atlas(tex, name, ownSize, fallback)
  if hasAtlas(name) and pcall(tex.SetAtlas, tex, name, ownSize) then
    art.used[name] = true
    return true
  end
  art.fell[name] = true
  if fallback then tex:SetColorTexture(fallback[1], fallback[2], fallback[3], fallback[4] or 1) end
  return false
end

-- A file texture, or a colour when the client refuses it.
local function file(tex, path, tile, fallback)
  local ok, answer = pcall(tex.SetTexture, tex, path, tile and "REPEAT" or nil, tile and "REPEAT" or nil)
  if ok and answer ~= false then
    if tile then
      pcall(tex.SetHorizTile, tex, true)
      pcall(tex.SetVertTile, tex, true)
    end
    return true
  end
  tex:SetColorTexture(fallback[1], fallback[2], fallback[3], fallback[4] or 1)
  return false
end

local function solid(parent, layer, rgba, sub)
  local t = parent:CreateTexture(nil, layer, nil, sub)
  t:SetColorTexture(rgba[1], rgba[2], rgba[3], rgba[4] or 1)
  return t
end

-- A two-colour fade on a texture (vertical: top to bottom; horizontal: left to right).
local function fade(tex, way, a, b)
  tex:SetColorTexture(1, 1, 1, 1)
  local ok = CreateColor and pcall(tex.SetGradient, tex, way,
    CreateColor(unpack(way == "VERTICAL" and b or a)), CreateColor(unpack(way == "VERTICAL" and a or b)))
  if not ok then tex:SetColorTexture(a[1], a[2], a[3], a[4] or 1) end
end

-- One line round a frame, `out` pixels outside its edge (negative: inside).
local function ring(parent, out, rgba, layer)
  local function line(p1, x1, y1, p2, x2, y2, w, h)
    local t = solid(parent, layer or "BORDER", rgba)
    t:SetPoint(p1, x1, y1)
    t:SetPoint(p2, x2, y2)
    if w then t:SetWidth(w) end
    if h then t:SetHeight(h) end
  end
  line("TOPLEFT", -out, out, "TOPRIGHT", out, out, nil, 1)
  line("BOTTOMLEFT", -out, -out, "BOTTOMRIGHT", out, -out, nil, 1)
  line("TOPLEFT", -out, out, "BOTTOMLEFT", -out, -out, 1, nil)
  line("TOPRIGHT", out, out, "BOTTOMRIGHT", out, -out, 1, nil)
end

-- The game's nine-slice frame art, only when every piece exists on this client.
local FRAME_ATLASES = { "UI-Frame-PortraitMetal-CornerTopLeft", "UI-Frame-Metal-CornerTopRight", "UI-Frame-Metal-CornerBottomLeft",
  "UI-Frame-Metal-CornerBottomRight", "_UI-Frame-Metal-EdgeTop", "_UI-Frame-Metal-EdgeBottom", "!UI-Frame-Metal-EdgeLeft",
  "!UI-Frame-Metal-EdgeRight" }
local INSET_ATLASES = { "UI-Frame-InnerTopLeft", "UI-Frame-InnerTopRight", "UI-Frame-InnerBotLeftCorner", "UI-Frame-InnerBotRight",
  "_UI-Frame-InnerTopTile", "_UI-Frame-InnerBotTile", "!UI-Frame-InnerLeftTile", "!UI-Frame-InnerRightTile" }
local function nineSlice(f, layout, pieces)
  local all = NineSliceUtil ~= nil and NineSliceUtil.ApplyLayoutByName ~= nil
  for _, name in ipairs(pieces) do
    if not hasAtlas(name) then all = false end
  end
  if all and pcall(NineSliceUtil.ApplyLayoutByName, f, layout) then
    for _, name in ipairs(pieces) do art.used[name] = true end
    return true
  end
  art.fell[layout] = true
  return false
end

-- Small helpers ------------------------------------------------------------

local function recipeName(spell)
  for _, recipes in pairs(SkillRoute.Data.professions) do
    for _, r in ipairs(recipes) do
      if r.spell == spell then return r.name end
    end
  end
  return tostring(spell)
end

local function iconOf(item)
  if not item then return nil end
  local get = C_Item and C_Item.GetItemIconByID or GetItemIcon
  if not get then return nil end
  local ok, icon = pcall(get, item)
  return ok and icon or nil
end

-- Size and place, remembered per character.
local function memory()
  SkillRouteDB = SkillRouteDB or {}
  SkillRouteDB.windows = SkillRouteDB.windows or {}
  local key = SkillRoute.Character.key()
  local m = SkillRouteDB.windows[key] or {}
  SkillRouteDB.windows[key] = m
  if m.sizeVersion ~= SIZE_VERSION then
    m.w, m.h, m.sized, m.point, m.relative, m.x, m.y = nil, nil, nil, nil, nil, nil, nil
    m.sizeVersion = SIZE_VERSION
  end
  return m
end

local function remember(sized)
  local m = memory()
  if sized then m.w, m.h, m.sized = frame:GetWidth(), frame:GetHeight(), true end
  local point, _, relative, x, y = frame:GetPoint(1)
  if point then m.point, m.relative, m.x, m.y = point, relative, x, y end
end

local function place(region, parent, x, y, w, h)
  region:ClearAllPoints()
  region:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
  region:SetSize(math.max(1, w), math.max(1, h))
end

local function tipOn(owner, lines)
  if not (GameTooltip and lines) then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:AddLine(lines[1])
  for i = 2, #lines do GameTooltip:AddLine(lines[i], 1, 1, 1, true) end
  GameTooltip:Show()
end
local function tipOff() if GameTooltip then GameTooltip:Hide() end end

-- Lists --------------------------------------------------------------------
-- A list draws as many of its lines as fit, from its scroll offset, with the game's slim scroll
-- bar when they do not all fit. Rows are reused. A line: { kind, left, pre, item, icon, cells =
-- { { text, width }, ... }, done, selected, open }. The route list keeps its line in row.line,
-- the right-hand pane in row.entry.

local drawList, draw, layout

local function setSign(row, open)
  local name = open and "common-button-list-minus" or "common-button-list-plus"
  if atlas(row.sign, name, true) then
    row.sign:Show()
    row.signText:Hide()
  else
    row.sign:Hide()
    row.signText:SetText(open and "-" or "+")
    row.signText:Show()
  end
end

local function newRow(l, index)
  local row = CreateFrame("Button", nil, l)
  row:SetHeight(ROW)
  row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW)
  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  row.band = row:CreateTexture(nil, "BACKGROUND")
  row.band:SetPoint("TOPLEFT", 0, -1)
  row.band:SetPoint("BOTTOMRIGHT", 0, 1)
  if not atlas(row.band, "common-button-list-collapseExpand") then
    fade(row.band, "VERTICAL", { 0.29, 0.23, 0.15, 1 }, { 0.17, 0.13, 0.09, 1 })
  end
  row.sel = row:CreateTexture(nil, "BACKGROUND", nil, 1)
  row.sel:SetAllPoints()
  atlas(row.sel, "Options_List_Active", false, { BRONZE[1], BRONZE[2], BRONZE[3], 0.28 })
  row.sel:Hide()
  local hover = row:CreateTexture(nil, "HIGHLIGHT")
  hover:SetAllPoints()
  atlas(hover, "Options_List_Hover", false, { 1, 0.82, 0, 0.08 })
  row.sign = row:CreateTexture(nil, "ARTWORK")
  row.sign:SetPoint("LEFT", 6, 0)
  row.signText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  row.signText:SetPoint("LEFT", 8, 0)
  row.pre = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.pre:SetJustifyH("LEFT")
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(ROW - 4, ROW - 4)
  row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  row.left = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  row.left:SetJustifyH("LEFT")
  pcall(row.left.SetWordWrap, row.left, false)
  row.cells = {}
  for i = 1, 5 do
    local c = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    c:SetJustifyH("RIGHT")
    pcall(c.SetWordWrap, c, false)
    row.cells[i] = c
  end
  row:SetScript("OnEnter", l.onEnter)
  row:SetScript("OnLeave", tipOff)
  row:SetScript("OnClick", l.onClick)
  return row
end

local function fill(l, row, line, width)
  row[l.field] = line
  row:SetWidth(width)
  local group = line.kind == "group"
  local x = 6
  if group then
    row.band:Show()
    setSign(row, line.open)
    x = 26
  else
    row.band:Hide()
    row.sign:Hide()
    row.signText:Hide()
  end
  x = x + (line.indent or 0)
  if line.pre then
    row.pre:ClearAllPoints()
    row.pre:SetPoint("LEFT", x, 0)
    local preW = line.preW or 64
    row.pre:SetWidth(preW)
    row.pre:SetText(line.pre)
    row.pre:Show()
    x = x + preW + 2
  else
    row.pre:Hide()
  end
  local icon = line.icon or iconOf(line.item)
  if icon then
    row.icon:ClearAllPoints()
    row.icon:SetPoint("LEFT", x, 0)
    row.icon:SetTexture(icon)
    row.icon:Show()
    x = x + ROW
  elseif line.item then
    x = x + ROW -- keep the names lined up when an icon is not loaded yet
    row.icon:Hide()
  else
    row.icon:Hide()
  end
  local right = 6
  local cells = line.cells or {}
  for i = 1, 5 do
    local c, cell = row.cells[i], cells[#cells - i + 1]
    if cell then
      c:ClearAllPoints()
      c:SetPoint("RIGHT", -right, 0)
      c:SetWidth(cell[2])
      c:SetText(cell[1])
      c:Show()
      right = right + cell[2] + 6
    else
      c:Hide()
    end
  end
  row.left:ClearAllPoints()
  row.left:SetPoint("LEFT", x, 0)
  row.left:SetWidth(math.max(30, width - x - right))
  local font = (group or line.kind == "head") and GameFontNormal or (line.small and GameFontHighlightSmall or GameFontHighlight)
  if font then row.left:SetFontObject(font) end
  row.left:SetText(line.left or "")
  row:SetAlpha(line.done and 0.45 or 1)
  if line.selected then row.sel:Show() else row.sel:Hide() end
  row:Show()
end

local function newScrollBar(l)
  local track = CreateFrame("Frame", nil, l)
  track:SetWidth(8)
  track:SetPoint("TOPRIGHT", 0, -2)
  track:SetPoint("BOTTOMRIGHT", 0, 2)
  local top, mid, bottom = track:CreateTexture(nil, "BACKGROUND"), track:CreateTexture(nil, "BACKGROUND"), track:CreateTexture(nil, "BACKGROUND")
  top:SetPoint("TOPLEFT")
  top:SetPoint("TOPRIGHT")
  bottom:SetPoint("BOTTOMLEFT")
  bottom:SetPoint("BOTTOMRIGHT")
  local drawn = not (atlas(top, "minimal-scrollbar-track-top", true) and atlas(bottom, "minimal-scrollbar-track-bottom", true)
    and atlas(mid, "!minimal-scrollbar-track-middle"))
  if drawn then
    top:Hide()
    bottom:Hide()
    mid:SetAllPoints()
    mid:SetColorTexture(0, 0, 0, 0.45)
  else
    mid:SetPoint("TOPLEFT", top, "BOTTOMLEFT")
    mid:SetPoint("BOTTOMRIGHT", bottom, "TOPRIGHT")
  end
  local thumb = CreateFrame("Button", nil, track)
  thumb:SetWidth(8)
  local t = thumb:CreateTexture(nil, "ARTWORK")
  t:SetAllPoints()
  if not atlas(t, "minimal-scrollbar-small-thumb-middle") then t:SetColorTexture(BRONZE[1], BRONZE[2], BRONZE[3], 0.8) end
  -- drag the thumb to scroll
  thumb:SetScript("OnMouseDown", function(self)
    if not GetCursorPosition then return end
    local _, y0 = GetCursorPosition()
    local start, scale = l.offset, track:GetEffectiveScale() or 1
    self:SetScript("OnUpdate", function()
      local _, y = GetCursorPosition()
      local room = (track:GetHeight() or 1) - (self:GetHeight() or 0)
      if room > 0 then
        l.offset = math.floor(start + (y0 - y) / scale / room * l.over + 0.5)
        drawList(l)
      end
    end)
  end)
  thumb:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
  l.track, l.thumb = track, thumb
end

local function newList(parent, field, onEnter, onClick)
  local l = CreateFrame("Frame", nil, parent)
  l.rows, l.lines, l.offset, l.over, l.field = {}, {}, 0, 0, field
  l.onEnter, l.onClick = onEnter, onClick
  l:EnableMouseWheel(true)
  l:SetScript("OnMouseWheel", function(self, delta)
    self.offset = self.offset - delta * 3
    drawList(self)
  end)
  newScrollBar(l)
  return l
end

function drawList(l)
  local width, height = l:GetWidth() or 0, l:GetHeight() or 0
  local fit = math.max(0, math.floor(height / ROW))
  local over = math.max(0, #l.lines - fit)
  l.over = over
  l.offset = math.max(0, math.min(l.offset, over))
  local rowW = width - (over > 0 and 12 or 0)
  for i = 1, math.max(fit, #l.rows) do
    local row = l.rows[i]
    if not row and i <= fit then
      row = newRow(l, i)
      l.rows[i] = row
    end
    local line = i <= fit and l.lines[i + l.offset] or nil
    if row then
      if line then
        fill(l, row, line, rowW)
      else
        row[l.field] = nil
        row:Hide()
      end
    end
  end
  if over > 0 then
    local trackH = math.max(1, height - 4)
    local thumbH = math.max(18, math.floor(trackH * fit / #l.lines))
    l.thumb:SetHeight(thumbH)
    l.thumb:ClearAllPoints()
    l.thumb:SetPoint("TOP", l.track, "TOP", 0, -math.floor((trackH - thumbH) * l.offset / over))
    l.track:Show()
  else
    l.track:Hide()
  end
end

-- The route list (left) ----------------------------------------------------

local function money(v) return v and R.money(v) or (GREY .. "-|r") end

local function routeLines(plan, skill)
  local out = {}
  if not plan then
    out[1] = { kind = "text", left = state.message or "", small = true }
    return out
  end
  out[#out + 1] = View.priceLine(plan, time and time())
  local by = { route = {}, patterns = {}, out = {} }
  for _, l in ipairs(state.lines or {}) do
    if by[l.panel] and l.kind ~= "head" and l.kind ~= "gap" and not l.rank then table.insert(by[l.panel], l) end
  end
  local function group(key, name, summary, entries)
    local open = not state.collapsed[key]
    out[#out + 1] = { kind = "group", key = key, left = name, open = open, cells = { { GREY .. summary .. "|r", 180 } } }
    if open then
      for _, e in ipairs(entries) do out[#out + 1] = e end
    end
  end
  local crafts, steps = 0, {}
  for _, l in ipairs(by.route) do
    if l.kind == "step" then
      local row = l.row
      if not row.bought then crafts = crafts + row.avg end
      local diff = View.difficulty(l.recipe, skill)
      local name = (diff and hex(DIFFICULTY[diff]) or WHITE) .. row.name .. "|r"
      if l.far then name = name .. "  " .. RED .. l.far .. "|r" end
      local tip = l.tip
      if l.needsPattern then
        tip = {}
        for i, t in ipairs(l.tip or {}) do tip[i] = t end
        tip[#tip + 1] = "Needs a pattern first (see Patterns)."
      end
      steps[#steps + 1] = { kind = "step", left = name, spell = l.spell, tip = tip, item = l.item, index = l.index,
        pre = GREY .. (row.bought and ("at %d"):format(row.from) or ("%d to %d"):format(row.from, row.to)) .. "|r",
        cells = (function()
          local c = { { GREY .. "x" .. row.avg .. "|r", 40 } }
          for _, cell in ipairs(View.craftCells(row, l.recipe, skill, plan.planner)) do c[#c + 1] = cell end
          return c
        end)(),
        done = View.done(row, skill), selected = state.selected == l.index }
    else
      steps[#steps + 1] = { kind = "text", left = l.left, tip = l.tip, small = true }
    end
  end
  if #steps > 0 then table.insert(steps, 1, { kind = "cols", left = GREY .. "Step|r", small = true, cells = View.craftHeads({ GREY .. "Crafts|r", 40 }) }) end
  table.insert(steps, 1, View.choiceLine(plan))
  group("route", "Route", View.routeHead(plan, crafts), steps)
  local patterns, n = {}, #(plan.patterns or {})
  for _, l in ipairs(by.patterns) do
    if l.kind == "pattern" then
      patterns[#patterns + 1] = { kind = "pattern", left = l.name, tip = l.tip, item = l.item,
        cells = { { GREY .. l.where .. "|r", 90 }, { R.money(l.pattern.price), 62 } } }
    else
      patterns[#patterns + 1] = { kind = "text", left = l.left, tip = l.tip, small = true }
    end
  end
  local counts = plan.patternCounts
  local summary = n > 0 and ("%d to get, %s"):format(n, R.money(plan.money.patterns or 0))
    or (counts and ("none worth buying, %d priced"):format(counts.priced) or "none")
  group("patterns", "Patterns to get first", summary, patterns)
  local outs = {}
  for _, l in ipairs(by.out) do
    outs[#outs + 1] = { kind = "out", left = l.left, spell = l.spell, cells = { { GREY .. "put back|r", 70 } } }
  end
  group("out", "Left out", ("%d"):format(#outs), outs)
  return out
end

-- The right-hand pane ------------------------------------------------------

local function stepLines(plan, index, skill)
  local out = {}
  local row = plan and index and plan.rows[index]
  if not row then
    out[1] = { kind = "text", left = GREY .. (plan and "No steps to show." or (state.message or "")) .. "|r" }
    return out
  end
  out[#out + 1] = { kind = "head", left = row.bought and "To buy" or "Reagents per craft" }
  out[#out + 1] = { kind = "cols", left = GREY .. "Item|r", small = true,
    cells = { { GREY .. "Each|r", 44 }, { GREY .. "Have|r", 60 }, { GREY .. "Buy|r", 80 } } }
  for _, m in ipairs(View.mats(plan, index, state.held)) do
    local have = m.have > 0 and (GREEN .. R.ceil(m.have) .. "|r") or (GREY .. "0|r")
    local buy = m.made and (GREY .. "made earlier|r") or (m.buy > 0 and tostring(m.buy) or (GREY .. "-|r"))
    out[#out + 1] = { kind = "item", item = m.item, left = m.name, cells = { { tostring(m.count), 44 }, { have, 60 }, { buy, 80 } } }
  end
  out[#out + 1] = { kind = "gap", left = "" }
  out[#out + 1] = { kind = "kv", left = GREY .. "Mats for this step|r",
    cells = { { row.cost and R.money(row.cost) or (GREY .. "counted in later steps|r"), 160 } } }
  local back = View.back(plan, index)
  if back > 0 then
    out[#out + 1] = { kind = "kv", left = GREY .. "Money back, about|r", cells = { { GREEN .. R.money(back) .. "|r", 160 } } }
  end
  out[#out + 1] = { kind = "gap", left = "" }
  out[#out + 1] = { kind = "head", left = "What to do with them" }
  out[#out + 1] = { kind = "text", left = row.what or "" }
  local line
  for _, l in ipairs(state.lines or {}) do
    if l.kind == "step" and l.index == index then line = l end
  end
  if line and line.far then out[#out + 1] = { kind = "text", left = RED .. "Only taught by the " .. line.far .. "|r" } end
  if line and line.needsPattern then out[#out + 1] = { kind = "text", left = GOLD .. "Needs its pattern: see Patterns to get first.|r" } end
  return out
end

-- The shopping list, the patterns and the money, from a plan and its View.lines.
local function shopLines(plan, lines, message)
  local out = {}
  if not plan then
    out[1] = { kind = "text", left = GREY .. (message or "") .. "|r" }
    return out
  end
  local planner = plan.planner
  out[#out + 1] = View.priceLine(plan, time and time())
  out[#out + 1] = { kind = "head", left = "Shopping list (with spare)", cells = { { WHITE .. R.money(plan.money.buy) .. "|r", 80 } } }
  out[#out + 1] = { kind = "cols", left = GREY .. "Item|r", small = true,
    cells = { { GREY .. "Qty|r", 40 }, { GREY .. "Each|r", 62 }, { GREY .. "Total|r", 66 } } }
  if #plan.total.buys == 0 then out[#out + 1] = { kind = "text", left = GREY .. "Nothing to buy.|r" } end
  -- auction house items first (the TradeSkillMaster search covers them), then vendor items under
  -- their own heading, since the search leaves those out and the counts are still needed
  for _, where in ipairs({ "ah", "vendor" }) do
    local first = true
    for i, l in ipairs(lines or {}) do
      if l.kind == "buy" and (l.buy.how == "vendor") == (where == "vendor") then
        if first and where == "vendor" then
          out[#out + 1] = { kind = "text", left = GOLD .. "From a vendor|r " .. GREY .. "(not in the TradeSkillMaster search)|r", small = true }
        end
        first = false
        local b = l.buy
        -- where to buy is the heading (auction house first, then "From a vendor"), so the name gets the room
        out[#out + 1] = { kind = "item", item = b.item, left = planner:name(b.item), cells = { { tostring(b.qty), 40 },
          { R.money(b.unit), 62 }, { R.money(b.total), 66 } } }
        if l.vendor then
          out[#out + 1] = { kind = "text", left = GREY .. "or a vendor at " .. R.money(l.vendor) .. "|r", indent = ROW, small = true }
        end
        -- the route list's notes under this buy line: the leftover, then any warning
        local j = i + 1
        while lines[j] and lines[j].kind == "text" and (lines[j].spare or lines[j].warn) and lines[j].item == l.item do
          out[#out + 1] = { kind = "text", left = lines[j].left, indent = ROW, small = true }
          j = j + 1
        end
      end
    end
  end
  for _, l in ipairs(lines or {}) do
    if l.kind == "text" and l.missing then out[#out + 1] = { kind = "text", left = l.left } end
  end
  if #plan.total.own > 0 then
    out[#out + 1] = { kind = "gap", left = "" }
    out[#out + 1] = { kind = "head", left = "Already held (used first)" }
    for _, l in ipairs(lines or {}) do
      if l.kind == "own" then
        out[#out + 1] = { kind = "item", item = l.item, left = planner:name(l.item),
          cells = { { tostring(R.ceil(l.own.qty)), 40 }, { "", 62 }, { R.money(l.own.total), 66 } } }
        -- who holds it, one character a line under the name ("Cela 74" then "Borin 15")
        for who in (l.who or ""):gmatch("[^,]+") do
          out[#out + 1] = { kind = "text", left = GREY .. who:gsub("^%s+", "") .. "|r", indent = ROW, small = true }
        end
      end
    end
  end
  if plan.patterns and #plan.patterns > 0 then
    out[#out + 1] = { kind = "gap", left = "" }
    out[#out + 1] = { kind = "head", left = "Patterns to get first", cells = { { WHITE .. R.money(plan.money.patterns or 0) .. "|r", 80 } } }
    for _, l in ipairs(lines or {}) do
      if l.kind == "pattern" then
        out[#out + 1] = { kind = "item", item = l.item, left = l.name,
          cells = { { GREY .. l.where .. ", learn at " .. l.pattern.recipe.learn .. "|r", 170 }, { R.money(l.pattern.price), 66 } } }
      end
    end
  end
  out[#out + 1] = { kind = "gap", left = "" }
  out[#out + 1] = { kind = "head", left = "Money" }
  local m = plan.money
  local function kv(label, value) out[#out + 1] = { kind = "kv", left = GREY .. label .. "|r", cells = { { value, 120 } } } end
  kv("To buy, with spare", R.money(m.buy))
  kv("Back from vendors", GREEN .. R.money(m.vendorBack) .. "|r")
  kv("Back from selling, expected", GREEN .. R.money(m.otherBack) .. "|r")
  if (m.deposits or 0) > 0 then kv("Deposits on unsold listings", R.money(m.deposits)) end
  if m.own > 0 then kv("Your own mats used", R.money(m.own)) end
  if (m.patterns or 0) > 0 then kv("Patterns", R.money(m.patterns)) end
  if (m.fees or 0) > 0 then kv("Trainer fees", R.money(m.fees)) end
  local unseen = plan.feeUnknown or 0
  if unseen > 0 then kv("Trainer fees not seen", GREY .. ("%d %s|r"):format(unseen, unseen == 1 and "recipe" or "recipes")) end
  kv("Average net cost", GOLD .. R.money(m.net + (m.patterns or 0)) .. "|r")
  if m.netIfAllSells and R.round(m.netIfAllSells) ~= R.round(m.net) then
    kv("Net if it all sells", GREY .. R.money(m.netIfAllSells + (m.patterns or 0)) .. "|r")
  end
  local routeText = View.routeText(plan)
  if routeText then kv("Route", routeText) end
  local spent, sold = View.spend(plan)
  if spent then
    kv("Spent so far", spent)
    kv("Sold so far", sold)
  end
  if plan.patterns and #plan.patterns > 0 then kv("With trainer recipes only", GREY .. money(plan.plainNet) .. "|r") end
  return out
end

-- The difficulty bar: orange, yellow, green and grey from where the recipe is learned, with a
-- mark at the player's skill and the chance of a point there, at the plan's odds (nil: the plain chance).
local function drawDifficulty(d, recipe, skill, width, odds)
  if not (recipe and recipe.grey and recipe.grey > 0) then
    d:Hide()
    return
  end
  local lo = math.min(recipe.learn or recipe.yellow, recipe.yellow)
  local mid = math.floor((recipe.yellow + recipe.grey) / 2)
  local hi = recipe.grey + math.max(5, math.floor((recipe.grey - lo) * 0.12))
  local function px(v) return math.floor((math.max(lo, math.min(hi, v)) - lo) / math.max(1, hi - lo) * width) end
  d:SetWidth(width)
  local bounds = { { lo, recipe.yellow }, { recipe.yellow, mid }, { mid, recipe.grey }, { recipe.grey, hi } }
  for i, b in ipairs(bounds) do
    local seg = d.segments[i]
    if b[2] > b[1] then
      seg:ClearAllPoints()
      seg:SetPoint("TOPLEFT", px(b[1]), 0)
      seg:SetSize(math.max(1, px(b[2]) - px(b[1])), 10)
      seg:Show()
    else
      seg:Hide()
    end
  end
  local marks, last = { lo, recipe.yellow, mid, recipe.grey }, nil
  for i, v in ipairs(marks) do
    local n = d.numbers[i]
    if v ~= last then
      n:ClearAllPoints()
      n:SetPoint("BOTTOM", d, "TOPLEFT", px(v), 3)
      n:SetText(tostring(v))
      n:Show()
    else
      n:Hide()
    end
    last = v
  end
  d.marker:ClearAllPoints()
  d.marker:SetPoint("CENTER", d, "LEFT", px(skill), 0)
  local learned = recipe.learn == nil or skill >= recipe.learn
  d.markText:SetText(learned and ("You: %d, %d%% chance of a point"):format(skill, R.round(R.planChance(recipe, skill, odds) * 100))
    or ("You: %d, learned at %d"):format(skill, recipe.learn))
  -- centred under the mark, but kept inside the bar by its real width (a mark at the bar's start
  -- pushed it past the left edge)
  local half = math.ceil(((d.markText.GetStringWidth and d.markText:GetStringWidth()) or 80) / 2)
  local x = px(skill)
  if width > 2 * half then x = math.max(half, math.min(width - half, x)) else x = width / 2 end
  d.markText:ClearAllPoints()
  d.markText:SetPoint("TOP", d, "BOTTOMLEFT", x, -4)
  d:Show()
end

-- The difficulty bar's pieces, under a step's name (76 down from its parent's top).
local function newDifficulty(parent)
  local d = CreateFrame("Frame", nil, parent)
  d:SetHeight(10)
  d:SetPoint("TOPLEFT", 20, -76)
  ring(d, 0, INK)
  d.segments = {}
  for i, colour in ipairs({ DIFFICULTY.orange, DIFFICULTY.yellow, DIFFICULTY.green, DIFFICULTY.grey }) do
    d.segments[i] = solid(d, "ARTWORK", { colour[1] * 0.85, colour[2] * 0.85, colour[3] * 0.85, 1 })
  end
  d.numbers = {}
  for i = 1, 4 do d.numbers[i] = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") end
  d.marker = solid(d, "OVERLAY", { 1, 1, 1, 1 })
  d.marker:SetSize(2, 16)
  d.markText = d:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  return d
end

local function drawBar(width)
  local plan = state.plan
  local lo, hi = plan and plan.start or 0, plan and plan.target or (state.target or 1)
  if hi <= lo then hi = lo + 1 end
  local skill = state.skill or lo
  bar.status:SetMinMaxValues(lo, hi)
  bar.status:SetValue(math.max(lo, math.min(hi, skill)))
  local n = 0
  for i, row in ipairs(plan and plan.rows or {}) do
    if i > 1 and row.from > lo and row.from < hi then
      n = n + 1
      local tick = bar.ticks[n]
      if not tick then
        tick = solid(bar.over, "OVERLAY", { 1, 1, 1, 0.35 })
        tick:SetWidth(1)
        bar.ticks[n] = tick
      end
      tick:ClearAllPoints()
      local x = math.floor((row.from - lo) / (hi - lo) * width)
      tick:SetPoint("TOPLEFT", bar, "TOPLEFT", x, -1)
      tick:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", x, 1)
      tick:Show()
    end
  end
  for i = n + 1, #bar.ticks do bar.ticks[i]:Hide() end
end

-- Places everything for the window's present size, then draws the lists.
function layout()
  if not frame then return end
  local w, h = frame:GetWidth() or DEFAULT_W, frame:GetHeight() or DEFAULT_H
  local top = banner:IsShown() and 118 or 84
  local bodyH = h - top - 10
  local leftW = math.floor((w - 22) * 0.44)
  local rightW = w - 22 - leftW
  place(bar, frame, 66, 58, w - 80, 18)
  drawBar(w - 82)
  place(banner, frame, 10, 82, w - 20, 30)
  place(leftInset, frame, 8, top, leftW, bodyH)
  place(list, leftInset, 4, 4, leftW - 8, bodyH - 8)
  place(rightInset, frame, 8 + leftW + 6, top, rightW, bodyH)
  local step = state.view == "step"
  local headH, footH = step and HEAD_H or 6, step and 0 or FOOT_H
  if step then head:Show() else head:Hide() end
  if step then footer:Hide() else footer:Show() end
  place(head, rightInset, 0, 0, rightW, HEAD_H)
  place(paneList, rightInset, 10, headH, rightW - 16, bodyH - headH - footH - 4)
  place(footer, rightInset, 0, bodyH - FOOT_H, rightW, FOOT_H)
  copy:SetWidth(math.max(80, rightW - 120))
  if step then
    local plan = state.plan
    drawDifficulty(head.diff, state.headRecipe, state.skill or 0, rightW - 40, plan and plan.planner and plan.planner.odds)
  end
  drawList(list)
  drawList(paneList)
end

-- Fills every part from the present plan and the live skill.
function draw()
  if not frame then return end
  local prof = state.profession and SkillRoute.Character.profession(state.profession)
  local plan = state.plan
  state.skill = prof and prof.skill or 0
  local skill = state.skill
  if stepButton then
    if state.view == "step" then stepButton:LockHighlight() shopButton:UnlockHighlight()
    else shopButton:LockHighlight() stepButton:UnlockHighlight() end
  end
  list.lines = routeLines(plan, skill)
  -- the skill bar
  local text = prof and ("%s %d / %d"):format(prof.name, skill, state.target or prof.cap) or ""
  if plan and #plan.rows > 0 then
    local crafts = 0
    for _, row in ipairs(plan.rows) do if not row.bought then crafts = crafts + row.avg end end
    text = text .. ("    %d steps, about %d crafts"):format(#plan.rows, crafts)
  end
  bar.text:SetText(text)
  local found = prof and SkillRoute.Run.betterText(plan)
  better:SetText(found and (GREEN .. found .. "|r") or "")
  -- the banner
  local b = plan and prof and View.banner(plan, { cap = prof.cap, profession = prof.name })
  if b then
    banner.icon:SetTexture(b.icon)
    banner.text:SetText(b.text)
    banner:Show()
  else
    banner:Hide()
  end
  -- the right-hand pane
  local row = plan and state.selected and plan.rows[state.selected]
  if state.view == "step" then
    paneList.lines = stepLines(plan, state.selected, skill)
    if row then
      local icon = iconOf(row.icon)
      if icon then head.icon:SetTexture(icon) head.icon:Show() else head.icon:Hide() end
      local recipe = plan.steps[state.selected] and plan.steps[state.selected].recipe
      local diff = not row.bought and View.difficulty(recipe, skill)
      head.name:SetText((diff and hex(DIFFICULTY[diff]) or GOLD) .. row.name .. "|r")
      local learned = row.source == "auto" or SkillRoute.Character.knows(row.spell)
      local where = row.bought and "Bought once and kept" or learned and "Known"
        or (row.far and ("Learn at %d from the %s"):format(row.learn, row.far)) or ("Learn at %d (%s)"):format(row.learn, row.source)
      local make = row.exact and ("make %d"):format(row.avg) or ("make about %d, bring mats for %d"):format(row.avg, row.bring)
      head.meta:SetText(row.bought and ("%s, at skill %d"):format(where, row.from) or ("%s, %d to %d, %s"):format(where, row.from, row.to, make))
      state.headRecipe = not row.bought and recipe or nil
      state.headItem = row.icon
    else
      head.icon:Hide()
      state.headItem = nil
      head.name:SetText(GOLD .. (plan and "No step" or "Skill Route") .. "|r")
      head.meta:SetText("")
      state.headRecipe = nil
    end
  else
    paneList.lines = shopLines(plan, state.lines, state.message)
  end
  layout()
end

local function setView(view)
  state.view = view
  paneList.offset = 0
  draw()
end

local function pickStep(index)
  state.selected = index
  state.selectedSpell = state.plan and state.plan.rows[index] and state.plan.rows[index].spell
  paneList.offset = 0
  state.view = "step"
  draw()
end

local function routeEnter(self)
  local line = self.line
  if not line then return end
  if line.kind == "out" then return tipOn(self, { line.left, "Click to put this recipe back" }) end
  -- a step or pattern with an item shows the game's own item tooltip (and whatever price lines
  -- other addons add to it), then our lines under it; the name is already the tooltip's title
  if line.item and GameTooltip and line.tip then
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if pcall(GameTooltip.SetItemByID, GameTooltip, line.item) and (GameTooltip:NumLines() or 0) > 0 then
      GameTooltip:AddLine(" ")
      for i = 2, #line.tip do GameTooltip:AddLine(line.tip[i], 1, 0.82, 0, true) end
      GameTooltip:Show()
      return
    end
    GameTooltip:Hide()
  end
  tipOn(self, line.tip)
end

local function routeClick(self, button)
  local line = self.line
  if not line then return end
  if line.kind == "group" then
    state.collapsed[line.key] = not state.collapsed[line.key] or nil
    draw()
  elseif line.kind == "step" and button == "RightButton" then
    if line.spell then -- a bought tool has no recipe to leave out
      SkillRoute.Character.leaveOut(line.spell)
      SkillRoute.Log.add("left out", "recipe " .. tostring(line.spell))
      W.refresh()
    end
  elseif line.kind == "step" then
    pickStep(line.index)
  elseif line.kind == "out" and line.spell then
    SkillRoute.Character.putBack(line.spell)
    W.refresh()
  end
end

local function paneEnter(self)
  local e = self.entry
  if not (e and e.item and GameTooltip) then return end
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  if not pcall(GameTooltip.SetItemByID, GameTooltip, e.item) then GameTooltip:AddLine(e.left) end
  local who = SkillRoute.Stock.holdersText(e.item)
  if who ~= "" then GameTooltip:AddLine("Held: " .. who, 1, 1, 1, true) end
  GameTooltip:Show()
end

local function setTargets()
  local prof = state.profession and SkillRoute.Character.profession(state.profession)
  for i, cap in ipairs(SkillRoute.Character.RANK_CAPS) do
    local b = targets[i]
    if prof and cap > prof.skill then
      b:SetText(tostring(cap))
      if cap == state.target then b:LockHighlight() else b:UnlockHighlight() end
      b:Show()
    else
      b:Hide()
    end
  end
end

-- keep = true (a skill-up, the window opening): reuse this session's route for the profession and
-- target when there is one; the steps change only on Refresh, a new target, or leaving a recipe out.
local function show(plan, prof)
  local Character = SkillRoute.Character
  status:SetText(SkillRoute.Enchanter.text())
  copy:SetText(plan.search or "")
  copy:SetCursorPosition(0)
  state.plan, state.message = plan, nil
  state.held = plan.inputs and plan.inputs.held or {}
  state.lines = View.lines(plan, { cap = prof.cap, leftOut = Character.leftOut(), recipeName = recipeName,
    holders = SkillRoute.Stock.holdersText, knows = Character.knows })
  -- keep the chosen step while it is still on the route and not done, else the first not done
  local skill = (Character.profession(prof.name) or prof).skill
  state.selected = nil
  for i, row in ipairs(plan.rows) do
    if not state.selected and state.selectedSpell and row.spell == state.selectedSpell and not View.done(row, skill) then state.selected = i end
  end
  state.selected = state.selected or View.firstOpen(plan.rows, skill)
  draw()
end

function W.refresh(keep)
  if not (frame and frame:IsShown()) then return end
  local Character = SkillRoute.Character
  local profs = Character.professions()
  if not state.profession or not Character.profession(state.profession) then
    state.profession = profs[1] and profs[1].name
    state.target = nil
  end
  if not state.profession then
    title:SetText("Skill Route")
    status:SetText("")
    state.plan, state.message = nil, "This character has no " .. SkillRoute.Character.planned() .. "."
    copy:SetText("")
    return draw()
  end
  local prof = Character.profession(state.profession)
  -- reopening: keep the target this session's route (or the one saved before a /reload) was made for
  local last = keep and not state.target and SkillRoute.Run.restore(prof.name)
  if last and last.target > prof.skill then state.target = last.target end
  if not state.target or state.target <= prof.skill then
    state.target = prof.cap > prof.skill and prof.cap or nil
    for _, cap in ipairs(Character.RANK_CAPS) do
      if not state.target and cap > prof.skill then state.target = cap end
    end
    state.target = state.target or prof.skill
  end
  setTargets()
  title:SetText(("Skill Route: %s %d to %d"):format(prof.name, prof.skill, state.target))
  local kept = keep and SkillRoute.Run.kept(prof.name, state.target)
  if kept then
    -- the route is kept from where it was made: say so once the skill has moved on (Refresh replans)
    local at = kept.plannedAt or kept.start
    if at and prof.skill > at then
      title:SetText(("Skill Route: %s %d to %d (planned at %d)"):format(prof.name, prof.skill, state.target, at))
    end
    if kept == state.plan then return draw() end
    return show(kept, prof)
  end
  status:SetText("Planning...")
  if state.plan and (state.plan.profession ~= prof.name or state.plan.target ~= state.target) then
    state.plan, state.message = nil, "Planning..."
  end
  draw()
  -- why a new route is made, in the log: a skill-up or reopening should only plan when no route is kept
  do
    local last = SkillRoute.Run.last[prof.name]
    SkillRoute.Log.add("replan", ("%s %s to %d: %s, kept %s"):format("window", prof.name, state.target or 0,
      keep and "kept route wanted" or "asked (Refresh, target or leave-out)",
      last and ("%s to %s (%s)"):format(tostring(last.start), tostring(last.target), tostring(last.profession)) or "none"))
  end
  SkillRoute.Run.plan(prof.name, state.target, function(plan, why)
    if not plan then
      status:SetText(RED .. tostring(why) .. "|r")
      state.plan, state.message = nil, RED .. tostring(why) .. "|r"
      copy:SetText("")
      return draw()
    end
    show(plan, prof)
  end)
end

local function button(parent, text, width, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

-- An inner panel: the game's inset frame art on a dark marble fill.
local function inset(parent)
  local f = CreateFrame("Frame", nil, parent)
  local bg = f:CreateTexture(nil, "BACKGROUND", nil, -5)
  bg:SetAllPoints()
  file(bg, "Interface\\FrameGeneral\\UI-Background-Marble", true, { 0.07, 0.065, 0.06, 1 })
  local shade = solid(f, "BACKGROUND", { 0, 0, 0, 0.62 }, -4)
  shade:SetAllPoints()
  if not nineSlice(f, "InsetFrameTemplate", INSET_ATLASES) then
    ring(f, 0, { 0, 0, 0, 0.9 })
    ring(f, 1, { BRONZE_DIM[1], BRONZE_DIM[2], BRONZE_DIM[3], 0.7 })
  end
  return f
end

local function build()
  local f = CreateFrame("Frame", "SkillRouteWindow", UIParent)
  local m = memory()
  local dw, dh = defaultSize()
  f:SetSize(m.sized and m.w or dw, m.sized and m.h or dh)
  if m.point then
    f:SetPoint(m.point, UIParent, m.relative or m.point, m.x or 0, m.y or 0)
  else
    f:SetPoint("CENTER")
  end
  f:SetFrameStrata("HIGH")
  f:SetToplevel(true)
  f:SetMovable(true)
  f:SetResizable(true)
  if f.SetResizeBounds then
    f:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
  elseif f.SetMinResize then
    f:SetMinResize(MIN_W, MIN_H)
  end
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  f:RegisterForDrag("LeftButton")
  local function dragStop()
    f:StopMovingOrSizing()
    remember()
  end
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", dragStop)
  local level = f:GetFrameLevel() or 1
  -- the rock background, darkened, as on the game's portrait windows
  local rock = f:CreateTexture(nil, "BACKGROUND", nil, -6)
  rock:SetPoint("TOPLEFT", 2, -21)
  rock:SetPoint("BOTTOMRIGHT", -2, 2)
  file(rock, "Interface\\FrameGeneral\\UI-Background-Rock", true, { 0.09, 0.08, 0.07, 1 })
  local shade = solid(f, "BACKGROUND", { 0, 0, 0, 0.5 }, -5)
  shade:SetPoint("TOPLEFT", 2, -21)
  shade:SetPoint("BOTTOMRIGHT", -2, 2)
  -- the metal frame over the edges of everything inside
  local chrome = CreateFrame("Frame", nil, f)
  chrome:SetAllPoints()
  chrome:SetFrameLevel(level + 20)
  if not nineSlice(chrome, "PortraitFrameTemplate", FRAME_ATLASES) then
    local band = chrome:CreateTexture(nil, "BACKGROUND")
    band:SetPoint("TOPLEFT", 0, 0)
    band:SetPoint("TOPRIGHT", 0, 0)
    band:SetHeight(21)
    fade(band, "VERTICAL", { 0.16, 0.14, 0.11, 1 }, { 0.08, 0.07, 0.06, 1 })
    local under = solid(chrome, "BORDER", { BRONZE_DIM[1], BRONZE_DIM[2], BRONZE_DIM[3], 1 })
    under:SetPoint("TOPLEFT", 0, -21)
    under:SetPoint("TOPRIGHT", 0, -21)
    under:SetHeight(1)
    ring(chrome, 3, INK)
    ring(chrome, 2, { 0.35, 0.25, 0.10, 1 })
    ring(chrome, 1, BRONZE)
    ring(chrome, 0, { 0.43, 0.32, 0.15, 1 })
  end
  -- our icon in the portrait circle
  local portrait = CreateFrame("Frame", nil, f)
  portrait:SetSize(1, 1)
  portrait:SetPoint("TOPLEFT")
  portrait:SetFrameLevel(level + 25)
  local face = portrait:CreateTexture(nil, "OVERLAY")
  face:SetSize(62, 62)
  face:SetPoint("TOPLEFT", -5, 7)
  local masked = pcall(function()
    face:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
    local mask = portrait:CreateMaskTexture()
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetPoint("TOPLEFT", face, "TOPLEFT", 2, 0)
    mask:SetPoint("BOTTOMRIGHT", face, "BOTTOMRIGHT", -2, 4)
    face:AddMaskTexture(mask)
  end)
  if not masked and SetPortraitToTexture then pcall(SetPortraitToTexture, face, "Interface\\Icons\\INV_Misc_Map_01") end
  -- the title bar: gold title in the middle, drags the window, the game's red close button
  local top = CreateFrame("Frame", nil, f)
  top:SetAllPoints()
  top:SetFrameLevel(level + 30)
  local grab = CreateFrame("Frame", nil, top)
  grab:SetPoint("TOPLEFT", 58, 0)
  grab:SetPoint("TOPRIGHT", -24, 0)
  grab:SetHeight(21)
  grab:EnableMouse(true)
  grab:RegisterForDrag("LeftButton")
  grab:SetScript("OnDragStart", function() f:StartMoving() end)
  grab:SetScript("OnDragStop", dragStop)
  title = top:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 58, -6)
  title:SetPoint("TOPRIGHT", -24, -6)
  title:SetJustifyH("CENTER")
  pcall(title.SetWordWrap, title, false)
  local close = CreateFrame("Button", nil, top, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 1, 0)
  close:SetScript("OnClick", function() f:Hide() end)
  -- the row of red buttons under the title: targets, Profession, Step, Shopping, Refresh, Settings, Log, ?
  local help = button(top, "?", 24, function() end)
  help:SetPoint("TOPRIGHT", -10, -27)
  help:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(HELP[1])
    for i = 2, #HELP do GameTooltip:AddLine(HELP[i], 1, 1, 1, true) end
    GameTooltip:Show()
  end)
  help:SetScript("OnLeave", tipOff)
  local log = button(top, "Log", 44, function() W.showLog() end)
  log:SetPoint("RIGHT", help, "LEFT", -2, 0)
  local settings = button(top, "Settings", 70, function() SkillRoute.Settings.toggle() end)
  settings:SetPoint("RIGHT", log, "LEFT", -2, 0)
  W.settingsButton = settings
  local refresh = button(top, "Refresh", 68, function() W.refresh() end)
  refresh:SetPoint("RIGHT", settings, "LEFT", -2, 0)
  shopButton = button(top, "Shopping", 78, function() setView("shop") end)
  shopButton:SetPoint("RIGHT", refresh, "LEFT", -12, 0)
  stepButton = button(top, "Step", 52, function() setView("step") end)
  stepButton:SetPoint("RIGHT", shopButton, "LEFT", -2, 0)
  local nextProf = button(top, "Profession", 84, function()
    local profs = SkillRoute.Character.professions()
    for i, p in ipairs(profs) do
      if p.name == state.profession then
        state.profession, state.target = profs[i % #profs + 1].name, nil
        break
      end
    end
    W.refresh()
  end)
  nextProf:SetPoint("RIGHT", stepButton, "LEFT", -12, 0)
  targets = {}
  local anchor = nextProf
  for i = #SkillRoute.Character.RANK_CAPS, 1, -1 do
    local cap = SkillRoute.Character.RANK_CAPS[i]
    local b = button(top, tostring(cap), 40, function()
      state.target = cap
      W.refresh()
    end)
    b:SetPoint("RIGHT", anchor, "LEFT", i == #SkillRoute.Character.RANK_CAPS and -12 or -2, 0)
    targets[i], anchor = b, b
  end
  status = top:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  status:SetPoint("TOPLEFT", 62, -33)
  status:SetPoint("RIGHT", targets[1], "LEFT", -8, 0)
  status:SetJustifyH("LEFT")
  pcall(status.SetWordWrap, status, false)
  -- a better route found in the background (Run.scout): said here, never switched to
  better = top:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  better:SetPoint("TOPLEFT", 62, -45)
  better:SetPoint("RIGHT", top, "RIGHT", -14, 0)
  better:SetJustifyH("LEFT")
  pcall(better.SetWordWrap, better, false)
  -- the skill bar: where you are against the target, a tick where each step begins
  bar = CreateFrame("Frame", nil, f)
  local barBg = solid(bar, "BACKGROUND", { 0, 0, 0, 0.7 })
  barBg:SetAllPoints()
  ring(bar, 0, { 0, 0, 0, 1 })
  ring(bar, 1, { BRONZE_DIM[1], BRONZE_DIM[2], BRONZE_DIM[3], 1 })
  bar.status = CreateFrame("StatusBar", nil, bar)
  bar.status:SetPoint("TOPLEFT", 1, -1)
  bar.status:SetPoint("BOTTOMRIGHT", -1, 1)
  local fillTex = "Interface\\TargetingFrame\\UI-StatusBar"
  if not pcall(bar.status.SetStatusBarTexture, bar.status, fillTex) then pcall(bar.status.SetStatusBarTexture, bar.status, "Interface\\Buttons\\WHITE8x8") end
  bar.status:SetStatusBarColor(0.25, 0.25, 0.75)
  bar.over = CreateFrame("Frame", nil, bar)
  bar.over:SetAllPoints()
  bar.over:SetFrameLevel((bar.status:GetFrameLevel() or level) + 2)
  bar.ticks = {}
  bar.text = bar.over:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  bar.text:SetPoint("CENTER", 0, 0)
  -- the banner: the one thing to do next
  banner = CreateFrame("Frame", nil, f)
  local bannerBg = banner:CreateTexture(nil, "BACKGROUND")
  bannerBg:SetAllPoints()
  fade(bannerBg, "HORIZONTAL", { 0.24, 0.20, 0.08, 0.95 }, { 0.10, 0.09, 0.04, 0.6 })
  ring(banner, 0, { 0.43, 0.36, 0.14, 1 })
  banner.icon = banner:CreateTexture(nil, "ARTWORK")
  banner.icon:SetSize(22, 22)
  banner.icon:SetPoint("LEFT", 5, 0)
  banner.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  banner.text = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  banner.text:SetPoint("LEFT", 34, 0)
  banner.text:SetPoint("RIGHT", -8, 0)
  banner.text:SetJustifyH("LEFT")
  pcall(banner.text.SetWordWrap, banner.text, false)
  banner:Hide()
  -- the route on the left, the step or the shopping list on the right
  leftInset, rightInset = inset(f), inset(f)
  list = newList(leftInset, "line", routeEnter, routeClick)
  head = CreateFrame("Frame", nil, rightInset)
  head.icon = head:CreateTexture(nil, "ARTWORK")
  head.icon:SetSize(40, 40)
  head.icon:SetPoint("TOPLEFT", 14, -12)
  head.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  -- hovering the step's icon shows the game's item tooltip for what the step makes
  head.hover = CreateFrame("Frame", nil, head)
  head.hover:SetAllPoints(head.icon)
  head.hover:EnableMouse(true)
  head.hover:SetScript("OnEnter", function(self)
    if not state.headItem then return end
    self.entry = { item = state.headItem, left = "" }
    paneEnter(self)
  end)
  head.hover:SetScript("OnLeave", tipOff)
  local iconRim = solid(head, "BORDER", { 0, 0, 0, 1 })
  iconRim:SetPoint("TOPLEFT", head.icon, "TOPLEFT", -1, 1)
  iconRim:SetPoint("BOTTOMRIGHT", head.icon, "BOTTOMRIGHT", 1, -1)
  head.name = head:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  head.name:SetPoint("TOPLEFT", 64, -14)
  head.name:SetPoint("RIGHT", -12, 0)
  head.name:SetJustifyH("LEFT")
  head.meta = head:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  head.meta:SetPoint("TOPLEFT", 64, -38)
  head.meta:SetPoint("RIGHT", -12, 0)
  head.meta:SetJustifyH("LEFT")
  head.diff = newDifficulty(head)
  paneList = newList(rightInset, "entry", paneEnter, function() end)
  footer = CreateFrame("Frame", nil, rightInset)
  local copyLabel = footer:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  copyLabel:SetPoint("LEFT", 12, 0)
  copyLabel:SetText("TSM search:")
  copy = CreateFrame("EditBox", nil, footer, "InputBoxTemplate")
  copy:SetHeight(20)
  copy:SetPoint("LEFT", copyLabel, "RIGHT", 14, 0)
  copy:SetAutoFocus(false)
  copy:SetScript("OnEscapePressed", copy.ClearFocus)
  copy:SetScript("OnEditFocusGained", copy.HighlightText)
  copy:SetScript("OnEnter", function(self) tipOn(self, { "TradeSkillMaster search", "Click, Ctrl+A, Ctrl+C, then paste into TradeSkillMaster's Shopping search." }) end)
  copy:SetScript("OnLeave", tipOff)
  -- the corner to drag for a bigger or smaller window
  local grip = CreateFrame("Button", nil, f)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -2, 2)
  grip:SetFrameLevel(level + 40)
  grip:SetScript("OnEnter", function(self) tipOn(self, { "Drag to resize" }) end)
  grip:SetScript("OnLeave", tipOff)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function() f:StartSizing("BOTTOMRIGHT") end)
  grip:SetScript("OnMouseUp", function()
    f:StopMovingOrSizing()
    remember(true)
    layout()
  end)
  f:SetScript("OnSizeChanged", function() layout() end)
  if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "SkillRouteWindow") end
  f:Hide()
  frame = f
end

-- Chat fallback when the window cannot be built on this client.
function W.print(profession)
  local Character = SkillRoute.Character
  local prof = Character.profession(profession) or Character.professions()[1]
  if not prof then return print(PREFIX .. "this character has no " .. Character.planned() .. ".") end
  local target = prof.cap > prof.skill and prof.cap or prof.skill
  SkillRoute.Run.plan(prof.name, target, function(plan, why)
    if not plan then return print(PREFIX .. tostring(why)) end
    print(PREFIX .. ("%s %d to %d. %s"):format(prof.name, prof.skill, target, SkillRoute.Enchanter.text()))
    for _, line in ipairs(View.lines(plan, { cap = prof.cap, leftOut = Character.leftOut(), recipeName = recipeName, knows = Character.knows })) do
      if line.kind ~= "gap" then print(line.left .. (line.right ~= "" and ("  " .. line.right) or "")) end
    end
    if plan.search then print(PREFIX .. "TradeSkillMaster search: " .. plan.search) end
  end)
end

-- view: "step" or "shop". Without one, Step when a profession window is open, else Shopping.
function W.open(profession, view)
  local built, problem = true, nil
  if not frame then built, problem = pcall(build) end
  if not built then
    SkillRoute.Log.fail("window", problem)
    frame, list, paneList = nil, nil, nil
    if SkillRouteWindow and SkillRouteWindow.Hide then pcall(SkillRouteWindow.Hide, SkillRouteWindow) end
    return W.print(profession)
  end
  -- one planner at a time (a newer plan cancels an older one): the full window takes over from the docked panel
  if SkillRoute.Dock and SkillRoute.Dock.shown() then SkillRoute.Dock.close() end
  if profession and profession ~= state.profession then state.profession, state.target, state.plan = profession, nil, nil end
  state.view = view or (SkillRoute.Character.openProfession() and "step" or "shop")
  state.selectedSpell = nil
  frame:Show()
  W.refresh(true)
end

-- Draws again from the plan already made, with the live skill (done steps fade at once).
function W.redraw()
  if frame and frame:IsShown() then draw() end
end

-- Bags changed: a kept route's amounts follow the mats held (Run.kept recounts), the steps stay.
local bagEvents = CreateFrame("Frame")
pcall(bagEvents.RegisterEvent, bagEvents, "BAG_UPDATE_DELAYED")
local function bagsChanged()
  if not (frame and frame:IsShown()) then return end
  local plan = state.plan
  local kept = plan and plan.routeId and SkillRoute.Run.kept(plan.profession, plan.target)
  local prof = kept and kept ~= plan and SkillRoute.Character.profession(plan.profession)
  if prof then pcall(show, kept, prof) end
end
bagEvents:SetScript("OnEvent", bagsChanged)
-- Syndicator's counts land a frame after the bag event: recount again once they do.
if SkillRoute.Stock and SkillRoute.Stock.onChange then SkillRoute.Stock.onChange(bagsChanged) end

function W.view() return state.view end
function W.selected() return state.selected end
function W.parts() return { name = head and head.name, meta = head and head.meta, banner = banner, better = better, bar = bar, list = list, pane = paneList, plan = state.plan } end

-- The log as text to copy out (click, Ctrl+A, Ctrl+C). Chat if the box cannot be built.
local logFrame
function W.showLog()
  local text = SkillRoute.Log.report()
  local ok, problem = pcall(function()
    if not logFrame then
      local f = CreateFrame("Frame", "SkillRouteLogWindow", UIParent)
      f:SetSize(680, 560)
      f:SetPoint("CENTER")
      f:SetFrameStrata("DIALOG")
      f:EnableMouse(true)
      local rock = f:CreateTexture(nil, "BACKGROUND", nil, -6)
      rock:SetAllPoints()
      file(rock, "Interface\\FrameGeneral\\UI-Background-Rock", true, { 0.09, 0.08, 0.07, 1 })
      local shade = solid(f, "BACKGROUND", { 0, 0, 0, 0.6 }, -5)
      shade:SetAllPoints()
      local chrome = CreateFrame("Frame", nil, f)
      chrome:SetAllPoints()
      chrome:SetFrameLevel((f:GetFrameLevel() or 1) + 10)
      if not nineSlice(chrome, "ButtonFrameTemplateNoPortrait", { "UI-Frame-Metal-CornerTopLeft", "UI-Frame-Metal-CornerTopRight",
        "UI-Frame-Metal-CornerBottomLeft", "UI-Frame-Metal-CornerBottomRight", "_UI-Frame-Metal-EdgeTop", "_UI-Frame-Metal-EdgeBottom",
        "!UI-Frame-Metal-EdgeLeft", "!UI-Frame-Metal-EdgeRight" }) then
        ring(chrome, 1, BRONZE)
        ring(chrome, 2, INK)
      end
      local head = chrome:CreateFontString(nil, "OVERLAY", "GameFontNormal")
      head:SetPoint("TOP", 0, -5)
      head:SetText("Skill Route log: Ctrl+A, Ctrl+C to copy. Nothing is sent anywhere.")
      local close = CreateFrame("Button", nil, chrome, "UIPanelCloseButton")
      close:SetPoint("TOPRIGHT", 1, 0)
      -- the stock button hides only its parent (the border frame); close the whole window
      close:SetScript("OnClick", function() f:Hide() end)
      -- the text scrolls inside the window: a scroll frame clips it to the window's edges.
      -- The game's scroll template brings a scroll bar (placed just right of the frame); without
      -- it, a plain scroll frame still clips and the mouse wheel scrolls it.
      local okTemplate, scroll = pcall(CreateFrame, "ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
      if not okTemplate or not scroll then
        scroll = CreateFrame("ScrollFrame", nil, f)
        scroll:EnableMouseWheel(true)
        scroll:SetScript("OnMouseWheel", function(self, delta)
          local range = self:GetVerticalScrollRange() or 0
          local y = (self:GetVerticalScroll() or 0) - delta * 40
          self:SetVerticalScroll(math.max(0, math.min(range, y)))
        end)
      end
      scroll:SetPoint("TOPLEFT", 14, -30)
      scroll:SetPoint("BOTTOMRIGHT", -36, 14)
      local box = CreateFrame("EditBox", nil, scroll)
      box:SetMultiLine(true)
      box:SetFontObject(GameFontHighlightSmall)
      box:SetAutoFocus(false)
      box:SetWidth(680 - 14 - 36)
      -- one Escape closes it: drop the keyboard focus as the window hides, so no second press is eaten
      box:SetScript("OnEscapePressed", function(self) self:ClearFocus() f:Hide() end)
      f:SetScript("OnHide", function() box:ClearFocus() end)
      scroll:SetScrollChild(box)
      f.box, f.scroll = box, scroll
      if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "SkillRouteLogWindow") end
      logFrame = f
    end
    logFrame.box:SetText(text)
    logFrame:Show()
    logFrame.box:SetFocus()
    logFrame.box:HighlightText()
  end)
  if not ok then
    SkillRoute.Log.fail("log window", problem)
    for line in text:gmatch("[^\n]+") do print(line) end
  end
end

function W.toggle(profession, view)
  if frame and frame:IsShown() and (not profession or profession == state.profession) then
    frame:Hide()
  else
    W.open(profession, view)
  end
end

function W.shown()
  return frame ~= nil and frame:IsShown()
end

-- The drawing pieces the docked panel (Dock.lua) shares with this window.
W.kit = {
  place = place, atlas = atlas, file = file, solid = solid, fade = fade, ring = ring, nineSlice = nineSlice,
  newList = newList, drawList = drawList, iconOf = iconOf, tipOn = tipOn, tipOff = tipOff, hex = hex,
  button = button, inset = inset, shopLines = shopLines, newDifficulty = newDifficulty, drawDifficulty = drawDifficulty,
  routeEnter = routeEnter, paneEnter = paneEnter, recipeName = recipeName,
  DIFFICULTY = DIFFICULTY, RANKS = RANKS, HELP = HELP, ROW = ROW, BRONZE = BRONZE, BRONZE_DIM = BRONZE_DIM, INK = INK,
}

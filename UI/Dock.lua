-- Dock.lua: Skill Route docked beside the profession window. The chosen design
-- (2026-12-14): flush on the right of whichever profession window is
-- showing (Naowh Forever's or the game's), as tall as it, moving and closing with it; Route, Step and
-- Shopping as tabs under it; one action line and the game's Craft row at the bottom.
-- Naowh Forever's window is only read for where its edges are (its global frame name); nothing of
-- it is touched. The full window (Window.lua) stays for the auction house and the minimap button.
SkillRoute = SkillRoute or {}
local R, View, W = SkillRoute.Rules, SkillRoute.View, SkillRoute.Window
local K = W.kit
local D = {}
SkillRoute.Dock = D

local GOLD, GREY, GREEN, RED, WHITE = "|cffffd100", "|cff999999", "|cff40ff40", "|cffff6060", "|cffffffff"
local DOCK_W, TAB_GAP, ACTION_H, BODY_TOP, HEAD_H = 820, 40, 76, 50, 112
-- the Route tab: the route list on the left, the selected step beside it (as Naowh's window)
local LIST_W = 530
local TILES, TILE_H = 8, 30
-- The profession windows to dock to, first found showing wins: Naowh Forever's sits over the
-- game's (which it keeps open at no alpha), so it is asked for first.
local HOSTS = { "NaowhForeverProfessions", "ProfessionsFrame", "TradeSkillFrame" }

local stepInset, moneyText
local frame, title, targetButton, gearButton, bar, routeInset, paneInset, list, pane, head, previewText, backButton
local better
local tiles, thenText, shopStep, shopAll, footer, copy, why, craftButton, allButton, choiceButton, count, tabs, menu, minus, plus
local layers = {}
local state = { tab = "route", shop = "step", collapsed = {} }

local function Character() return SkillRoute.Character end

-- Hosts ----------------------------------------------------------------------

local function host()
  for _, name in ipairs(HOSTS) do
    local f = _G[name]
    if type(f) == "table" and f.IsShown and f:IsShown() then return f end
  end
end
D.host = host

local function dockTo(h)
  state.host = h
  -- A window's art can reach past its frame (Naowh's title bar sits above it): match the edges
  -- you see, measured from where the art is, without touching it.
  local above, below = 0, 0
  local art = type(h.forever) == "table" and h.forever.GetTop and h.forever
  if art then
    local at, ht, ab, hb = art:GetTop(), h:GetTop(), art:GetBottom(), h:GetBottom()
    if at and ht and at > ht and at - ht < 80 then above = at - ht end
    if ab and hb and hb > ab and hb - ab < 40 then below = hb - ab end
  end
  frame:ClearAllPoints()
  -- the profession tabs hang off the host's right edge: leave them their room
  frame:SetPoint("TOPLEFT", h, "TOPRIGHT", TAB_GAP, above)
  frame:SetPoint("BOTTOMLEFT", h, "BOTTOMRIGHT", TAB_GAP, -below)
  frame:SetWidth(DOCK_W)
end

-- Bags and forms --------------------------------------------------------------

local function bags(item)
  local get = (C_Item and C_Item.GetItemCount) or GetItemCount
  if not get then return 0 end
  local ok, n = pcall(get, item)
  return ok and n or 0
end

local function druid()
  if not UnitClass then return false end
  local _, class = UnitClass("player")
  return class == "DRUID"
end

local function inForm()
  return druid() and GetShapeshiftForm ~= nil and (GetShapeshiftForm() or 0) > 0
end

local function inCombat() return InCombatLockdown ~= nil and InCombatLockdown() end

-- Crafting --------------------------------------------------------------------
-- One click is one batch, as the game's own Create and Create All: C_TradeSkillUI.CraftRecipe with a
-- count. A druid in a form cannot craft, and only secure code can leave a form, so for a druid in a
-- form a secure layer over each button runs /cancelform and then the craft, in the same click.

-- The batch Craft or Craft All started: stopped once the skill reaches the step's end (or the rank
-- cap), so no mats go on crafts that can no longer give a point on this step. Over when all its
-- crafts are done or the profession window closes, so a craft started elsewhere is never stopped.
local batch

local function craft(all)
  local a = state.action
  if not (a and a.craft and C_TradeSkillUI and C_TradeSkillUI.CraftRecipe) then return end
  local n = all and a.all or math.max(1, math.min(tonumber(count:GetText()) or a.count, a.can))
  local ok, problem = pcall(C_TradeSkillUI.CraftRecipe, a.spell, n)
  if ok then
    SkillRoute.Log.add("craft", ("recipe %s x%d"):format(tostring(a.spell), n))
    -- making a step's mat first is not stopped at the step's end: the step itself has not started
    batch = n > 1 and { spell = a.spell, left = n, stop = a.make and math.huge or a.stop, profession = state.profession } or nil
  else
    SkillRoute.Log.fail("craft", problem)
  end
end
D.craft = craft

-- How this profession can make a mat, when a known recipe makes it: { spell, name, makes, reagents,
-- cost (copper a unit to make), buy = fn(units) (copper to buy them at the auction house), cast (ms a
-- craft), points (it still gives a point at skill) }, or nil. The plan's own way first; else any
-- known recipe here, so making stays a choice when the plan buys it. nil once the player chose to buy.
function D.maker(planner, profession, item, skill)
  if SkillRoute.Run.chose(profession, item) then return nil end
  local mine = {}
  for _, r in ipairs(planner.recipes[profession] or {}) do mine[r] = true end
  local function usable(r)
    return r and r.creates and mine[r] and (r.source == "auto" or Character().knows(r.spell))
  end
  local cost, how, recipe = planner:acquire(item)
  if how ~= "craft" or not usable(recipe) then
    recipe, cost = nil, nil
    for _, r in ipairs(planner.makers[item] or {}) do
      if usable(r) then
        local c = planner:matsCost(r, { [item] = true }) / r.creates[2]
        if c < math.huge and (not cost or c < cost) then recipe, cost = r, c end
      end
    end
    if not recipe then return nil end
  end
  local cast = Character().castTime and Character().castTime(recipe.spell)
  return { spell = recipe.spell, name = planner:name(item), makes = recipe.creates[2], reagents = recipe.reagents,
    cost = cost, buy = function(units) return planner:buyTotal(item, units) end, cast = cast,
    points = skill ~= nil and planner:chance(recipe, skill) > 0 }
end

-- A craft finished (UNIT_SPELLCAST_SUCCEEDED for the player).
function D.crafted(spell)
  if batch and spell == batch.spell then
    batch.left = batch.left - 1
    if batch.left <= 0 then batch = nil end
  end
end

-- The profession window closed: the batch is over.
function D.batchOver() batch = nil end

-- The skill moved: stop the batch once it reaches the step's end.
function D.checkStop()
  if not batch then return end
  local prof = Character().profession(batch.profession)
  if not (prof and prof.skill >= batch.stop) then return end
  local stop = C_TradeSkillUI and C_TradeSkillUI.StopRecipeRepeat or StopTradeSkillRepeat
  local left = batch.left
  batch = nil
  if not stop then
    SkillRoute.Log.fail("auto-stop", "the game has no way to stop a craft batch")
    return
  end
  local ok, problem = pcall(stop)
  if ok then
    SkillRoute.Log.add("craft", ("stopped at %d, the step's end, with %d crafts left"):format(prof.skill, left))
  else
    SkillRoute.Log.fail("auto-stop", problem)
  end
end

local function formLayer(button, all)
  local ok, l = pcall(CreateFrame, "Button", nil, UIParent, "SecureActionButtonTemplate")
  if not ok or not l then return end
  l:SetAttribute("type", "macro")
  l:SetAttribute("macrotext", "/cancelform")
  l:SetAttribute("useOnKeyDown", false)
  l:RegisterForClicks("LeftButtonUp", "LeftButtonDown")
  -- the secure click acts on the mouse-up only, so the craft does too
  l:SetScript("PostClick", function(_, _, down) if not down then craft(all) end end)
  pcall(l.SetPropagateMouseMotion, l, true)
  l:Hide()
  layers[#layers + 1] = { layer = l, button = button }
end

-- Puts the layers over the buttons when a druid in a form can craft; never in combat, when secure
-- frames cannot move. Hidden and unhooked as combat starts (PLAYER_REGEN_DISABLED, still allowed).
local function syncLayers()
  if inCombat() then return end
  local on = frame and frame:IsShown() and state.action and state.action.craft and inForm()
  for _, l in ipairs(layers) do
    l.layer:ClearAllPoints()
    if on then
      l.layer:SetAllPoints(l.button)
      l.layer:SetFrameStrata("DIALOG")
      l.layer:Show()
    else
      l.layer:Hide()
    end
  end
end

local function dropLayers()
  for _, l in ipairs(layers) do
    l.layer:Hide()
    l.layer:ClearAllPoints()
  end
end

-- Lines ------------------------------------------------------------------------

-- The route with the step the player is on marked, and each trainer visit as its own row.
local function routeLines(plan, skill)
  local out = {}
  if not plan then
    out[1] = { kind = "text", left = GREY .. (state.message or "") .. "|r", small = true }
    return out
  end
  out[#out + 1] = View.priceLine(plan, time and time())
  local by = { route = {}, patterns = {}, out = {} }
  for _, l in ipairs(state.lines or {}) do
    if by[l.panel] and l.kind ~= "head" and l.kind ~= "gap" then table.insert(by[l.panel], l) end
  end
  local function group(key, name, summary, entries)
    local open = not state.collapsed[key]
    out[#out + 1] = { kind = "group", key = key, left = name, open = open, cells = { { GREY .. summary .. "|r", 170 } } }
    if open then
      for _, e in ipairs(entries) do out[#out + 1] = e end
    end
  end
  local crafts, steps = 0, {}
  for _, l in ipairs(by.route) do
    if l.rank then
      local rank = K.RANKS[l.rank]
      steps[#steps + 1] = { kind = "train", left = GOLD .. ("Train %s %s"):format(rank.name, state.profession or "") .. "|r",
        pre = GREY .. ("  at %d"):format(l.rank) .. "|r", icon = "Interface\\Icons\\INV_Misc_Book_09",
        tip = { "Train " .. rank.name, ("From skill %d, needs level %d. Skill stops at %d until then."):format(rank.from, rank.level, l.rank) } }
    elseif l.kind == "step" then
      local row = l.row
      if not row.bought then crafts = crafts + row.avg end
      local diff = View.difficulty(l.recipe, skill)
      local name = (diff and K.hex(K.DIFFICULTY[diff]) or WHITE) .. row.name .. "|r"
      local range = row.bought and ("at %d"):format(row.from) or ("%d to %d"):format(row.from, row.to)
      local now = l.index == state.now
      local tip = {}
      for i, t in ipairs(l.tip or {}) do tip[i] = t end
      if l.needsPattern then tip[#tip + 1] = "Needs a pattern first (see Patterns)." end
      if now then tip[#tip + 1] = "You are on this step. Craft makes it." end
      steps[#steps + 1] = { kind = "step", left = name, spell = l.spell, tip = tip, item = l.item, index = l.index,
        pre = (now and (GOLD .. "> |r") or "  ") .. GREY .. range .. "|r", preW = 84,
        cells = (function()
          local c = { { GREY .. "x" .. row.avg .. "|r", 34 } }
          for _, cell in ipairs(View.craftCells(row, l.recipe, skill, plan.planner)) do c[#c + 1] = cell end
          return c
        end)(),
        done = View.done(row, skill), selected = state.selected == l.index }
    else
      steps[#steps + 1] = { kind = "text", left = l.left, tip = l.tip, small = true }
    end
  end
  if #steps > 0 then table.insert(steps, 1, { kind = "cols", left = GREY .. "Step|r", small = true, cells = View.craftHeads({ "", 34 }) }) end
  table.insert(steps, 1, View.choiceLine(plan, "dock"))
  group("route", "Route", View.routeHead(plan, crafts), steps)
  local patterns = {}
  for _, l in ipairs(by.patterns) do
    if l.kind == "pattern" then
      patterns[#patterns + 1] = { kind = "pattern", left = l.name, tip = l.tip, item = l.item,
        cells = { { R.money(l.pattern.price), 62 } } }
    end
  end
  local n, counts = #(plan.patterns or {}), plan.patternCounts
  group("patterns", "Patterns", n > 0 and ("%d to get, %s"):format(n, R.money(plan.money.patterns or 0))
    or (counts and "none worth buying" or "none"), patterns)
  local outs = {}
  for _, l in ipairs(by.out) do
    outs[#outs + 1] = { kind = "out", left = l.left, spell = l.spell, cells = { { GREY .. "put back|r", 60 } } }
  end
  group("out", "Left out", tostring(#outs), outs)
  return out
end

-- What the step the player is on still needs, ticked as it reaches the bags.
local function stepShopLines(plan)
  local out = {}
  local a, row = state.action, plan and state.now and plan.rows[state.now]
  if not (row and a and a.left) then
    out[1] = { kind = "text", left = GREY .. "Nothing to get for the step you are on.|r" }
    return out
  end
  out[#out + 1] = View.priceLine(plan, time and time())
  out[#out + 1] = { kind = "head", left = ("For %s to %d"):format(row.name, a.stop) }
  out[#out + 1] = { kind = "text", small = true, left = GREY .. "Ticks itself as each reaches your bags.|r" }
  local where = {}
  for _, b in ipairs(plan.total.buys or {}) do where[b.item] = b.how == "vendor" and "vendor" or "auction house" end
  for _, mat in ipairs(row.mats or {}) do
    local need, have = a.left * mat.count, bags(mat.item)
    local ok = have >= need
    out[#out + 1] = { kind = "item", item = mat.item, left = (ok and (GREEN .. "[x]|r ") or "[  ] ") .. mat.name,
      cells = { { (ok and GREEN or RED) .. have .. "/" .. need .. "|r", 70 }, { GREY .. (ok and "in bags" or (where[mat.item] or "")) .. "|r", 100 } } }
  end
  return out
end

-- Drawing ----------------------------------------------------------------------

local draw, layout

local function setTab(tab)
  if tab == "step" then tab = "route" end -- Step is part of the Route tab (0.21.0)
  state.tab = tab
  if menu then menu:Hide() end
  pane.offset = 0
  draw()
end

local function selectTabs()
  local index = ({ route = 1, step = 1, shop = 2 })[state.tab]
  if PanelTemplates_SetTab and frame.numTabs then
    pcall(PanelTemplates_SetTab, frame, index)
  end
  for i, t in ipairs(tabs) do
    if i == index then t:LockHighlight() else t:UnlockHighlight() end
  end
end

local function drawBar(skill, cap, lo, hi, width)
  if hi <= lo then hi = lo + 1 end
  bar.status:SetMinMaxValues(lo, hi)
  bar.status:SetValue(math.max(lo, math.min(hi, skill)))
  if cap and cap > lo and cap < hi then
    bar.cap:ClearAllPoints()
    local x = math.floor((cap - lo) / (hi - lo) * width)
    bar.cap:SetPoint("TOPLEFT", bar, "TOPLEFT", x, 2)
    bar.cap:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", x, -2)
    bar.cap:Show()
  else
    bar.cap:Hide()
  end
end

local function drawStep(plan, skill)
  local index = state.selected
  local row = plan and index and plan.rows[index]
  local previewing = row ~= nil and state.now ~= nil and index ~= state.now
  state.previewing = previewing
  for _, t in ipairs(tiles) do t:Hide() end
  if not row then
    head.icon:Hide()
    head.name:SetText(GOLD .. (plan and "No step" or "Skill Route") .. "|r")
    head.meta:SetText(GREY .. (state.message or "") .. "|r")
    head.diff:Hide()
    thenText:SetText("")
    moneyText:SetText("")
    state.headRecipe = nil
    return
  end
  local recipe = plan.steps[index] and plan.steps[index].recipe
  local icon = K.iconOf(row.icon)
  if icon then head.icon:SetTexture(icon) head.icon:Show() else head.icon:Hide() end
  state.headItem = row.icon
  local diff = not row.bought and View.difficulty(recipe, skill)
  head.name:SetText((diff and K.hex(K.DIFFICULTY[diff]) or GOLD) .. row.name .. "|r")
  local learned = row.source == "auto" or Character().knows(row.spell)
  local where = row.bought and "Bought once and kept" or learned and "Known"
    or (row.far and ("Learn at %d from the %s"):format(row.learn, row.far)) or ("Learn at %d (%s)"):format(row.learn, row.source)
  local a = state.action
  local make
  if not previewing and a and a.left then
    make = ("%d crafts left to %d"):format(a.left, a.stop)
  else
    make = row.exact and ("make %d"):format(row.avg) or ("make about %d"):format(row.avg)
  end
  head.meta:SetText(row.bought and ("%s, at skill %d"):format(where, row.from) or ("%s, %d to %d, %s"):format(where, row.from, row.to, make))
  state.headRecipe = not row.bought and recipe or nil
  -- reagent tiles: for the step you are on, bags against what reaching its end (or the cap) takes;
  -- for a step ahead, what you and your alts hold against what the whole step takes
  local mats = {}
  if not previewing and a and a.left then
    for _, m in ipairs(row.mats or {}) do
      mats[#mats + 1] = { item = m.item, name = m.name, have = bags(m.item), need = a.left * m.count }
    end
  else
    for _, m in ipairs(View.mats(plan, index, state.held)) do
      mats[#mats + 1] = { item = m.item, name = m.name, have = R.ceil(m.have), need = R.ceil(m.need) }
    end
  end
  for i, m in ipairs(mats) do
    local t = tiles[i]
    if not t then break end
    t.item = m.item
    local ti = K.iconOf(m.item)
    if ti then t.icon:SetTexture(ti) t.icon:Show() else t.icon:Hide() end
    t.name:SetText(m.name)
    t.count:SetText(((m.have < m.need) and RED or WHITE) .. m.have .. "/" .. m.need .. "|r")
    t:Show()
  end
  state.tileCount = #mats
  local back = View.back(plan, index)
  thenText:SetText(GREY .. "Then:|r " .. (row.what or "") .. (back > 0 and (GREY .. "  (about " .. R.money(back) .. " back)|r") or ""))
  moneyText:SetText(View.craftMoney(row, recipe, skill, plan.planner))
end

function layout()
  if not frame then return end
  local w = DOCK_W
  local h = frame:GetHeight()
  if not h or h < 300 then h = state.host and state.host.GetHeight and state.host:GetHeight() or 0 end
  if not h or h < 300 then h = 600 end
  K.place(bar, frame, 12, 28, w - 24, 16)
  local bodyH = h - BODY_TOP - ACTION_H - 6
  K.place(routeInset, frame, 8, BODY_TOP, LIST_W, bodyH)
  K.place(stepInset, frame, 8 + LIST_W + 4, BODY_TOP, w - 20 - LIST_W, bodyH)
  K.place(paneInset, frame, 8, BODY_TOP, w - 16, bodyH)
  K.place(list, routeInset, 4, 4, LIST_W - 8, bodyH - 8)
  local inner = w - 16
  local route, shop = state.tab ~= "shop", state.tab == "shop"
  local step = route
  routeInset:SetShown(route)
  stepInset:SetShown(route)
  paneInset:SetShown(shop)
  head:SetShown(step)
  thenText:SetShown(step)
  moneyText:SetShown(step)
  previewText:SetShown(step and state.previewing == true)
  backButton:SetShown(step and state.previewing == true)
  shopStep:SetShown(shop)
  shopAll:SetShown(shop)
  pane:SetShown(shop)
  footer:SetShown(shop and state.shop == "all")
  -- the reagent tiles belong to the Step tab only
  for i, t in ipairs(tiles) do t:SetShown(step and i <= (state.tileCount or 0)) end
  if step then
    -- the step beside the list: one mat to a line, then the Then line and the money per craft
    local sw = w - 20 - LIST_W
    local top = state.previewing and 24 or 0
    K.place(previewText, stepInset, 12, 8, sw - 112, 28)
    backButton:ClearAllPoints()
    backButton:SetPoint("TOPRIGHT", stepInset, "TOPRIGHT", -8, -4)
    K.place(head, stepInset, 0, top, sw, HEAD_H)
    K.drawDifficulty(head.diff, state.headRecipe, state.skill or 0, sw - 48, state.plan and state.plan.planner and state.plan.planner.odds)
    for i, t in ipairs(tiles) do
      K.place(t, stepInset, 10, top + HEAD_H + (i - 1) * (TILE_H + 4), sw - 20, TILE_H)
    end
    local y = top + HEAD_H + (state.tileCount or 0) * (TILE_H + 4) + 8
    K.place(thenText, stepInset, 12, y, sw - 24, 40)
    K.place(moneyText, stepInset, 12, y + 46, sw - 24, 110)
  elseif shop then
    shopStep:ClearAllPoints()
    shopStep:SetPoint("TOPLEFT", paneInset, "TOPLEFT", 8, -6)
    shopAll:ClearAllPoints()
    shopAll:SetPoint("LEFT", shopStep, "RIGHT", 4, 0)
    local footH = state.shop == "all" and 30 or 0
    K.place(pane, paneInset, 8, 34, inner - 14, bodyH - 34 - footH - 4)
    K.place(footer, paneInset, 0, bodyH - 30, inner, 30)
    copy:SetWidth(math.max(80, inner - 110))
  end
  if shop then K.drawList(pane) end
  K.drawList(list)
end

function draw()
  if not frame then return end
  local Char = Character()
  local prof = state.profession and Char.profession(state.profession)
  local plan = state.plan
  local skill = prof and prof.skill or 0
  state.skill = skill
  if plan then
    local now = View.firstOpen(plan.rows, skill)
    -- the view follows the step you are on unless you are looking at another one
    if state.selected == nil or state.selected == state.now or not plan.rows[state.selected] then state.selected = now end
    state.now = now
  else
    state.now = nil
  end
  title:SetText(prof and ("Skill Route: " .. prof.name) or "Skill Route")
  local found = prof and SkillRoute.Run.betterText(plan)
  better:SetText(found and (GREEN .. found .. "|r") or "")
  targetButton:SetText(("Target: %d"):format(state.target or 0))
  -- the skill bar: where you are against the target, a red line at the rank cap
  if prof then
    local text = ("%d / %d"):format(skill, state.target or prof.cap)
    if prof.cap < (state.target or prof.cap) then text = text .. (", cap %d until you train"):format(prof.cap) end
    if plan then text = text .. (", %d steps"):format(#plan.rows) end
    -- the route is kept from where it was made: say so once the skill has moved on (Refresh replans)
    local at = plan and (plan.plannedAt or plan.start)
    if at and skill > at then text = text .. (", planned at %d"):format(at) end
    bar.text:SetText(text)
    drawBar(skill, prof.cap, 0, state.target or prof.cap, DOCK_W - 26)
  else
    bar.text:SetText("")
  end
  -- the action line and the Craft row, always for the step you are on
  local row = plan and state.now and plan.rows[state.now]
  state.action = prof and View.action({ row = row, recipe = row and plan.steps[state.now] and plan.steps[state.now].recipe,
    skill = skill, cap = prof.cap, profession = prof.name, learned = row and (row.source == "auto" or Char.knows(row.spell)),
    open = Char.openProfession(), bags = bags, elsewhere = SkillRoute.Stock and SkillRoute.Stock.elsewhere, inForm = inForm(), odds = plan and plan.planner and plan.planner.odds,
    maker = plan and plan.planner and prof and function(item) return D.maker(plan.planner, prof.name, item, skill) end,
    chose = prof and function(item) return SkillRoute.Run.chose(prof.name, item) end })
    or { kind = "none", text = state.message or "" }
  local a = state.action
  why:SetText(a.text or "")
  craftButton:SetEnabled(a.craft == true)
  allButton:SetEnabled(a.craft == true)
  if a.choice then
    choiceButton:SetText(a.choice.to == "buy" and "Buy instead" or "Make instead")
    choiceButton:Show()
  else
    choiceButton:Hide()
  end
  local key = tostring(a.spell) .. ":" .. tostring(a.count)
  if key ~= state.countKey and not (count.HasFocus and count:HasFocus()) then
    count:SetText(tostring(a.count or 0))
    state.countKey = key
  end
  list.lines = routeLines(plan, skill)
  if state.tab ~= "shop" then
    drawStep(plan, skill)
  elseif state.tab == "shop" then
    if state.shop == "step" then shopStep:LockHighlight() shopAll:UnlockHighlight() else shopAll:LockHighlight() shopStep:UnlockHighlight() end
    pane.lines = state.shop == "step" and stepShopLines(plan) or K.shopLines(plan, state.lines, state.message)
  end
  selectTabs()
  layout()
  syncLayers()
end

-- Planning ---------------------------------------------------------------------

local function show(plan, prof)
  local Char = Character()
  state.plan, state.message = plan, nil
  state.held = plan.inputs and plan.inputs.held or {}
  state.lines = View.lines(plan, { cap = prof.cap, leftOut = Char.leftOut(), recipeName = K.recipeName,
    holders = SkillRoute.Stock.holdersText, knows = Char.knows })
  copy:SetText(plan.search or "")
  pcall(copy.SetCursorPosition, copy, 0)
  state.selected, state.now = nil, nil
  draw()
end

-- keep = true (a skill-up, the window opening): reuse this session's route for the profession and
-- target when there is one; the steps change only on Refresh, a new target, or leaving a recipe out.
function D.refresh(keep)
  if not (frame and frame:IsShown()) then return end
  local Char = Character()
  local prof = state.profession and Char.profession(state.profession)
  if not prof then
    state.plan, state.message = nil, "This character has no " .. Char.planned() .. "."
    return draw()
  end
  -- reopening: keep the target this session's route (or the one saved before a /reload) was made for
  local last = keep and not state.target and SkillRoute.Run.restore(prof.name)
  if last and last.target > prof.skill then state.target = last.target end
  if not state.target or state.target <= prof.skill then
    state.target = prof.cap > prof.skill and prof.cap or nil
    for _, cap in ipairs(Char.RANK_CAPS) do
      if not state.target and cap > prof.skill then state.target = cap end
    end
    state.target = state.target or prof.skill
  end
  local kept = keep and SkillRoute.Run.kept(prof.name, state.target)
  if kept then
    if kept == state.plan then return draw() end
    return show(kept, prof)
  end
  if state.plan and (state.plan.profession ~= prof.name or state.plan.target ~= state.target) then
    state.plan, state.message = nil, "Planning..."
  end
  if not state.plan then state.message = "Planning..." end
  draw()
  -- why a new route is made, in the log: a skill-up or reopening should only plan when no route is kept
  do
    local last = SkillRoute.Run.last[prof.name]
    SkillRoute.Log.add("replan", ("%s %s to %d: %s, kept %s"):format("dock", prof.name, state.target or 0,
      keep and "kept route wanted" or "asked (Refresh, target or leave-out)",
      last and ("%s to %s (%s)"):format(tostring(last.start), tostring(last.target), tostring(last.profession)) or "none"))
  end
  SkillRoute.Run.plan(prof.name, state.target, function(plan, why_)
    if not (frame and frame:IsShown()) then return end
    if not plan then
      state.plan, state.message = nil, RED .. tostring(why_) .. "|r"
      copy:SetText("")
      return draw()
    end
    show(plan, prof)
  end)
end

function D.redraw()
  if frame and frame:IsShown() then
    -- the host can change under us (Naowh Forever's window shows a moment after the game's),
    -- and its art is only measurable once it is laid out: dock again each time
    local h = host()
    if h then dockTo(h) end
    draw()
  end
end

-- Building ---------------------------------------------------------------------

-- A small menu of buttons under its owner: the target picker and the gear menu.
local function showMenu(owner, items)
  if not menu then
    menu = CreateFrame("Frame", "SkillRouteDockMenu", frame)
    menu:SetFrameStrata("DIALOG")
    menu:EnableMouse(true)
    local bg = K.solid(menu, "BACKGROUND", { 0.05, 0.04, 0.03, 0.96 })
    bg:SetAllPoints()
    K.ring(menu, 0, { K.BRONZE[1], K.BRONZE[2], K.BRONZE[3], 1 })
    menu.buttons = {}
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "SkillRouteDockMenu") end
  end
  if menu:IsShown() and menu.owner == owner then return menu:Hide() end
  for i, item in ipairs(items) do
    local b = menu.buttons[i]
    if not b then
      b = K.button(menu, "", 124, nil)
      menu.buttons[i] = b
    end
    b:SetText(item[1])
    b:SetScript("OnClick", function()
      menu:Hide()
      item[2]()
    end)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", 6, -6 - (i - 1) * 24)
    if item.on then b:LockHighlight() else b:UnlockHighlight() end
    b:Show()
  end
  for i = #items + 1, #menu.buttons do menu.buttons[i]:Hide() end
  menu:SetSize(136, 12 + #items * 24)
  menu:ClearAllPoints()
  menu:SetPoint("TOPRIGHT", owner, "BOTTOMRIGHT", 0, -2)
  menu.owner = owner
  menu:Show()
end

local function targetMenu()
  local prof = state.profession and Character().profession(state.profession)
  local items = {}
  for _, cap in ipairs(Character().RANK_CAPS) do
    if prof and cap > prof.skill then
      items[#items + 1] = { ("Target: %d"):format(cap), function()
        state.target = cap
        D.refresh()
      end, on = cap == state.target }
    end
  end
  showMenu(targetButton, items)
end

local function gearMenu()
  showMenu(gearButton, {
    { "Refresh", function() D.refresh() end },
    { "Full window", function()
      -- one planner at a time: the full window takes over until the profession window opens again
      local profession = state.profession
      D.close()
      W.open(profession, "step")
    end },
    { "Log", function() W.showLog() end },
    { "Settings", function() SkillRoute.Settings.open() end },
    { "How it plans", function()
      if not GameTooltip then return end
      GameTooltip:SetOwner(gearButton, "ANCHOR_LEFT")
      GameTooltip:AddLine(K.HELP[1])
      for i = 2, #K.HELP do GameTooltip:AddLine(K.HELP[i], 1, 1, 1, true) end
      GameTooltip:Show()
    end },
  })
end

local function routeClick(self, button)
  local line = self.line
  if not line then return end
  if line.kind == "group" then
    state.collapsed[line.key] = not state.collapsed[line.key] or nil
    draw()
  elseif line.kind == "step" and button == "RightButton" then
    if line.spell then
      Character().leaveOut(line.spell)
      SkillRoute.Log.add("left out", "recipe " .. tostring(line.spell))
      D.refresh()
    end
  elseif line.kind == "step" then
    state.selected = line.index
    draw()
  elseif line.kind == "out" and line.spell then
    Character().putBack(line.spell)
    D.refresh()
  end
end

local function newTile(parent)
  local t = CreateFrame("Frame", nil, parent)
  local bg = K.solid(t, "BACKGROUND", { 0.07, 0.05, 0.035, 0.9 })
  bg:SetAllPoints()
  K.ring(t, 0, { K.BRONZE_DIM[1], K.BRONZE_DIM[2], K.BRONZE_DIM[3], 0.8 })
  t.icon = t:CreateTexture(nil, "ARTWORK")
  t.icon:SetSize(TILE_H - 6, TILE_H - 6)
  t.icon:SetPoint("LEFT", 3, 0)
  t.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  t.count = t:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  t.count:SetPoint("RIGHT", -6, 0)
  t.count:SetJustifyH("RIGHT")
  t.name = t:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  t.name:SetPoint("LEFT", TILE_H + 2, 0)
  t.name:SetPoint("RIGHT", t.count, "LEFT", -4, 0)
  t.name:SetJustifyH("LEFT")
  pcall(t.name.SetWordWrap, t.name, false)
  t:EnableMouse(true)
  t:SetScript("OnEnter", function(self)
    if not self.item then return end
    self.entry = { item = self.item, left = "" }
    K.paneEnter(self)
  end)
  t:SetScript("OnLeave", K.tipOff)
  t:Hide()
  return t
end

local function build()
  local f = CreateFrame("Frame", "SkillRouteDock", UIParent)
  f:SetSize(DOCK_W, 600)
  f:SetPoint("CENTER")
  f:SetFrameStrata("HIGH")
  f:EnableMouse(true)
  frame = f
  local level = f:GetFrameLevel() or 1
  local rock = f:CreateTexture(nil, "BACKGROUND", nil, -6)
  rock:SetPoint("TOPLEFT", 2, -21)
  rock:SetPoint("BOTTOMRIGHT", -2, 2)
  K.file(rock, "Interface\\FrameGeneral\\UI-Background-Rock", true, { 0.09, 0.08, 0.07, 1 })
  local shade = K.solid(f, "BACKGROUND", { 0, 0, 0, 0.5 }, -5)
  shade:SetPoint("TOPLEFT", 2, -21)
  shade:SetPoint("BOTTOMRIGHT", -2, 2)
  -- the game's frame without a portrait: a panel that belongs to the window beside it
  local chrome = CreateFrame("Frame", nil, f)
  chrome:SetAllPoints()
  chrome:SetFrameLevel(level + 20)
  if not K.nineSlice(chrome, "ButtonFrameTemplateNoPortrait", { "UI-Frame-Metal-CornerTopLeft", "UI-Frame-Metal-CornerTopRight",
    "UI-Frame-Metal-CornerBottomLeft", "UI-Frame-Metal-CornerBottomRight", "_UI-Frame-Metal-EdgeTop", "_UI-Frame-Metal-EdgeBottom",
    "!UI-Frame-Metal-EdgeLeft", "!UI-Frame-Metal-EdgeRight" }) then
    local band = chrome:CreateTexture(nil, "BACKGROUND")
    band:SetPoint("TOPLEFT", 0, 0)
    band:SetPoint("TOPRIGHT", 0, 0)
    band:SetHeight(21)
    K.fade(band, "VERTICAL", { 0.16, 0.14, 0.11, 1 }, { 0.08, 0.07, 0.06, 1 })
    K.ring(chrome, 2, K.INK)
    K.ring(chrome, 1, K.BRONZE)
    K.ring(chrome, 0, { 0.43, 0.32, 0.15, 1 })
  end
  local top = CreateFrame("Frame", nil, f)
  top:SetAllPoints()
  top:SetFrameLevel(level + 30)
  title = top:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 12, -5)
  title:SetPoint("TOPRIGHT", -140, -5)
  title:SetJustifyH("LEFT")
  pcall(title.SetWordWrap, title, false)
  -- a better route found in the background (Run.scout): said here, never switched to
  better = top:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  better:SetPoint("TOPLEFT", 220, -7)
  better:SetPoint("TOPRIGHT", -140, -7)
  better:SetJustifyH("RIGHT")
  pcall(better.SetWordWrap, better, false)
  local close = CreateFrame("Button", nil, top, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 1, 0)
  close:SetScript("OnClick", function() D.close() end)
  gearButton = K.button(top, "...", 26, gearMenu)
  gearButton:SetHeight(18)
  gearButton:SetPoint("TOPRIGHT", -26, -2)
  gearButton:SetScript("OnEnter", function(self) K.tipOn(self, { "Skill Route", "Refresh, the full window, the log, and how it plans." }) end)
  gearButton:SetScript("OnLeave", K.tipOff)
  targetButton = K.button(top, "Target", 84, targetMenu)
  targetButton:SetHeight(18)
  targetButton:SetPoint("RIGHT", gearButton, "LEFT", -2, 0)
  -- the skill bar, with a red line at the rank cap
  bar = CreateFrame("Frame", nil, f)
  local barBg = K.solid(bar, "BACKGROUND", { 0, 0, 0, 0.7 })
  barBg:SetAllPoints()
  K.ring(bar, 0, { 0, 0, 0, 1 })
  K.ring(bar, 1, { K.BRONZE_DIM[1], K.BRONZE_DIM[2], K.BRONZE_DIM[3], 1 })
  bar.status = CreateFrame("StatusBar", nil, bar)
  bar.status:SetPoint("TOPLEFT", 1, -1)
  bar.status:SetPoint("BOTTOMRIGHT", -1, 1)
  if not pcall(bar.status.SetStatusBarTexture, bar.status, "Interface\\TargetingFrame\\UI-StatusBar") then
    pcall(bar.status.SetStatusBarTexture, bar.status, "Interface\\Buttons\\WHITE8x8")
  end
  bar.status:SetStatusBarColor(0.25, 0.25, 0.75)
  local over = CreateFrame("Frame", nil, bar)
  over:SetAllPoints()
  over:SetFrameLevel((bar.status:GetFrameLevel() or level) + 2)
  bar.cap = K.solid(over, "OVERLAY", { 1, 0.25, 0.2, 1 })
  bar.cap:SetWidth(2)
  bar.cap:Hide()
  bar.text = over:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  bar.text:SetPoint("CENTER", 0, 0)
  -- Route tab
  routeInset = K.inset(f)
  list = K.newList(routeInset, "line", K.routeEnter, routeClick)
  -- the step beside the list (Route tab)
  stepInset = K.inset(f)
  head = CreateFrame("Frame", nil, stepInset)
  head.icon = head:CreateTexture(nil, "ARTWORK")
  head.icon:SetSize(40, 40)
  head.icon:SetPoint("TOPLEFT", 14, -12)
  head.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  local hover = CreateFrame("Frame", nil, head)
  hover:SetAllPoints(head.icon)
  hover:EnableMouse(true)
  hover:SetScript("OnEnter", function(self)
    if not state.headItem then return end
    self.entry = { item = state.headItem, left = "" }
    K.paneEnter(self)
  end)
  hover:SetScript("OnLeave", K.tipOff)
  head.name = head:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  head.name:SetPoint("TOPLEFT", 64, -14)
  head.name:SetPoint("RIGHT", -12, 0)
  head.name:SetJustifyH("LEFT")
  head.meta = head:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  head.meta:SetPoint("TOPLEFT", 64, -38)
  head.meta:SetPoint("RIGHT", -12, 0)
  head.meta:SetJustifyH("LEFT")
  head.diff = K.newDifficulty(head)
  previewText = stepInset:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  previewText:SetJustifyH("LEFT")
  previewText:SetText(GREY .. "Looking ahead. Craft still makes the step you are on.|r")
  backButton = K.button(stepInset, "Back to now", 96, function()
    state.selected = state.now
    draw()
  end)
  backButton:SetHeight(18)
  tiles = {}
  for i = 1, TILES do tiles[i] = newTile(stepInset) end
  thenText = stepInset:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  thenText:SetJustifyH("LEFT")
  thenText:SetJustifyV("TOP")
  moneyText = stepInset:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  moneyText:SetJustifyH("LEFT")
  moneyText:SetJustifyV("TOP")
  -- Shopping tab
  paneInset = K.inset(f)
  shopStep = K.button(paneInset, "This step", 86, function()
    state.shop = "step"
    draw()
  end)
  shopAll = K.button(paneInset, "Whole route", 96, function()
    state.shop = "all"
    draw()
  end)
  pane = K.newList(paneInset, "entry", K.paneEnter, function() end)
  footer = CreateFrame("Frame", nil, paneInset)
  local copyLabel = footer:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  copyLabel:SetPoint("LEFT", 12, 0)
  copyLabel:SetText("TSM search:")
  copy = CreateFrame("EditBox", nil, footer, "InputBoxTemplate")
  copy:SetHeight(20)
  copy:SetPoint("LEFT", copyLabel, "RIGHT", 12, 0)
  copy:SetAutoFocus(false)
  copy:SetScript("OnEscapePressed", copy.ClearFocus)
  copy:SetScript("OnEditFocusGained", copy.HighlightText)
  -- the action line and the game's Craft row: Craft All, count, Craft
  local action = CreateFrame("Frame", nil, f)
  action:SetPoint("BOTTOMLEFT", 10, 6)
  action:SetPoint("BOTTOMRIGHT", -10, 6)
  action:SetHeight(ACTION_H)
  why = action:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  why:SetPoint("TOPLEFT", 2, -2)
  why:SetPoint("TOPRIGHT", -2, -2)
  why:SetJustifyH("LEFT")
  why:SetJustifyV("TOP")
  why:SetHeight(42)
  allButton = K.button(action, "Craft All", 84, function() craft(true) end)
  allButton:SetPoint("BOTTOMLEFT", 0, 2)
  allButton:SetScript("OnEnter", function(self) K.tipOn(self, { "Craft All", "Everything your bags make for this step, with its spare for missed points. Never past the rank cap." }) end)
  allButton:SetScript("OnLeave", K.tipOff)
  -- making a short mat is a choice: Buy instead takes it off for this route, Make instead puts it back
  choiceButton = K.button(action, "Buy instead", 92, function()
    local a = state.action
    if a and a.choice then D.choose(a.choice.item, a.choice.to) end
  end)
  choiceButton:SetPoint("LEFT", allButton, "RIGHT", 6, 0)
  choiceButton:SetScript("OnEnter", function(self)
    local buy = state.action and state.action.choice and state.action.choice.to == "buy"
    K.tipOn(self, buy and { "Buy instead", "Buy this mat rather than make it. It goes on the shopping list for this route." }
      or { "Make instead", "Make this mat again rather than buy it." })
  end)
  choiceButton:SetScript("OnLeave", K.tipOff)
  choiceButton:Hide()
  craftButton = K.button(action, "Craft", 84, function() craft(false) end)
  craftButton:SetPoint("BOTTOMRIGHT", 0, 2)
  plus = K.button(action, ">", 24, function()
    local a = state.action
    count:SetText(tostring(math.min((tonumber(count:GetText()) or 0) + 1, a and a.can or 1)))
  end)
  plus:SetPoint("RIGHT", craftButton, "LEFT", -6, 0)
  count = CreateFrame("EditBox", nil, action, "InputBoxTemplate")
  count:SetSize(34, 20)
  count:SetPoint("RIGHT", plus, "LEFT", -6, 0)
  count:SetAutoFocus(false)
  pcall(count.SetNumeric, count, true)
  pcall(count.SetJustifyH, count, "CENTER")
  count:SetScript("OnEscapePressed", count.ClearFocus)
  count:SetScript("OnEnterPressed", count.ClearFocus)
  minus = K.button(action, "<", 24, function()
    count:SetText(tostring(math.max((tonumber(count:GetText()) or 1) - 1, 1)))
  end)
  minus:SetPoint("RIGHT", count, "LEFT", -6, 0)
  formLayer(craftButton, false)
  formLayer(allButton, true)
  -- the tabs under the frame, as on the game's Character window
  tabs = {}
  local template = "PanelTabButtonTemplate"
  for i, name in ipairs({ "Route", "Shopping" }) do
    local ok, t = pcall(CreateFrame, "Button", "SkillRouteDockTab" .. i, f, template)
    if not ok or not t then
      template = "UIPanelButtonTemplate"
      t = CreateFrame("Button", "SkillRouteDockTab" .. i, f, template)
      t:SetSize(86, 22)
    end
    t:SetText(name)
    pcall(PanelTemplates_TabResize, t, 0)
    t:SetScript("OnClick", function() setTab(({ "route", "shop" })[i]) end)
    t:ClearAllPoints()
    if i == 1 then
      t:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 10, 2)
    else
      t:SetPoint("LEFT", tabs[i - 1], "RIGHT", template == "PanelTabButtonTemplate" and -14 or 2, 0)
    end
    tabs[i] = t
  end
  if template == "PanelTabButtonTemplate" and PanelTemplates_SetNumTabs then
    f.Tabs = tabs
    pcall(PanelTemplates_SetNumTabs, f, #tabs)
  end
  f:SetScript("OnHide", function()
    if menu then menu:Hide() end
    if not inCombat() then dropLayers() end
  end)
  f:Hide()
end

-- Opening and closing ----------------------------------------------------------

-- Opens docked to the profession window showing. False when there is none to dock to.
function D.open(profession)
  local h = host()
  if not h then return false end
  if not frame then
    local ok, problem = pcall(build)
    if not ok then
      SkillRoute.Log.fail("dock", problem)
      frame = nil
      return false
    end
  end
  if profession ~= state.profession then
    state.profession, state.target, state.plan, state.lines = profession, nil, nil, nil
    state.selected, state.now = nil, nil
    state.tab = "route"
  end
  dockTo(h)
  frame:Show()
  D.refresh(true)
  -- Naowh Forever's window shows a moment after the game's: dock to it once it is up
  if C_Timer and C_Timer.After then C_Timer.After(0.2, D.redraw) end
  return true
end

function D.close()
  if frame then frame:Hide() end
end

function D.shown() return frame ~= nil and frame:IsShown() end
function D.profession() return state.profession end
function D.tab() return state.tab end
-- Switches tab as a click on it would. False before the panel is built or for an unknown tab.
function D.setTab(tab)
  if not frame or not ({ route = true, step = true, shop = true })[tab] then return false end
  setTab(tab)
  return true
end

-- Which widgets belong to which tab: none may show while another tab is up (the self-test checks it).
local function owners()
  local route = { routeInset = routeInset, head = head, thenText = thenText, moneyText = moneyText, previewText = previewText, backButton = backButton }
  for i, t in ipairs(tiles or {}) do route["tile" .. i] = t end
  return { route = route,
    shop = { pane = pane, shopStep = shopStep, shopAll = shopAll, footer = footer } }
end

function D.parts()
  return { frame = frame, list = list, pane = pane, why = why, craft = craftButton, all = allButton, choice = choiceButton, count = count, tabs = tabs,
    target = targetButton, gear = gearButton, bar = bar, head = head, tiles = tiles, back = backButton, better = better, state = state, layers = layers,
    owners = frame and owners() or nil, minus = minus, plus = plus, title = title }
end

-- Events: bags tick the shopping list and the craft counts, a form change moves the secure layers,
-- combat takes them away.
local events = CreateFrame("Frame")
for _, e in ipairs({ "BAG_UPDATE_DELAYED", "UPDATE_SHAPESHIFT_FORM", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do
  pcall(events.RegisterEvent, events, e)
end
-- bags changed: a kept route's amounts follow the mats held (Run.kept recounts), the steps stay
-- Buy instead (how "buy") or Make instead: remembered for the profession this session, and the kept
-- route recounted with it (same steps), so the shopping list and the action line follow.
function D.choose(item, how)
  local plan = state.plan
  if not (plan and plan.profession) then return end
  SkillRoute.Run.choose(plan.profession, item, how)
  SkillRoute.Log.add("choice", ("%s item %s for %s"):format(how == "buy" and "buy" or "make", tostring(item), plan.profession))
  local kept = plan.routeId and SkillRoute.Run.kept(plan.profession, plan.target)
  local prof = kept and kept ~= plan and Character().profession(plan.profession)
  if prof then return show(kept, prof) end
  draw()
end

local function bagsChanged()
  local plan = state.plan
  local kept = plan and plan.routeId and SkillRoute.Run.kept(plan.profession, plan.target)
  local prof = kept and kept ~= plan and Character().profession(plan.profession)
  if prof then return show(kept, prof) end
  draw()
end
events:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_REGEN_DISABLED" then return dropLayers() end
  if D.shown() then pcall(event == "BAG_UPDATE_DELAYED" and bagsChanged or draw) end
end)
-- Syndicator's counts land a frame after the bag event: recount again once they do.
if SkillRoute.Stock and SkillRoute.Stock.onChange then
  SkillRoute.Stock.onChange(function() if D.shown() then bagsChanged() end end)
end

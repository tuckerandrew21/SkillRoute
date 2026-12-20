-- Vendor.lua: at a vendor who sells something on the shopping list, a small panel beside the
-- vendor window lists it and buys what is still missing with one click. Added 2026-12-14: the
-- TradeSkillMaster search covers only auction items, and TradeSkillMaster's own vendor bulk buy
-- went when it was removed.
SkillRoute = SkillRoute or {}
local R = SkillRoute.Rules
local V = {}
SkillRoute.Vendor = V
local PREFIX = "|cff66ccffSkill Route:|r "
local GREY = "|cff999999"

-- What is still to buy from vendors: { [item] = qty }, from the newest plan of each profession.
-- A plan's amounts were right when it was made; what this character carries beyond its count
-- then was bought since and is taken off. A tool (Blacksmith Hammer) is skipped once carried.
-- Saves a plan's vendor buys and bag counts for this character (SkillRouteDB.vendorLists), so a
-- vendor visited before this session has planned shows the list at once; the fresh plan replaces it.
function V.save(profession, plan)
  local buys = {}
  for _, b in ipairs(plan.total and plan.total.buys or {}) do
    if b.how == "vendor" then buys[#buys + 1] = { how = "vendor", item = b.item, qty = b.qty } end
  end
  SkillRouteDB = SkillRouteDB or {}
  SkillRouteDB.vendorLists = SkillRouteDB.vendorLists or {}
  local key = SkillRoute.Character.key()
  SkillRouteDB.vendorLists[key] = SkillRouteDB.vendorLists[key] or {}
  local bagsAt = {}
  for item, n in pairs(plan.bagsAt or {}) do bagsAt[item] = n end
  SkillRouteDB.vendorLists[key][profession] = { total = { buys = buys }, bagsAt = bagsAt }
end

-- This session's plan for each profession, else the one saved for this character.
local function plans()
  local out = {}
  local lists = SkillRouteDB and SkillRouteDB.vendorLists
  local mine = lists and lists[SkillRoute.Character.key()]
  for name, saved in pairs(mine or {}) do out[name] = saved end
  for name, plan in pairs(SkillRoute.Run.last or {}) do out[name] = plan end
  return out
end

function V.wanted()
  local want, at = {}, {}
  for _, plan in pairs(plans()) do
    for _, b in ipairs(plan.total and plan.total.buys or {}) do
      if b.how == "vendor" then
        want[b.item] = (want[b.item] or 0) + b.qty
        local then_ = plan.bagsAt and plan.bagsAt[b.item] or 0
        at[b.item] = math.max(at[b.item] or 0, then_)
      end
    end
  end
  for item, qty in pairs(want) do
    local now = GetItemCount and GetItemCount(item) or 0
    local info = SkillRoute.Data.items[item]
    local tool = info and (info[7] or 0) ~= 0
    if tool and now > 0 then
      want[item] = 0
    else
      want[item] = math.max(0, qty - math.max(0, now - at[item]))
    end
  end
  return want
end

local function merchantItem(i)
  local id = GetMerchantItemID and GetMerchantItemID(i)
  if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
    local ok, info = pcall(C_MerchantFrame.GetItemInfo, i)
    if ok and info then return id, info.price, info.stackCount or 1, info.numAvailable, info.isPurchasable ~= false end
  end
  if GetMerchantItemInfo then
    local _, _, price, batch, available, purchasable = GetMerchantItemInfo(i)
    return id, price, batch or 1, available, purchasable ~= false
  end
  return id
end
-- id, price, batch, available, purchasable for a merchant index: Game/Spend.lua reads it to price a purchase
V.item = merchantItem

-- What this vendor sells from the list: { { index, item, qty, cost } }, dearest first.
function V.matches()
  local want, out = V.wanted(), {}
  for i = 1, (GetMerchantNumItems and GetMerchantNumItems() or 0) do
    local id, price, batch, available, purchasable = merchantItem(i)
    local qty = id and want[id] or 0
    if qty > 0 and purchasable and price then
      -- vendors sell some items in bundles (5 Empty Vials a click): buy whole bundles
      local bundles = math.ceil(qty / batch)
      if available and available >= 0 then bundles = math.min(bundles, available) end
      out[#out + 1] = { index = i, item = id, qty = bundles * batch, batch = batch, cost = price * bundles }
      want[id] = 0 -- one row per item even if the vendor lists it twice
    end
  end
  table.sort(out, function(a, b) return a.cost > b.cost end)
  return out
end

-- Buys every match, in as many purchases as the vendor's limit per purchase needs.
function V.buy()
  local list, total = V.matches(), 0
  for _, m in ipairs(list) do total = total + m.cost end
  if GetMoney and GetMoney() < total then
    return print(PREFIX .. "that costs " .. R.money(total) .. ", more than you carry.")
  end
  for _, m in ipairs(list) do
    -- the quantity is in items, a whole number of bundles, at most the vendor's limit per purchase
    local left, batch = m.qty, m.batch or 1
    local most = GetMerchantItemMaxStack and GetMerchantItemMaxStack(m.index) or left
    most = math.max(batch, math.floor((most and most > 0 and most or left) / batch) * batch)
    while left > 0 do
      local n = math.min(left, most)
      BuyMerchantItem(m.index, n)
      left = left - n
    end
    SkillRoute.Log.add("vendor", ("bought %d of item %d"):format(m.qty, m.item))
  end
end

local panel
local function build()
  local f = CreateFrame("Frame", "SkillRouteVendorPanel", UIParent, "BackdropTemplate")
  f:SetSize(250, 60)
  f:SetFrameStrata("HIGH")
  if f.SetBackdrop then
    f:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    f:SetBackdropBorderColor(0.79, 0.64, 0.35, 1)
  end
  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.title:SetPoint("TOPLEFT", 10, -9)
  f.title:SetText("Skill Route: buy here")
  f.lines = {}
  f.button = CreateFrame("Button", "SkillRouteVendorBuy", f, "UIPanelButtonTemplate")
  f.button:SetHeight(22)
  f.button:SetPoint("BOTTOMLEFT", 8, 8)
  f.button:SetPoint("BOTTOMRIGHT", -8, 8)
  f.button:SetScript("OnClick", function() V.buy() end)
  f:Hide()
  return f
end

function V.refresh()
  if not (MerchantFrame and MerchantFrame:IsShown()) then
    if panel then panel:Hide() end
    return
  end
  local list = V.matches()
  if #list == 0 then
    if panel then panel:Hide() end
    return
  end
  panel = panel or build()
  local total = 0
  for i, m in ipairs(list) do
    local line = panel.lines[i]
    if not line then
      line = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      -- top edges only: a RIGHT anchor would also pin the line's middle to the panel's and squash it
      line:SetPoint("TOPLEFT", 12, -12 - 16 * i)
      line:SetPoint("TOPRIGHT", -12, -12 - 16 * i)
      line:SetJustifyH("LEFT")
      panel.lines[i] = line
    end
    local name = SkillRoute.Data.items[m.item] and SkillRoute.Data.items[m.item][1] or ("item " .. m.item)
    line:SetText(("%d %s  %s%s|r"):format(m.qty, name, GREY, R.money(m.cost)))
    line:Show()
    total = total + m.cost
  end
  for i = #list + 1, #panel.lines do panel.lines[i]:Hide() end
  panel.button:SetText("Buy all (" .. R.money(total) .. ")")
  -- the last line's top, its height (14), a gap (6), the button (22) and the bottom margin (8)
  panel:SetHeight(12 + 16 * #list + 14 + 6 + 22 + 8)
  panel:ClearAllPoints()
  panel:SetPoint("TOPLEFT", MerchantFrame, "TOPRIGHT", 6, -24)
  panel:Show()
end

-- At a vendor with nothing planned yet this session, plan each profession once (its next rank
-- cap, as the window does), one after another, then show the panel. Not while the window is
-- open: it plans for itself and a second plan would cancel its own.
local queue = {}
local function planMissing()
  local Character = SkillRoute.Character
  for _, prof in ipairs(Character.professions()) do
    if not SkillRoute.Run.restore(prof.name) then queue[#queue + 1] = prof end
  end
  local function next_()
    local prof = table.remove(queue, 1)
    if not prof then return V.refresh() end
    local target = prof.cap > prof.skill and prof.cap or nil
    for _, cap in ipairs(Character.RANK_CAPS) do
      if not target and cap > prof.skill then target = cap end
    end
    if not target then return next_() end
    -- the panel follows each plan as it lands, not only the last
    SkillRoute.Run.plan(prof.name, target, function() pcall(V.refresh) next_() end)
  end
  next_()
end

local events = CreateFrame("Frame")
for _, e in ipairs({ "MERCHANT_SHOW", "MERCHANT_CLOSED", "MERCHANT_UPDATE", "BAG_UPDATE_DELAYED" }) do
  pcall(events.RegisterEvent, events, e)
end
events:SetScript("OnEvent", function(_, event)
  if event == "MERCHANT_CLOSED" then
    queue = {}
    if panel then panel:Hide() end
    return
  end
  local ok, problem = pcall(V.refresh)
  if not ok then SkillRoute.Log.fail("vendor panel", problem) end
  -- MERCHANT_SHOW can reach us before the vendor window is up (the panel then stays hidden):
  -- look again next frame, and whenever the vendor window itself shows
  if event == "MERCHANT_SHOW" then
    if C_Timer and C_Timer.After then C_Timer.After(0, function() pcall(V.refresh) end) end
    if MerchantFrame and MerchantFrame.HookScript and not V.hooked then
      V.hooked = pcall(MerchantFrame.HookScript, MerchantFrame, "OnShow", function() pcall(V.refresh) end)
    end
  end
  if event == "MERCHANT_SHOW" and #queue == 0 and not SkillRoute.Window.shown()
    and not (SkillRoute.Dock and SkillRoute.Dock.shown()) and SkillRoute.Prices.ready() then
    ok, problem = pcall(planMissing)
    if not ok then SkillRoute.Log.fail("vendor plan", problem) end
  end
end)

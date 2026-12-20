-- Spend.lua: what a profession route really cost and brought in, against its first plan. A run
-- starts with the first plan of a route and ends when the skill reaches that plan's target. It
-- adds up the route's mats bought at vendors (counted once the money leaves) and on the auction
-- house (a confirmed commodity purchase), the route's products sold on the auction house (from
-- the sale mails taken) and, assumed at their vendor price, the crafts on steps the plan sends to
-- the vendor. Tracking only: nothing here changes a plan, and nothing here buys, bids, searches
-- or takes mail. The game's functions are only followed (hooksecurefunc runs after them) and
-- its events listened to, so a failure here can never stop a purchase.
SkillRoute = SkillRoute or {}
local R = SkillRoute.Rules
local Spend = {}
SkillRoute.Spend = Spend

local GREY, GREEN = "|cff999999", "|cff40ff40"
local DONE = 5          -- finished runs kept
local MATCH_S = 5       -- a vendor buy waits this long for its money to leave
local SELL = "sell on the auction house"
local seq = 0           -- breaks ties between runs planned in the same second

local function now() return time and time() or 0 end

local function store()
  SkillRouteDB = SkillRouteDB or {}
  local s = SkillRouteDB.spend
  if s == nil then
    s = { runs = {}, done = {} }
    SkillRouteDB.spend = s
  end
  if type(s) ~= "table" then error("saved spend is a " .. type(s)) end
  s.runs = s.runs or {}
  if type(s.done) ~= "table" then s.done = {} end -- a damaged list holds no run to keep
  return s
end

-- Runs a handler body; a failure goes to the log once a session and never further.
local function guard(fn, ...)
  local ok, problem = pcall(fn, ...)
  if not ok and SkillRoute.Log then SkillRoute.Log.fail("spend", problem) end
end

local function item(run, id)
  run.items[id] = run.items[id] or { qty = 0, copper = 0, sold = 0, vendorSold = 0 }
  return run.items[id]
end

-- The open run whose field[key] is set, the one planned last first.
local function find(field, key)
  local best
  for _, run in pairs(store().runs) do
    if run[field] and run[field][key] ~= nil then
      if not best or (run.at or 0) > (best.at or 0) or ((run.at or 0) == (best.at or 0) and (run.seq or 0) > (best.seq or 0)) then
        best = run
      end
    end
  end
  return best
end

function Spend.owner(id) return find("mats", id) end

function Spend.run(profession) return store().runs[profession] end

local function finish(run)
  local s = store()
  run.finished = true
  run.ended = now()
  -- into done first: should that raise, the run is still open, never lost
  table.insert(s.done, 1, run)
  s.runs[run.profession] = nil
  while #s.done > DONE do table.remove(s.done) end
  SkillRoute.Log.add("spend", Spend.line(run))
end

-- What a plan says about the route: its mats, the items it sells, its vendor steps.
local function learn(run, plan)
  local planner = plan.planner
  for _, b in ipairs(plan.total and plan.total.buys or {}) do run.mats[b.item] = true end
  for _, l in ipairs(plan.average and plan.average.leftovers or {}) do
    if l.how == SELL then run.sells[planner and planner:name(l.item) or ("item " .. l.item)] = l.item end
  end
  for _, s in ipairs(plan.total and plan.total.steps or {}) do
    local creates = s.recipe and s.recipe.creates
    if s["then"] == "vendor" and not s.input and creates then
      run.vendors[s.recipe.spell] = { item = creates[1], n = creates[2] or 1, unit = planner and planner:vendorSell(creates[1]) or 0 }
    end
  end
  seq = seq + 1
  run.at, run.seq = now(), seq
end

-- Called by Run.plan with every finished plan. The run's target and planned figures are the
-- first plan's: browsing another target or the cap never moves what "planned" means.
function Spend.plan(opts, plan)
  local s = store()
  local run = s.runs[opts.profession]
  if run and run.target <= opts.start then
    finish(run)
    run = nil
  end
  if opts.target <= opts.start then return end
  if not run then
    local sales = 0
    for _, l in ipairs(plan.average and plan.average.leftovers or {}) do
      if l.how == SELL then sales = sales + (l.total or 0) end
    end
    local m = plan.money or {}
    run = { profession = opts.profession, start = opts.start, target = opts.target, t = now(),
      planned = { buy = m.buy or 0, sales = sales, vendor = m.vendorBack or 0, net = m.net or 0 },
      mats = {}, sells = {}, vendors = {}, spent = { vendor = 0, ah = 0 }, sold = 0, soldVendor = 0, items = {} }
    s.runs[opts.profession] = run
  end
  learn(run, plan)
end

-- Called on the skill events: a run whose profession reached its target is finished.
function Spend.skill()
  local Character = SkillRoute.Character
  local list = {}
  for _, run in pairs(store().runs) do list[#list + 1] = run end
  for _, run in ipairs(list) do
    local prof = Character.profession(run.profession)
    if prof and prof.skill >= run.target then finish(run) end
  end
end

-- A craft on a step the plan sends to the vendor: assumed sold at the vendor price the plan used.
function Spend.craft(spell)
  local run = find("vendors", spell)
  if not run then return end
  local v = run.vendors[spell]
  local money = (v.n or 1) * (v.unit or 0)
  run.soldVendor = run.soldVendor + money
  local it = item(run, v.item)
  it.vendorSold = it.vendorSold + money
end

-- Text -------------------------------------------------------------------------------------

local function assumed(run)
  return (run.soldVendor or 0) > 0 and (" (" .. R.money(run.soldVendor) .. " at vendor price, assumed)") or ""
end

local function expected(run) return (run.planned.sales or 0) + (run.planned.vendor or 0) end

function Spend.spent(run) return (run.spent.vendor or 0) + (run.spent.ah or 0) end

function Spend.soldText(run)
  return GREEN .. R.money((run.sold or 0) + (run.soldVendor or 0)) .. "|r" .. GREY .. " of " .. R.money(expected(run))
    .. " expected" .. assumed(run) .. "|r"
end

function Spend.spentText(run)
  return R.money(Spend.spent(run)) .. GREY .. " of " .. R.money(run.planned.buy or 0) .. " planned|r"
end

-- Whether the money summary shows the run: something spent or sold.
function Spend.shows(run)
  return run ~= nil and (Spend.spent(run) > 0 or (run.sold or 0) + (run.soldVendor or 0) > 0)
end

function Spend.line(run)
  return ("%s %d to %d: spent %s of %s planned (vendor %s, auction house %s), sold %s of %s expected%s"):format(
    run.profession, run.start, run.target, R.money(Spend.spent(run)), R.money(run.planned.buy or 0),
    R.money(run.spent.vendor or 0), R.money(run.spent.ah or 0), R.money((run.sold or 0) + (run.soldVendor or 0)),
    R.money(expected(run)), assumed(run))
end

function Spend.text()
  local ok, got = pcall(function()
    local names, runs = {}, store().runs
    for name in pairs(runs) do names[#names + 1] = name end
    if #names == 0 then return "Spend: no route tracked yet" end
    table.sort(names)
    local parts = {}
    for _, name in ipairs(names) do parts[#parts + 1] = Spend.line(runs[name]) end
    return "Spend: " .. table.concat(parts, "; ")
  end)
  if ok then return got end
  return "Spend: not read: " .. tostring(got)
end

-- Vendor buys: counted once the money leaves ----------------------------------------------------

local pending, lastMoney = {}, nil

local function clock() return GetTime and GetTime() or 0 end

local function prune()
  local t = clock()
  for i = #pending, 1, -1 do
    if t - pending[i].at > MATCH_S then table.remove(pending, i) end
  end
end

local function onBuy(index, quantity)
  local id, price, batch = SkillRoute.Vendor.item(index)
  if not id or not price then return end
  batch = batch or 1
  local qty = quantity or batch
  local run = Spend.owner(id)
  if not run then return end
  prune()
  if #pending == 0 then lastMoney = GetMoney() end
  pending[#pending + 1] = { run = run, item = id, qty = qty, cost = price * qty / batch, at = clock() }
end

local function onMoney()
  if not lastMoney then return end
  local money = GetMoney()
  local drop = lastMoney - money
  lastMoney = money
  prune()
  while pending[1] and drop >= pending[1].cost - 0.5 do
    local p = table.remove(pending, 1)
    drop = drop - p.cost
    p.run.spent.vendor = p.run.spent.vendor + p.cost
    local it = item(p.run, p.item)
    it.qty, it.copper = it.qty + p.qty, it.copper + p.cost
  end
  if #pending == 0 then lastMoney = nil end
end

-- Auction house buys: a quote, a confirm, then the game's word that it went through ----------

local quote, ahPending

local function onStart(id, qty) quote = { item = id, qty = qty } end

local function onConfirm(id)
  if quote and quote.item == id then ahPending, quote = quote, nil end
end

local function onSucceeded()
  local p = ahPending
  ahPending = nil
  if not (p and p.total) then return end
  local run = Spend.owner(p.item)
  if not run then return end
  run.spent.ah = run.spent.ah + p.total
  local it = item(run, p.item)
  it.qty, it.copper = it.qty + (p.qty or 0), it.copper + p.total
end

-- Auction sales: the inbox as a multiset of sale invoices, compared update to update. A key
-- never uses the inbox index, which shifts as mails go.

local snapshot

local function snap()
  local count, info = {}, {}
  if not (GetInboxNumItems and GetInboxHeaderInfo and GetInboxInvoiceInfo) then return { count = count, info = info } end
  for i = 1, GetInboxNumItems() or 0 do
    local money = select(5, GetInboxHeaderInfo(i))
    if money and money > 0 then
      local kind, name, player, bid, buyout, deposit, cut = GetInboxInvoiceInfo(i)
      if kind == "seller" and name then
        local key = table.concat({ tostring(name), tostring(player), tostring(bid), tostring(buyout), tostring(deposit), tostring(cut) }, "|")
        count[key] = (count[key] or 0) + 1
        info[key] = { name = name, bid = bid or 0, cut = cut or 0 }
      end
    end
  end
  return { count = count, info = info }
end

local function onInbox()
  local new = snap()
  local old = snapshot
  snapshot = new
  if not old then return end
  for key, n in pairs(old.count) do
    local gone = n - (new.count[key] or 0)
    if gone > 0 then
      local sale = old.info[key]
      local run = find("sells", sale.name)
      if run then
        local money = (sale.bid - sale.cut) * gone
        run.sold = run.sold + money
        local it = item(run, run.sells[sale.name])
        it.sold = it.sold + money
      end
    end
  end
end

-- Install --------------------------------------------------------------------------------------

local installed = {}

local function hook(t, name, key, fn)
  if installed[key] or not hooksecurefunc or type(t) ~= "table" or type(t[name]) ~= "function" then return end
  if t == _G then hooksecurefunc(name, fn) else hooksecurefunc(t, name, fn) end
  installed[key] = true
end

-- Follows the game's purchase calls; each hook once, and only when its function exists.
function Spend.install()
  hook(_G, "BuyMerchantItem", "buy", function(index, quantity) guard(onBuy, index, quantity) end)
  if type(C_AuctionHouse) == "table" then
    hook(C_AuctionHouse, "StartCommoditiesPurchase", "start", function(id, qty) guard(onStart, id, qty) end)
    hook(C_AuctionHouse, "ConfirmCommoditiesPurchase", "confirm", function(id) guard(onConfirm, id) end)
  end
end

local frame = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_MONEY", "COMMODITY_PRICE_UPDATED", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED",
  "MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED" }) do
  pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event, a, b)
  if event == "PLAYER_MONEY" then
    guard(onMoney)
  elseif event == "COMMODITY_PRICE_UPDATED" then
    if quote then quote.total = b end
  elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
    guard(onSucceeded)
  elseif event == "COMMODITY_PURCHASE_FAILED" then
    ahPending = nil
  elseif event == "MAIL_SHOW" then
    snapshot = nil
    guard(onInbox)
  elseif event == "MAIL_INBOX_UPDATE" then
    guard(onInbox)
  elseif event == "MAIL_CLOSED" then
    snapshot = nil
  end
end)

guard(Spend.install)

-- Stock.lua: how many of an item the account already holds (bags, bank and mail, on this
-- character and the others). Syndicator when it is loaded, since it names who holds what;
-- otherwise TradeSkillMaster's own counts.
SkillRoute = SkillRoute or {}
local Stock = {}
SkillRoute.Stock = Stock

local function syndicator()
  local api = type(Syndicator) == "table" and Syndicator.API
  if not (api and api.GetInventoryInfoByItemID and api.IsReady) then return nil end
  local ok, ready = pcall(api.IsReady)
  return ok and ready and api or nil
end

-- Where the counts come from, for the log.
function Stock.source()
  if syndicator() then return "Syndicator" end
  if type(TSM_API) == "table" and TSM_API.GetPlayerTotals then return "TradeSkillMaster" end
  return "none"
end

-- Whether mats on the player's other characters count (the "Use mats on my other characters"
-- setting, on unless turned off).
function Stock.useAlts()
  local S = SkillRoute.Settings
  return not (S and S.get and S.get("useAlts") == false)
end

-- Syndicator may name a character "Name", "Name-Realm" or with a surname: is it this one?
local function isMe(name)
  local me = UnitName and UnitName("player")
  return me ~= nil and (name == me or name:match("^([^%-%s]+)") == me)
end

-- { [name] = qty } for one item, on this realm and faction only (what can be mailed over), or
-- this character alone when the other characters' mats are not to be used.
function Stock.holders(item)
  local api = syndicator()
  local who = {}
  local alts = Stock.useAlts()
  if api then
    local ok, info = pcall(api.GetInventoryInfoByItemID, item, true, true)
    if not ok then SkillRoute.Log.fail("Syndicator count", info) end
    for _, c in ipairs(ok and info and info.characters or {}) do
      local n = (c.bags or 0) + (c.bank or 0) + (c.mail or 0)
      if n > 0 and (alts or isMe(c.character or "?")) then who[c.character or "?"] = n end
    end
    return who
  end
  if type(TSM_API) == "table" and TSM_API.GetPlayerTotals then
    local ok, mine, others = pcall(TSM_API.GetPlayerTotals, "i:" .. item)
    if not ok then SkillRoute.Log.fail("TradeSkillMaster count", mine) end
    if ok then
      if (mine or 0) > 0 then who["You"] = mine end
      if alts and (others or 0) > 0 then who["Other characters"] = others end
    end
  end
  return who
end

-- { [item] = qty } for the items given, leaving out anything not held.
function Stock.onHand(items)
  local held = {}
  for item in pairs(items) do
    local total = 0
    for _, n in pairs(Stock.holders(item)) do total = total + n end
    if total > 0 then held[item] = total end
  end
  return held
end

-- Where an item is held outside this character's bags, for a mat the bags are short of:
-- "3 in your mail, 5 in your bank, 1 on Borin", or nil. Syndicator only (it says bags, bank and
-- mail apart). An auction house buy waits in the mail until it is taken.
function Stock.elsewhere(item)
  local api = syndicator()
  if not api then return nil end
  local ok, info = pcall(api.GetInventoryInfoByItemID, item, true, true)
  if not (ok and info) then return nil end
  local mail, bank, others = 0, 0, {}
  local alts = Stock.useAlts()
  for _, c in ipairs(info.characters or {}) do
    local name = c.character or "?"
    if isMe(name) then
      mail, bank = mail + (c.mail or 0), bank + (c.bank or 0)
    elseif alts then
      local n = (c.bags or 0) + (c.bank or 0) + (c.mail or 0)
      if n > 0 then others[#others + 1] = { name:match("^([^%-]+)") or name, n } end
    end
  end
  table.sort(others, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
  local parts = {}
  if mail > 0 then parts[#parts + 1] = mail .. " in your mail" end
  if bank > 0 then parts[#parts + 1] = bank .. " in your bank" end
  for _, o in ipairs(others) do parts[#parts + 1] = o[2] .. " on " .. o[1] end
  return #parts > 0 and table.concat(parts, ", ") or nil
end

-- "Aria 88, Borin 1", most first.
function Stock.holdersText(item)
  local list = {}
  for name, n in pairs(Stock.holders(item)) do list[#list + 1] = { name, n } end
  table.sort(list, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
  for i, e in ipairs(list) do list[i] = e[1] .. " " .. e[2] end
  return table.concat(list, ", ")
end

-- Syndicator counts a bag change a frame after the game reports it, so a recount on the game's
-- BAG_UPDATE_DELAYED still reads the old numbers (mats just bought stayed on the shopping list).
-- Stock.onChange(fn) calls fn once Syndicator has its new bag or mail counts, one frame later
-- so its item summaries are rebuilt first. Without Syndicator nothing calls it.
local listeners, hooked, queued = {}, false, false
function Stock.onChange(fn) listeners[#listeners + 1] = fn end

local function changed()
  if queued then return end
  queued = true
  local function run()
    queued = false
    for _, fn in ipairs(listeners) do
      local ok, problem = pcall(fn)
      if not ok and SkillRoute.Log then SkillRoute.Log.fail("stock change", problem) end
    end
  end
  if C_Timer and C_Timer.After then C_Timer.After(0, run) else run() end
end

function Stock.hook()
  if hooked then return end
  local reg = type(Syndicator) == "table" and Syndicator.CallbackRegistry
  if not (type(reg) == "table" and type(reg.RegisterCallback) == "function") then return end
  hooked = true
  for _, event in ipairs({ "BagCacheUpdate", "MailCacheUpdate" }) do
    pcall(reg.RegisterCallback, reg, event, changed, Stock)
  end
end

if CreateFrame then
  local login = CreateFrame("Frame")
  pcall(login.RegisterEvent, login, "PLAYER_LOGIN")
  login:SetScript("OnEvent", function() Stock.hook() end)
end
Stock.hook()

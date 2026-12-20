-- Settings.lua: the player's choices, kept for the account, and a small panel to change them.
-- Opened from the docked panel's "..." menu, the full window's Settings button, the game's
-- Options > AddOns list, or /skillroute settings. The slash switches (/skillroute auto, minimap,
-- enchanter) change the same settings.
SkillRoute = SkillRoute or {}
local S = {}
SkillRoute.Settings = S

local GOLD, GREY, RED = "|cffffd100", "|cff999999", "|cffff6060"

local function db()
  SkillRouteDB = SkillRouteDB or {}
  return SkillRouteDB
end

local function store()
  local d = db()
  d.settings = d.settings or {}
  return d.settings
end

-- Plans again where a route is up: what counts as held, or what can be disenchanted, changed.
local function replan()
  if SkillRoute.Dock and SkillRoute.Dock.shown and SkillRoute.Dock.shown() then pcall(SkillRoute.Dock.refresh) end
  if SkillRoute.Window and SkillRoute.Window.shown and SkillRoute.Window.shown() then pcall(SkillRoute.Window.refresh) end
end

-- Each on/off setting: its key, its default, the words on the panel, and whether changing it plans
-- again. get and set (optional) keep a setting where it lived before the panel (autoOpen and the
-- minimap button), so nothing saved is lost.
local OPTIONS = {
  { key = "useAlts", default = true, replan = true, label = "Use mats on my other characters",
    help = "On: mats your other characters hold (bags, bank, mail) count as yours, and the plan uses them first; you mail them over. Off: only this character's bags, bank and mail count, and the rest is bought." },
  { key = "autoOpen", default = true, label = "Open with the profession window",
    help = "On: the route docks beside a profession window when you open it and closes with it. Off: open it from the minimap button or /skillroute.",
    get = function() return db().autoOpen ~= false end,
    set = function(v) db().autoOpen = v end },
  { key = "minimap", default = true, label = "Show the minimap button",
    help = "A round button on the minimap edge that opens the full window. Drag it to move it.",
    get = function() return not (db().minimap and db().minimap.hide) end,
    set = function(v)
      local d = db()
      d.minimap = d.minimap or {}
      d.minimap.hide = not v or nil
      if SkillRoute.showMinimap then pcall(SkillRoute.showMinimap) end
    end },
}
S.OPTIONS = OPTIONS

-- The route choice (#81): one of three, kept for the account; changing it plans afresh. The planner's
-- value of a minute for each is in Rules.lua (R.ROUTES).
local ROUTE = { key = "route", default = "cheapest", replan = true,
  valid = function(v) return SkillRoute.Rules.ROUTES[v] ~= nil end,
  help = {
    cheapest = "The lowest expected cost, however many crafts it takes.",
    balanced = "Pays a little more for fewer crafts: a minute of crafting counts as 10s.",
    fastest = "The fewest crafts: a minute counts as 1g, and in-between mats are bought, not made.",
  } }
S.ROUTE = ROUTE

local function option(key)
  for _, o in ipairs(OPTIONS) do if o.key == key then return o end end
  if key == ROUTE.key then return ROUTE end
end

function S.get(key)
  local o = option(key)
  if o and o.get then return o.get() end
  local v = store()[key]
  if v ~= nil then return v end
  return o and o.default
end

local panel
local function sync()
  if not panel then return end
  for _, c in ipairs(panel.checks) do c:SetChecked(S.get(c.key) == true) end
  for _, c in ipairs(panel.routes or {}) do c:SetChecked(S.get(ROUTE.key) == c.choice) end
  local E = SkillRoute.Enchanter
  if E then
    panel.enchanter:SetText(E.text())
    if not (panel.skill.HasFocus and panel.skill:HasFocus()) then
      panel.skill:SetText(db().handSkill and tostring(db().handSkill) or "")
    end
  end
end

-- Changes one setting; plans again when the setting changes what the plan counts.
function S.set(key, value)
  local o = option(key)
  if o and o.valid and not o.valid(value) then
    sync()
    return
  end
  if o and o.set then o.set(value) else store()[key] = value end
  if SkillRoute.Log then SkillRoute.Log.add("setting", ("%s %s"):format(key, tostring(value))) end
  if not o or o.replan then replan() end
  sync()
end

-- The enchanter's skill set by hand, for an enchanter not logged in yet: a number from 1 to 300,
-- or "" (or "clear") to go back to your enchanters as last seen. Plans again. Returns true, or
-- false and why.
function S.setEnchanter(text)
  local E = SkillRoute.Enchanter
  text = tostring(text or ""):match("^%s*(.-)%s*$")
  if text == "" or text == "clear" then
    E.clear()
  else
    local ok, why = E.set(text)
    if not ok then
      sync()
      return false, why
    end
  end
  if SkillRoute.Log then SkillRoute.Log.add("setting", "enchanter " .. (text == "" and "clear" or text)) end
  replan()
  sync()
  return true
end

local function build()
  local K = SkillRoute.Window.kit
  local f = CreateFrame("Frame", "SkillRouteSettings", UIParent)
  local routeTop = 34 + #OPTIONS * 70
  local enchanterTop = routeTop + 24 + #SkillRoute.Rules.ROUTE_ORDER * 44
  f:SetSize(380, enchanterTop + 110)
  f:SetPoint("CENTER")
  f:SetFrameStrata("DIALOG")
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  local bg = K.solid(f, "BACKGROUND", { 0.05, 0.04, 0.03, 0.96 })
  bg:SetAllPoints()
  K.ring(f, 0, { K.BRONZE[1], K.BRONZE[2], K.BRONZE[3], 1 })
  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.title:SetPoint("TOPLEFT", 12, -10)
  f.title:SetText(GOLD .. "Skill Route settings|r")
  f.close = K.button(f, "X", 24, function() f:Hide() end)
  f.close:SetPoint("TOPRIGHT", -6, -6)
  f.checks = {}
  for i, o in ipairs(OPTIONS) do
    local c = CreateFrame("CheckButton", "SkillRouteSettingsCheck" .. i, f, "UICheckButtonTemplate")
    c:SetSize(24, 24)
    c:SetPoint("TOPLEFT", 10, -34 - (i - 1) * 70)
    c.key = o.key
    c.label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    c.label:SetPoint("LEFT", c, "RIGHT", 4, 0)
    c.label:SetText(o.label)
    c.help = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    c.help:SetPoint("TOPLEFT", c, "BOTTOMLEFT", 26, -2)
    c.help:SetWidth(330)
    c.help:SetJustifyH("LEFT")
    c.help:SetText(GREY .. o.help .. "|r")
    c:SetScript("OnClick", function(self) S.set(self.key, self:GetChecked() and true or false) end)
    f.checks[i] = c
  end
  -- the route choice: three ticks that act as one choice
  local routeHead = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  routeHead:SetPoint("TOPLEFT", 14, -routeTop - 4)
  routeHead:SetText("Route")
  f.routes = {}
  for i, choice in ipairs(SkillRoute.Rules.ROUTE_ORDER) do
    local c = CreateFrame("CheckButton", "SkillRouteSettingsRoute" .. i, f, "UICheckButtonTemplate")
    c:SetSize(24, 24)
    c:SetPoint("TOPLEFT", 10, -routeTop - 22 - (i - 1) * 44)
    c.choice = choice
    c.label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    c.label:SetPoint("LEFT", c, "RIGHT", 4, 0)
    c.label:SetText(SkillRoute.Rules.ROUTES[choice].label)
    c.help = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    c.help:SetPoint("TOPLEFT", c, "BOTTOMLEFT", 26, -2)
    c.help:SetWidth(330)
    c.help:SetJustifyH("LEFT")
    c.help:SetText(GREY .. ROUTE.help[choice] .. "|r")
    -- ticking the chosen one again keeps it chosen; ticking another chooses it and plans again
    c:SetScript("OnClick", function(self)
      if S.get(ROUTE.key) == self.choice then sync() else S.set(ROUTE.key, self.choice) end
    end)
    f.routes[i] = c
  end
  -- the enchanter: who decides what can be disenchanted, and a skill set by hand
  local head = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  head:SetPoint("TOPLEFT", 14, -enchanterTop - 4)
  head:SetText("Enchanter for disenchanting")
  f.enchanter = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.enchanter:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 22, -4)
  f.enchanter:SetWidth(330)
  f.enchanter:SetJustifyH("LEFT")
  local label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  label:SetPoint("TOPLEFT", f.enchanter, "BOTTOMLEFT", 0, -10)
  label:SetText("Skill set by hand:")
  f.skill = CreateFrame("EditBox", "SkillRouteSettingsSkill", f, "InputBoxTemplate")
  f.skill:SetSize(44, 20)
  f.skill:SetPoint("LEFT", label, "RIGHT", 10, 0)
  f.skill:SetAutoFocus(false)
  pcall(f.skill.SetNumeric, f.skill, true)
  f.skill:SetScript("OnEscapePressed", function(self) self:ClearFocus() sync() end)
  local function apply()
    f.skill:ClearFocus()
    local ok, why = S.setEnchanter(f.skill:GetText())
    f.problem:SetText(ok and "" or (RED .. tostring(why) .. "|r"))
  end
  f.skill:SetScript("OnEnterPressed", apply)
  f.setSkill = K.button(f, "Set", 44, apply)
  f.setSkill:SetPoint("LEFT", f.skill, "RIGHT", 6, 0)
  f.clearSkill = K.button(f, "Clear", 54, function()
    f.skill:SetText("")
    apply()
  end)
  f.clearSkill:SetPoint("LEFT", f.setSkill, "RIGHT", 2, 0)
  f.problem = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.problem:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -8)
  f.problem:SetWidth(330)
  f.problem:SetJustifyH("LEFT")
  local note = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  note:SetPoint("TOPLEFT", f.problem, "BOTTOMLEFT", 0, -2)
  note:SetWidth(330)
  note:SetJustifyH("LEFT")
  note:SetText(GREY .. "Empty: your enchanters as last seen (log in on one once). A skill here wins until cleared.|r")
  if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "SkillRouteSettings") end
  f:Hide()
  return f
end

function S.open()
  if not panel then
    local ok, f = pcall(build)
    if not ok then
      if SkillRoute.Log then SkillRoute.Log.fail("settings", f) end
      return
    end
    panel = f
  end
  -- from the game's Options: close those so this panel is not under them
  if SettingsPanel and SettingsPanel.IsShown and SettingsPanel:IsShown() and HideUIPanel then pcall(HideUIPanel, SettingsPanel) end
  panel.problem:SetText("")
  sync()
  panel:Show()
end

function S.toggle()
  if panel and panel:IsShown() then panel:Hide() else S.open() end
end

function S.parts() return panel end

-- An entry in the game's Options > AddOns list: a page with a button that opens this panel.
-- Called once at login. Returns the category the game gave, or nil when the game has no such list.
function S.register()
  if S.category or S.canvas then return S.category end
  local K = SkillRoute.Window.kit
  local canvas = CreateFrame("Frame", "SkillRouteOptionsPage")
  canvas.name = "Skill Route"
  local title = canvas:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText("Skill Route")
  local text = canvas:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
  text:SetText("Skill Route keeps its settings in its own panel.")
  canvas.open = K.button(canvas, "Open Skill Route settings", 200, function() S.open() end)
  canvas.open:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -12)
  S.canvas = canvas
  if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
    local category = Settings.RegisterCanvasLayoutCategory(canvas, "Skill Route")
    Settings.RegisterAddOnCategory(category)
    S.category = category
  elseif InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(canvas)
    S.category = canvas
  end
  return S.category
end

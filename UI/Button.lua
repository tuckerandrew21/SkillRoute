-- Button.lua: the ways in. Opening with the profession window, a minimap button, /skillroute, the AddOns menu,
-- and the events that keep the plan and the saved enchanter current.
SkillRoute = SkillRoute or {}
local PREFIX = "|cff66ccffSkill Route:|r "
-- Skill Route opens with the profession window and closes with it, instead of a button on it:
-- Naowh Forever draws its own profession window over the game's and hid that button
-- (2026-12-14). Since 0.5.0 it docks beside that window (Dock.lua); the full window opens instead
-- only when there is no profession window to dock to. Only a full window that opened itself is
-- closed again; the docked panel always goes with its profession window.
local autoOpened = false

local function autoOpen()
  if SkillRouteDB and SkillRouteDB.autoOpen == false then return end
  local name = SkillRoute.Character.openProfession()
  if not name or SkillRoute.Window.shown() then return end
  local Dock = SkillRoute.Dock
  -- switching profession tabs fires this again: the docked panel follows the open profession
  if Dock.shown() and Dock.profession() == name then return end
  if Dock.open(name) then return end
  SkillRoute.Window.open(name, "step")
  autoOpened = true
end

local function autoClose()
  SkillRoute.Dock.close()
  if autoOpened and SkillRoute.Window.shown() then SkillRoute.Window.toggle() end
  autoOpened = false
end

-- A round button on the edge of the minimap, for when no profession window is open (shopping at
-- the auction house: the window opens on its Shopping view then). Drag it around the edge; the
-- spot is saved. Plain game art, no library.
local mini
local function placeMini()
  local angle = math.rad(SkillRouteDB.minimap.angle or 200)
  local radius = (Minimap:GetWidth() or 140) / 2 + 5
  mini:ClearAllPoints()
  mini:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function buildMini()
  if mini or not Minimap then return end
  local b = CreateFrame("Button", "SkillRouteMinimapButton", Minimap)
  b:SetSize(31, 31)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:RegisterForClicks("AnyUp")
  b:RegisterForDrag("LeftButton")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local back = b:CreateTexture(nil, "BACKGROUND")
  back:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  back:SetSize(20, 20)
  back:SetPoint("TOPLEFT", 7, -5)
  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
  icon:SetSize(17, 17)
  icon:SetPoint("TOPLEFT", 7, -6)
  local ring = b:CreateTexture(nil, "OVERLAY")
  ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  ring:SetSize(53, 53)
  ring:SetPoint("TOPLEFT")
  b:SetScript("OnClick", function() SkillRoute.Window.toggle(SkillRoute.Character.openProfession()) end)
  b:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local px, py = GetCursorPosition()
      local scale = Minimap:GetEffectiveScale()
      if mx and px and scale then
        SkillRouteDB.minimap.angle = math.deg(math.atan2(py / scale - my, px / scale - mx))
        placeMini()
      end
    end)
  end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("Skill Route")
    GameTooltip:AddLine("Click: open or close. Drag: move.", 1, 1, 1)
    GameTooltip:AddLine("Opens by itself with a profession window.", 1, 1, 1)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  mini = b
end

local function showMini()
  SkillRouteDB.minimap = SkillRouteDB.minimap or {}
  if SkillRouteDB.minimap.hide then
    if mini then mini:Hide() end
    return
  end
  buildMini()
  if mini then
    placeMini()
    mini:Show()
  end
end

-- shows or hides the minimap button as the setting says (the settings panel calls it)
SkillRoute.showMinimap = showMini

local frame = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_LOGIN", "SKILL_LINES_CHANGED", "CHAT_MSG_SKILL", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE",
  "NEW_RECIPE_LEARNED", "UNIT_SPELLCAST_SUCCEEDED" }) do
  pcall(frame.RegisterEvent, frame, event)
end
local pending = false
frame:SetScript("OnEvent", function(_, event, unit, _, spell)
  if event == "UNIT_SPELLCAST_SUCCEEDED" then
    if unit == "player" then
      local ok, problem = pcall(SkillRoute.Tally.craft, spell)
      if not ok then SkillRoute.Log.fail("tally craft", problem) end
      ok, problem = pcall(SkillRoute.Spend.craft, spell)
      if not ok then SkillRoute.Log.fail("spend", problem) end
      pcall(SkillRoute.Dock.crafted, spell)
    end
    return
  end
  if event == "TRADE_SKILL_SHOW" then
    local ok, problem = pcall(autoOpen)
    if not ok then SkillRoute.Log.fail("open with profession", problem) end
    return
  end
  if event == "TRADE_SKILL_CLOSE" then
    pcall(SkillRoute.Dock.batchOver)
    pcall(autoClose)
    return
  end
  if event == "PLAYER_LOGIN" then
    SkillRouteDB = SkillRouteDB or {}
    local ok, problem = pcall(showMini)
    if not ok then SkillRoute.Log.fail("minimap button", problem) end
    -- the game's Options > AddOns list gets a Skill Route page
    ok, problem = pcall(SkillRoute.Settings.register)
    if not ok then SkillRoute.Log.fail("options page", problem) end
    ok, problem = pcall(SkillRoute.Spend.install)
    if not ok then SkillRoute.Log.fail("spend", problem) end
  end
  SkillRoute.Enchanter.record()
  local tallied, tallyProblem = pcall(SkillRoute.Tally.skill)
  if not tallied then SkillRoute.Log.fail("tally skill", tallyProblem) end
  local spent, spendProblem = pcall(SkillRoute.Spend.skill)
  if not spent then SkillRoute.Log.fail("spend", spendProblem) end
  -- a Craft All that reached the step's end stops here, before another craft starts
  local stopped, stopProblem = pcall(SkillRoute.Dock.checkStop)
  if not stopped then SkillRoute.Log.fail("auto-stop", stopProblem) end
  -- the skill bar and done steps follow the skill at once; the replan waits for the burst to end
  local Dock = SkillRoute.Dock
  local open = SkillRoute.Window.shown() or Dock.shown()
  if event ~= "PLAYER_LOGIN" and SkillRoute.Window.shown() then pcall(SkillRoute.Window.redraw) end
  if event ~= "PLAYER_LOGIN" and Dock.shown() then pcall(Dock.redraw) end
  -- several skill events arrive together, and a craft batch fires one per craft: replan once
  if event ~= "PLAYER_LOGIN" and open and not pending then
    pending = true
    local function go()
      pending = false
      -- keep the route: progress follows the skill, the steps change only when asked (Refresh)
      SkillRoute.Window.refresh(true)
      Dock.refresh(true)
    end
    if C_Timer and C_Timer.After then C_Timer.After(1, go) else go() end
  end
end)

function SkillRoute_OnCompartmentClick()
  SkillRoute.Window.toggle()
end

SLASH_SKILLROUTE1 = "/skillroute"
SlashCmdList.SKILLROUTE = function(msg)
  local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
  local Enchanter = SkillRoute.Enchanter
  if cmd == "enchanter" then
    if arg ~= "" then
      local ok, why = SkillRoute.Settings.setEnchanter(arg)
      if not ok then return print(PREFIX .. why) end
    end
    print(PREFIX .. Enchanter.text())
  elseif cmd == "log" then
    if arg == "clear" then
      SkillRoute.Log.clear()
      return print(PREFIX .. "log cleared.")
    end
    SkillRoute.Window.showLog()
  elseif cmd == "shot" then
    -- opens the window and asks the game for a screenshot once the plan is drawn (saved in the game's Screenshots folder)
    if not SkillRoute.Window.shown() then SkillRoute.Window.toggle() end
    local function shoot()
      if Screenshot then pcall(Screenshot) end
      SkillRoute.Log.add("shot", "screenshot asked for")
    end
    if C_Timer and C_Timer.After then C_Timer.After(8, shoot) else shoot() end
    print(PREFIX .. "screenshot in 8 seconds.")
  elseif cmd == "auto" then
    SkillRoute.Settings.set("autoOpen", not SkillRoute.Settings.get("autoOpen"))
    print(PREFIX .. (SkillRoute.Settings.get("autoOpen") and "opens with the profession window." or "no longer opens with the profession window."))
  elseif cmd == "minimap" then
    SkillRoute.Settings.set("minimap", not SkillRoute.Settings.get("minimap"))
    print(PREFIX .. (not SkillRoute.Settings.get("minimap") and "minimap button hidden." or "minimap button shown."))
  elseif cmd == "print" then
    SkillRoute.Window.print()
  elseif cmd == "settings" then
    SkillRoute.Settings.toggle()
  elseif cmd == "selftest" then
    SkillRoute.SelfTest.run()
  else
    local wanted
    -- the first name, sorted, that starts with what was typed: "en" is Enchanting, "eng" Engineering
    for _, name in ipairs(SkillRoute.Character.names()) do
      if not wanted and cmd ~= "" and name:lower():find(cmd, 1, true) == 1 then wanted = name end
    end
    SkillRoute.Window.toggle(wanted)
  end
end

-- SelfTest.lua: the docked panel measures itself in the real game and judges what it finds.
-- collect() reads where the panel's frames really are (real fonts, real art, the real profession window)
-- into a snapshot of plain numbers; judge() is pure and turns a snapshot into pass, warn and fail lines.
-- /skillroute selftest runs both and keeps the latest run in SkillRouteDB.selftest, which the game writes
-- on /reload or logout; tests/read_selftest.py reads it from there. Nothing here clicks, crafts or moves
-- anything outside Skill Route: it switches the panel's own tabs and puts back the one you were on.
SkillRoute = SkillRoute or {}
local T = {}
SkillRoute.SelfTest = T

local TABS = { "route", "shop" }
local NEAR = 2     -- pixels an edge may be off and still count as lined up
local GAP_MIN, GAP_MAX = 20, 60

-- Judging (pure) ---------------------------------------------------------------

local function top(r) return r[2] + r[4] end
local function right(r) return r[1] + r[3] end

-- Overlap of two rects in both directions, beyond a small allowance.
local function overlaps(a, b, allow)
  local x = math.min(right(a), right(b)) - math.max(a[1], b[1])
  local y = math.min(top(a), top(b)) - math.max(a[2], b[2])
  return x > allow and y > allow
end

local function inside(r, box, allow)
  return r[1] >= box[1] - allow and r[2] >= box[2] - allow and right(r) <= right(box) + allow and top(r) <= top(box) + allow
end

local function fmt(r) return ("%d,%d %dx%d"):format(r[1], r[2], r[3], r[4]) end

-- Returns { { name, ok, level, detail } ... }. A measurement the client could not give is "not measurable": it passes.
function T.judge(s)
  local out = {}
  local function add(name, ok, level, detail) out[#out + 1] = { name = name, ok = ok, level = level, detail = detail or "" } end
  local function skip(name, why) add(name, true, "fail", "not measurable" .. (why and (": " .. why) or "")) end
  local tabs = s.tabs or {}
  local first = tabs.route or tabs.step or tabs.shop or {}
  local dock, art = first.dock, s.host and (s.host.art or s.host.rect)

  -- Docks to the art: top and bottom lined up with the host's visible edges, and not on top of it
  if dock and art then
    local dt, db = top(dock) - top(art), dock[2] - art[2]
    local clear = dock[1] >= right(art) - 1
    add("Docks to the art", math.abs(dt) <= NEAR and math.abs(db) <= NEAR and clear, "fail",
      ("top %+d, bottom %+d, left edge %s the art (dock %s, art %s)"):format(dt, db, clear and "clear of" or "inside", fmt(dock), fmt(art)))
    local gap = dock[1] - right(art)
    add("Tab gap", gap >= GAP_MIN and gap <= GAP_MAX, "warn", ("%d px between the art and the panel"):format(gap))
  else
    skip("Docks to the art", "no rect for the panel or the profession window")
  end

  -- Skill bar: a range, a value in it, a fill that shows when there is progress
  local bar = first.bar
  if bar and bar.lo and bar.hi and bar.value then
    local why = {}
    -- like the game's own bar it runs from 0, so 75 of 150 shows half full (0.5.0 started it at the skill: empty)
    if bar.lo ~= 0 then why[#why + 1] = ("starts at %d, not 0"):format(bar.lo) end
    if bar.hi <= bar.lo then why[#why + 1] = "max not above min" end
    if bar.value < bar.lo or bar.value > bar.hi then why[#why + 1] = "value out of range" end
    if bar.value > bar.lo and bar.fillW and bar.fillW < 1 then why[#why + 1] = "fill has no width" end
    if bar.textured == false then why[#why + 1] = "fill has no texture" end
    add("Skill bar", #why == 0, "fail", #why == 0 and ("%d of %d to %d, fill %s px"):format(bar.value, bar.lo, bar.hi, tostring(bar.fillW and math.floor(bar.fillW))) or table.concat(why, ", "))
  else
    skip("Skill bar")
  end

  -- On screen
  if dock and s.screen then
    add("On screen", inside(dock, s.screen, 1), "warn", ("panel %s, screen %s"):format(fmt(dock), fmt(s.screen)))
  end

  for _, tab in ipairs(TABS) do
    local t = tabs[tab]
    if t then
      -- Tab isolation: nothing another tab owns is visible
      local bleed = {}
      for _, o in ipairs(t.owned or {}) do
        if o.tab ~= tab and o.visible then bleed[#bleed + 1] = o.tab .. "." .. o.name end
      end
      add(("Tab isolation (%s)"):format(tab), #bleed == 0, "fail", #bleed == 0 and "" or ("showing: " .. table.concat(bleed, ", ")))

      -- One-line text: wraps or cuts off. Route ranges and labels fail, tile names only warn.
      local bad, soft = {}, {}
      for _, x in ipairs(t.texts or {}) do
        local wrapped = x.lines and x.lines > 1
        local over = x.lines == nil and x.textW and x.width and x.textW > x.width + 1
        if wrapped or x.truncated or over then
          local note = ("%s \"%s\"%s"):format(x.name, x.text or "", wrapped and (" on " .. x.lines .. " lines") or (x.truncated and " cut off" or " too wide"))
          if x.kind == "tile" then soft[#soft + 1] = note else bad[#bad + 1] = note end
        end
      end
      add(("One-line text (%s)"):format(tab), #bad == 0, "fail", table.concat(bad, "; "))
      if #soft > 0 then add(("Tile names (%s)"):format(tab), false, "warn", table.concat(soft, "; ")) end

      -- Inside the panel: this tab's visible widgets and the controls stay within the panel
      local box = t.dock or dock
      if box then
        local out_ = {}
        for _, o in ipairs(t.owned or {}) do
          if o.tab == tab and o.visible and o.rect and not inside(o.rect, box, 1) then out_[#out_ + 1] = o.name end
        end
        for _, c in ipairs(t.controls or {}) do
          if c.rect and not inside(c.rect, box, 1) then out_[#out_ + 1] = c.name end
        end
        add(("Inside the panel (%s)"):format(tab), #out_ == 0, "fail", #out_ == 0 and "" or ("sticking out: " .. table.concat(out_, ", ")))
      end

      -- No overlaps: controls never; this tab's own widgets only warn
      local hits = {}
      local cs = t.controls or {}
      for i = 1, #cs do
        for j = i + 1, #cs do
          if cs[i].rect and cs[j].rect and overlaps(cs[i].rect, cs[j].rect, 1) then hits[#hits + 1] = cs[i].name .. "/" .. cs[j].name end
        end
      end
      add(("Controls apart (%s)"):format(tab), #hits == 0, "fail", table.concat(hits, ", "))
      local mine = {}
      for _, o in ipairs(t.owned or {}) do if o.tab == tab and o.visible and o.rect then mine[#mine + 1] = o end end
      local soft2 = {}
      for i = 1, #mine do
        for j = i + 1, #mine do
          if overlaps(mine[i].rect, mine[j].rect, NEAR) then soft2[#soft2 + 1] = mine[i].name .. "/" .. mine[j].name end
        end
      end
      if #soft2 > 0 then add(("Widgets apart (%s)"):format(tab), false, "warn", table.concat(soft2, ", ")) end
    end
  end
  return out
end

-- Totals: passed, failed, warnings.
function T.count(results)
  local pass, fail, warn = 0, 0, 0
  for _, r in ipairs(results) do
    if r.ok then pass = pass + 1 elseif r.level == "warn" then warn = warn + 1 else fail = fail + 1 end
  end
  return pass, fail, warn
end

-- Measuring (in game) ----------------------------------------------------------

local function call(w, method, ...)
  if type(w) ~= "table" or type(w[method]) ~= "function" then return nil end
  local res = { pcall(w[method], w, ...) }
  if not res[1] then return nil end
  return unpack(res, 2)
end

-- In screen units: each frame reports its rect in its own scale, and Naowh's window can be scaled
-- differently from ours, so everything is multiplied out before it is compared.
local function rect(w)
  local l, b, width, h = call(w, "GetRect")
  if not (l and b and width and h) then return nil end
  local s = call(w, "GetEffectiveScale") or 1
  local ui = call(UIParent, "GetEffectiveScale") or 1
  local k = s / ui
  return { l * k, b * k, width * k, h * k }
end

local function text(name, kind, fs)
  if not fs or call(fs, "IsVisible") ~= true then return nil end
  local s = call(fs, "GetText")
  if not s or s == "" then return nil end
  return { name = name, kind = kind, text = (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")),
    lines = call(fs, "GetNumLines"), truncated = call(fs, "IsTruncated"),
    textW = call(fs, "GetUnboundedStringWidth") or call(fs, "GetStringWidth"), width = call(fs, "GetWidth") }
end

local function measureTab(P)
  local t = { dock = rect(P.frame), owned = {}, texts = {}, controls = {} }
  local p1, rel, p2, x, y = call(P.frame, "GetPoint", 1)
  t.point = { p1, rel and call(rel, "GetName") or nil, p2, x, y }
  for tab, set in pairs(P.owners or {}) do
    for name, w in pairs(set) do
      t.owned[#t.owned + 1] = { tab = tab, name = name, visible = call(w, "IsVisible") == true, rect = rect(w) }
    end
  end
  table.sort(t.owned, function(a, b) return a.tab .. a.name < b.tab .. b.name end)
  for i, row in ipairs(P.list and P.list.rows or {}) do
    if call(row, "IsVisible") then
      t.texts[#t.texts + 1] = text(("route row %d range"):format(i), "range", row.pre)
      t.texts[#t.texts + 1] = text(("route row %d"):format(i), "label", row.left)
    end
  end
  for i, tile in ipairs(P.tiles or {}) do
    t.texts[#t.texts + 1] = text(("tile %d name"):format(i), "tile", tile.name)
    t.texts[#t.texts + 1] = text(("tile %d count"):format(i), "label", tile.count)
  end
  t.texts[#t.texts + 1] = text("title", "label", P.title)
  t.texts[#t.texts + 1] = text("skill bar text", "label", P.bar and P.bar.text)
  for _, c in ipairs({ { "Craft All", P.all }, { "<", P.minus }, { "count", P.count }, { ">", P.plus }, { "Craft", P.craft },
    { "Target", P.target }, { "gear", P.gear } }) do
    if c[2] and call(c[2], "IsVisible") then t.controls[#t.controls + 1] = { name = c[1], rect = rect(c[2]) } end
  end
  local s = P.bar and P.bar.status
  if s then
    local lo, hi = call(s, "GetMinMaxValues")
    local fill = call(s, "GetStatusBarTexture")
    local textured = nil
    if fill then textured = (call(fill, "GetAtlas") or call(fill, "GetTexture") or call(fill, "GetTextureFileID")) ~= nil end
    t.bar = { lo = lo, hi = hi, value = call(s, "GetValue"), fillW = fill and call(fill, "GetWidth"), textured = textured }
  end
  return t
end

local running = false

-- Measures each tab a frame after switching to it (a rect is only right the frame after a change),
-- then puts the panel back on the tab it was on. done(snapshot) or done(nil, why).
function T.collect(done)
  local D = SkillRoute.Dock
  if running then return done(nil, "a self-test is already running.") end
  if not (D and D.shown()) then return done(nil, "open a profession window first, so the panel is docked.") end
  running = true
  local was = D.tab()
  local P = D.parts()
  local host = D.host()
  local snap = { tabs = {}, profession = D.profession(), screen = rect(UIParent) }
  if host then
    snap.host = { name = call(host, "GetName"), rect = rect(host) }
    local art = type(host.forever) == "table" and rect(host.forever) or nil
    snap.host.art = art
  end
  local i = 0
  local function nextTab()
    i = i + 1
    if i > #TABS then
      D.setTab(was)
      running = false
      return done(snap)
    end
    D.setTab(TABS[i])
    C_Timer.After(0, function()
      local ok, t = pcall(measureTab, D.parts())
      if ok then snap.tabs[TABS[i]] = t else snap.tabs[TABS[i]] = { error = tostring(t) } end
      nextTab()
    end)
  end
  nextTab()
end

local PREFIX = "|cff66ccffSkill Route:|r "

-- /skillroute selftest
function T.run()
  T.collect(function(snap, why)
    if not snap then return print(PREFIX .. "self-test: " .. why) end
    local results = T.judge(snap)
    local pass, fail, warn = T.count(results)
    local version = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata("SkillRoute", "Version"))
      or (GetAddOnMetadata and GetAddOnMetadata("SkillRoute", "Version"))
    SkillRouteDB = SkillRouteDB or {}
    SkillRouteDB.selftest = { at = time(), version = version, character = UnitName and UnitName("player"),
      profession = snap.profession, host = snap.host and snap.host.name, results = results, snapshot = snap }
    print(PREFIX .. ("self-test: %d passed, %d failed, %d warnings. /reload to save it."):format(pass, fail, warn))
    for _, r in ipairs(results) do
      if not r.ok then print(("  %s%s|r: %s"):format(r.level == "warn" and "|cffffd100" or "|cffff6060", r.name, r.detail)) end
    end
    if SkillRoute.Log then SkillRoute.Log.add("selftest", ("%d passed, %d failed, %d warnings"):format(pass, fail, warn)) end
  end)
end

-- Log.lua: a short local record of what the addon did (each plan, each failure), kept in the
-- saved variables file. An addon cannot send anything anywhere: the record leaves the machine
-- only if the player copies the report out of /skillroute log and pastes it somewhere.
-- No character, realm or account names are written here.
SkillRoute = SkillRoute or {}
local Log = {}
SkillRoute.Log = Log

local KEEP, SHOWN = 200, 40
local seen = {}

local function store()
  SkillRouteDB = SkillRouteDB or {}
  SkillRouteDB.log = SkillRouteDB.log or {}
  return SkillRouteDB.log
end

function Log.add(kind, text)
  local log = store()
  log[#log + 1] = { t = time and time() or 0, kind = kind, text = tostring(text) }
  while #log > KEEP do table.remove(log, 1) end
end

-- For a failure that would repeat on every item or every frame: written once per session.
function Log.fail(what, err)
  if seen[what] then return end
  seen[what] = true
  Log.add("fail", what .. ": " .. tostring(err))
end

function Log.clear()
  SkillRouteDB = SkillRouteDB or {}
  SkillRouteDB.log = {}
  seen = {}
end

-- One line saying what this ran on, so a report can be read without asking.
function Log.environment()
  local version, client = "?", "?"
  local meta = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
  if meta then
    local ok, v = pcall(meta, "SkillRoute", "Version")
    if ok and v then version = v end
  end
  if GetBuildInfo then
    local ok, number, build, _, interface = pcall(GetBuildInfo)
    if ok then client = ("%s.%s, interface %s"):format(tostring(number), tostring(build), tostring(interface)) end
  end
  local tsm = type(TSM_API) == "table" and "yes" or "no"
  local syndicator = type(Syndicator) == "table" and "yes" or "no"
  return ("Skill Route %s, client %s, TradeSkillMaster %s, Syndicator %s"):format(version, client, tsm, syndicator)
end

-- The report to copy: the environment line, the tally, the planning odds, the spend against the plan,
-- then the newest entries, oldest first.
function Log.report(count)
  local log, lines = store(), { Log.environment() }
  local stamp = date or (os and os.date)
  for i = math.max(1, #log - (count or SHOWN) + 1), #log do
    local e = log[i]
    lines[#lines + 1] = ("%s  %s  %s"):format(stamp and stamp("%m-%d %H:%M", e.t) or tostring(e.t), e.kind, e.text)
  end
  if #log == 0 then lines[#lines + 1] = "Nothing recorded yet." end
  if SkillRoute.Tally then
    table.insert(lines, 2, SkillRoute.Tally.text())
    if SkillRoute.Tally.planText then table.insert(lines, 3, SkillRoute.Tally.planText()) end
  end
  if SkillRoute.Spend and SkillRoute.Spend.text then
    table.insert(lines, SkillRoute.Tally and (SkillRoute.Tally.planText and 4 or 3) or 2, SkillRoute.Spend.text())
  end
  return table.concat(lines, "\n")
end

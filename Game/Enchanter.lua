-- Enchanter.lua: whose Enchanting skill decides what can be disenchanted. The crafter if they
-- have Enchanting, else your best enchanter on the same realm and faction, else a skill set by hand.
SkillRoute = SkillRoute or {}
local Enchanter = {}
SkillRoute.Enchanter = Enchanter
local ENCHANTING_LINE = 333

local function db()
  SkillRouteDB = SkillRouteDB or {}
  SkillRouteDB.enchanters = SkillRouteDB.enchanters or {}
  return SkillRouteDB
end

local function me()
  return UnitName("player"), GetRealmName(), UnitFactionGroup("player")
end

-- The Enchanting skill of the character being played; nil when it has none.
function Enchanter.own()
  local skill = SkillRoute.Character.skillOf(ENCHANTING_LINE)
  return skill and skill > 0 and skill or nil
end

function Enchanter.record()
  local name, realm, faction = me()
  if not (name and realm) then return end
  local key = name .. "-" .. realm
  local skill = Enchanter.own()
  if skill then
    db().enchanters[key] = { name = name, realm = realm, faction = faction, skill = skill, seen = time() }
  else
    db().enchanters[key] = nil
  end
end

-- The best enchanter among your other characters that this one can mail to.
function Enchanter.best()
  local name, realm, faction = me()
  local best
  for _, c in pairs(db().enchanters) do
    if c.realm == realm and c.faction == faction and c.name ~= name and (not best or c.skill > best.skill) then
      best = c
    end
  end
  return best
end

-- { skill, name, how } where how is "own", "hand" or "alt"; nil when nobody can disenchant.
function Enchanter.get()
  local own = Enchanter.own()
  if own then return { skill = own, name = (me()), how = "own" } end
  if db().handSkill then return { skill = db().handSkill, how = "hand" } end
  local best = Enchanter.best()
  if best then return { skill = best.skill, name = best.name, how = "alt" } end
end

-- A skill typed in by hand, for an enchanter not logged in yet. Wins over saved characters on
-- every character without its own Enchanting, until cleared. Returns true, or false and why.
function Enchanter.set(text)
  local skill = tonumber(text)
  if not skill or skill < 1 or skill > 300 or skill ~= math.floor(skill) then
    return false, "give a whole skill from 1 to 300, for example /skillroute enchanter 150."
  end
  db().handSkill = skill
  return true
end

function Enchanter.clear()
  db().handSkill = nil
end

function Enchanter.text()
  local e = Enchanter.get()
  if not e then return "No enchanter: crafts are vendored. Log in on your enchanter once, or /skillroute enchanter 150." end
  if e.how == "own" then return ("Enchanter: you (%d)"):format(e.skill) end
  if e.how == "hand" then return ("Enchanter: skill %d, set by hand"):format(e.skill) end
  return ("Enchanter: %s (%d)"):format(e.name, e.skill)
end

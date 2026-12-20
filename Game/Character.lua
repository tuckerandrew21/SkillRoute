-- Character.lua: the played character's professions, the recipes it knows, and the recipes it
-- has chosen to leave out.
SkillRoute = SkillRoute or {}
local Character = {}
SkillRoute.Character = Character

-- Skill lines of the professions Skill Route has data for.
Character.LINES = { [197] = "Tailoring", [333] = "Enchanting", [165] = "Leatherworking", [202] = "Engineering", [171] = "Alchemy" }
Character.RANK_CAPS = { 75, 150, 225, 300 }

-- The profession names, sorted: { "Alchemy", "Enchanting", ... }.
function Character.names()
  local out = {}
  for _, name in pairs(Character.LINES) do out[#out + 1] = name end
  table.sort(out)
  return out
end

-- "Alchemy, Enchanting, Engineering, Leatherworking or Tailoring", for messages.
function Character.planned()
  local names = Character.names()
  if #names < 2 then return names[1] or "" end
  return table.concat(names, ", ", 1, #names - 1) .. " or " .. names[#names]
end

local function db()
  SkillRouteDB = SkillRouteDB or {}
  SkillRouteDB.leftOut = SkillRouteDB.leftOut or {}
  return SkillRouteDB
end

function Character.key()
  return (UnitName("player") or "?") .. "-" .. (GetRealmName() or "?")
end

-- Every profession slot as { line, name, skill, cap }.
local function slots()
  local out = {}
  if not (GetProfessions and GetProfessionInfo) then return out end
  local indices = { GetProfessions() }
  for i = 1, 6 do
    if indices[i] then
      local ok, name, _, rank, cap, _, _, line = pcall(GetProfessionInfo, indices[i])
      if ok and line then
        out[#out + 1] = { line = line, name = name, skill = rank or 0, cap = cap or 75 }
      end
    end
  end
  return out
end

function Character.skillOf(line)
  for _, s in ipairs(slots()) do
    if s.line == line then return s.skill end
  end
end

-- The professions this character has that Skill Route can plan: { { name, skill, cap }, ... }.
function Character.professions()
  local out = {}
  for _, s in ipairs(slots()) do
    local name = Character.LINES[s.line]
    if name and SkillRoute.Data.professions[name] then out[#out + 1] = { name = name, skill = s.skill, cap = s.cap } end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

function Character.profession(name)
  for _, p in ipairs(Character.professions()) do
    if p.name == name then return p end
  end
end

-- The profession whose window is open, if it is one we plan.
function Character.openProfession()
  if not (C_TradeSkillUI and C_TradeSkillUI.GetBaseProfessionInfo) then return nil end
  local ok, info = pcall(C_TradeSkillUI.GetBaseProfessionInfo)
  local line = ok and info and (info.professionID or info.parentProfessionID)
  return line and Character.LINES[line] or nil
end

function Character.knows(spell)
  if C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo then
    local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, spell)
    if ok and info and info.learned == true then return true end
  end
  if C_SpellBook and C_SpellBook.IsSpellKnown then
    local ok, known = pcall(C_SpellBook.IsSpellKnown, spell)
    if ok and known == true then return true end
  end
  if IsPlayerSpell then
    local ok, known = pcall(IsPlayerSpell, spell)
    if ok and known == true then return true end
  end
  return false
end

function Character.leftOut()
  local all = db().leftOut
  all[Character.key()] = all[Character.key()] or {}
  return all[Character.key()]
end

function Character.leaveOut(spell) Character.leftOut()[spell] = true end
function Character.putBack(spell) Character.leftOut()[spell] = nil end

-- Working Overtime rank -----------------------------------------------------
-- The talent sits in the legacy talent trees (Constants.LegacyConsts.LEGACY_TREE_*_ID), read through
-- C_Traits as AltRest reads Well Rested. It is found by its spell number or its name, so no node
-- number is hardcoded; where it was found is remembered for the session.
local OVERTIME_SPELL, OVERTIME_NAME = 1225451, "Working Overtime"
local found = {}

local function call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  if ok then return v end
end

local function spellName(id)
  return (C_Spell and call(C_Spell.GetSpellName, id)) or call(GetSpellInfo, id)
end

-- How long one cast of a spell takes in milliseconds, from the game; nil when it cannot say.
local function castTime(id)
  local info = C_Spell and call(C_Spell.GetSpellInfo, id)
  if type(info) == "table" and type(info.castTime) == "number" then return info.castTime end
  if type(GetSpellInfo) == "function" then
    local ok, _, _, _, ms = pcall(GetSpellInfo, id)
    if ok and type(ms) == "number" then return ms end
  end
end
Character.castTime = castTime

local function isOvertime(config, node)
  for _, entryID in ipairs(node.entryIDs or {}) do
    local entry = call(C_Traits.GetEntryInfo, config, entryID)
    local def = entry and entry.definitionID and call(C_Traits.GetDefinitionInfo, entry.definitionID)
    if def then
      if def.spellID == OVERTIME_SPELL or def.overriddenSpellID == OVERTIME_SPELL or def.overrideName == OVERTIME_NAME then return true end
      local id = def.spellID or def.overriddenSpellID
      if id and spellName(id) == OVERTIME_NAME then return true end
    end
  end
  return false
end

local function rankOf(node)
  local rank = node.activeRank or node.currentRank
  if type(rank) ~= "number" or (issecretvalue and issecretvalue(rank)) then return nil end
  return rank
end

-- The Working Overtime rank (0 to 5) of the character being played, or nil plus the reason it is
-- unknown. Never raises.
function Character.overtime()
  local consts = Constants and Constants.LegacyConsts
  if not (type(C_Traits) == "table" and type(consts) == "table") then return nil, "no legacy talent data on this client" end
  if found.node then
    local config = call(C_Traits.GetConfigIDByTreeID, found.tree)
    local node = config and call(C_Traits.GetNodeInfo, config, found.node)
    local rank = node and rankOf(node)
    if rank then return rank end
    return nil, "talent could not be read"
  end
  if found.missed then return nil, found.missed end
  local trees = 0
  for key, tree in pairs(consts) do
    if type(key) == "string" and key:find("^LEGACY_TREE_") and key:find("_ID$") and not key:find("NODE") and type(tree) == "number" then
      local config = call(C_Traits.GetConfigIDByTreeID, tree)
      if config then trees = trees + 1 end
      for _, nodeID in ipairs(config and call(C_Traits.GetTreeNodes, tree) or {}) do
        local node = call(C_Traits.GetNodeInfo, config, nodeID)
        if node and isOvertime(config, node) then
          found.tree, found.node = tree, nodeID
          local rank = rankOf(node)
          if rank then return rank end
          return nil, "talent could not be read"
        end
      end
    end
  end
  if trees == 0 then return nil, "legacy talents not loaded" end -- retried on the next call
  found.missed = "Working Overtime not found in the legacy talents"
  return nil, found.missed
end

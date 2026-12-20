-- Trainer.lua: what a profession trainer charges for each recipe, read while the trainer window is
-- open. Fees are in neither the game's tables nor the wiki, so they are learned as the player visits
-- trainers. Only reads the window: Skill Route never buys training. A recipe the trainer shows as
-- already learned is marked learned for this character, so its fee is never charged.
SkillRoute = SkillRoute or {}
local Trainer = {}
SkillRoute.Trainer = Trainer

-- The trainer recipes of a profession with this name.
local function named(list, name)
  local out = {}
  for _, r in ipairs(list or {}) do
    if r.source == "trainer" and r.name == name then out[#out + 1] = r end
  end
  return out
end

-- The profession a service teaches: its skill requirement when that is a profession we plan, else
-- the one profession with a trainer recipe of that name (nil when none or more than one has it).
local function professionOf(skill, name)
  local profs = SkillRoute.Data.professions
  if type(skill) == "string" and profs[skill] then return skill end
  local found
  for prof, list in pairs(profs) do
    if #named(list, name) > 0 then
      if found then return nil end
      found = prof
    end
  end
  return found
end

-- The skill each trainer recipe needs, as a trainer window showed it: { [spell] = skill }. The data's
-- learn level is a wiki's (or a recipe item's); a trainer's word wins (Sandpaper: the wiki said 120,
-- the trainer 130).
function Trainer.learnAt()
  local all = type(SkillRouteDB) == "table" and SkillRouteDB.learnAt
  return type(all) == "table" and all or {}
end

-- Puts the trainers' learn levels on the recipe data, so every plan and the window use them.
function Trainer.apply(learnAt)
  local profs = SkillRoute.Data and SkillRoute.Data.professions or {}
  for _, list in pairs(profs) do
    for _, r in ipairs(list) do
      local at = (learnAt or Trainer.learnAt())[r.spell]
      if r.source == "trainer" and type(at) == "number" and at > 0 then r.learn = at end
    end
  end
end

-- Reads every service the trainer window shows and saves the fee of each trainer recipe among them,
-- and the skill it needs. Collects first and writes at the end, so a read that fails saves nothing.
-- Returns how many recipes.
function Trainer.record()
  local fees, trained, needs, n = {}, {}, {}, 0
  for i = 1, GetNumTrainerServices() or 0 do
    local name, _, category = GetTrainerServiceInfo(i)
    if name and category ~= "header" then
      local skillName, skillRank = GetTrainerServiceSkillReq(i)
      local prof = professionOf(skillName, name)
      local cost = GetTrainerServiceCost(i)
      if prof and type(cost) == "number" and cost >= 0 then
        for _, r in ipairs(named(SkillRoute.Data.professions[prof], name)) do
          if fees[r.spell] == nil then n = n + 1 end
          fees[r.spell] = cost
          if category == "used" then trained[r.spell] = true end
          -- the skill asked, only when the requirement is this profession's own skill
          if skillName == prof and type(skillRank) == "number" and skillRank > 0 then needs[r.spell] = skillRank end
        end
      end
    end
  end
  -- the character's key before any write, so a failure there saves nothing (no fees without their learned marks)
  local key = next(trained) and SkillRoute.Character.key()
  SkillRouteDB = SkillRouteDB or {}
  if type(SkillRouteDB.fees) ~= "table" then SkillRouteDB.fees = {} end
  for spell, cost in pairs(fees) do SkillRouteDB.fees[spell] = cost end
  if next(needs) then
    if type(SkillRouteDB.learnAt) ~= "table" then SkillRouteDB.learnAt = {} end
    for spell, at in pairs(needs) do SkillRouteDB.learnAt[spell] = at end
    Trainer.apply(needs)
  end
  if next(trained) then
    if type(SkillRouteDB.trained) ~= "table" then SkillRouteDB.trained = {} end
    if type(SkillRouteDB.trained[key]) ~= "table" then SkillRouteDB.trained[key] = {} end
    for spell in pairs(trained) do SkillRouteDB.trained[key][spell] = true end
  end
  return n
end

-- The last fee a trainer showed for a recipe, in copper, or nil when none was seen.
function Trainer.fee(spell)
  local fees = type(SkillRouteDB) == "table" and SkillRouteDB.fees
  local fee = type(fees) == "table" and fees[spell]
  if type(fee) == "number" then return fee end
  return nil
end

-- True when a trainer showed this character the recipe as already learned.
function Trainer.trained(spell)
  local all = type(SkillRouteDB) == "table" and SkillRouteDB.trained
  if type(all) ~= "table" then return false end
  local ok, key = pcall(SkillRoute.Character.key)
  local mine = ok and all[key]
  return type(mine) == "table" and mine[spell] == true
end

if CreateFrame then
  local frame = CreateFrame("Frame")
  pcall(frame.RegisterEvent, frame, "TRAINER_SHOW")
  pcall(frame.RegisterEvent, frame, "TRAINER_UPDATE")
  pcall(frame.RegisterEvent, frame, "PLAYER_LOGIN")
  frame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
      local applied, problem = pcall(Trainer.apply)
      if not applied then SkillRoute.Log.fail("trainer learn levels", problem) end
      return
    end
    local ok, n = pcall(Trainer.record)
    if not ok then return SkillRoute.Log.fail("trainer", n) end
    if event == "TRAINER_SHOW" and n > 0 then SkillRoute.Log.add("trainer", ("fees seen for %d recipes"):format(n)) end
  end)
end

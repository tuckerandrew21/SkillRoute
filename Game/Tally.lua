-- Tally.lua: checks the planner's skill-up odds against what really happens. For every craft of
-- a recipe we know, it adds the chance the planner assumed and whether a skill point followed.
-- Over enough crafts "expected" and "gains" should agree; if they do not, the odds rule is wrong
-- for this game version. Kept per recipe in the saved variables, no names.
SkillRoute = SkillRoute or {}
local R = SkillRoute.Rules
local Tally = {}
SkillRoute.Tally = Tally

local WINDOW = 3 -- seconds in which a craft and a skill point are taken to belong together
local bySpell, skills, lastCraft, pending = nil, {}, nil, nil

local function db()
  SkillRouteDB = SkillRouteDB or {}
  SkillRouteDB.tally = SkillRouteDB.tally or {}
  return SkillRouteDB.tally
end

local function now()
  return GetTime and GetTime() or 0
end

local function lookup(spell)
  if not bySpell then
    bySpell = {}
    for name, recipes in pairs(SkillRoute.Data.professions) do
      for _, r in ipairs(recipes) do bySpell[r.spell] = { recipe = r, profession = name } end
    end
  end
  return bySpell[spell]
end

-- A craft finished. The skill point may arrive just before or just after this, so both orders
-- are handled: a point seen in the last few seconds belongs to this craft.
function Tally.craft(spell)
  local hit = spell and lookup(spell)
  if not hit then return end
  local prof = SkillRoute.Character.profession(hit.profession)
  if not prof then return end
  local before, gained = prof.skill, 0
  if pending and pending.profession == hit.profession and now() - pending.at <= WINDOW then
    before, gained = before - pending.gain, pending.gain
  end
  pending = nil
  if before >= prof.cap then return end -- at the cap nothing can be gained: not a fair sample
  local row = db()[spell]
  if not row then
    row = { crafts = 0, gains = 0, expected = 0 }
    db()[spell] = row
  end
  row.crafts = row.crafts + 1
  row.expected = row.expected + R.chance(hit.recipe, before)
  row.gains = row.gains + gained
  -- where the craft fell: the skill the odds were computed at, and the Working Overtime rank (nil when unknown)
  local rank = SkillRoute.Character.overtime()
  row.cells = row.cells or {}
  local cell
  for _, c in ipairs(row.cells) do
    if c.skill == before and c.rank == rank then cell = c break end
  end
  if not cell then
    cell = { skill = before, rank = rank, crafts = 0, gains = 0, hits = 0 }
    row.cells[#row.cells + 1] = cell
  end
  cell.crafts = cell.crafts + 1
  cell.gains = cell.gains + gained
  cell.hits = cell.hits + (gained > 0 and 1 or 0)
  lastCraft = gained == 0 and { spell = spell, profession = hit.profession, at = now(), cell = cell } or nil
end

-- Skill may have changed. Called at login (to learn the starting point) and on every skill event.
function Tally.skill()
  for _, prof in ipairs(SkillRoute.Character.professions()) do
    local was = skills[prof.name]
    skills[prof.name] = prof.skill
    if was and prof.skill > was then
      local gain = prof.skill - was
      if lastCraft and lastCraft.profession == prof.name and now() - lastCraft.at <= WINDOW then
        db()[lastCraft.spell].gains = db()[lastCraft.spell].gains + gain
        lastCraft.cell.gains = lastCraft.cell.gains + gain
        lastCraft.cell.hits = lastCraft.cell.hits + 1
        lastCraft = nil
      else
        pending = { profession = prof.name, gain = gain, at = now() }
      end
    end
  end
end

-- How the odds the planner uses compare with the crafts tallied between yellow and grey.
-- Result: { n, m, low, high, differs, bands = { x7 }, ranks = { ... }, base = { n, m, low, high, differs } }.
-- Only the cells count: an old row's totals carry no skill and cannot be placed on the curve.
-- m is the plain fit over every slope cell (it holds whatever Working Overtime the crafts had);
-- base is the same fit over the cells with a known rank only, each at its own R.overtime(rank), so
-- it is what is left once the talent is counted. Computed on read, never saved.
local BAND_LABELS = { "below yellow", "0 to 20%", "20 to 40%", "40 to 60%", "60 to 80%", "80 to 100%", "grey" }
local PRIOR = 20 -- Beta(PRIOR, PRIOR) on m / 2: centred on the plain formula

local function fit(slope)
  local grid, top = {}, -math.huge
  for i = 1, 199 do
    local m = i / 100
    local logp = (PRIOR - 1) * (math.log(m / 2) + math.log(1 - m / 2))
    for _, c in ipairs(slope) do
      local q = math.min(1 - 1e-9, math.max(1e-9, math.min(1, m * c.p)))
      logp = logp + c.hits * math.log(q) + (c.crafts - c.hits) * math.log(1 - q)
    end
    grid[i] = logp
    if logp > top then top = logp end
  end
  local total, mean = 0, 0
  for i = 1, 199 do
    grid[i] = math.exp(grid[i] - top)
    total = total + grid[i]
    mean = mean + grid[i] * i / 100
  end
  local low, high, run = nil, nil, 0
  for i = 1, 199 do
    run = run + grid[i] / total
    if not low and run >= 0.05 then low = i / 100 end
    if not high and run >= 0.95 then high = i / 100 end
  end
  return mean / total, low, high
end

function Tally.odds(tally)
  tally = tally or db()
  local bands = {}
  for i, label in ipairs(BAND_LABELS) do bands[i] = { label = label, crafts = 0, gains = 0, expected = 0 } end
  local slope, byRank, n = {}, {}, 0
  local baseSlope, baseN = {}, 0
  for spell, row in pairs(tally) do
    local hit = type(row) == "table" and type(row.cells) == "table" and lookup(spell)
    if hit then
      local recipe = hit.recipe
      for _, c in ipairs(row.cells) do
        if type(c) == "table" and type(c.skill) == "number" and type(c.crafts) == "number" then
          local p, gains = R.chance(recipe, c.skill), c.gains or 0
          local index
          if c.skill < recipe.yellow then index = 1
          elseif c.skill >= recipe.grey then index = 7
          else index = 2 + math.min(4, math.floor((c.skill - recipe.yellow) / (recipe.grey - recipe.yellow) * 5)) end
          local band = bands[index]
          band.crafts, band.gains, band.expected = band.crafts + c.crafts, band.gains + gains, band.expected + c.crafts * p
          if p > 0 and p < 1 then
            n = n + c.crafts
            slope[#slope + 1] = { p = p, crafts = c.crafts, hits = math.min(c.hits or 0, c.crafts) }
            if type(c.rank) == "number" then
              -- a rank-less cell may hide a talent read now: it stays out of the base fit
              baseN = baseN + c.crafts
              baseSlope[#baseSlope + 1] = { p = p * R.overtime(c.rank), crafts = c.crafts, hits = math.min(c.hits or 0, c.crafts) }
            end
            local key = c.rank or false
            local r = byRank[key] or { rank = c.rank, crafts = 0, gains = 0, expected = 0 }
            byRank[key] = r
            r.crafts, r.gains, r.expected = r.crafts + c.crafts, r.gains + gains, r.expected + c.crafts * p
          end
        end
      end
    end
  end
  local ranks = {}
  for _, r in pairs(byRank) do ranks[#ranks + 1] = r end
  table.sort(ranks, function(a, b) return (a.rank or -1) < (b.rank or -1) end)
  local m, low, high = fit(slope)
  local bm, blow, bhigh = fit(baseSlope)
  if baseN == 0 then bm = 1 end
  return { n = n, m = m, low = low, high = high, differs = n > 0 and (high < 1 or low > 1), bands = bands, ranks = ranks,
    base = { n = baseN, m = bm, low = blow, high = bhigh, differs = baseN > 0 and (bhigh < 1 or blow > 1) } }
end

-- The odds multiplier planning uses: { k, w, b, applied, rank, n, fit, fitted }. k = w * b, where w is
-- Working Overtime at the rank read now (R.overtime; 1 when unknown) and b the tally's multiplier,
-- applied only once its 90% range excludes 1 (else 1). Which fit b comes from depends on the rank:
-- read now, fit = "rank" (cells with a known rank, each at its own rank, so w carries the talent and
-- rank-less cells that may hide it stay out); not read, fit = "all" (the plain fit over every cell at
-- x1, so whatever talent the crafts had lives in b alone). n is that fit's crafts and fitted the fit
-- itself { n, m, low, high, differs }. Never raises: either part that fails plans at x1.
function Tally.planOdds()
  local okRank, rank = pcall(SkillRoute.Character.overtime)
  if not okRank or type(rank) ~= "number" then rank = nil end
  local w = R.overtime(rank)
  local ok, o = pcall(Tally.odds)
  ok = ok and type(o) == "table"
  local fit, f = rank ~= nil and "rank" or "all", nil
  if ok and fit == "rank" then
    f = o.base
  elseif ok then
    f = { n = o.n, m = o.m, low = o.low, high = o.high, differs = o.differs }
  end
  local applied = ok and type(f) == "table" and f.differs == true
  local b = applied and f.m or 1
  return { k = w * b, w = w, b = b, applied = applied, rank = rank, n = ok and f and f.n or 0, fit = fit, fitted = ok and f or nil }
end

-- One line for the log: the odds planning uses and where they come from. Never raises.
function Tally.planText()
  local ok, text = pcall(function()
    local p = Tally.planOdds()
    local out = ("Planning odds x%.2f: "):format(p.k)
    if p.rank then
      out = out .. ("Working Overtime rank %d at 4%% a rank"):format(p.rank)
    else
      out = out .. "Working Overtime unknown"
    end
    local f = p.fitted
    if f and f.n > 0 then
      out = out .. ("; checked against %d crafts%s, multiplier %.2f (%.2f to %.2f), %s"):format(f.n,
        p.fit == "rank" and " with it counted" or "", f.m, f.low, f.high, p.applied and "applied" or "not applied")
    else
      out = out .. "; not checked yet"
    end
    return out
  end)
  if ok then return text end
  return "Planning odds x1.00: not read: " .. tostring(text)
end

-- One line for the log: every craft counted, then what the odds check says and the talent rank.
-- Never raises: the opening sentence always comes back.
function Tally.text()
  local crafts, gains, expected = 0, 0, 0
  for _, row in pairs(db()) do
    crafts, gains, expected = crafts + row.crafts, gains + row.gains, expected + row.expected
  end
  local text = ("Skill-ups: %d crafts seen, %d points gained, %.1f expected by the planner's odds"):format(crafts, gains, expected)
  local okOdds, o = pcall(Tally.odds)
  if okOdds and type(o) == "table" and o.n > 0 then
    text = text .. ("; odds checked against %d crafts between yellow and grey, multiplier %.2f (%.2f to %.2f)"):format(o.n, o.m, o.low, o.high)
  end
  local okRank, rank, why = pcall(SkillRoute.Character.overtime)
  if not okRank then
    text = text .. "; Working Overtime unknown: " .. tostring(rank)
  elseif rank then
    text = text .. "; Working Overtime rank " .. rank
  else
    text = text .. "; Working Overtime unknown: " .. tostring(why)
  end
  return text
end

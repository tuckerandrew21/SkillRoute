-- Disenchant results: Classic-era rules from Warcraft Wiki, https://warcraft.wiki.gg/wiki/Disenchanting_tables,
-- licensed CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0/), adapted: amounts are chance x mean
-- quantity; Forever changes from Disenchantry 1.3.8
--
-- Hand-written (read 2026-12-15), not generated. This file, and only this file, is offered under
-- CC BY-SA 4.0, as the adaptation requires.
--
-- Classic rules (Warcraft Wiki): the chance of each result and its quantity range; each quantity in
-- a range is equally likely, so the mean is the middle; uncommon and rare shards come one at a time.
-- Forever has only original materials, so the top brackets reach item level 99 (Disenchantry's era rule).
-- Forever's changes (Disenchantry 1.3.8, DisenchantResults.lua and ForecastPolicy.lua):
--   uncommon weapons item level 21 to 30 give Greater Magic Essence;
--   rares item level 5 to 15 give dust 80% 2 to 3x and Lesser Magic Essence 20% 2 to 3x, and item level
--   16 to 19 dust 75% 3 to 4x, Greater Magic Essence 20% 2 to 3x and Small Glimmering Shard 5%
--   (weapons swap the dust and essence chances);
--   the ten wands below cannot be disenchanted.
--
-- Disenchantry's licence, for the Forever changes taken from it:
--
-- MIT License
--
-- Copyright (c) 2026 x_Raven_x
-- Copyright (c) 2026 Rakuga
--
-- Permission is hereby granted, free of charge, to any person obtaining a copy
-- of this software and associated documentation files (the "Software"), to deal
-- in the Software without restriction, including without limitation the rights
-- to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
-- copies of the Software, and to permit persons to whom the Software is
-- furnished to do so, subject to the following conditions:
--
-- The above copyright notice and this permission notice shall be included in all
-- copies or substantial portions of the Software.
--
-- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
-- IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
-- FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
-- AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
-- LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
-- OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
-- SOFTWARE.

SkillRoute = SkillRoute or {}
SkillRoute.Data = SkillRoute.Data or { professions = {} }

-- Rows { mat, class, quality, lowest item level, highest item level, amount per disenchant },
-- the shape Planner's deRows take. amount = chance x mean quantity.
local W, A = 2, 4 -- item classes: weapon, armour
local U, R, E = 2, 3, 4 -- qualities: uncommon (green), rare (blue), epic (purple)

-- materials
local STRANGE, SOUL, VISION, DREAM, ILLUSION = 10940, 11083, 11137, 11176, 16204
local LESSER_MAGIC, GREATER_MAGIC = 10938, 10939
local LESSER_ASTRAL, GREATER_ASTRAL = 10998, 11082
local LESSER_MYSTIC, GREATER_MYSTIC = 11134, 11135
local LESSER_NETHER, GREATER_NETHER = 11174, 11175
local LESSER_ETERNAL, GREATER_ETERNAL = 16202, 16203
local SMALL_GLIMMERING, LARGE_GLIMMERING = 10978, 11084
local SMALL_GLOWING, LARGE_GLOWING = 11138, 11139
local SMALL_RADIANT, LARGE_RADIANT = 11177, 11178
local SMALL_BRILLIANT, LARGE_BRILLIANT = 14343, 14344
local NEXUS = 20725

SkillRoute.Data.deTable = {
  -- Uncommon (green). Armour: dust 75%, essence 20%, shard 5%; weapons: dust 20%, essence 75%, shard 5%
  -- (5 to 15: 80% and 20%, no shard; 21 to 25: 75% and 15%, shard 10%).
  { STRANGE, A, U, 5, 15, 0.80 * 1.5 },            { LESSER_MAGIC, A, U, 5, 15, 0.20 * 1.5 },
  { STRANGE, W, U, 5, 15, 0.20 * 1.5 },            { LESSER_MAGIC, W, U, 5, 15, 0.80 * 1.5 },
  { STRANGE, A, U, 16, 20, 0.75 * 2.5 },           { GREATER_MAGIC, A, U, 16, 20, 0.20 * 1.5 },   { SMALL_GLIMMERING, A, U, 16, 20, 0.05 },
  { STRANGE, W, U, 16, 20, 0.20 * 2.5 },           { GREATER_MAGIC, W, U, 16, 20, 0.75 * 1.5 },   { SMALL_GLIMMERING, W, U, 16, 20, 0.05 },
  { STRANGE, A, U, 21, 25, 0.75 * 5 },             { LESSER_ASTRAL, A, U, 21, 25, 0.15 * 1.5 },   { SMALL_GLIMMERING, A, U, 21, 25, 0.10 },
  -- Forever: weapons item level 21 to 30 give Greater Magic Essence
  { STRANGE, W, U, 21, 25, 0.15 * 5 },             { GREATER_MAGIC, W, U, 21, 25, 0.75 * 1.5 },   { SMALL_GLIMMERING, W, U, 21, 25, 0.10 },
  { SOUL, A, U, 26, 30, 0.75 * 1.5 },              { GREATER_ASTRAL, A, U, 26, 30, 0.20 * 1.5 },  { LARGE_GLIMMERING, A, U, 26, 30, 0.05 },
  { SOUL, W, U, 26, 30, 0.20 * 1.5 },              { GREATER_MAGIC, W, U, 26, 30, 0.75 * 1.5 },   { LARGE_GLIMMERING, W, U, 26, 30, 0.05 },
  { SOUL, A, U, 31, 35, 0.75 * 3.5 },              { LESSER_MYSTIC, A, U, 31, 35, 0.20 * 1.5 },   { SMALL_GLOWING, A, U, 31, 35, 0.05 },
  { SOUL, W, U, 31, 35, 0.20 * 3.5 },              { LESSER_MYSTIC, W, U, 31, 35, 0.75 * 1.5 },   { SMALL_GLOWING, W, U, 31, 35, 0.05 },
  { VISION, A, U, 36, 40, 0.75 * 1.5 },            { GREATER_MYSTIC, A, U, 36, 40, 0.20 * 1.5 },  { LARGE_GLOWING, A, U, 36, 40, 0.05 },
  { VISION, W, U, 36, 40, 0.20 * 1.5 },            { GREATER_MYSTIC, W, U, 36, 40, 0.75 * 1.5 },  { LARGE_GLOWING, W, U, 36, 40, 0.05 },
  { VISION, A, U, 41, 45, 0.75 * 3.5 },            { LESSER_NETHER, A, U, 41, 45, 0.20 * 1.5 },   { SMALL_RADIANT, A, U, 41, 45, 0.05 },
  { VISION, W, U, 41, 45, 0.20 * 3.5 },            { LESSER_NETHER, W, U, 41, 45, 0.75 * 1.5 },   { SMALL_RADIANT, W, U, 41, 45, 0.05 },
  { DREAM, A, U, 46, 50, 0.75 * 1.5 },             { GREATER_NETHER, A, U, 46, 50, 0.20 * 1.5 },  { LARGE_RADIANT, A, U, 46, 50, 0.05 },
  { DREAM, W, U, 46, 50, 0.20 * 1.5 },             { GREATER_NETHER, W, U, 46, 50, 0.75 * 1.5 },  { LARGE_RADIANT, W, U, 46, 50, 0.05 },
  { DREAM, A, U, 51, 55, 0.75 * 3.5 },             { LESSER_ETERNAL, A, U, 51, 55, 0.20 * 1.5 },  { SMALL_BRILLIANT, A, U, 51, 55, 0.05 },
  { DREAM, W, U, 51, 55, 0.20 * 3.5 },             { LESSER_ETERNAL, W, U, 51, 55, 0.75 * 1.5 },  { SMALL_BRILLIANT, W, U, 51, 55, 0.05 },
  { ILLUSION, A, U, 56, 60, 0.75 * 1.5 },          { GREATER_ETERNAL, A, U, 56, 60, 0.20 * 1.5 }, { LARGE_BRILLIANT, A, U, 56, 60, 0.05 },
  { ILLUSION, W, U, 56, 60, 0.20 * 1.5 },          { GREATER_ETERNAL, W, U, 56, 60, 0.75 * 1.5 }, { LARGE_BRILLIANT, W, U, 56, 60, 0.05 },
  { ILLUSION, A, U, 61, 99, 0.75 * 3.5 },          { GREATER_ETERNAL, A, U, 61, 99, 0.20 * 2.5 }, { LARGE_BRILLIANT, A, U, 61, 99, 0.05 },
  { ILLUSION, W, U, 61, 99, 0.20 * 3.5 },          { GREATER_ETERNAL, W, U, 61, 99, 0.75 * 2.5 }, { LARGE_BRILLIANT, W, U, 61, 99, 0.05 },

  -- Rare (blue): one shard, except Forever's dust and essence at item level 5 to 19
  { SMALL_GLIMMERING, A, R, 1, 4, 1 },             { SMALL_GLIMMERING, W, R, 1, 4, 1 },
  { STRANGE, A, R, 5, 15, 0.80 * 2.5 },            { LESSER_MAGIC, A, R, 5, 15, 0.20 * 2.5 },
  { STRANGE, W, R, 5, 15, 0.20 * 2.5 },            { LESSER_MAGIC, W, R, 5, 15, 0.80 * 2.5 },
  { STRANGE, A, R, 16, 19, 0.75 * 3.5 },           { GREATER_MAGIC, A, R, 16, 19, 0.20 * 2.5 },   { SMALL_GLIMMERING, A, R, 16, 19, 0.05 },
  { STRANGE, W, R, 16, 19, 0.20 * 3.5 },           { GREATER_MAGIC, W, R, 16, 19, 0.75 * 2.5 },   { SMALL_GLIMMERING, W, R, 16, 19, 0.05 },
  { SMALL_GLIMMERING, A, R, 20, 25, 1 },           { SMALL_GLIMMERING, W, R, 20, 25, 1 },
  { LARGE_GLIMMERING, A, R, 26, 30, 1 },           { LARGE_GLIMMERING, W, R, 26, 30, 1 },
  { SMALL_GLOWING, A, R, 31, 35, 1 },              { SMALL_GLOWING, W, R, 31, 35, 1 },
  { LARGE_GLOWING, A, R, 36, 40, 1 },              { LARGE_GLOWING, W, R, 36, 40, 1 },
  { SMALL_RADIANT, A, R, 41, 45, 1 },              { SMALL_RADIANT, W, R, 41, 45, 1 },
  { LARGE_RADIANT, A, R, 46, 50, 1 },              { LARGE_RADIANT, W, R, 46, 50, 1 },
  { SMALL_BRILLIANT, A, R, 51, 55, 1 },            { SMALL_BRILLIANT, W, R, 51, 55, 1 },
  { LARGE_BRILLIANT, A, R, 56, 99, 0.995 },        { NEXUS, A, R, 56, 99, 0.005 },
  { LARGE_BRILLIANT, W, R, 56, 99, 0.995 },        { NEXUS, W, R, 56, 99, 0.005 },

  -- Epic (purple): shards 2 to 4x, then Nexus Crystal 1x at 56 to 60 and 1 to 2x from 61
  { SMALL_RADIANT, A, E, 40, 45, 1 * 3 },          { SMALL_RADIANT, W, E, 40, 45, 1 * 3 },
  { LARGE_RADIANT, A, E, 46, 50, 1 * 3 },          { LARGE_RADIANT, W, E, 46, 50, 1 * 3 },
  { SMALL_BRILLIANT, A, E, 51, 55, 1 * 3 },        { SMALL_BRILLIANT, W, E, 51, 55, 1 * 3 },
  { NEXUS, A, E, 56, 60, 1 },                      { NEXUS, W, E, 56, 60, 1 },
  { NEXUS, A, E, 61, 99, 1 * 1.5 },                { NEXUS, W, E, 61, 99, 1 * 1.5 },
}

-- Items the game refuses to disenchant whatever their quality and item level.
SkillRoute.Data.noDisenchant = {
  [11287] = true, -- Lesser Magic Wand
  [11288] = true, -- Greater Magic Wand
  [11289] = true, -- Lesser Mystic Wand
  [11290] = true, -- Greater Mystic Wand
  [247789] = true, -- Novice's Practice Wand (Forever)
  [249144] = true, -- Twisted Nether Wand (Forever)
  [249232] = true, -- Lesser Eternal Wand (Forever)
  [249234] = true, -- Dreambough Wand (Forever)
  [249237] = true, -- Greater Eternal Wand (Forever)
  [249385] = true, -- Brilliant Wand (Forever)
}

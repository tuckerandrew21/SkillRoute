# Skill Route

The cheapest way to level a crafting profession in World of Warcraft: Forever, worked out from live auction, vendor and disenchant prices.

Skill Route plans every step from your current skill to your target: what to craft, how many, what to buy and where, and what you get back by selling or disenchanting the results. It picks the route with the lowest expected net cost, counting the chance that a craft gives a skill point.

## Professions
Tailoring, Enchanting, Leatherworking, Engineering and Alchemy.

## Features
- **Docks beside the profession window** (the game's, or Naowh Forever's) and opens and closes with it.
- **Route tab:** every step with cost each, profit, skill-up chance and how many crafts to expect. Click a step to see its materials against what you hold, the skill-up bar, and what to buy and sell.
- **Shopping tab:** what to buy from a vendor and on the auction house, a money summary, and a TradeSkillMaster search to copy.
- **Craft and Craft All** make the step you are on and stop at its end.
- **Uses materials you already own,** in bags, bank and mail, and (with Syndicator) on your other characters.
- **Disenchant value:** counts the dust and essences a craft disenchants into, using your best enchanter's skill on the same realm.
- **Vendor panel:** at a vendor who sells something on your list, buy what is missing in one click.
- **Route choice:** Cheapest, Balanced or Fastest (fewer crafts for a little more gold).
- A route is kept once made, so it never changes under materials you already bought. Refresh plans again, and a line tells you when a much better route is available.

## Requirements
- **TradeSkillMaster** with its desktop app running, for auction prices.
- Optional: **Syndicator** (materials on other characters), **Auctionator**.

## Use
- Open a profession window: Skill Route docks beside it.
- Anywhere else: the minimap button or `/skillroute` (`/skillroute eng`, `/skillroute alch`) opens the full window, for example at the auction house.
- `/skillroute settings` (also Options, AddOns) holds every switch.

## Status
Beta. The plan and the money math are well tested; some window layouts and rare cases have not been seen on every client setup yet. Please report anything odd on the issue tracker, with the text from `/skillroute log`.

## License
MIT, except `Data/Disenchant.lua`, which adapts Warcraft Wiki content and is under CC BY-SA 4.0. See `NOTICES.md`.

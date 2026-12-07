# Assay

A World of Warcraft: Forever addon that shows what equipping an item would do to your character. The game's own comparison stops at raw stats such as +2 Agility and +5 Defense. Assay adds what those stats turn into, as before and after totals:

```
If equipped, replacing Old Helm:
+0.10% crit
Dodge                  12.41% -> 12.71% (+0.30%)
Parry                  10.00% -> 10.20% (+0.20%)
Enemy miss chance        5.00% -> 5.20% (+0.20%)
Enemy crit chance        5.00% -> 4.80% (-0.20%)
Melee crit             10.00% -> 10.10% (+0.10%)
```

Assay is a fork of [RatingBuster](https://github.com/raethkcj/RatingBuster) by Whitetooth and raethkcj, which supplies the item parsing and the stat conversions.

**Status:** 0.1.0 passes its tests against a simulated client but hasn't been checked in the game yet.

## What it shows

- **Survival:** health, armor, physical damage reduction, effective health, dodge, parry, block, and an enemy's chance to miss or crit you
- **Melee, ranged and spells:** attack power, spell damage, healing, crit, hit and haste
- **Mana:** mana and mana regeneration

Only stats that would change are listed. Which groups appear depends on your class and talents, and you can change that. Rings, trinkets and one-handed weapons are compared with each slot they could go in, and a two-hander with both weapons it replaces.

Effective health is the physical damage it takes to kill you, counting armor but not avoidance. Armor reduction comes from the game's own formula against an attacker of your level, as do the enemy miss and crit chances.

## Install

Download `Assay-<version>-forever.zip` from Releases and extract both folders, `Assay` and `AssayStatLogic`, into `World of Warcraft\_forever_\Interface\AddOns`. In Satchel, use **Add from GitHub** with `NatAvo/Assay`. Restart the game afterwards.

Don't run it together with RatingBuster: both would add to the same tooltips.

## Commands

- `/assay` opens the options. **Projected stats** controls the lines above. RatingBuster's Stat Summary is still there, but off by default.
- `/assay check` compares Assay's conversions with what the game reports and prints any difference. Run it after a patch.

## Limits

- Procs, "Use:" effects and changes to set bonuses aren't counted.
- Enchants are ignored on both items by default, as if you'd enchant the new one the same way. Change this under Stat Summary.
- If the item needs a higher level than yours, conversions for that level are applied to your current totals.
- Putting on a shield when you have none doesn't show the block chance you'd gain.
- While the game hides your stats from addons, nothing is shown.
- The projected lines are in English only.

## Changes from RatingBuster

- Added the projected stats and `/assay check`.
- Added Forever's rating conversions, such as 14 critical strike rating for 1%.
- Fixed item lines that weren't recognized, including haste, expertise, spell penetration and all resistances.
- Attack power and spell damage against one creature type no longer count as general stats.
- Fixed Shaman crit and dodge from Agility at level 24.
- Fixed the Stat Summary's "Compare" style, which showed no differences ([issue 307](https://github.com/raethkcj/RatingBuster/issues/307)).
- Removed support for other versions of the game, and the code that could whisper conversion data to the upstream author.

## Develop

```
python -m pip install pytest lupa
python -m pytest tests
python tools/make_release.py
```

To release, raise `## Version` in both TOC files and commit first.

## License

GNU GPL v2, as RatingBuster; see `LICENSE.txt`. The libraries in `libs` have their own licenses (Ace3's is in `libs/Ace3-LICENSE.txt`).

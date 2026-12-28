# Assay

A World of Warcraft: Forever addon that shows what equipping an item would do to your character. The game's own comparison stops at raw stats such as +2 Agility and +5 Defense. Assay works out what those stats turn into and shows your totals before and after the swap:

```
If equipped, replacing Old Trinket:
-1.5% effective health, +0.10% crit
Health                    5000 -> 4925 (-75)
Effective health          9545 -> 9406 (-1.5%)
Dodge                  12.41% -> 12.51% (+0.10%)
Melee crit             10.00% -> 10.10% (+0.10%)
With Use effects active:
Attack power               600 -> 760 (+160)
Against Undead:
Attack power               581 -> 611 (+30)
```

Assay is a fork of [RatingBuster](https://github.com/raethkcj/RatingBuster) by Whitetooth and raethkcj, which supplies the item parsing and the stat conversions.

**Status:** 0.3.0 has been checked in the game. The conditional effects and enchant handling added in 0.4.0, the mouseover casting option and threat estimate in 0.5.0, and the damage lines for each magic school in 0.6.0 pass their tests against a simulated client but haven't been checked in the game yet. The recorder added in 0.8.0 works in the game, and its recordings confirm the weapon damage calculation for Cat and Dire Bear Form added in 0.7.0 (see [Limits](#limits)).

## What it does

When you hover over a piece of equipment you could wear, Assay adds an **If equipped** section to its tooltip:

- **The header** names what the item would replace. Rings, trinkets and one-handed weapons get one section for each slot they could go in. A two-hander is compared with both weapons it replaces.
- **The verdict line** sums up the changes that matter most for your preset, such as effective health, attack power, crit, spell damage or healing.
- **The stat lines** show each derived stat as `now -> after (change)`, green if it's better and red if it's worse. Only stats that would visibly change are listed.
- **Notes** in gray say what Assay assumed, such as reapplying a weapon oil.
- **Conditional sections** show what changes when something has to happen first: a Use effect or proc is active, you're fighting a certain creature type, or you've collected more pieces of a set.

The stats it can show:

- **Survival:** health, armor, physical damage reduction, effective health, dodge, parry, block, and an enemy's chance to miss or crit you
- **Melee and ranged:** attack power, crit, hit and haste, and a Druid's weapon damage in Cat and Bear Form
- **Spells:** spell damage, damage for each magic school, healing, spell crit, hit and haste
- **Mana:** mana, and mana per 5 seconds while casting and while not casting
- **Threat:** an estimate of a Warrior's, Bear Form Druid's or Paladin's threat per second

## How it works

1. **Read the items.** Assay reads every line of the new item's tooltip and of the item it would replace. RatingBuster's StatLogic library recognizes each line, such as "+2 Agility", "Equip: Increased Defense +5." or "+14 Critical Strike", and turns it into stats. Lines that only apply sometimes are set aside for the conditional sections.
2. **Take the difference.** It subtracts the equipped item's stats from the new item's. Enchants are counted on both items unless you choose otherwise (see below).
3. **Convert.** It turns the difference into the stats the character sheet shows, using the conversions for your class and level and the talents and buffs it knows about. For example, 1 Agility gives a Warrior 0.05% crit and 0.05% dodge at level 60. The formulas and tables are below.
4. **Add to your totals.** It reads your current totals from the game, such as your dodge chance or attack power, and adds the converted change. Your totals already include your gear, talents, buffs and weapon oils, so only the change has to be worked out.
5. **Show what changed,** filtered by your preset.

Changes are cached for each pair of items and refreshed when your equipment, talents, buffs, level or options change. Your current totals are read fresh each time a tooltip is shown.

## Calculations

In these formulas, Δ is the change from the swap: the new item's amount minus the old item's. "Strength" and the other attributes include multipliers from buffs Assay knows about, such as Blessing of Kings. Talents that change a conversion, such as Natural Instinct, are applied too. The list is in `libs/StatLogic/CamelotLogic.lua`.

### Where your current totals come from

| Stat | Game function |
| --- | --- |
| Health | `UnitHealthMax` |
| Armor | `UnitArmor` (effective armor) |
| Dodge, parry, block | `GetDodgeChance`, `GetParryChance`, `GetBlockChance` |
| Defense | `UnitDefenseSkill`, base plus modifier |
| Attack power | `UnitAttackPower`, base plus bonuses minus penalties |
| Ranged attack power | `UnitRangedAttackPower`, the same way |
| Melee and ranged crit | `GetCritChance`, `GetRangedCritChance` |
| Melee, ranged and spell hit | `GetCombatRatingBonus` for hit rating plus `GetHitModifier`, `GetRangedHitModifier` or `GetSpellHitModifier` |
| Melee, ranged and spell haste | `GetMeleeHaste`, `GetRangedHaste`, `UnitSpellHaste` |
| Spell damage | `GetSpellBonusDamage`, the lowest of the six magic schools, as on the character sheet |
| Arcane, fire, frost, holy, nature and shadow damage | `GetSpellBonusDamage` for that school |
| Healing | `GetSpellBonusHealing` |
| Spell crit | `GetSpellCritChance` |
| Mana | `UnitPowerMax` |
| Mana regeneration | `GetManaRegen`, per second, times 5 |

### Formulas

| Stat | After the swap |
| --- | --- |
| Health | health + Δhealth + ΔStamina × health per Stamina |
| Mana | mana + Δmana + ΔIntellect × mana per Intellect |
| Armor | armor + Δarmor + ΔAgility × armor per Agility |
| Physical reduction | the game's own armor formula (`C_PaperDollInfo.GetArmorEffectiveness`) for your new armor against an attacker of your level |
| Effective health | health ÷ (1 − physical reduction): the physical damage it takes to kill you, counting armor but not avoidance |
| Defense | defense + Δdefense + Δdefense rating ÷ rating per point |
| Dodge | dodge + Δdodge% + Δdodge rating ÷ 12 + Δdefense × 0.04 + ΔAgility × dodge per Agility |
| Parry | parry + Δparry% + Δparry rating ÷ 15 + Δdefense × 0.04. Shown only if you can parry. |
| Block | block + Δblock% + Δblock rating ÷ 5 + Δdefense × 0.04. Shown only if you can block. Becomes 0 if the swap takes away your shield. |
| Enemy miss chance | 5% + (defense − 5 × your level) × 0.04%, between 0% and 100% |
| Enemy crit chance | 5% − (defense − 5 × your level) × 0.04%, between 0% and 100% |
| Attack power | attack power + Δattack power + ΔStrength × AP per Strength + ΔAgility × AP per Agility. "Attack power in Cat, Bear, Dire Bear, and Moonkin forms" counts only while you're in one of those forms. |
| Ranged attack power | ranged attack power + Δranged attack power + Δattack power + ΔAgility × ranged AP per Agility |
| Melee and ranged crit | crit + Δcrit% + Δcrit rating ÷ 14 + ΔAgility × crit per Agility |
| Melee and ranged hit | hit + Δhit% + Δhit rating ÷ 10 |
| Melee and ranged haste | haste + Δhaste% + Δhaste rating ÷ 10 |
| Weapon damage in Cat Form, in Bear Form | weapon DPS × the form's swing speed (1.0 sec for Cat, 2.5 sec for Bear and Dire Bear) + flat weapon damage from the weapon's enchant and stone. This is the average per hit before attack power, which adds attack power ÷ 14 × the form's speed. The weapon's own speed doesn't matter. Druids only: in a form you see that form's line, otherwise each form you know. |
| Spell damage | spell damage + Δ"damage and healing done by magical spells" + Δspell damage. Bonuses to one school have their own row. |
| Arcane, fire, frost, holy, nature and shadow damage | that school's damage + Δspell damage + Δthat school's own bonus. Shown only if the swap changes the school's own bonus, since otherwise it would repeat the spell damage line. |
| Healing | healing + Δ"damage and healing done by magical spells" + Δhealing |
| Spell crit | spell crit + Δspell crit% + Δcrit rating ÷ 14 + ΔIntellect × spell crit per Intellect |
| Spell hit | spell hit + Δspell hit% + Δhit rating ÷ 10 |
| Spell haste | spell haste + Δspell haste% + Δhaste rating ÷ 10 |
| Mana per 5 sec, not casting | regen + Δ"mana per 5 sec" + ΔSpirit × mana per 5 sec per Spirit |
| Mana per 5 sec, casting | regen + Δ"mana per 5 sec" + ΔSpirit × mana per 5 sec per Spirit × the share of Spirit regeneration that continues while casting. That share is 0 unless a talent or set bonus gives some, such as Reflection. |

A percentage change is shown to two decimals, and effective health as a percentage of your current total. A stat that would change by less than the last shown digit isn't listed.

### Conversion tables

<!-- tables: generated by tools/update_readme.py -->
The same for every class:

| Stat | Gives |
| --- | --- |
| Stamina | 15 health |
| Intellect | 15 mana |
| Agility | 2 armor |
| Defense skill | 0.04% dodge, and the same parry and block chance if you can parry or block |
| Defense skill, against attackers | 0.04% more chance to miss you and 0.04% less to crit you |

Per point of a stat, at level 60 with no talents, buffs or forms. A dash means the stat gives none.

| Class | Attack power per Strength | Attack power per Agility | Ranged attack power per Agility | Crit per Agility | Dodge per Agility | Spell crit per Intellect | Mana per 5 sec per Spirit, not casting |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Warrior | 2 | – | 1 | 0.0500% | 0.0500% | – | – |
| Paladin | 2 | – | – | 0.0506% | 0.0506% | 0.0167% | 0.625 |
| Hunter | 1 | 1 | 2 | 0.0189% | 0.0378% | 0.0165% | 0.625 |
| Rogue | 1 | 1 | 1 | 0.0345% | 0.0690% | – | – |
| Priest | 1 | – | – | 0.0500% | 0.0500% | 0.0168% | 0.625 |
| Shaman | 2 | – | – | 0.0508% | 0.0508% | 0.0169% | 0.625 |
| Mage | 1 | – | – | 0.0514% | 0.0514% | 0.0168% | 0.625 |
| Warlock | 1 | – | – | 0.0500% | 0.0500% | 0.0165% | 0.625 |
| Druid | 2 | – | – | 0.0500% | 0.0500% | 0.0167% | 0.625 |

Crit per Agility by level, in percent. Between these levels the value falls gradually.

| Class | Level 1 | Level 10 | Level 20 | Level 30 | Level 40 | Level 50 | Level 60 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Warrior | 0.2500 | 0.1923 | 0.1282 | 0.0962 | 0.0758 | 0.0610 | 0.0500 |
| Paladin | 0.2150 | 0.1720 | 0.1229 | 0.0935 | 0.0741 | 0.0606 | 0.0506 |
| Hunter | 0.2174 | 0.1471 | 0.0658 | 0.0417 | 0.0303 | 0.0234 | 0.0189 |
| Rogue | 0.4348 | 0.2857 | 0.1235 | 0.0769 | 0.0556 | 0.0427 | 0.0345 |
| Priest | 0.1000 | 0.0909 | 0.0800 | 0.0714 | 0.0645 | 0.0571 | 0.0500 |
| Shaman | 0.1650 | 0.1375 | 0.1065 | 0.0868 | 0.0717 | 0.0600 | 0.0508 |
| Mage | 0.0900 | 0.0818 | 0.0750 | 0.0692 | 0.0621 | 0.0563 | 0.0514 |
| Warlock | 0.1500 | 0.1304 | 0.1034 | 0.0833 | 0.0698 | 0.0588 | 0.0500 |
| Druid | 0.2050 | 0.1577 | 0.1139 | 0.0891 | 0.0719 | 0.0594 | 0.0500 |

Spell crit per Intellect by level, in percent. Between these levels the value falls gradually.

| Class | Level 1 | Level 10 | Level 20 | Level 30 | Level 40 | Level 50 | Level 60 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Paladin | 0.0750 | 0.0600 | 0.0417 | 0.0313 | 0.0246 | 0.0200 | 0.0167 |
| Hunter | 0.0700 | 0.0560 | 0.0400 | 0.0304 | 0.0241 | 0.0197 | 0.0165 |
| Priest | 0.1909 | 0.1273 | 0.0583 | 0.0372 | 0.0269 | 0.0208 | 0.0168 |
| Shaman | 0.1286 | 0.0964 | 0.0519 | 0.0355 | 0.0262 | 0.0208 | 0.0169 |
| Mage | 0.1920 | 0.1333 | 0.0593 | 0.0366 | 0.0276 | 0.0211 | 0.0168 |
| Warlock | 0.1500 | 0.1065 | 0.0541 | 0.0355 | 0.0262 | 0.0204 | 0.0165 |
| Druid | 0.1455 | 0.1000 | 0.0525 | 0.0352 | 0.0260 | 0.0205 | 0.0167 |

Rating on an item, such as "+14 Critical Strike". Forever uses the same amount at every level.

| Rating | Points needed | For |
| --- | --- | --- |
| Defense | 1 | 1 Defense skill |
| Dodge | 12 | 1% dodge |
| Parry | 15 | 1% parry |
| Block | 5 | 1% block |
| Hit | 10 | 1% hit (melee, ranged and spells) |
| Critical Strike | 14 | 1% crit (melee, ranged and spells) |
| Haste | 10 | 1% haste |
<!-- end of generated tables -->

Every class can dodge and has crit from Agility. Hunters and Rogues get twice as much dodge as crit from Agility, everyone else the same. Below 51 Spirit, each point gives 1.25 mana per 5 sec instead of 0.625. `/assay check` compares these numbers with what the game itself reports for your character.

## Conditional effects

Some item lines only apply in certain situations. They aren't in the main lines, because counting them all the time would overstate the item. Assay shows each one in its own section, listing only the stats the condition changes:

| Section | Comes from | Compares |
| --- | --- | --- |
| **With Use effects active** | "Use:" lines, such as "Use: Increases attack power by 260 for 20 sec." | your totals with the old item's Use effect active against the new item's |
| **With procs active** | "Chance on hit:" lines and other effects that trigger by chance, such as "Equip: Chance on hit to increase strength by 100 for 15 sec." | the same, with each item's proc active |
| **Against** a creature type | "+30 Attack Power against Undead" and "Increases damage done to Demons by magical spells…" | your totals against that creature type, counting what everything you wear gives against it, before and after the swap |
| **With N pieces of** a set | set bonuses on the new item that you don't have yet, such as "(4) Set: Increased Defense +10." | your totals with that bonus and every smaller one, as if you had the pieces. The section names how many pieces you wear now. |

Bonuses from a set you already have are in your totals already, so they aren't shown again. Turn the sections off with **Conditional effects** under Projected stats.

## Enchants and weapon oils

- **Permanent enchants** count as part of the item they're on, including scopes, shield spikes and other weapon enchants. Replacing an enchanted item with a plain one shows the enchant's stats as lost. If you'd move your enchant to the new item anyway, turn on **Assume the new item gets the same enchant** under Projected stats. Assay then leaves enchants out on both items.
- **Temporary enchants** on a weapon you'd replace, such as wizard oils, mana oils and sharpening stones, are already in your totals. By default Assay assumes you'll put the same one on the new weapon and adds a note saying so. Set **Weapon oils and stones** to **Count it as lost** to see the totals without it. If the new item isn't a weapon, the enchant always counts as lost.

## Presets

A preset decides which stats are listed. Switch in the options under **Projected stats**, or with a command, which also works in a macro:

| Command | Shows |
| --- | --- |
| `/assay preset auto` | What suits your class and talents (the default) |
| `/assay preset tank` | All survival stats, attack power, melee hit, threat per second, and a Druid's weapon damage in Bear Form |
| `/assay preset healer` | Health, healing, spell crit, spell haste, mana and mana regeneration |
| `/assay preset physical` | Health, attack power, crit, hit and haste: ranged for hunters, melee for everyone else. Druids also see their weapon damage in Cat Form. |
| `/assay preset magical` | Health, spell damage, damage for each magic school, spell crit, hit and haste, mana and mana regeneration while casting |

**Mouseover casting with the Healer preset**, under Projected stats, ties the game's own Mouseover Cast setting to your preset. With the Healer preset, spells from your action bars go to the friendly unit under the mouse, whether that's a party or raid frame or a character in the world. With any other preset, they go to your target as usual. The game doesn't allow this setting to change in combat, so a switch made in combat takes effect when it ends. The option is off by default and applies to all your characters. Turning it off leaves the setting as it is.

You can turn each stat on or off in any preset. Each preset remembers your changes, and **Reset this preset** undoes them. Presets also decide which stats the conditional sections show. They don't affect the Stat Summary or the notes added to an item's own stat lines, which have their own options.

## Threat

**Threat per second** estimates how much threat you'd make, so you can compare items by it. Each tank class gets its threat differently, so each has its own rotation. The change is shown as a percentage, which is more reliable than the number itself: the rotation assumes unlimited rage and mana and won't match a threat meter exactly.

Everything is worked out against a target three levels above you, hit from the front:

| | Chance | Source |
| --- | --- | --- |
| Miss | 9% − your hit (8%, plus 1% of your hit that doesn't count against a 15 point skill gap) | Classic 1.12 |
| Dodge | 6.5% | Classic 1.12 |
| Parry | 14% | Classic 1.12 |
| Glancing blow | 40% of auto-attacks, for 65% damage | Classic 1.12 |
| Crit | your crit − 1.8% | Classic 1.12 |
| Spell miss | 17% − your spell hit, at least 1% | Classic 1.12 |

Abilities can miss, be dodged or be parried, then crit for double damage. Auto-attacks can't crit when they glance.

Your current numbers come from the game: weapon damage and swing speed (`UnitDamage`, `UnitAttackSpeed`), attack power, hit, crit and Holy spell damage. Assay adds the item's changes. A new main-hand weapon changes the damage and speed, keeping your haste: Δdamage = Δaverage weapon damage + attack power ÷ 14 × Δweapon speed. Attack power adds attack power ÷ 14 × weapon speed to each swing.

Each ability's damage is read from its description in your spellbook, for the highest rank you know, so it follows your rank, talents and spell damage. Multipliers come from Forever's spell data. Bonus threat the game doesn't publish uses Classic 1.12 values, marked below.

| Class | Rotation | Threat |
| --- | --- | --- |
| Druid, only in Bear or Dire Bear Form | Maul on every swing. Bear Form swings every 2.5 sec with your weapon's DPS, whatever the weapon's speed. | (swing + Maul's bonus) × 1.75 (Classic 1.12) × 2.15 (Bear Form, +115%) |
| Warrior | Heroic Strike on every swing. Shield Slam (with a shield) every 6 sec and Revenge every 5 sec, Sunder Armor on every other global cooldown. | Heroic Strike: damage + its bonus × 173 ÷ 157 (Classic 1.12). Revenge: damage + attack power × 0.225 (more with Improved Revenge) + 155 to 355 by rank (Classic 1.12). Shield Slam: damage + block value. Sunder Armor: 34 to 206 by rank. All × 1.8 (Defensive Stance, +80%), and × Defiance's bonus with a shield. |
| Paladin | Seal of Righteousness on every swing that lands. Consecration every 8 sec against one target. Holy Shield (with a shield) every 10 sec, with all 4 charges used. | Auto-attacks × 1.8 (Righteous Fury, +80%). Holy damage × 1.8 × 1.9 (Righteous Fury's +90% to Holy), and Holy Shield's damage +20%. Spell damage adds 0.0765 (one-hander) or 0.12 (two-hander) per swing to the seal, 0.336 to each Consecration and 0.065 to each Holy Shield block. |

Assumed: Warriors are in Defensive Stance and Paladins have Righteous Fury on. Losing a shield turns off Shield Slam, Holy Shield and Defiance. Other classes don't get the row.

## Install

Download `Assay-<version>-forever.zip` from Releases and extract both folders, `Assay` and `AssayStatLogic`, into `World of Warcraft\_forever_\Interface\AddOns`. In Satchel, use **Add from GitHub** with `NatAvo/Assay`. Restart the game afterwards.

Don't run it together with RatingBuster: both would add to the same tooltips.

## Commands

- `/assay` opens the options. **Projected stats** controls the lines above. RatingBuster's Stat Summary is still there, but off by default.
- `/assay preset` followed by a preset's name switches to it.
- `/assay check` compares Assay's conversions with what the game reports and prints any difference. Run it after a patch.
- `/assay record` starts or stops recording your weapon damage and stats, to check Assay's calculations. `/assay recordclear` empties the recording. See below.
- `/assay report` helps you report a problem or suggest something.

## Check the calculations

`/assay record` saves a snapshot whenever your form, weapon, buffs or stats change. Each has your level, class, form, buffs (as spell IDs), weapon and off hand item with their enchants, attack power, crit, hit and haste, the damage range and swing speed the game reports, the time, and the weapon damage Assay calculated. It's off by default, keeps up to 2,000 snapshots and pauses while the game hides your stats. It leaves out your character's name and realm, and stays on your computer.

1. Out of combat, type `/assay record`.
2. Change forms, weapons and buffs, waiting a second after each change.
3. Type `/assay record` again to stop, then `/reload` so the game saves the file.
4. Run `python tools/check_record.py "<game>/_forever_/WTF/Account/<account>/SavedVariables/Assay.lua"`. It needs `lupa`. It takes attack power and damage bonuses out of the game's range and lists what's left next to Assay's number.

Forever doesn't let addons read how hard your hits land, so the recording doesn't have that. For hits, turn on the game's own `/combatlog`: the snapshots' times show what you had on.

## Report a problem

If an item's numbers look wrong, hover over it, then type `/assay report` or use **Report a problem** in the options. Describe what happened, copy the link and paste it into your browser. It opens a new GitHub issue that's already filled in, for you to check and submit. You need a GitHub account.

Addons can't use the internet, so nothing is sent until you submit that page. A problem report includes the versions of Assay and the game, your language, level, race and class, the preset you're using, a few other tooltip addons if you use them, the last item you looked at and what it would replace, what Assay showed, the conversion check, and any errors Assay had. The window shows all of it. It leaves out your character's name and realm, and who crafted an item. A suggestion includes only what you write.

## Limits

- Assay knows how much each Use effect and proc gives, but not how often it's up, so it doesn't average them into the main lines.
- Losing a set bonus by taking off a set piece isn't shown. The game doesn't say how many pieces each active bonus needs.
- A weapon oil or stone on an item in your bags isn't counted, because item links don't include it.
- Bonuses to one spell school, such as "+20 Fire Spell Damage", show as fire damage and aren't added to spell damage. The character sheet shows the lowest school, which they usually wouldn't raise.
- Weapon damage in Druid forms follows the [WoWSims Forever simulator](https://github.com/wowsims/forever), which cites in-game measurements. Recordings on a level 60 Druid matched it to within rounding in Cat and Dire Bear Form, with two rare weapons (2.7 speed) and an uncommon one (1.6 speed). Epic weapons, flat weapon damage from enchants and stones, and the damage of abilities such as Shred and Maul haven't been checked.
- Druid form bonuses, such as attack power in Cat Form, count only while you're in that form.
- If the item needs a higher level than yours, conversions for that level are applied to your current totals.
- Putting on a shield when you have none doesn't show the block chance you'd gain.
- While the game hides your stats from addons, nothing is shown.
- The projected lines are in English only.
- Threat per second leaves out Swipe, Cleave, Thunder Clap, Judgement, Blessing of Sanctuary, off-hand attacks, weapon skill bonuses, and a Druid's threat outside Bear Form.

## Changes from RatingBuster

- Added the projected stats, their presets and conditional sections, threat per second, `/assay check`, `/assay record` and `/assay report`.
- Added Forever's rating conversions, such as 14 critical strike rating for 1%.
- Fixed item lines that weren't recognized, including haste, expertise, spell penetration and all resistances.
- Attack power and spell damage against one creature type no longer count as general stats. Assay shows them in their own section.
- Fixed Shaman crit and dodge from Agility at level 24.
- Fixed the Stat Summary's "Compare" style, which showed no differences ([issue 307](https://github.com/raethkcj/RatingBuster/issues/307)).
- Removed support for other versions of the game, and the code that could whisper conversion data to the upstream author.

## Develop

```
python -m pip install pytest lupa
python -m pytest tests
python tools/update_readme.py
python tools/make_release.py
```

`tools/update_readme.py` rewrites the conversion tables above from the addon's own data. A test fails if they're out of date. To release, raise `## Version` in both TOC files and commit first.

## License

GNU GPL v2, as RatingBuster; see `LICENSE.txt`. The libraries in `libs` have their own licenses (Ace3's is in `libs/Ace3-LICENSE.txt`).

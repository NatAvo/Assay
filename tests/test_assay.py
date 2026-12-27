import json
import re
import subprocess
import sys
from urllib.parse import parse_qs, urlsplit

import pytest
from conftest import ROOT, Game

HEAD, FINGER1, FINGER2, TRINKET1, TRINKET2, MAINHAND, OFFHAND = 1, 11, 12, 13, 14, 16, 17
PARSE = """function(text)
    local out = {}
    for _, v in ipairs(LibStub("AssayStatLogic"):GetStatGroupValues(text, "x", HIGHLIGHT_FONT_COLOR)) do
        for _, stat in ipairs(v.statGroup or {}) do out[#out + 1] = tostring(stat) .. "=" .. v.value end
        if not v.statGroup then out[#out + 1] = "ignored" end
    end
    return table.concat(out, ",")
end"""


def test_agility_and_defense_become_derived_stats(game):
    game.equip(HEAD, game.item("Old Helm", "INVTYPE_HEAD", "100 Armor"))
    rows = game.hover(game.item("New Helm", "INVTYPE_HEAD", "100 Armor", "+2 Agility", "Equip: Increased Defense +5."))
    assert "If equipped, replacing Old Helm:" in rows
    assert rows["Dodge"] == "12.41% -> 12.71% (+0.30%)"
    assert rows["Parry"] == "10.00% -> 10.20% (+0.20%)"
    assert rows["Melee crit"] == "10.00% -> 10.10% (+0.10%)"
    assert rows["Enemy miss chance"] == "5.00% -> 5.20% (+0.20%)"
    assert rows["Enemy crit chance"] == "5.00% -> 4.80% (-0.20%)"
    assert "Enemy crit chance|5.00% -> 4.80% (<g>" in game.raw  # lower is better
    assert "Effective health" not in rows  # 0.04% isn't worth a line


def test_losses_and_effective_health(game):
    game.equip(HEAD, game.item("Old", "INVTYPE_HEAD", "500 Armor", "+20 Stamina"))
    rows = game.hover(game.item("New", "INVTYPE_HEAD", "100 Armor", "+10 Strength"))
    assert rows["Health"] == "5000 -> 4700 (-300)"
    assert rows["Armor"] == "5000 -> 4600 (-400)"
    assert rows["Attack power"] == "500 -> 520 (+20)"
    before, after = 5000 / (1 - 5000 / 10500), 4700 / (1 - 4600 / 10100)
    assert rows["Effective health"] == f"{before:.0f} -> {after:.0f} ({(after / before - 1) * 100:+.1f}%)"
    assert "Health|5000 -> 4700 (<r>" in game.raw


def test_rings_compare_with_both_slots(game):
    game.equip(FINGER1, game.item("Ring A", "INVTYPE_FINGER", "+5 Stamina"))
    game.equip(FINGER2, game.item("Ring B", "INVTYPE_FINGER", "+10 Stamina"))
    game.hover(game.item("Ring C", "INVTYPE_FINGER", "+8 Stamina"))
    first, second = game.raw.split("replacing Ring B")
    assert "replacing Ring A" in first and "5000 -> 5045" in first
    assert "5000 -> 4970" in second


def test_empty_slot(game):
    rows = game.hover(game.item("Ring", "INVTYPE_FINGER", "+8 Stamina"))
    assert "If equipped:" in rows and rows["Health"] == "5000 -> 5120 (+120)"
    assert game.raw.count("If equipped") == 1


def test_two_hander_replaces_shield():
    game = Game(block=15.0)
    game.equip(MAINHAND, game.item("Sword", "INVTYPE_WEAPONMAINHAND", "+5 Strength", classID=2, subclassID=7))
    game.equip(OFFHAND, game.item("Shield", "INVTYPE_SHIELD", "2000 Armor", "40 Block", subclassID=6))
    rows = game.hover(game.item("Axe", "INVTYPE_2HWEAPON", "+20 Strength", classID=2, subclassID=1))
    assert "If equipped, replacing Sword + Shield:" in rows
    assert rows["Block"] == "15.00% -> 0.00% (-15.00%)"
    assert rows["Armor"] == "5000 -> 3000 (-2000)"
    assert rows["Attack power"] == "500 -> 530 (+30)"


def test_shield_block_value_is_not_block_chance():
    game = Game(block=15.0)
    game.equip(OFFHAND, game.item("Old", "INVTYPE_SHIELD", "2000 Armor", "20 Block", subclassID=6))
    rows = game.hover(game.item("New", "INVTYPE_SHIELD", "2100 Armor", "40 Block", subclassID=6))
    assert "Block" not in rows and rows["Armor"] == "5000 -> 5100 (+100)"


@pytest.mark.parametrize("line, row, expected", [
    ("+12 Dodge", "Dodge", "12.41% -> 13.41% (+1.00%)"),
    ("Equip: Increases your chance to Dodge an attack by 1.0%.", "Dodge", "12.41% -> 13.41% (+1.00%)"),
    ("+15 Parry", "Parry", "10.00% -> 11.00% (+1.00%)"),
    ("+14 Critical Strike", "Melee crit", "10.00% -> 11.00% (+1.00%)"),
    ("Equip: Improves your chance to hit by 1.0%.", "Melee hit", "0.00% -> 1.00% (+1.00%)"),
    ("+10 Hit", "Melee hit", "0.00% -> 1.00% (+1.00%)"),
    ("Equip: Increases your attack speed and casting speed by 1.0%.", "Melee haste", "0.00% -> 1.00% (+1.00%)"),
])
@pytest.mark.parametrize("level", [10, 60])
def test_ratings_and_percentages_agree_at_every_level(line, row, expected, level):
    game = Game(level=level)
    assert game.hover(game.item("New", "INVTYPE_HEAD", line, level=level))[row] == expected


def test_caster_sees_spell_stats():
    game = Game("MAGE", 8, mana=4000)
    rows = game.hover(game.item("Hat", "INVTYPE_HEAD", "+20 Intellect", subclassID=1))
    assert rows["Mana"] == "4000 -> 4300 (+300)"
    assert rows["Spell crit"] == "5.00% -> 5.34% (+0.34%)"
    assert "Attack power" not in rows


SCHOOLS = ["Arcane", "Fire", "Frost", "Holy", "Nature", "Shadow"]


def mage(**player):
    game = Game("MAGE", 8, mana=4000, **player)
    command(game, "preset magical")
    return game


def schools_shown(rows):
    return [school for school in SCHOOLS if f"{school} damage" in rows]


@pytest.mark.parametrize("school", SCHOOLS)
@pytest.mark.parametrize("line", [
    "Equip: Increases damage done by {} spells and effects by up to 20.",
    "+20 {} Spell Damage",
])
def test_school_damage_has_its_own_row(school, line):
    game = mage()
    rows = game.hover(game.item("Ring", "INVTYPE_FINGER", line.format(school)))
    assert rows[f"{school} damage"] == "100 -> 120 (+20)"
    assert f"+20 {school.lower()} damage" in rows  # the verdict
    assert schools_shown(rows) == [school] and "Spell damage" not in rows


@pytest.mark.parametrize("school", ["Fire", "Frost", "Shadow"])
def test_school_damage_from_enchants(school):
    game = mage()
    gloves = game.item("Gloves", "INVTYPE_HAND")
    rows = game.hover(game.enchant(gloves, 2616, f"{school} Damage +20"))
    assert rows[f"{school} damage"] == "100 -> 120 (+20)"


def test_school_damage_is_lost_and_swapped():
    game = mage()
    game.world.player.schoolDamage = game.lua.table_from({3: 30})
    game.equip(FINGER1, game.item("Fire Ring", "INVTYPE_FINGER", "+30 Fire Spell Damage"))
    game.equip(FINGER2, game.item("Plain Ring", "INVTYPE_FINGER", "+5 Stamina"))
    game.hover(game.item("Frost Ring", "INVTYPE_FINGER", "+20 Frost Spell Damage"))
    first, second = game.raw.split("replacing Plain Ring")
    assert "Fire damage|130 -> 100 (<r>-30</>)" in first and "Frost damage|100 -> 120 (<g>+20</>)" in first
    assert "Fire damage" not in second and "Frost damage|100 -> 120" in second


def test_school_damage_counts_general_spell_damage():
    general = "Equip: Increases damage and healing done by magical spells and effects by up to 10."
    game = mage()
    rows = game.hover(game.item("Ring", "INVTYPE_FINGER", general, "+20 Fire Spell Damage"))
    assert rows["Spell damage"] == "100 -> 110 (+10)" and rows["Fire damage"] == "100 -> 130 (+30)"
    assert schools_shown(rows) == ["Fire"]
    # General spell damage alone would only repeat itself for every school
    assert schools_shown(game.hover(game.item("Plain", "INVTYPE_FINGER", general))) == []


def test_school_damage_from_use_effects():
    game = mage()
    game.hover(game.item("Trinket", "INVTYPE_TRINKET", "Use: Increases fire spell damage by 50 for 20 sec."))
    assert "With Use effects active:\nFire damage|100 -> 150 (<g>+50</>)" in game.raw


def test_elemental_weapon_hits_are_not_spell_damage():
    game = mage()
    rows = game.hover(game.item("Sword", "INVTYPE_WEAPON", "10 - 20 Damage", "+3 - 5 Fire Damage", "+5 Stamina", classID=2, subclassID=7))
    assert "Health" in rows and schools_shown(rows) == []


def test_healer_preset_leaves_out_school_damage():
    game = mage()
    command(game, "preset healer")
    assert schools_shown(game.hover(game.item("Ring", "INVTYPE_FINGER", "+20 Holy Spell Damage"))) == []


@pytest.mark.parametrize("cls, class_id", [("WARRIOR", 1), ("PALADIN", 2), ("HUNTER", 3), ("ROGUE", 4), ("PRIEST", 5),
                                           ("SHAMAN", 7), ("MAGE", 8), ("WARLOCK", 9), ("DRUID", 11)])
def test_every_class_loads(cls, class_id):
    game = Game(cls, class_id, mana=0 if cls in ("WARRIOR", "ROGUE") else 3000)
    rows = game.hover(game.item("Ring", "INVTYPE_FINGER", "+10 Agility", "+10 Stamina", "+10 Spirit"))
    assert "Dodge" in rows and "Health" in rows
    assert ("Mana" in rows) is False  # none of these stats gives mana


def test_nothing_shown_when_stats_are_secret_then_recovers(game):
    item = game.item("Ring", "INVTYPE_FINGER", "+10 Stamina")
    game.world.secret = True
    assert game.hover(item) == {}
    game.world.secret = False
    assert "Health" in game.hover(item)


def test_totals_are_live_even_when_the_change_is_cached(game):
    item = game.item("Ring", "INVTYPE_FINGER", "+10 Stamina")
    game.hover(item)
    game.world.player.health = 6000
    assert game.hover(item)["Health"] == "6000 -> 6150 (+150)"


def test_hidden_for_equipped_unusable_and_disabled(game):
    equipped = game.item("Helm", "INVTYPE_HEAD", "+10 Stamina")
    game.equip(HEAD, equipped)
    assert game.hover(equipped) == {}
    assert game.hover(game.item("Unusable", "INVTYPE_HEAD", "+20 Stamina", usable=False)) == {}
    assert game.hover(game.item("Potion", "", "Use: Restores 100 health.")) == {}
    other = game.item("Other", "INVTYPE_HEAD", "+20 Stamina")
    assert game.hover(other)
    game.db.profile.showProjection = False
    assert game.hover(other) == {}


def test_creature_bonus_is_its_own_section(game):
    game.equip(FINGER1, game.item("Ring A", "INVTYPE_FINGER", "Equip: +20 Attack Power against Undead."))
    game.equip(FINGER2, game.item("Ring B", "INVTYPE_FINGER", "+5 Stamina"))
    game.equip(TRINKET1, game.item("Seal", "INVTYPE_TRINKET", "Equip: +81 Attack Power against Undead."))
    game.hover(game.item("Ring C", "INVTYPE_FINGER", "+5 Stamina", "Equip: +30 Attack Power against Undead."))
    first, second = game.raw.split("replacing Ring B")
    # Not general attack power, so only in the section, which counts everything worn
    assert "Attack power" not in first.split("Against Undead:")[0]
    assert "Against Undead:\nAttack power|601 -> 611 (<g>+10</>)" in first
    assert "Against Undead:\nAttack power|601 -> 631 (<g>+30</>)" in second


def test_creature_bonus_works_for_spell_damage_too():
    game = Game("MAGE", 8, mana=4000)
    game.hover(game.item("Ring", "INVTYPE_FINGER", "Equip: Decreases damage done to Demons by magical spells and effects by up to 12."))
    assert "Against Demons:\nSpell damage|100 -> 88 (<r>-12</>)" in game.raw


def test_use_effects_compare_with_each_other(game):
    game.equip(TRINKET1, game.item("Old", "INVTYPE_TRINKET", "Use: Increases attack power by 100 for 20 sec. (2 Min Cooldown)"))
    game.equip(TRINKET2, game.item("Other", "INVTYPE_TRINKET", "+5 Stamina"))
    game.hover(game.item("New", "INVTYPE_TRINKET", "Use: Increases attack power by 260 for 20 sec. (2 Min Cooldown)"))
    first, second = game.raw.split("replacing Other")
    assert "With Use effects active:\nAttack power|600 -> 760 (<g>+160</>)" in first
    assert "With Use effects active:\nAttack power|500 -> 760 (<g>+260</>)" in second
    assert "Health|5000 -> 4925" in second  # losing Other's stamina is the main change


def test_proc_effect(game):
    game.hover(game.item("Axe", "INVTYPE_WEAPON", "Equip: Chance on hit to increase strength by 100 for 15 sec.", classID=2, subclassID=0))
    assert "With procs active:\nAttack power|500 -> 700 (<g>+200</>)" in game.raw


def test_set_bonuses_add_up(game):
    game.hover(game.item("Valor Helm", "INVTYPE_HEAD", "Valor (2/8)", "(4) Set: Increased Defense +10.",
                         "(6) Set: Increased Defense +5.", "Set: +10 Stamina"))
    four, six = game.raw.split("With 4 pieces of Valor (you wear 2):")[1].split("With 6 pieces of Valor (you wear 2):")
    assert "Enemy miss chance|5.00% -> 5.40%" in four and "Enemy miss chance|5.00% -> 5.60%" in six
    assert "Health" not in game.raw  # an active bonus is already in your totals


def test_conditional_effects_can_be_turned_off(game):
    item = game.item("Ring", "INVTYPE_FINGER", "Equip: +30 Attack Power against Undead.")
    game.db.profile.projConditions = False
    assert game.hover(item) == {}


def test_enchants_count_unless_assumed_the_same(game):
    old = game.item("Old", "INVTYPE_HEAD", "+5 Stamina")
    game.equip(HEAD, game.enchant(old, 15, "Agility +7"))
    new = game.item("New", "INVTYPE_HEAD", "+5 Stamina")
    assert game.hover(new)["Dodge"] == "12.41% -> 12.06% (-0.35%)"
    assert game.hover(game.enchant(new, 16, "Agility +9"))["Dodge"] == "12.41% -> 12.51% (+0.10%)"
    game.db.profile.projSameEnchant = True
    game.lua.execute("Assay:ClearCache()")
    assert game.hover(new) == {}


def test_weapon_oil_is_reapplied_or_lost():
    game = Game("MAGE", 8, mana=4000)
    game.equip(MAINHAND, game.item("Old Staff", "INVTYPE_2HWEAPON", "+5 Stamina", classID=2, subclassID=10))
    game.world.tempEnchants[MAINHAND] = game.lua.table_from({"id": 2628, "text": "Brilliant Wizard Oil (30 min)"})
    staff = game.item("New Staff", "INVTYPE_2HWEAPON", "+5 Stamina",
                      "Equip: Increases damage and healing done by magical spells and effects by up to 10.", classID=2, subclassID=10)
    rows = game.hover(staff)
    assert rows["Spell damage"] == "100 -> 110 (+10)"
    assert "Assumes you put Brilliant Wizard Oil on the new weapon" in rows
    game.db.profile.projTempEnchants = "lose"
    game.lua.execute("Assay:ClearCache()")
    rows = game.hover(staff)
    assert rows["Spell damage"] == "100 -> 74 (-26)"
    assert rows["Spell crit"] == "5.00% -> 4.00% (-1.00%)"
    assert "Counts Brilliant Wizard Oil as lost" in rows


def test_client_item_stat_lines_are_understood(game):
    """Every stat line the client can put on an item parses, with the right sign."""
    strings = json.loads((ROOT / "tests" / "global_strings.json").read_text("utf-8"))
    source = (ROOT / "libs/StatLogic/locales/GlobalPatterns.lua").read_text("utf-8-sig")
    table = source[source.index("local tooltipItemStat = {"):source.index("local function normalizeItemStat")]
    parse, wrong = game.lua.eval(PARSE), []
    for key in re.findall(r'\["(TOOLTIP_ITEM_STAT_[A-Z_-]+)"\]', table):
        if re.search("INCREASE_DAMAGE_DECREASE|DECREASE_DAMAGE_INCREASE", key):
            continue  # known gap: one number up, the other down
        text = re.sub(r"%\d\$d", "7", re.sub(r"%\d\$\.1f", "1.5", strings[key])).replace("%%", "%")
        result = parse(text)
        good = result and ("=-" in result) == key.endswith("_DECREASE")
        if not good:
            wrong.append((text, result))
    assert not wrong


def test_conversion_tables_never_rise_with_level(game):
    for table in ("CritPerAgi", "SpellCritPerInt"):
        for cls, levels in game.AssayStatLogic[table].items():
            values = [levels[i] for i in range(1, 61)]
            assert all(a >= b > 0 for a, b in zip(values, values[1:])) or not any(values), (table, cls)


def test_check_command(game):
    out = []
    game.g.print = lambda *a: out.append(" ".join(map(str, a)))
    game.lua.execute('SlashCmdList.ASSAY("check")')
    assert out[-1] == "Assay: no differences found.", out
    game.world.player.hpPerStamina = 10
    game.lua.execute('SlashCmdList.ASSAY("check")')
    assert out[-1] == "Assay: 1 conversions differ from the game. Type /assay report to report it."


def test_summary_compare_style_shows_differences(game):
    """Upstream issue 307: with the summary's "Compare" style, the differences never appeared."""
    old = game.item("Old", "INVTYPE_HEAD", "+10 Stamina")
    new = game.item("New", "INVTYPE_HEAD", "+20 Stamina")
    game.equip(HEAD, old)
    game.db["global"].showSum = True
    game.db["global"].sumDiffStyle = "comp"
    lines = game.lua.eval("""function(old, new)
        GameTooltip.link, GameTooltip.GetObjectType = new, function() return "GameTooltip" end
        local tip, lines = CreateFrame("GameTooltip", "ShoppingTooltip1"), {}
        tip.link, tip.GetOwner = old, function() return GameTooltip end
        tip.GetPrimaryTooltipData = function() return { lines = {} } end
        Assay:StatSummary(tip, lines, old, LibStub("AssayStatLogic"):NewStatModContext({ profile = "x" }))
        local out = {}
        for _, l in ipairs(lines) do out[#out + 1] = l.leftText .. "|" .. (l.rightText or "") end
        return table.concat(out, "\\n")
    end""")(old, new)
    assert "+150" in lines


def test_options_are_valid(game):
    game.lua.execute("""
        local registry = LibStub("AceConfigRegistry-3.0")
        for name in registry:IterateOptionsTables() do
            registry:ValidateOptionsTable(registry:GetOptionsTable(name, "dialog", "Test-1"), name)
        end""")


EVERYTHING = ("+50 Strength", "+50 Agility", "+50 Stamina", "+50 Intellect", "+50 Spirit", "500 Armor", "+28 Critical Strike",
              "+20 Hit", "+20 Haste", "Equip: Increased Defense +5.",
              "Equip: Increases damage and healing done by magical spells and effects by up to 30.")
SURVIVAL = {"Health", "Armor", "Physical reduction", "Effective health", "Dodge", "Parry", "Block", "Enemy miss chance", "Enemy crit chance"}
REGEN = {"Mana per 5 sec, casting", "Mana per 5 sec, not casting"}
PRESETS = {
    "tank": SURVIVAL | {"Attack power", "Melee hit", "Threat per second"},
    "healer": {"Health", "Healing", "Spell crit", "Spell haste", "Mana"} | REGEN,
    "physical": {"Health", "Attack power", "Melee crit", "Melee hit", "Melee haste"},
    "magical": {"Health", "Spell damage", "Spell crit", "Spell hit", "Spell haste", "Mana", "Mana per 5 sec, casting"},
}


def command(game, text):
    out = []
    game.g.print = lambda *a: out.append(" ".join(map(str, a)))
    game.g.SlashCmdList.ASSAY(text)
    return out


def stats(game, link):
    return {left for left, right in game.hover(link).items() if right}


def option(game, *path):
    """Finds an option as the options window does, and returns functions that read, change and run it."""
    return game.lua.eval("""function(...)
        local registry, node = LibStub("AceConfigRegistry-3.0")
        for name in registry:IterateOptionsTables() do node = registry:GetOptionsTable(name, "dialog", "Test-1") end
        local info, get, set = { uiType = "dialog", ... }, node.get, node.set
        for _, key in ipairs(info) do
            node = node.args[key]
            get, set = node.get or get, node.set or set
        end
        return function() return get(info) end, function(value) set(info, value) end, function() node.func(info) end
    end""")(*path)


def test_presets_swap_and_back():
    game = Game("PALADIN", 2, mana=3000, block=5.0)
    ring = game.item("Ring", "INVTYPE_FINGER", *EVERYTHING)
    automatic = stats(game, ring)
    for preset, expected in PRESETS.items():
        assert len(command(game, f"preset {preset}")) == 1
        # Nothing on the item is certain to change every regeneration or block row
        optional = REGEN | {"Block"}
        assert stats(game, ring) - optional == expected - optional, preset
        assert stats(game, ring) <= expected, preset
    assert command(game, "preset auto") == ["Assay: now using the Automatic preset."]
    assert stats(game, ring) == automatic


def test_physical_preset_is_ranged_for_hunters():
    game = Game("HUNTER", 3, mana=3000)
    command(game, "preset physical")
    assert stats(game, game.item("Ring", "INVTYPE_FINGER", *EVERYTHING)) == {
        "Health", "Ranged attack power", "Ranged crit", "Ranged hit", "Ranged haste"}


def test_unknown_preset_changes_nothing(game):
    command(game, "preset tank")
    command(game, "preset bard")
    assert game.db.profile.projPreset == "tank"


def test_each_preset_keeps_its_own_changes(game):
    ring = game.item("Ring", "INVTYPE_FINGER", *EVERYTHING)
    _, choose, _ = option(game, "projection", "preset")
    get, set_, _ = option(game, "projection", "projSurvival", "dodge")
    _, _, reset = option(game, "projection", "resetPreset")
    choose("tank")
    set_(False)
    assert "Dodge" not in stats(game, ring)
    choose("physical")
    set_(True)
    assert "Dodge" in stats(game, ring)
    choose("tank")
    game.lua.execute("Assay:CHARACTER_POINTS_CHANGED()")  # new talents register new defaults
    assert game.db.profile.projPreset == "tank" and get() is False
    reset()
    assert get() is True and "Dodge" in stats(game, ring)
    choose("physical")
    assert get() is True


def test_choices_from_before_presets_are_kept(game):
    game.db.profile.projMelee = False
    game.Assay.MigrateOptions(game.db)
    shown = stats(game, game.item("Ring", "INVTYPE_FINGER", *EVERYTHING))
    assert "Dodge" in shown and "Attack power" not in shown
    assert game.db.profile.projMelee is None


def test_report_names_the_preset(game):
    command(game, "preset physical")
    assert "Preset: Physical DPS" in details(game)


def test_fork_does_not_claim_upstream_identity():
    for toc in (ROOT / "Assay.toc", ROOT / "libs/StatLogic/AssayStatLogic.toc"):
        text = toc.read_text("utf-8-sig")
        assert "## Interface: 16001" in text
        assert not re.search("X-(WoWI|Wago|Curse)", text)


def details(game) -> str:
    return "\n".join(game.Assay.Report.GetDetails(game.Assay.Report).values())


def issue(game, kind, description):
    report = game.Assay.Report
    url = report.GetURL(report, kind, description, report.GetDetails(report))
    parts = urlsplit(url)
    assert (parts.netloc, parts.path) == ("github.com", "/NatAvo/Assay/issues/new")
    return url, {key: value[0] for key, value in parse_qs(parts.query, strict_parsing=True).items()}


def test_report_describes_the_last_item(game):
    game.equip(HEAD, game.item("Old Helm", "INVTYPE_HEAD", "+1 Agility"))
    game.hover(game.item("New Helm", "INVTYPE_HEAD", "+2 Agility", "Equip: Increased Defense +5."))
    text = details(game)
    for expected in ("Level 60 Human WARRIOR", "Last item: New Helm (item 2)", "  Equip: Increased Defense +5.",
                     "Equipped: Old Helm (item 1)", "  If equipped, replacing Old Helm:", "Conversion check: no differences"):
        assert expected in text
    assert re.search(r"  Dodge: 12\.41% -> ", text)


def test_report_leaves_out_people(game):
    game.hover(game.item("Ring", "INVTYPE_FINGER", "+5 Stamina", "|cff00ff00<Made by Somebody>|r", "<Gift from Friend2>"))
    text = details(game)
    assert "+5 Stamina" in text
    for private in ("Somebody", "Friend2", "Tester", "Player-1", "|H"):
        assert private not in text


def test_report_link_survives_encoding(game):
    game.hover(game.item("Ring", "INVTYPE_FINGER", "+5 Stamina"))
    description = "50% off & wrong?\nTwo lines #1 + \u00fcml\u00e4ut"
    url, query = issue(game, "problem", description)
    assert url.isascii() and " " not in url
    assert query["title"] == "Problem: "
    assert query["body"] == f"{description}\n\n```\n{details(game)}\n```"


def test_suggestion_has_no_details(game):
    game.hover(game.item("Ring", "INVTYPE_FINGER", "+5 Stamina"))
    assert issue(game, "idea", "More rows")[1] == {"title": "Suggestion: ", "body": "More rows"}


def test_long_report_is_shortened(game):
    game.hover(game.item("Ring", "INVTYPE_FINGER", *[f"+{i} Stamina" + " and other text" * 10 for i in range(1, 50)]))
    url, query = issue(game, "problem", "\u88c5" * 500)
    assert len(url) <= 6000
    assert query["body"].startswith("\u88c5" * 500) and query["body"].endswith("(shortened)\n```")


def test_error_is_reported_and_tooltip_recovers(game):
    item = game.item("Ring", "INVTYPE_FINGER", "+5 Stamina")
    game.world.expectErrors = True
    working = game.Assay.Projection.GetResults
    game.lua.eval("function(p) p.GetResults = function() error('broken') end end")(game.Assay.Projection)
    game.hover(item)
    game.hover(item)
    assert len(list(game.world.errors)) == 1  # still passed on to the game's error handler
    text = details(game)
    assert re.search(r"Error \(2x\): .*broken", text) and "  stack line 1" in text and "Assay showed nothing" in text
    game.Assay.Projection.GetResults = working
    assert "Health" in game.hover(item)


def test_report_works_without_an_item_or_visible_stats(game):
    game.world.secret = True
    assert "Conversion check: stats are hidden" in details(game)


def test_report_command_opens_window_once(game):
    made = game.lua.eval("""function()
        local gui, made = LibStub("AceGUI-3.0"), {}
        gui.Create = function(_, kind)
            local widget = setmetatable({ callbacks = {} }, { __index = function() return function() end end })
            widget.SetCallback = function(self, name, f) self.callbacks[name] = f end
            widget.SetText = function(self, text) self.text = text end
            made[#made + 1] = widget
            widget.kind = kind
            return widget
        end
        gui.Release = function() end
        SlashCmdList.ASSAY("report")
        SlashCmdList.ASSAY("report")
        return made
    end""")()
    window, kind, description, link, _ = made.values()
    description.callbacks.OnTextChanged(description, "OnTextChanged", "Wrong dodge")
    assert "body=Wrong%20dodge%0A" in link.text
    kind.callbacks.OnValueChanged(kind, "OnValueChanged", "idea")
    assert link.text.endswith("title=Suggestion%3A%20&body=Wrong%20dodge")
    window.callbacks.OnClose(window)
    game.lua.execute('SlashCmdList.ASSAY("report")')
    assert len(list(made)) == 10


def test_mouseover_casting_follows_the_healer_preset():
    game = Game("PRIEST", 5, mana=3000)
    cvars = game.world.cvars
    command(game, "preset healer")
    assert cvars.enableMouseoverCast == "0"  # off unless asked for
    _, turn_on, _ = option(game, "projection", "projMouseoverHealer")
    out = []
    game.g.print = lambda *a: out.append(" ".join(map(str, a)))
    turn_on(True)
    assert cvars.enableMouseoverCast == "1" and out == ["Assay: mouseover casting on."]
    assert command(game, "preset tank")[-1] == "Assay: mouseover casting off."
    assert cvars.enableMouseoverCast == "0"


def test_mouseover_casting_waits_for_combat_to_end():
    game = Game("PRIEST", 5, mana=3000)
    game.db["global"].projMouseoverHealer = True
    game.world.combat = True
    assert command(game, "preset healer")[-1] == "Assay: mouseover casting will turn on when combat ends."
    assert game.world.cvars.enableMouseoverCast == "0"
    game.world.combat = False
    game.lua.execute('FireEvent("PLAYER_REGEN_ENABLED")')
    assert game.world.cvars.enableMouseoverCast == "1"


def test_mouseover_casting_follows_profile_changes():
    game = Game("PRIEST", 5, mana=3000)
    game.db["global"].projMouseoverHealer = True
    command(game, "preset healer")
    game.lua.execute('Assay.db:SetProfile("Other")')
    assert game.world.cvars.enableMouseoverCast == "0"  # a new profile starts on Automatic


def test_readme_tables_are_current():
    result = subprocess.run([sys.executable, str(ROOT / "tools" / "update_readme.py"), "--check"], capture_output=True, text=True)
    assert result.returncode == 0, result.stderr


# Threat, against a target 3 levels higher: 9% miss, 6.5% dodge, 14% parry, 40% glancing, 1.8% less crit
def landed(hit=0.0):
    return 1 - (max(9 - hit, 0) + 6.5 + 14) / 100


def threat_row(now, after):
    return f"{now:.0f} -> {after:.0f} ({(after - now) / now * 100:+.1f}%)"


def tank(cls, class_id, preset=True, **player):
    game = Game(cls, class_id, **player)
    if preset:
        command(game, "preset tank")
    return game


def test_bear_threat_comes_from_maul_and_attack_power():
    game = tank("DRUID", 11, damage=game_damage(150, 2.5), crit=10)
    game.world.descriptions[9881] = "Increases the druid's next attack by 128 damage."
    game.world.known[9881] = True
    rows = game.hover(game.item("Claw", "INVTYPE_HAND", "+40 Attack Power"))
    assert "Threat per second" not in rows  # only in Bear Form
    game.world.auras[9634] = True
    rows = game.hover(game.item("Claw", "INVTYPE_HAND", "+40 Attack Power"))

    def bear(damage):
        return 2.15 * 1.75 * (damage + 128) * landed() * (1 + 8.2 / 100) / 2.5
    assert rows["Threat per second"] == threat_row(bear(150), bear(150 + 40 / 14 * 2.5))
    assert "threat" in game.raw.splitlines()[2]  # in the verdict


def weapon(game, name, damage, speed, *lines, slot="INVTYPE_2HWEAPON"):
    return game.item(name, slot, f"{damage} Damage", f"Speed {speed}", *lines, classID=2, subclassID=10)


def druid(*auras, preset="physical", **player):
    game = tank("DRUID", 11, preset=False, mana=3000, **player)
    command(game, f"preset {preset}")
    game.world.known[768] = game.world.known[9634] = True
    for aura in auras:
        game.world.auras[aura] = True
    return game


CAT, BEAR = "Weapon damage in Cat Form", "Weapon damage in Bear Form"


def test_form_weapon_damage_depends_on_dps_not_speed():
    game = druid()
    game.equip(MAINHAND, weapon(game, "Slow", "180 - 270", "3.60"))
    assert CAT not in game.hover(weapon(game, "Fast", "100 - 150", "2.00", "+5 Stamina"))  # both 62.5 DPS
    rows = game.hover(weapon(game, "Better", "112 - 168", "2.00"))
    assert rows[CAT] == "62.5 -> 70.0 (+7.5)" and BEAR not in rows
    assert "+7.5 weapon damage in Cat Form" in rows  # the verdict
    command(game, "preset tank")
    rows = game.hover(weapon(game, "Better 2", "112 - 168", "2.00"))
    assert rows[BEAR] == "156.2 -> 175.0 (+18.8)" and CAT not in rows


def test_form_weapon_damage_matches_the_simulator():
    """WoWSims Forever has Spiritchaser Staff's paw at 26-40 in Cat Form and 67-101 in Bear Form, plus 8 from a weightstone."""
    game = druid(preset="auto")
    game.equip(MAINHAND, weapon(game, "Spiritchaser Staff", "75 - 113", "2.80"))
    game.world.tempEnchants[MAINHAND] = game.lua.table_from({"id": 1703, "text": "Weighted +8 (30 min)"})
    game.db.profile.projTempEnchants = "lose"
    game.lua.execute("Assay:ClearCache()")
    rows = game.hover(weapon(game, "New", "180 - 270", "3.60"))
    assert rows[CAT] == "41.6 -> 62.5 (+20.9)"
    assert rows[BEAR] == "91.9 -> 156.2 (+64.3)"


def test_form_weapon_damage_shows_the_form_you_are_in():
    for aura, shown, hidden in ((768, CAT, BEAR), (9634, BEAR, CAT)):
        game = druid(aura, preset="auto")
        rows = game.hover(weapon(game, "New", "180 - 270", "3.60"))
        assert rows[shown].startswith("0.0 -> ") and hidden not in rows
    game = druid(preset="auto")
    game.world.known[768] = game.world.known[9634] = False
    assert not {CAT, BEAR} & set(game.hover(weapon(game, "New", "180 - 270", "3.60", "+5 Stamina")))


def test_form_weapon_damage_counts_flat_enchants_in_full():
    game = druid()
    old = weapon(game, "Old", "180 - 270", "3.60")
    game.equip(MAINHAND, game.enchant(old, 1896, "Weapon Damage +9"))
    rows = game.hover(weapon(game, "New", "180 - 270", "3.60"))
    assert rows[CAT] == "71.5 -> 62.5 (-9.0)"


def test_form_weapon_damage_is_only_for_druids():
    game = tank("WARRIOR", 1)
    rows = game.hover(weapon(game, "New", "180 - 270", "3.60"))
    assert not {CAT, BEAR} & set(rows)
    hidden = """function(p) return p:GetOptions(function() end, function() end).args.projMelee.args.bearWeaponDamage.hidden end"""
    assert game.lua.eval(hidden)(game.Assay.Projection) is True
    game = druid()
    assert game.lua.eval(hidden)(game.Assay.Projection) is False


def test_bear_threat_follows_weapon_dps():
    game = druid(9634, preset="tank", damage=game_damage(156.25 + 500 / 14 * 2.5, 2.5), crit=10)
    game.world.descriptions[9881] = "Increases the druid's next attack by 128 damage."
    game.world.known[9881] = True
    game.equip(MAINHAND, weapon(game, "Slow", "180 - 270", "3.60"))
    assert "Threat per second" not in game.hover(weapon(game, "Fast", "100 - 150", "2.00", "+5 Stamina"))

    def bear(paw):
        return 2.15 * 1.75 * (paw + 500 / 14 * 2.5 + 128) * landed() * 1.082 / 2.5
    rows = game.hover(weapon(game, "Better", "112 - 168", "2.00"))
    assert rows["Threat per second"] == threat_row(bear(156.25), bear(175))
    rows = game.hover(game.enchant(weapon(game, "Enchanted", "180 - 270", "3.60"), 1896, "Weapon Damage +9"))
    assert rows["Threat per second"] == threat_row(bear(156.25), bear(165.25))


def recorder(*auras, **player):
    game = druid(*auras, **player)
    game.printed = []
    game.g.print = lambda *a: game.printed.append(" ".join(map(str, a)))
    game.lua.execute('FireEvent("PLAYER_LOGIN")')
    return game


def snapshots(game):
    return list(game.g.AssayRecordDB.snapshots.values())


def test_recording_is_off_until_asked_for():
    game = recorder()
    game.lua.execute('FireEvent("UNIT_AURA", "player")')
    assert snapshots(game) == []
    game.g.SlashCmdList.ASSAY("record")
    assert len(snapshots(game)) == 1 and "recording" in game.printed[-1]
    game.g.SlashCmdList.ASSAY("record")
    game.world.player.crit = 20
    game.lua.execute('FireEvent("UNIT_AURA", "player")')
    assert len(snapshots(game)) == 1 and "with 1 snapshots" in game.printed[-1]
    game.g.SlashCmdList.ASSAY("recordclear")
    assert snapshots(game) == []


def test_recording_adds_a_snapshot_only_when_something_changes():
    game = recorder()
    game.g.SlashCmdList.ASSAY("record")
    game.lua.execute('FireEvent("UNIT_AURA", "player") FireEvent("UNIT_STATS", "player")')
    assert len(snapshots(game)) == 1
    game.world.auras[1126] = True
    game.lua.execute('FireEvent("UNIT_AURA", "player")')
    game.world.secret = True
    game.world.player.crit = 30
    game.lua.execute('FireEvent("UNIT_STATS", "player")')
    assert [list(s.buffs.values()) for s in snapshots(game)] == [[], [1126]]  # none while stats are hidden


def record_forms(tmp_path, cat_damage):
    """A recording in no form and in Cat Form with a 62.5 DPS weapon, written as the game writes it."""
    game = recorder(damage=game_damage(225 + 500 / 14 * 3.6, 3.6))
    game.equip(MAINHAND, weapon(game, "Slow Staff", "180 - 270", "3.60"))
    game.g.SlashCmdList.ASSAY("record")
    game.world.form, game.world.auras[768] = 1, True
    game.world.player.damage = game.lua.table_from(game_damage(cat_damage + 500 / 14, 1.0))
    game.lua.execute('FireEvent("UPDATE_SHAPESHIFT_FORM")')
    saved = game.lua.eval("""function()
        local function write(v)
            if type(v) ~= "table" then return type(v) == "string" and ("%q"):format(v) or tostring(v) end
            local out = {}
            for k, x in pairs(v) do out[#out + 1] = "[" .. write(k) .. "] = " .. write(x) end
            return "{\\n" .. table.concat(out, ",\\n") .. "\\n}"
        end
        return "AssayDB = {}\\nAssayRecordDB = " .. write(AssayRecordDB) .. "\\n"
    end""")()
    path = tmp_path / "Assay.lua"
    path.write_text(saved, "utf-8")
    result = subprocess.run([sys.executable, str(ROOT / "tools" / "check_record.py"), str(path)], capture_output=True, text=True, encoding="utf-8")
    return saved, result


def test_recording_can_be_checked_against_the_game(tmp_path):
    saved, result = record_forms(tmp_path, cat_damage=62.5)
    assert result.returncode == 0, result.stdout + result.stderr
    assert re.search(r"Cat Form +Slow Staff .* 62\.5 +62\.5 +1\.000 OK", result.stdout)
    assert re.search(r"No form +Slow Staff .* 225\.0 +225\.0 +1\.000 OK", result.stdout)
    for private in ("Tester", "Player-1", "|H", "item:"):
        assert private not in saved


def test_recording_check_finds_a_wrong_calculation(tmp_path):
    _, result = record_forms(tmp_path, cat_damage=70)
    assert result.returncode == 1
    assert re.search(r"Cat Form .* 70\.0 +62\.5 +1\.120 DIFFERENT", result.stdout)


def game_damage(average, speed):
    return {1: average - 10, 2: average + 10, 3: speed}


def test_warrior_threat_follows_the_new_weapon():
    game = tank("WARRIOR", 1, damage=game_damage(73.5 + 500 / 14 * 2.7, 2.7), crit=10)
    game.world.descriptions[25286] = "A strong attack that increases melee damage by 157 and causes a high amount of threat."
    game.world.known[25286] = True
    game.equip(MAINHAND, game.item("Old", "INVTYPE_WEAPON", "51 - 96 Damage", "Speed 2.70", classID=2, subclassID=7))
    rows = game.hover(game.item("New", "INVTYPE_WEAPON", "105 - 159 Damage", "Speed 3.70", classID=2, subclassID=7))

    def warrior(damage, speed):
        return 1.8 * ((damage + 157) * landed() * 1.082 + 173 * landed()) / speed
    now = warrior(73.5 + 500 / 14 * 2.7, 2.7)
    assert rows["Threat per second"] == threat_row(now, warrior(132 + 500 / 14 * 3.7, 3.7))


PALADIN_SPELLS = {
    25780: "Increases all threat generated by 80%, and all threat generated by your Holy attacks by an additional 90%.  Lasts 30 min.",
    20293: "Fills the Paladin with holy spirit for 30 sec, granting each melee attack an additional 20 to 71 Holy damage.  "
           "Slower weapons cause more Holy damage per swing.",
    20924: "Consecrates the land beneath the Paladin, doing 96 Holy damage over 8 sec to enemies who enter the area. "
           "The first 4 enemies who enter the area will take an additional 216 damage over 8 sec.",
    20928: "Increases chance to block by 30% for 10 sec, and deals 125 Holy damage for each attack blocked while active. "
           "Damage caused by Holy Shield causes 20% additional threat.",
}


def paladin_threat_change(game, line):
    rows = game.hover(game.item("Ring", "INVTYPE_FINGER", line))
    now, after = re.match(r"(\d+) -> (\d+)", rows["Threat per second"]).groups()
    return int(after) - int(now)


def test_paladin_threat_comes_mostly_from_holy_damage():
    game = tank("PALADIN", 2, damage=game_damage(150, 3.0), crit=10, mana=3000)
    for spell, text in PALADIN_SPELLS.items():
        game.world.descriptions[spell] = text
        game.world.known[spell] = True
    game.equip(OFFHAND, game.item("Shield", "INVTYPE_SHIELD", "2000 Armor", subclassID=6))
    rows = game.hover(game.item("Ring", "INVTYPE_FINGER", "+1 Stamina"))
    assert "Threat per second" not in rows  # no change
    spell = paladin_threat_change(game, "Equip: Increases damage and healing done by magical spells and effects by up to 30.")
    attack = paladin_threat_change(game, "+30 Attack Power")
    assert spell > attack > 0


def test_threat_is_only_for_tanks_classes():
    game = tank("ROGUE", 4)
    rows = game.hover(game.item("Ring", "INVTYPE_FINGER", "+40 Attack Power"))
    assert "Threat per second" not in rows

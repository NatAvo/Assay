"""Loads the whole addon, in TOC order, into Lua 5.1 with a stubbed Forever client."""
import json
import re
import xml.etree.ElementTree as ET
from pathlib import Path

import pytest
from lupa import lua51

ROOT = Path(__file__).resolve().parents[1]
STATLOGIC = ROOT / "libs" / "StatLogic"


def toc_files(toc: Path) -> list[Path]:
    """Every Lua file the TOC loads on an English Forever client, following XML includes."""
    files = []
    for line in toc.read_text("utf-8-sig").splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            line = line.replace("[TextLocale]", "enUS").replace("[Game]", "Camelot")
            files += expand(toc.parent / line.replace("\\", "/"))
    return files


def expand(path: Path) -> list[Path]:
    if path.suffix != ".xml":
        return [path]
    files = []
    for node in ET.parse(path).getroot():
        if node.tag.rpartition("}")[2] in ("Script", "Include"):
            files += expand(path.parent / node.attrib["file"].replace("\\", "/"))
    return files


class Game:
    def __init__(self, cls="WARRIOR", class_id=1, **player):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True, encoding="utf-8")
        g = self.lua.globals()
        for key, value in json.loads((ROOT / "tests" / "global_strings.json").read_text("utf-8")).items():
            g[key] = value
        self.lua.execute((ROOT / "tests" / "wow_stub.lua").read_text("utf-8"))
        self.g, self.world = g, g.World
        defaults = dict(health=5000, armor=5000, defense=300, dodge=12.41, parry=10.0, block=0)
        for key, value in {"class": cls, "classID": class_id, **defaults, **player}.items():
            self.world.player[key] = value
        # 107 Block, 3127 Parry, 674 Dual Wield
        self.world.known[107] = self.world.known[3127] = True
        load = self.lua.eval("function(code, name, addon, t) local f, e = loadstring(code, name) "
                             "if not f then error(e) end return f(addon, t) end")
        for name, toc in (("AssayStatLogic", STATLOGIC / "AssayStatLogic.toc"), ("Assay", ROOT / "Assay.toc")):
            table = self.lua.table()
            for path in toc_files(toc):
                load(path.read_text("utf-8-sig"), "@" + path.relative_to(ROOT).as_posix(), name, table)
            setattr(self, name, table)
        self.lua.execute('Assay:OnInitialize() Assay:OnEnable() Assay:SPELLS_CHANGED()')
        self.db = g.Assay.db

    def item(self, name, slot, *lines, **extra):
        link = f"item:{len(list(self.world['items'])) + 1}:0:0:0:0:0:0:0"
        link = f"|cff0070dd|H{link}|h[{name}]|h|r"
        item = self.lua.table_from({"name": name, "slot": slot, **extra})
        item["lines"] = self.lua.table_from(lines)
        self.world["items"][link] = item
        return link

    def enchant(self, link, enchant_id, line):
        """The same item with a permanent enchant, which adds a line to its tooltip."""
        enchanted = re.sub(r"(item:\d+):0", rf"\g<1>:{enchant_id}", link, count=1)
        base = self.world["items"][link]
        item = self.lua.table_from({key: base[key] for key in base})
        item["lines"] = self.lua.table_from([*base["lines"].values(), f"Enchanted: {line}"])
        self.world["items"][enchanted] = item
        return enchanted

    def equip(self, slot, link):
        self.world.equipped[slot] = link

    def hover(self, link) -> dict[str, str]:
        """The lines Assay adds, as {left: right}, without color codes."""
        self.raw = self.g.Hover(link)
        rows = {}
        for line in re.sub(r"<[grwn]>|</>", "", self.raw).splitlines():
            left, _, right = line.partition("|")
            rows[left] = right
        return rows


@pytest.fixture
def game():
    return Game()

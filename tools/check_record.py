"""Compares a recording made with /assay record with Assay's own weapon damage.

    python tools/check_record.py "<game>/_forever_/WTF/Account/<account>/SavedVariables/Assay.lua"

The game's damage range includes attack power and damage bonuses. This takes them back out, which leaves the damage that
comes from the weapon, and lists it next to what Assay calculated for the same moment.
"""
from __future__ import annotations

import sys
from pathlib import Path

from lupa import lua51

FORMS = {0: "No form", 1: "Cat Form", 5: "Bear Form", 8: "Dire Bear Form"}
AP_PER_DPS = 14
# Tooltips and the damage range show whole numbers, so small differences are only rounding
TOLERANCE = 1.0


def load(path: Path) -> list[dict]:
    lua = lua51.LuaRuntime(register_eval=False, register_builtins=False, unpack_returned_tuples=True, encoding="utf-8")
    # Saved variables only assign tables, so they need no functions. The environment keeps it that way.
    read = lua.eval("function(code) local env = {} local f, e = loadstring(code) if not f then error(e) end "
                    "setfenv(f, env)() return env.AssayRecordDB end")
    db = read(path.read_text("utf-8-sig"))
    if db is None or db["snapshots"] is None:
        sys.exit("No recording in this file. Type /assay record in the game, then /reload to save it.")

    def plain(value):
        return {k: plain(v) for k, v in value.items()} if lua51.lua_type(value) == "table" else value
    return list(plain(db["snapshots"]).values())


def compare(snapshot: dict) -> dict | None:
    """The weapon's part of the damage range, or None if Assay had nothing to compare it with."""
    if snapshot.get("assay") is None or not snapshot.get("percent"):
        return None
    from_power = snapshot["attackPower"] / AP_PER_DPS * snapshot["baseSpeed"]
    low, high = (snapshot[key] / snapshot["percent"] - from_power for key in ("low", "high"))
    weapon = snapshot.get("weapon") or {}
    game = (low + high) / 2
    return {
        "form": FORMS.get(snapshot["form"], f"Form {snapshot['form']}"),
        "weapon": weapon.get("name") or "No weapon",
        "quality": weapon.get("quality"),
        "speed": weapon.get("speed"),
        "enchant": weapon.get("enchant") or 0,
        "temporary": weapon.get("temporary") or 0,
        "low": low, "high": high, "game": game, "assay": snapshot["assay"],
        "matches": abs(game - snapshot["assay"]) <= TOLERANCE,
    }


def main(argv: list[str]) -> int:
    if len(argv) != 1:
        sys.exit(__doc__)
    snapshots = load(Path(argv[0]))
    seen, rows = set(), []
    for row in filter(None, map(compare, snapshots)):
        key = tuple(round(v, 1) if isinstance(v, float) else v for v in row.values())
        if key not in seen:
            seen.add(key)
            rows.append(row)
    print(f"{len(snapshots)} snapshots, {len(rows)} different weapon and form results")
    if not rows:
        return 1
    print(f"{'Form':<15} {'Weapon':<30} {'Quality':>7} {'Speed':>5} {'Enchant':>7} {'Stone':>5} "
          f"{'Game range':>15} {'Average':>8} {'Assay':>7} {'Ratio':>6}")
    for row in sorted(rows, key=lambda r: (r["form"], r["weapon"])):
        ratio = f"{row['game'] / row['assay']:.3f}" if row["assay"] else "-"
        print(f"{row['form']:<15} {row['weapon'][:30]:<30} {row['quality'] if row['quality'] is not None else '-':>7} "
              f"{row['speed'] or '-':>5} {row['enchant']:>7} {row['temporary']:>5} "
              f"{row['low']:>7.1f}-{row['high']:<7.1f} {row['game']:>8.1f} {row['assay']:>7.1f} {ratio:>6} "
              f"{'OK' if row['matches'] else 'DIFFERENT'}")
    return 0 if all(row["matches"] for row in rows) else 1


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main(sys.argv[1:]))

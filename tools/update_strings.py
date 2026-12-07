"""Refreshes tests/global_strings.json: the client strings Assay refers to, as the tests see them.

    python tools/update_strings.py GlobalStrings.csv

Get the CSV from https://wago.tools/db2/GlobalStrings/csv?build=<Forever build>.
"""
import csv
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STATLOGIC = ROOT / "libs" / "StatLogic"
SOURCES = [*ROOT.glob("*.lua"), ROOT / "locales" / "enUS.lua", *STATLOGIC.glob("*.lua"),
           STATLOGIC / "locales" / "GlobalPatterns.lua"]


def main(csv_path: str) -> None:
    with open(csv_path, encoding="utf-8", newline="") as f:
        strings = {row["BaseTag"]: row["TagText_lang"] for row in csv.DictReader(f)}
    used = set()
    for path in SOURCES:
        used |= set(re.findall(r"\b[A-Z][A-Z0-9_-]+\b", path.read_text("utf-8-sig")))
    used |= {f"DAMAGE_SCHOOL{i}" for i in range(1, 8)}
    found = {key: strings[key] for key in sorted(used) if key in strings}
    target = ROOT / "tests" / "global_strings.json"
    target.write_text(json.dumps(found, indent=0, ensure_ascii=False) + "\n", "utf-8", newline="\n")
    print(f"Wrote {len(found)} strings to {target.name}")


if __name__ == "__main__":
    main(sys.argv[1])

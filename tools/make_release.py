"""Builds the addon ZIP from the committed tree and publishes it as a GitHub release.

    python tools/make_release.py            # test, build and publish the TOC's version
    python tools/make_release.py --dry-run  # test and build only

The ZIP holds two addon folders, Assay and AssayStatLogic. Only files the Forever client loads are
included; the code for other versions of the game stays in the repository so upstream changes merge.
"""
from __future__ import annotations

import json
import re
import subprocess
import sys
import zipfile
from pathlib import Path

REPO = "NatAvo/Assay"
INTERFACE = 16001
ROOT = Path(__file__).resolve().parents[1]
DIST = ROOT / "dist"
STATLOGIC = "libs/StatLogic/"
ASSAY_FILES = re.compile(r"(Assay\.toc|embeds\.xml|[^/]+\.lua|LICENSE\.txt|README\.md|(locales|images|libs)/.+)$")
STATLOGIC_FILES = re.compile(r"(AssayStatLogic\.toc|(Init|Stats|StatLogic|CamelotLogic|GlobalLogic)\.lua|"
                             r"locales/(GlobalPatterns|[^/]+/Camelot)\.lua|libs/.+)$")


def run(*cmd: str) -> str:
    result = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, encoding="utf-8")
    if result.returncode:
        sys.exit(f"{' '.join(cmd[:3])} failed: {(result.stderr or result.stdout).strip()}")
    return result.stdout.strip()


def version() -> str:
    found = {re.search(r"^## Version: (\S+)", (ROOT / toc).read_text("utf-8-sig"), re.M).group(1)
             for toc in ("Assay.toc", STATLOGIC + "AssayStatLogic.toc")}
    if len(found) != 1:
        sys.exit(f"The two TOC files have different versions: {', '.join(sorted(found))}")
    return found.pop()


def packaged_path(path: str) -> str | None:
    if path.startswith(STATLOGIC):
        inner = path[len(STATLOGIC):]
        return f"AssayStatLogic/{inner}" if STATLOGIC_FILES.match(inner) else None
    if path == "LanguageServerOverrides.lua":
        return None
    return f"Assay/{path}" if ASSAY_FILES.match(path) else None


def build(path: Path) -> None:
    DIST.mkdir(exist_ok=True)
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        for name in run("git", "ls-files").splitlines():
            if target := packaged_path(name):
                z.write(ROOT / name, target)


def main(argv: list[str]) -> None:
    if run("git", "status", "--porcelain"):
        sys.exit("There are uncommitted changes. Commit them first, so the release matches git.")
    run(sys.executable, "-m", "pytest", "-q", "tests")
    number = version()
    zip_path = DIST / f"Assay-{number}-forever.zip"
    build(zip_path)
    manifest = DIST / "release.json"
    manifest.write_text(json.dumps({"releases": [{
        "name": "Assay", "version": number, "filename": zip_path.name, "nolib": False,
        "metadata": [{"flavor": "forever", "interface": INTERFACE}]}]}), "utf-8")
    print(f"Built {zip_path} ({zip_path.stat().st_size:,} bytes)")
    if "--dry-run" in argv:
        return
    commit = run("git", "rev-parse", "HEAD")
    print(run("gh", "release", "create", f"v{number}", str(zip_path), str(manifest), "--repo", REPO,
              "--target", commit, "--title", f"Assay {number}",
              "--notes", f"Built from {commit[:7]} for World of Warcraft: Forever (Interface {INTERFACE})."))


if __name__ == "__main__":
    main(sys.argv[1:])

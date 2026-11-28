#!/usr/bin/env python3
"""Download the VEC's live 2026 Victorian district results pages into data-raw/vic2026/.

Counting runs for days after election night, so re-run this to refresh, then rebuild:
    python3 -I tools/fetch_vic2026.py && python3 -I tools/build_data.py
Fetches one page at a time with a short pause to go easy on the VEC's site.
"""
import re
import sys
import time
import urllib.request
from pathlib import Path

BASE = "https://www.vec.vic.gov.au"
INDEX = BASE + "/results/2026-results/district-election-page"
OUT = Path(__file__).resolve().parent.parent / "data-raw" / "vic2026"
HEADERS = {"User-Agent": "VoteMap-data-builder/0.1"}


def get(url):
    req = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode("utf-8", "replace")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    index = get(INDEX)
    links = sorted(set(re.findall(r'href="(/results/2026-results/district-election-page/results-by-district/[^"]+)"', index)))
    if not links:
        sys.exit("No district links found on the VEC index page; its layout may have changed.")
    failed = []
    for i, path in enumerate(links, 1):
        slug = path.rsplit("/", 1)[1].lower()
        try:
            (OUT / f"{slug}.html").write_text(get(BASE + path))
            print(f"[{i}/{len(links)}] {slug}")
        except Exception as e:  # keep going; report at the end
            failed.append((slug, str(e)))
        time.sleep(0.5)
    print(f"Saved {len(links) - len(failed)} of {len(links)} district pages to {OUT}")
    for slug, err in failed:
        print("FAILED", slug, err)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()

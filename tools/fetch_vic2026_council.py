#!/usr/bin/env python3
"""Download the VEC's live 2026 Legislative Council (upper house) region pages into data-raw/vic2026_council/.

Eight regions elect five members each. Each page lists the groups' first-preference votes, their share and
"indicative quotas", and the elected members once the region is declared. Run with fetch_vic2026.py; the site
build (publish.py) turns the pages into council-vic-2026.json.

    python3 -I tools/fetch_vic2026_council.py

It also saves ABC News' Legislative Council results page (abc-lc-results.html), whose seat calls ("won",
"likely", "in doubt") the app shows, credited to ABC News, until the VEC declares each region.
"""
import re
import sys
import time
import urllib.request
from pathlib import Path

BASE = "https://www.vec.vic.gov.au"
INDEX = BASE + "/results/2026-results/region-election-page"
ABC_LC = "https://www.abc.net.au/news/elections/vic/2026/guide/lc-results"
OUT = Path(__file__).resolve().parent.parent / "data-raw" / "vic2026_council"
HEADERS = {"User-Agent": "VoteMap-data-builder/0.1"}


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=HEADERS), timeout=30) as r:
        return r.read().decode("utf-8", "replace")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    links = sorted(set(re.findall(r'href="(/results/2026-results/region-election-page/region-summary-page/[^"]+)"', get(INDEX))))
    if not links:
        sys.exit("No region links on the VEC page; its layout may have changed.")
    failed = []
    for path in links:
        slug = path.rsplit("/", 1)[1].lower()
        try:
            (OUT / f"{slug}.html").write_text(get(BASE + path))
            print(slug)
        except Exception as e:
            failed.append((slug, str(e)))
        time.sleep(0.5)
    print(f"Saved {len(links) - len(failed)} of {len(links)} region pages")
    # ABC News' seat calls. Nice to have: keep the last copy if it fails.
    try:
        page = get(ABC_LC)
        if "lcr-card" in page:
            (OUT / "abc-lc-results.html").write_text(page)
            print("abc-lc-results")
        else:
            print("ABC page has no region cards; its layout may have changed. Keeping the last copy.")
    except Exception as e:
        print("ABC page failed, keeping the last copy:", e)
    for slug, err in failed:
        print("FAILED", slug, err)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()

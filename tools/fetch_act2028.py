#!/usr/bin/env python3
"""Download Elections ACT's live 2028 Legislative Assembly count into data-raw/act2028/.

During a count Elections ACT runs www.electionresults.act.gov.au (between elections it shows a maintenance page):
  /Results/Electorate   every electorate's first preferences by party group and candidate, with quotas,
                        formal / informal / total votes and enrolment ("First Preferences Counted as at ...")
That page links the distribution of preferences page on www.elections.act.gov.au, which lists, about a week after
polling day, one "Table 2" spreadsheet per electorate (table2_<Electorate>....xlsx). Its remarks column says who was
elected, in order ("Mark PARTON elected 1."). The spreadsheets are saved as dop_<Electorate>.xlsx when they're up.

Only a page for --year's election is saved (the heading reads "2028 Results for Electorate"); otherwise this exits 0
with nothing saved.

Usage:
    python3 -I tools/fetch_act2028.py [--year 2028] [--base https://www.electionresults.act.gov.au] [--out DIR]
"""
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HEADERS = {"User-Agent": "VoteMap-data-builder/0.1"}


def get(url, binary=False):
    req = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(req, timeout=30) as r:
        data = r.read()
    return data if binary else data.decode("utf-8-sig", "replace")


def arg(name, default):
    a = sys.argv
    return a[a.index(name) + 1] if name in a else default


def main():
    year = arg("--year", "2028")
    base = arg("--base", "https://www.electionresults.act.gov.au").rstrip("/")
    out = Path(arg("--out", str(ROOT / "data-raw" / f"act{year}")))
    try:
        page = get(f"{base}/Results/Electorate")
    except (urllib.error.HTTPError, urllib.error.URLError) as e:
        print(f"Elections ACT results aren't up ({e}); nothing to fetch")
        return 0
    if not re.search(rf"{year}\s+Results for Electorate", page):
        print(f"Elections ACT's results page isn't for the {year} election; nothing to fetch")
        return 0
    out.mkdir(parents=True, exist_ok=True)
    for old in list(out.glob("*.html")) + list(out.glob("*.xlsx")):
        old.unlink()
    (out / "electorate.html").write_text(page)

    # The distribution of preferences, once it's been published.
    saved = 0
    link = re.search(r'href="([^"]*(?:distribution-of-preferences|preference-distribution)[^"]*)"', page, re.I)
    if link:
        url = urllib.parse.urljoin(f"{base}/Results/Electorate", link.group(1))
        try:
            dop = get(url)
            for href in sorted(set(re.findall(r'href="([^"]*table2_[^"/]*\.xlsx)"', dop, re.I))):
                el = re.search(r"table2_([A-Za-z]+)", href).group(1).capitalize()
                time.sleep(0.25)
                (out / f"dop_{el}.xlsx").write_bytes(get(urllib.parse.urljoin(url, href), binary=True))
                saved += 1
        except Exception as e:   # first preferences are what matter on the night
            print(f"distribution of preferences failed: {e}")
    print(f"Saved Elections ACT {year} count to {out}; {saved} distribution(s) of preferences")
    return 0


if __name__ == "__main__":
    sys.exit(main())

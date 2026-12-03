#!/usr/bin/env python3
"""Download Wikipedia's results page for an NT general election into data-raw/ntwiki/ (after the count).

The NT Electoral Commission's website refuses automated requests (HTTP 403, even robots.txt), so there's no live NT
count. Instead, once the count is over, the results come from Wikipedia's "Results of the <year> Northern Territory
general election" page (figures cited to the NTEC), the same source as the app's bundled NT results. publish.py only
uses the page once all 25 divisions have a winner and their votes.

Before the page exists this exits 0 with nothing saved.

Usage:
    python3 -I tools/fetch_nt_results.py [--year 2028] [--out DIR]
(--year 2024 downloads the 2024 page, for testing.)
"""
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HEADERS = {"User-Agent": "VoteMap-data-builder/0.1"}


def arg(name, default):
    a = sys.argv
    return a[a.index(name) + 1] if name in a else default


def main():
    year = arg("--year", "2028")
    out = Path(arg("--out", str(ROOT / "data-raw" / "ntwiki")))
    title = f"Results of the {year} Northern Territory general election"
    url = "https://en.wikipedia.org/w/index.php?" + urllib.parse.urlencode({"title": title, "action": "raw"})
    try:
        req = urllib.request.Request(url, headers=HEADERS)
        with urllib.request.urlopen(req, timeout=30) as r:
            text = r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        if e.code == 404:
            print(f"Wikipedia has no '{title}' page yet; nothing to fetch")
            return 0
        print(f"Wikipedia failed: {e}")
        return 1
    except urllib.error.URLError as e:
        print(f"Wikipedia unavailable ({e}); nothing to fetch")
        return 0
    if "{{Election box begin" not in text:
        print(f"'{title}' has no results tables yet; nothing saved")
        return 0
    out.mkdir(parents=True, exist_ok=True)
    (out / f"nt_{year}.wikitext").write_text(text)
    print(f"Saved '{title}' to {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

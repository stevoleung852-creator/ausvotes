#!/usr/bin/env python3
"""Download the Tasmanian Electoral Commission's live House of Assembly count into data-raw/taslive/.

Tasmania's election date isn't fixed, so this looks for one: the TEC puts each election's results at
  /house-of-assembly/elections-<year>/results/index.html            links one page per division
  /house-of-assembly/elections-<year>/results/<division>/index.html  loads two fragments (w3-include-html):
      fp-<division>-m.html     first preferences by group and candidate, quota, formal / informal votes, enrolment
      dist-<division>-m.html   the Hare-Clark distribution of preferences: each candidate's votes now and status
                               ("Elected 3", "Excluded"), updated through the week or so it takes
and /house-of-assembly/elections-<year>/index.html names polling day.
Years after the newest bundled election (2025) up to this year are checked, newest first (one request each while
there's nothing up); --done skips years already counted and saved. The first year with votes counted is saved
(year.txt, polling-day.txt, fp-<division>.html and dist-<division>.html); otherwise this exits 0 with nothing saved.

Usage:
    python3 -I tools/fetch_tas_live.py [--years 2026,2027] [--done 2029] [--base https://www.tec.tas.gov.au] [--out DIR]
(--years 2025 downloads the 2025 count, for testing.)
"""
import re
import sys
import time
import urllib.error
import urllib.request
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HEADERS = {"User-Agent": "VoteMap-data-builder/0.1"}
LAST_BUNDLED = 2025


def get(url):
    req = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode("utf-8-sig", "replace")


def arg(name, default):
    a = sys.argv
    return a[a.index(name) + 1] if name in a else default


def formal_votes(fragment):
    text = re.sub(r"<[^>]*>", " ", re.sub(r"<!--.*?-->", "", fragment, flags=re.S))
    m = re.search(r"Total formal votes\s+([\d,]+)", text)
    return int(m.group(1).replace(",", "")) if m else 0


def main():
    base = arg("--base", "https://www.tec.tas.gov.au").rstrip("/")
    out = Path(arg("--out", str(ROOT / "data-raw" / "taslive")))
    done = set(arg("--done", "").split(","))
    years = [y for y in arg("--years", ",".join(str(y) for y in range(date.today().year, LAST_BUNDLED, -1))).split(",")
             if y and y not in done]
    for year in years:
        root = f"{base}/house-of-assembly/elections-{year}"
        try:
            index = get(f"{root}/results/index.html")
        except (urllib.error.HTTPError, urllib.error.URLError):
            continue
        divisions = sorted(set(re.findall(r'href="([a-z]+)/index\.html', index)))
        pages = {}
        for div in divisions:
            time.sleep(0.25)
            try:
                page = get(f"{root}/results/{div}/index.html")
            except Exception as e:
                print(f"{div} failed: {e}")
                continue
            for inc in re.findall(r'w3-include-html="([^"]*/(?:fp|dist)-[^"/]*\.html)"', page):
                kind = "fp" if "/fp-" in inc else "dist"
                try:
                    time.sleep(0.25)
                    pages[f"{kind}-{div}.html"] = get(base + inc if inc.startswith("/") else f"{root}/results/{div}/{inc}")
                except urllib.error.HTTPError as e:
                    if e.code != 404:   # the distribution isn't up until counting gets to it
                        print(f"{inc} failed: {e}")
                except Exception as e:
                    print(f"{inc} failed: {e}")
        if not any(formal_votes(t) for k, t in pages.items() if k.startswith("fp-")):
            print(f"TEC {year}: no votes counted yet")
            continue
        try:
            day = re.search(r"Saturday \d{1,2} [A-Z][a-z]+ " + year, get(f"{root}/index.html"))
        except Exception:
            day = None
        out.mkdir(parents=True, exist_ok=True)
        for old in out.glob("*.*"):
            old.unlink()
        (out / "year.txt").write_text(year)
        if day:
            (out / "polling-day.txt").write_text(day.group(0))
        for name, text in pages.items():
            (out / name).write_text(text)
        print(f"Saved TEC {year}: {len(divisions)} divisions to {out}")
        return 0
    print("TEC has no House of Assembly count up; nothing to fetch")
    return 0


if __name__ == "__main__":
    sys.exit(main())

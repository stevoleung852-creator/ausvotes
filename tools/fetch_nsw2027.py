#!/usr/bin/env python3
"""Download the NSW Electoral Commission's live 2027 Legislative Assembly results into data-raw/nsw2027/.

The NSWEC's results site (the "VTR") has, for each district:
  /<event>/LA/<district>/fp              first preferences, initial count (election night onwards)
  /<event>/LA/<district>/cc/fp_summary   first preferences, check count (from a few days after)
  /<event>/LA/<district>/TCP             two-candidate preferred count
  /<event>/LA/<district>/dop/dop         distribution of preferences (once it's done)
plus /<event>/LA/status (count status by district) and /<event>/LA/state/elected (declared members).
The status page says which of the later pages exist yet, so only those are fetched.

Before the count starts the site redirects the event to its archive; then this exits quietly with nothing saved.
Usage:
    python3 -I tools/fetch_nsw2027.py [--event SG2701] [--base https://vtr.elections.nsw.gov.au] [--out DIR]
(--event SG2301 --base https://pastvtr.elections.nsw.gov.au downloads the 2023 count, for testing.)
"""
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HEADERS = {"User-Agent": "VoteMap-data-builder/0.1"}
SKIP = {"state", "info", "results", "status"}


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


OPENER = urllib.request.build_opener(NoRedirect)


def get(url):
    req = urllib.request.Request(url, headers=HEADERS)
    with OPENER.open(req, timeout=30) as r:
        return r.read().decode("utf-8", "replace")


def arg(name, default):
    a = sys.argv
    return a[a.index(name) + 1] if name in a else default


def main():
    event = arg("--event", "SG2701")
    base = arg("--base", "https://vtr.elections.nsw.gov.au").rstrip("/")
    out = Path(arg("--out", str(ROOT / "data-raw" / "nsw2027")))
    try:
        index = get(f"{base}/{event}/LA/results")
    except (urllib.error.HTTPError, urllib.error.URLError) as e:
        # Not published yet (the site redirects unknown events to its archive), or unreachable.
        print(f"NSW {event} results aren't up yet ({e}); nothing to fetch")
        return 0
    slugs = sorted({s for s in re.findall(rf'href="/{event}/LA/([a-z0-9-]+)/', index) if s not in SKIP})
    if not slugs:
        print("No districts found on the NSWEC results page; its layout may have changed.")
        return 1
    out.mkdir(parents=True, exist_ok=True)

    status = elected = ""
    try:
        status = get(f"{base}/{event}/LA/status")
        (out / "status.html").write_text(status)
    except Exception as e:
        print("status page failed:", e)
    try:
        elected = get(f"{base}/{event}/LA/state/elected")
        (out / "elected.html").write_text(elected)
    except Exception as e:
        print("elected page failed:", e)

    def reached(slug, stage):
        """True if the status page shows this district has reached a stage (e.g. 'Check Count Commenced')."""
        name = slug.replace("-", " ")
        for row in re.findall(r"<tr[^>]*>(.*?)</tr>", status, re.S):
            cells = [re.sub(r"<[^>]+>|\s+", " ", c).strip().lower() for c in re.findall(r"<td[^>]*>(.*?)</td>", row, re.S)]
            if len(cells) >= 2 and cells[0].replace("-", " ").replace("'", "") == name.replace("'", "") and stage.lower() in cells[1]:
                return True
        return False

    failed = []
    for i, slug in enumerate(slugs, 1):
        pages = ["fp", "TCP"]
        if reached(slug, "Check Count Commenced"):
            pages.append("cc/fp_summary")
        if reached(slug, "Distribution of Preferences Complete"):
            pages.append("dop/dop")
        for p in pages:
            try:
                (out / f"{slug}__{p.replace('/', '_').lower()}.html").write_text(get(f"{base}/{event}/LA/{slug}/{p}"))
            except Exception as e:  # keep going; report at the end
                failed.append((f"{slug}/{p}", str(e)))
            time.sleep(0.25)
        print(f"[{i}/{len(slugs)}] {slug}: {', '.join(pages)}")
    print(f"Saved {len(slugs)} districts to {out}; {len(failed)} page(s) failed")
    for what, err in failed:
        print("FAILED", what, err)
    # The first-preference page is the one that matters; a missing TCP or check count page isn't fatal.
    return 1 if sum(1 for w, _ in failed if w.endswith("/fp")) > len(slugs) // 2 else 0


if __name__ == "__main__":
    sys.exit(main())

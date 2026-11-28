#!/usr/bin/env python3
"""Find Guardian Australia articles about each policy (links only) into data-raw/guardian/.

Saves headline, date, section and URL per article; no article text. Needs a Guardian Open Platform key
in tools/.guardian_key (or GUARDIAN_KEY). The free key allows 500 requests/day, so this makes one
search per policy plus a fallback for policies with no results, and stops before the daily limit.

    python3 -I tools/fetch_guardian.py && python3 -I tools/build_data.py
"""
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from fetch_oa import search_terms  # noqa: E402  (same topic phrases as the Hansard search)

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data-raw" / "guardian"
POLICIES = ROOT / "data-raw" / "tvfy" / "policies.json"
KEY_FILE = ROOT / "tools" / ".guardian_key"
API = "https://content.guardianapis.com/search"
DAILY_BUDGET = 480  # stay under the free key's 500/day
FIELDS = ("webTitle", "webUrl", "webPublicationDate", "sectionName")


def search(key, q):
    params = {"api-key": key, "q": q, "tag": "australia-news/australia-news",
              "order-by": "relevance", "page-size": 10}
    req = urllib.request.Request(f"{API}?{urllib.parse.urlencode(params)}",
                                 headers={"User-Agent": "VoteMap-data-builder/0.1"})
    with urllib.request.urlopen(req, timeout=30) as r:
        res = json.load(r)["response"]
    return [{k: a[k] for k in FIELDS} for a in res.get("results", [])]


def main():
    key = os.environ.get("GUARDIAN_KEY") or (KEY_FILE.read_text().strip() if KEY_FILE.exists() else "")
    if not key:
        sys.exit(f"Put your Guardian Open Platform key in {KEY_FILE} (or set GUARDIAN_KEY)")
    OUT.mkdir(parents=True, exist_ok=True)
    policies = [p for p in json.loads(POLICIES.read_text()) if not p.get("provisional")]
    used, failed, empty = 0, [], []
    for pass_no in (0, 1):  # pass 0: first search term; pass 1: fallback term for empty results
        targets = policies if pass_no == 0 else [p for p in policies if p["id"] in empty]
        for p in targets:
            terms = search_terms(p["name"])
            if pass_no == 1 and len(terms) < 2:
                continue
            if used >= DAILY_BUDGET:
                print("Stopping: daily request budget reached; re-run tomorrow for the rest.")
                break
            term = terms[pass_no]
            try:
                articles = search(key, term)
                used += 1
                (OUT / f"{p['id']}.json").write_text(json.dumps({"policy": p["id"], "search": term, "articles": articles}))
                if not articles and pass_no == 0:
                    empty.append(p["id"])
            except urllib.error.HTTPError as e:
                failed.append((p["id"], f"HTTP {e.code}"))
                if e.code == 429:
                    print("Rate limited; stopping.")
                    break
            except (urllib.error.URLError, TimeoutError, ValueError) as e:
                failed.append((p["id"], str(e)))
            time.sleep(1.1)
        print(f"pass {pass_no + 1} done ({used} requests)", flush=True)
    have = sum(1 for p in policies if (OUT / f"{p['id']}.json").exists()
               and json.loads((OUT / f"{p['id']}.json").read_text())["articles"])
    print(f"Articles found for {have}/{len(policies)} policies; {used} requests used.")
    for pid, err in failed:
        print("FAILED policy", pid, err)
    # A few failed lookups keep their previous file; only fail the run if many go wrong.
    sys.exit(1 if len(failed) > max(3, len(policies) // 10) else 0)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Download what MPs and senators said in Parliament about each policy, from the OpenAustralia API.

Searches Hansard (the official record of Parliament) once per They Vote For You policy and saves the
raw results to data-raw/oa/<policy id>.json. Needs your OpenAustralia API key in tools/.oa_key
(or the OA_KEY environment variable). Run after tools/fetch_tvfy.py:

    python3 -I tools/fetch_oa.py [policy ids...] && python3 -I tools/build_data.py

About 300-500 requests, one per second, so allow ~6-8 minutes.
"""
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data-raw" / "oa"
POLICIES = ROOT / "data-raw" / "tvfy" / "policies.json"
KEY_FILE = ROOT / "tools" / ".oa_key"
API = "https://www.openaustralia.org.au/api/getHansard"
MIN_RESULTS = 5
# Leading words that make a policy name read as a sentence rather than a topic.
LEADING = r"^(a|an|the|increasing|decreasing|more|less|fewer|greater|reducing|stronger|improving|introducing|requiring)\s+"


def search_terms(name):
    """'a carbon price' -> ['"carbon price"', 'carbon price']; phrase first, then plain words."""
    core = name.strip()
    for _ in range(2):
        core = re.sub(LEADING, "", core, flags=re.I)
    core = re.sub(r"\(.*?\)", " ", core)                 # drop bracketed abbreviations, e.g. ('PMC')
    core = re.sub(r"[^\w\s-]", " ", core)                 # quotes and punctuation break the search
    core = re.sub(r"(?<=\w)-(?=\w)", " ", core)           # 'non-Indigenous' -> 'non Indigenous'
    core = re.sub(r"\s+", " ", core).strip()
    stop = {"and", "or", "not", "the", "of", "in", "on", "for", "to", "between", "a", "an"}
    keywords = " ".join(w for w in core.split() if w.lower() not in stop)
    terms = []
    if 1 < len(core.split()) <= 5:
        terms.append(f'"{core}"')
    terms.append(keywords or core)
    if len(keywords.split()) > 4:  # very long searches can time out on the server; try a shorter one
        terms.append(" ".join(keywords.split()[:3]))
    return terms


def get(key, search):
    """Relevance order first; OpenAustralia returns an empty reply for that on very common topics
    (e.g. Closing the Gap), so fall back to most-recent-first."""
    last = None
    for order in ("r", "d"):
        q = urllib.parse.urlencode({"key": key, "output": "js", "search": search, "order": order})
        req = urllib.request.Request(f"{API}?{q}", headers={"User-Agent": "VoteMap-data-builder/0.1"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                return json.loads(r.read().decode("utf-8", "replace"))
        except ValueError as e:
            last = e
            time.sleep(1)
    raise last


def main():
    key = os.environ.get("OA_KEY") or (KEY_FILE.read_text().strip() if KEY_FILE.exists() else "")
    if not key:
        sys.exit(f"Put your OpenAustralia API key in {KEY_FILE} (or set OA_KEY)")
    if not POLICIES.exists():
        sys.exit("Run tools/fetch_tvfy.py first (needs the policy list).")
    OUT.mkdir(parents=True, exist_ok=True)
    policies = [p for p in json.loads(POLICIES.read_text()) if not p.get("provisional")]
    only = {int(a) for a in sys.argv[1:] if a.isdigit()}  # optional: re-fetch just these policy ids
    if only:
        policies = [p for p in policies if p["id"] in only]
    failed = []
    for i, p in enumerate(policies, 1):
        result = {"policy": p["id"], "search": None, "rows": []}
        errors = []
        for term in search_terms(p["name"]):
            try:
                d = get(key, term)
            except (urllib.error.URLError, TimeoutError, ValueError) as e:
                errors.append(f"{term}: {e}")  # try the next, simpler search
                time.sleep(1)
                continue
            rows = [r for r in d.get("rows", []) if r.get("speaker")]
            time.sleep(1)
            if len(rows) > len(result["rows"]):
                result = {"policy": p["id"], "search": term, "rows": rows}
            if len(rows) >= MIN_RESULTS:
                break
        if result["rows"] or not errors:
            (OUT / f"{p['id']}.json").write_text(json.dumps(result))
        else:
            failed.append((p["id"], "; ".join(errors)))
        if i % 25 == 0:
            print(f"{i}/{len(policies)} policies", flush=True)
    print(f"Saved Hansard results for {len(policies) - len(failed)}/{len(policies)} policies to {OUT}")
    for pid, err in failed:
        print("FAILED policy", pid, err)
    # A few failed lookups keep their previous file; only fail the run if many go wrong.
    sys.exit(1 if len(failed) > max(3, len(policies) // 10) else 0)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Build the static data site the app downloads updates from (site/v1/).

Only data that changes after the app ships goes here: live counts and voting records.
Historical results and boundaries stay bundled in the app.

    python3 -I tools/publish.py [--fetch-live] [--fetch-policies] [--fetch-econ]

  --fetch-live       re-download the Victorian 2026 count first (tools/fetch_vic2026.py and
                     tools/fetch_vic2026_council.py), until every district and region is declared: publish.py then
                     saves the finished count to tools/data/live/ (the workflow commits it) and stops fetching.
                     The NSW 2027 count (tools/fetch_nsw2027.py) needs no flag: it fetches itself from polls closing
                     (13 Mar 2027) until every district is declared. NSW_LIVE=on / off overrides that.
                     The Queensland 2028 count (tools/fetch_qld2028.py) works the same way, from polls closing
                     (28 Oct 2028); QLD_LIVE=on / off overrides it.
                     So does the ACT 2028 count (tools/fetch_act2028.py), from polls closing (21 Oct 2028);
                     ACT_LIVE=on / off overrides it.
                     And the WA 2029 count (tools/fetch_wa2029.py), from polls closing (10 Mar 2029);
                     WA_LIVE=on / off overrides it.
                     And the SA 2030 count (tools/fetch_sa2030.py), from polls closing (16 Mar 2030);
                     SA_LIVE=on / off overrides it.
                     The NT has no live count (the NTEC's site refuses automated requests): from a week after
                     polling day (26 Aug 2028) each run checks Wikipedia's results page (tools/fetch_nt_results.py)
                     and publishes it once every division has a declared winner. NT_RESULTS=on / off overrides it.
                     The federal count (tools/fetch_aec_live.py) needs no flag either: every run checks whether the
                     AEC tally room has a federal election up, and fetches it until every division and every
                     state's senators are declared (House and Senate, saved separately).
                     FED_LIVE=off skips the check.
                     Tasmania's next House of Assembly count (tools/fetch_tas_live.py) works like the federal one:
                     every run checks the TEC for an election after 2025 until all 35 members are elected.
                     TAS_LIVE=off skips the check.
  --fetch-econ       re-download RBA / ABS / ASIC / Treasury figures first (tools/build_econ.py, needs openpyxl;
                     then tools/build_indicators.py for inflation, wages, housing, jobs, GDP, budget, dollar, trade)
  --fetch-public     refresh disclosure returns and parliamentary membership daily, NSW ballot each run
  --fetch-cyber      refresh ACSC bulletins, and annual statistics with --fetch-econ
  --fetch-rba        re-check only the RBA cash rate (one page; used every 10 minutes)
  --fetch-videos     check parliamentary YouTube channels for new recordings (tools/fetch_youtube.py; needs
                     YOUTUBE_KEY or tools/.youtube_key; a couple of quota units when nothing is new)
  --fetch-house-votes  download new House votes from Parliament's divisions service (tools/fetch_aph_divisions.py)
                     and new Acts from the Federal Register of Legislation (tools/fetch_acts.py)
  --fetch-policies   re-download They Vote For You and OpenAustralia first
                     (needs TVFY_KEY / OA_KEY env vars, or the tools/.*_key files),
                     then refresh MP photos from Wikimedia Commons (tools/fetch_photos.py; needs Pillow)

Writes site/v1/manifest.json listing each file with a hash, so the app only downloads what changed.
Needs only the small bundled JSON (VoteMap/Resources/Data) plus data-raw/vic2026, data-raw/nsw2027, data-raw/qld2028, data-raw/act2028, data-raw/wa2029, data-raw/sa2030, data-raw/taslive, data-raw/fedlive and data-raw/tvfy,
so it runs in CI without the large boundary downloads.
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import build_data as bd  # noqa: E402

BUNDLED = ROOT / "VoteMap" / "Resources" / "Data"
SITE = ROOT / "site" / "v1"
# Elections with a live count the site keeps fresh: id -> (fetch script, previous election for swings).
LIVE = {"vic-2026": ("fetch_vic2026.py", "vic-2022")}


# NSW 2027 polls close at 6 pm on 13 March 2027 (AEDT, UTC+11). Fetch from then until every district is declared
# (publish.py then saves the result and stops), or 10 weeks at most.
NSW_POLLS_CLOSE = datetime(2027, 3, 13, 7, 0, tzinfo=timezone.utc)
NSW_FETCH_UNTIL = datetime(2027, 5, 22, tzinfo=timezone.utc)


# Queensland 2028 polls close at 6 pm on 28 October 2028 (AEST, UTC+10; no daylight saving). Same as NSW.
QLD_POLLS_CLOSE = datetime(2028, 10, 28, 8, 0, tzinfo=timezone.utc)
QLD_FETCH_UNTIL = datetime(2029, 1, 6, tzinfo=timezone.utc)


# ACT 2028 polls close at 6 pm on 21 October 2028 (AEDT, UTC+11). Preferences are distributed about a week later.
ACT_POLLS_CLOSE = datetime(2028, 10, 21, 7, 0, tzinfo=timezone.utc)
ACT_FETCH_UNTIL = datetime(2028, 12, 16, tzinfo=timezone.utc)


# WA 2029 polls close at 6 pm on 10 March 2029 (AWST, UTC+8; no daylight saving).
WA_POLLS_CLOSE = datetime(2029, 3, 10, 10, 0, tzinfo=timezone.utc)
WA_FETCH_UNTIL = datetime(2029, 5, 19, tzinfo=timezone.utc)


SA_POLLS_CLOSE = datetime(2030, 3, 16, 7, 30, tzinfo=timezone.utc)   # 6 pm ACDT
SA_FETCH_UNTIL = datetime(2030, 5, 25, tzinfo=timezone.utc)


def sa_counting():
    if bd.SA2030_FINAL.exists() or os.environ.get("SA_LIVE") == "off":
        return False
    return os.environ.get("SA_LIVE") == "on" or SA_POLLS_CLOSE <= datetime.now(timezone.utc) < SA_FETCH_UNTIL


NT_CHECK_FROM = datetime(2028, 9, 2, tzinfo=timezone.utc)
NT_CHECK_UNTIL = datetime(2029, 3, 1, tzinfo=timezone.utc)


def nt_checking():
    if bd.NT2028_FINAL.exists() or os.environ.get("NT_RESULTS") == "off":
        return False
    return os.environ.get("NT_RESULTS") == "on" or NT_CHECK_FROM <= datetime.now(timezone.utc) < NT_CHECK_UNTIL


def wa_counting():
    if bd.WA2029_FINAL.exists() or os.environ.get("WA_LIVE") == "off":
        return False
    return os.environ.get("WA_LIVE") == "on" or WA_POLLS_CLOSE <= datetime.now(timezone.utc) < WA_FETCH_UNTIL


def act_counting():
    if bd.ACT2028_FINAL.exists() or os.environ.get("ACT_LIVE") == "off":
        return False
    return os.environ.get("ACT_LIVE") == "on" or ACT_POLLS_CLOSE <= datetime.now(timezone.utc) < ACT_FETCH_UNTIL


def qld_counting():
    if bd.QLD2028_FINAL.exists() or os.environ.get("QLD_LIVE") == "off":
        return False
    return os.environ.get("QLD_LIVE") == "on" or QLD_POLLS_CLOSE <= datetime.now(timezone.utc) < QLD_FETCH_UNTIL


def nsw_counting():
    if bd.NSW2027_FINAL.exists() or os.environ.get("NSW_LIVE") == "off":
        return False
    return os.environ.get("NSW_LIVE") == "on" or NSW_POLLS_CLOSE <= datetime.now(timezone.utc) < NSW_FETCH_UNTIL


def run(script):
    print(f"running {script}…", flush=True)
    subprocess.run([sys.executable, "-I", str(ROOT / "tools" / script)], check=True)


def write_json(name, obj):
    data = json.dumps(obj, separators=(",", ":"), ensure_ascii=False).encode()
    (SITE / name).write_bytes(data)
    return {"sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)}


def refresh_nsw_votes(daily):
    # Re-reading every uncorrected Hansard can exceed the entire Pages job.
    # Leave room for live broadcasts, including when a request stalls mid-write.
    folder = ROOT / "data-raw" / "nsw"
    previous = {p: p.read_bytes() for p in (folder / "divisions.json", folder / "members.json") if p.exists()}
    command = [sys.executable, "-I", str(ROOT / "tools" / "fetch_nsw_divisions.py")]
    if not daily:
        command.append("--incremental")
    try:
        subprocess.run(command, timeout=900 if daily else 90, check=True)
    except (subprocess.TimeoutExpired, subprocess.CalledProcessError) as exc:
        for path, data in previous.items():
            path.write_bytes(data)
        print("Keeping saved NSW votes:", type(exc).__name__, flush=True)


def main():
    args = set(sys.argv[1:])
    if "--fetch-policies" in args:
        if os.environ.get("TVFY_KEY"):
            (ROOT / "tools" / ".tvfy_key").write_text(os.environ["TVFY_KEY"])
        run("fetch_tvfy.py")
        run("fetch_tvfy_divisions.py")  # who moved each vote; only new votes are downloaded
        run("fetch_oa.py")        # reads OA_KEY env var or tools/.oa_key
    if "--fetch-econ" in args:
        print("running build_econ.py --fetch…", flush=True)  # needs openpyxl in this Python
        r = subprocess.run([sys.executable, "-I", "-W", "ignore", str(ROOT / "tools" / "build_econ.py"), "--fetch"])
        if r.returncode:   # one site being down mustn't stop everything else from being saved and published
            print("::warning::build_econ.py: an RBA, ABS or ASIC site failed; keeping its previous figures", flush=True)
        # Inflation, wages, housing, jobs, GDP, budget, dollar, trade: keep going if a source is down.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "build_indicators.py"), "--fetch"])
        if r.returncode:
            print("build_indicators.py failed; keeping the previous indicators")
        # Each figure by state, industry or category (ABS, RBA). Same: keep the last ones if a download fails.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "build_breakdowns.py"), "--fetch"])
        if r.returncode:
            print("build_breakdowns.py failed; keeping the previous breakdowns")
        # Crime (ABS Recorded Crime – Victims, yearly). Same again.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "build_crime.py"), "--fetch"])
        if r.returncode:
            print("build_crime.py failed; keeping the previous crime figures")
        # Spending by category and Labor vs Coalition (ABS Government Finance Statistics). After
        # build_indicators.py, whose Treasury and RBA downloads it reuses.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "build_spending.py"), "--fetch"])
        if r.returncode:
            print("build_spending.py failed; keeping the previous spending figures")
    if "--fetch-rba" in args and "--fetch-econ" not in args:
        print("running build_econ.py --rba-only…", flush=True)
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "build_econ.py"), "--rba-only"])
        if r.returncode:
            print("::warning::build_econ.py: the RBA page failed; keeping the previous cash rate", flush=True)
    if nsw_counting():
        # The NSW count fetches itself while it's on (no workflow variable to remember). Nice to have:
        # if the NSWEC is unreachable, keep the pages from the last run.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_nsw2027.py")])
        if r.returncode:
            print("fetch_nsw2027.py failed; keeping the previous NSW pages")
    if qld_counting():
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_qld2028.py")])
        if r.returncode:
            print("fetch_qld2028.py failed; keeping the previous Queensland counts")
    if act_counting():
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_act2028.py")])
        if r.returncode:
            print("fetch_act2028.py failed; keeping the previous ACT count")
    if wa_counting():
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_wa2029.py")])
        if r.returncode:
            print("fetch_wa2029.py failed; keeping the previous WA count")
    if nt_checking():
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_nt_results.py")])
        if r.returncode:
            print("fetch_nt_results.py failed; trying again next run")
    if sa_counting():
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_sa2030.py")])
        if r.returncode:
            print("fetch_sa2030.py failed; keeping the previous SA count")
    if os.environ.get("FED_LIVE") != "off":
        # Federal: the date isn't fixed, so check the AEC tally room every run (one request while it's empty).
        # Counts already finished (tools/data/live/fed-<year>-final.json) aren't fetched again.
        # Both houses: the Senate usually finishes after the House, so an event is done once both are saved.
        done = ",".join(json.loads(f.read_text()).get("aecEvent", "") for f in bd.LIVE_DATA.glob("fed-*-final.json")
                        if bd.fed_senate_final_path(f.name[4:8]).exists())
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_aec_live.py"), "--done", done or "-"])
        if r.returncode:
            print("fetch_aec_live.py failed; keeping the previous federal count")
    if os.environ.get("TAS_LIVE") != "off":
        # Tasmania: the date isn't fixed either, so check the TEC every run (one request a year while there's
        # nothing up). Years already counted (tools/data/live/tas-<year>-final.json) aren't fetched again.
        done = ",".join(f.name[4:8] for f in bd.LIVE_DATA.glob("tas-*-final.json"))
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_tas_live.py"), "--done", done or "-"])
        if r.returncode:
            print("fetch_tas_live.py failed; keeping the previous Tasmanian count")
    if "--fetch-live" in args:
        # Victoria 2026: until every district is declared (then the finished count is saved and fetching stops).
        if not bd.VIC2026_FINAL.exists():
            for script, _ in LIVE.values():
                run(script)
        # The upper house (Legislative Council) count, until every region is declared. Nice to have: keep the
        # last pages if it fails.
        if not bd.VIC2026_COUNCIL_FINAL.exists():
            r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_vic2026_council.py")])
            if r.returncode:
                print("fetch_vic2026_council.py failed; keeping the previous upper house pages")
    if "--fetch-house-votes" in args:
        # House votes from Parliament's own divisions service (a day after each sitting, vs weeks for They
        # Vote For You). Nice to have: if it's unreachable, keep the last copy rather than fail the update.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_aph_divisions.py")])
        if r.returncode:
            print("fetch_aph_divisions.py failed; keeping the previous House votes")
        # State Acts and their Royal Assent dates (each state's legislation register). A full run takes several
        # minutes and Acts change a few times a week, so at most every 12 hours. Keep the last copy if it fails.
        acts_file = ROOT / "data-raw" / "legislation" / "state_acts.json"
        if not acts_file.exists() or time.time() - acts_file.stat().st_mtime > 12 * 3600:
            r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_state_acts.py")])
            if r.returncode:
                print("fetch_state_acts.py failed; keeping the previous state Acts")
        # NSW Parliament votes (its Hansard API). Same: keep the last copy if it's down.
        refresh_nsw_votes("--fetch-policies" in args)
        # Victorian Parliament votes (its official minutes). Same: keep the last copy if it's down.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_vic_divisions.py")])
        if r.returncode:
            print("fetch_vic_divisions.py failed; keeping the previous Victorian votes")
        # Queensland Parliament votes (its Record of Proceedings). Same: keep the last copy if it's down.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_qld_divisions.py")])
        if r.returncode:
            print("fetch_qld_divisions.py failed; keeping the previous Queensland votes")
        # South Australian Parliament votes (its official minutes). Same: keep the last copy if it's down.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_sa_divisions.py")])
        if r.returncode:
            print("fetch_sa_divisions.py failed; keeping the previous South Australian votes")
        # NT Legislative Assembly votes (its minutes, from the NT Library's archive). Same again.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_nt_divisions.py")])
        if r.returncode:
            print("fetch_nt_divisions.py failed; keeping the previous NT votes")
        # ACT Legislative Assembly votes (its Hansard). Same again.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_act_divisions.py")])
        if r.returncode:
            print("fetch_act_divisions.py failed; keeping the previous ACT votes")
        # Tasmanian House of Assembly votes (its Votes and Proceedings). Same again.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_tas_divisions.py")])
        if r.returncode:
            print("fetch_tas_divisions.py failed; keeping the previous Tasmanian votes")
        # Which bills became law (Federal Register of Legislation). Same: keep the last list if it's down.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_acts.py")])
        if r.returncode:
            print("fetch_acts.py failed; keeping the previous list of Acts")
    if "--fetch-videos" in args and (os.environ.get("YOUTUBE_KEY") or (ROOT / "tools" / ".youtube_key").exists()):
        # Nice to have: if YouTube is unreachable, keep the last list rather than fail the update.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_youtube.py")])
        if r.returncode:
            print("fetch_youtube.py failed; keeping the previous video list")
        # Election debates from the hand-picked list in tools/debates.json (titles and lengths from YouTube).
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "build_debates.py")])
        if r.returncode:
            print("build_debates.py failed; keeping the previous debates")

    SITE.mkdir(parents=True, exist_ok=True)
    manifest = {"version": 1, "generated": datetime.now(timezone.utc).isoformat(timespec="seconds"), "files": {}}

    for eid, (_, prev_id) in LIVE.items():
        if bd.VIC2026_FINAL.exists():
            doc = json.loads(bd.VIC2026_FINAL.read_text())
        else:
            bundled = json.loads((BUNDLED / f"{eid}.json").read_text())
            prev = json.loads((BUNDLED / f"{prev_id}.json").read_text())
            doc = bd.build_vic2026(prev, geo=bundled["boundarySet"])
            if not doc:
                print(f"no live pages for {eid}; skipping")
                continue
            if not doc["provisional"] and len(doc["seats"]) == bd.VIC_DISTRICTS:
                # Every district declared: keep the finished count (the workflow commits it) and stop fetching.
                bd.VIC2026_FINAL.parent.mkdir(parents=True, exist_ok=True)
                bd.VIC2026_FINAL.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
                print(f"{eid}: every district declared; saved", bd.VIC2026_FINAL.relative_to(ROOT))
        entry = write_json(f"{eid}.json", doc)
        entry.update(kind="election", updated=doc.get("updated"), provisional=doc.get("provisional"))
        manifest["files"][f"{eid}.json"] = entry
        print(f"{eid}: {doc['seatCount']} seats, counted {doc.get('counted')}%, VEC update {doc.get('updated')}")

    # NSW 2027: not in the app bundle, so the app picks it up from here (nsw-2027.json) once counting starts.
    if bd.NSW2027_FINAL.exists():
        doc = json.loads(bd.NSW2027_FINAL.read_text())
    else:
        prev = json.loads((BUNDLED / "nsw-2023.json").read_text())   # same districts and boundaries
        doc = bd.build_nsw2027(prev, geo=prev["boundarySet"])
        if doc and not doc["provisional"] and len(doc["seats"]) == len(prev["seats"]):
            # Every district declared: keep the finished count (the workflow commits it) and stop fetching.
            bd.NSW2027_FINAL.parent.mkdir(parents=True, exist_ok=True)
            bd.NSW2027_FINAL.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
            print("nsw-2027: every district declared; saved", bd.NSW2027_FINAL.relative_to(ROOT))
    if doc:
        entry = write_json("nsw-2027.json", doc)
        entry.update(kind="election", updated=doc.get("updated"), provisional=doc.get("provisional"))
        manifest["files"]["nsw-2027.json"] = entry
        print(f"nsw-2027: {len(doc['seats'])} districts, counted {doc.get('counted')}%, NSWEC update {doc.get('updated')}")

    # Queensland 2028: not in the app bundle, so the app picks it up from here (qld-2028.json) once counting starts.
    if bd.QLD2028_FINAL.exists():
        doc = json.loads(bd.QLD2028_FINAL.read_text())
    else:
        prev = json.loads((BUNDLED / "qld-2024.json").read_text())   # same 93 electorates and boundaries
        doc = bd.build_qld2028(prev, geo=prev["boundarySet"])
        if doc and doc["id"] != "qld-2028":
            doc = None   # a test download of another year
        if doc and not doc["provisional"] and len(doc["seats"]) == len(prev["seats"]):
            bd.QLD2028_FINAL.parent.mkdir(parents=True, exist_ok=True)
            bd.QLD2028_FINAL.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
            print("qld-2028: every electorate declared; saved", bd.QLD2028_FINAL.relative_to(ROOT))
    if doc:
        entry = write_json("qld-2028.json", doc)
        entry.update(kind="election", updated=doc.get("updated"), provisional=doc.get("provisional"))
        manifest["files"]["qld-2028.json"] = entry
        print(f"qld-2028: {len(doc['seats'])} electorates, counted {doc.get('counted')}%, ECQ update {doc.get('updated')}")

    # ACT 2028: not in the app bundle either (act-2028.json). Five members per electorate; until preferences are
    # distributed, each party's seats are projected from its first-preference quotas.
    if bd.ACT2028_FINAL.exists():
        doc = json.loads(bd.ACT2028_FINAL.read_text())
    else:
        prev = json.loads((BUNDLED / "act-2024.json").read_text())   # same five electorates and boundaries
        doc = bd.build_act2028(prev, geo=prev["boundarySet"])
        if doc and doc["id"] != "act-2028":
            doc = None   # a test download of another year
        if doc and not doc["provisional"] and len(doc["seats"]) == len(prev["seats"]):
            bd.ACT2028_FINAL.parent.mkdir(parents=True, exist_ok=True)
            bd.ACT2028_FINAL.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
            print("act-2028: every electorate's members elected; saved", bd.ACT2028_FINAL.relative_to(ROOT))
    if doc:
        entry = write_json("act-2028.json", doc)
        entry.update(kind="election", updated=doc.get("updated"), provisional=doc.get("provisional"))
        manifest["files"]["act-2028.json"] = entry
        print(f"act-2028: {len(doc['seats'])} electorates, counted {doc.get('counted')}%, Elections ACT update {doc.get('updated')}")

    # WA 2029: not in the app bundle either (wa-2029.json).
    if bd.WA2029_FINAL.exists():
        doc = json.loads(bd.WA2029_FINAL.read_text())
    else:
        prev = json.loads((BUNDLED / "wa-2025.json").read_text())   # same 59 districts and boundaries
        doc = bd.build_wa2029(prev, geo=prev["boundarySet"])
        if doc and doc["id"] != "wa-2029":
            doc = None   # a test download of another year
        if doc and not doc["provisional"] and len(doc["seats"]) == len(prev["seats"]):
            bd.WA2029_FINAL.parent.mkdir(parents=True, exist_ok=True)
            bd.WA2029_FINAL.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
            print("wa-2029: every district declared; saved", bd.WA2029_FINAL.relative_to(ROOT))
    if doc:
        entry = write_json("wa-2029.json", doc)
        entry.update(kind="election", updated=doc.get("updated"), provisional=doc.get("provisional"))
        manifest["files"]["wa-2029.json"] = entry
        print(f"wa-2029: {len(doc['seats'])} districts, counted {doc.get('counted')}%, WAEC update {doc.get('updated')}")

    # SA 2030: not in the app bundle either (sa-2030.json).
    if bd.SA2030_FINAL.exists():
        doc = json.loads(bd.SA2030_FINAL.read_text())
    else:
        prev = json.loads((BUNDLED / "sa-2026.json").read_text())   # same 47 districts and boundaries
        doc = bd.build_sa2030(prev, geo=prev["boundarySet"])
        if doc and doc["id"] != "sa-2030":
            doc = None   # a test download of another year
        if doc and not doc["provisional"] and len(doc["seats"]) == len(prev["seats"]):
            bd.SA2030_FINAL.parent.mkdir(parents=True, exist_ok=True)
            bd.SA2030_FINAL.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
            print("sa-2030: every district declared; saved", bd.SA2030_FINAL.relative_to(ROOT))
    if doc:
        entry = write_json("sa-2030.json", doc)
        entry.update(kind="election", updated=doc.get("updated"), provisional=doc.get("provisional"))
        manifest["files"]["sa-2030.json"] = entry
        print(f"sa-2030: {len(doc['seats'])} districts, counted {doc.get('counted')}%, ECSA update {doc.get('updated')}")

    # NT 2028: the finished result from Wikipedia (nt-2028.json), until the app bundles it.
    if bd.NT2028_FINAL.exists():
        doc = json.loads(bd.NT2028_FINAL.read_text())
    else:
        doc = bd.build_nt_results(2028)
        if doc:
            bd.NT2028_FINAL.parent.mkdir(parents=True, exist_ok=True)
            bd.NT2028_FINAL.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
            print("nt-2028: every division has a winner on Wikipedia; saved", bd.NT2028_FINAL.relative_to(ROOT))
    if doc and not (BUNDLED / "nt-2028.json").exists():
        entry = write_json("nt-2028.json", doc)
        entry.update(kind="election", updated=doc.get("updated"), provisional=False)
        manifest["files"]["nt-2028.json"] = entry
        print(f"nt-2028: {len(doc['seats'])} divisions")

    # Federal: the AEC count (fed-<year>.json), from the tally room's CSVs once it has a federal election up.
    fed = bd.build_fed_live()
    finals = {f.name[:-len("-final.json")]: json.loads(f.read_text()) for f in sorted(bd.LIVE_DATA.glob("fed-*-final.json"))}
    if fed and fed["id"] not in finals:
        date_file = bd.LIVE_DATA / f"{fed['id']}-date.txt"
        if fed["date"] and not date_file.exists():
            # Polling day comes from the first files of the count; keep it (committed) so later runs agree.
            date_file.parent.mkdir(parents=True, exist_ok=True)
            date_file.write_text(fed["date"])
        if not fed["provisional"] and len(fed["seats"]) >= 150:
            bd.LIVE_DATA.mkdir(parents=True, exist_ok=True)
            (bd.LIVE_DATA / f"{fed['id']}-final.json").write_text(json.dumps(fed, separators=(",", ":"), ensure_ascii=False))
            print(f"{fed['id']}: every division declared; saved the final count")
        finals[fed["id"]] = fed
    for eid, doc in finals.items():
        if (BUNDLED / f"{eid}.json").exists():
            continue   # the app has it built in now
        entry = write_json(f"{eid}.json", doc)
        entry.update(kind="election", updated=doc.get("updated"), provisional=doc.get("provisional"))
        manifest["files"][f"{eid}.json"] = entry
        print(f"{eid}: {len(doc['seats'])} divisions, counted {doc.get('counted')}%, AEC update {doc.get('updated')}")

    # The Senate count (council-fed-<year>.json) from the same tally room files. Saved once every state is declared;
    # a hand-checked tools/data/upper/fed-<year>.json (published below) replaces it.
    senate_finals = {f.name[len("council-"):-len("-final.json")]: json.loads(f.read_text())
                     for f in sorted(bd.LIVE_DATA.glob("council-fed-*-final.json"))}
    if fed and fed["id"] not in senate_finals:
        year = int(fed["id"][4:])
        older = sorted((int(f.stem[len("council-fed-"):]), f) for f in BUNDLED.glob("council-fed-*.json")
                       if f.stem[len("council-fed-"):].isdigit() and int(f.stem[len("council-fed-"):]) < year)
        prev_council = json.loads(older[-1][1].read_text()) if older else None
        senate = bd.build_fed_senate_live(prev_council=prev_council)
        if senate and senate["id"] == fed["id"]:
            if all(r["declared"] for r in senate["regions"]) and len(senate["regions"]) == len(bd.SENATE_STATES):
                bd.LIVE_DATA.mkdir(parents=True, exist_ok=True)
                bd.fed_senate_final_path(year).write_text(json.dumps(senate, separators=(",", ":"), ensure_ascii=False))
                print(f"council-{fed['id']}: every state declared; saved the final Senate count")
            senate_finals[senate["id"]] = senate
    for eid, doc in senate_finals.items():
        if (ROOT / "tools" / "data" / "upper" / f"{eid}.json").exists():
            continue   # the hand-checked result is published below
        entry = write_json(f"council-{eid}.json", doc)
        entry.update(kind="council", updated=doc.get("updated"))
        manifest["files"][f"council-{eid}.json"] = entry
        print(f"council-{eid}: {len(doc['regions'])} states, {sum(r['declared'] for r in doc['regions'])} declared, AEC update {doc.get('updated')}")

    # Tasmania: the TEC count (tas-<year>.json), once it has an election after 2025 up.
    finals = {f.name[:-len("-final.json")]: json.loads(f.read_text()) for f in sorted(bd.LIVE_DATA.glob("tas-*-final.json"))}
    if os.environ.get("TAS_LIVE") != "off":
        prev = json.loads((BUNDLED / "tas-2025.json").read_text())   # same five divisions and boundaries
        tas = bd.build_tas_live(prev, geo=prev["boundarySet"])
        if tas and tas["year"] > 2025 and tas["id"] not in finals:
            if not tas["provisional"] and len(tas["seats"]) == len(prev["seats"]):
                bd.LIVE_DATA.mkdir(parents=True, exist_ok=True)
                bd.tec_final_path(tas["year"]).write_text(json.dumps(tas, separators=(",", ":"), ensure_ascii=False))
                print(f"{tas['id']}: every division's members elected; saved the final count")
            finals[tas["id"]] = tas
    for eid, doc in finals.items():
        if (BUNDLED / f"{eid}.json").exists():
            continue   # the app has it built in now
        entry = write_json(f"{eid}.json", doc)
        entry.update(kind="election", updated=doc.get("updated"), provisional=doc.get("provisional"))
        manifest["files"][f"{eid}.json"] = entry
        print(f"{eid}: {len(doc['seats'])} divisions, counted {doc.get('counted')}%, TEC update {doc.get('updated')}")

    if bd.VIC2026_COUNCIL_FINAL.exists():
        council = json.loads(bd.VIC2026_COUNCIL_FINAL.read_text())
    else:
        council = bd.build_vic2026_council()
        if (council and len(council["regions"]) == bd.VIC_REGIONS
                and all(r["declared"] and len(r["elected"]) == r["seats"] for r in council["regions"])):
            bd.VIC2026_COUNCIL_FINAL.parent.mkdir(parents=True, exist_ok=True)
            bd.VIC2026_COUNCIL_FINAL.write_text(json.dumps(council, separators=(",", ":"), ensure_ascii=False))
            print("council-vic-2026: every region declared; saved", bd.VIC2026_COUNCIL_FINAL.relative_to(ROOT))
    if council:
        entry = write_json("council-vic-2026.json", council)
        entry.update(kind="council", updated=council.get("updated"))
        manifest["files"]["council-vic-2026.json"] = entry
        print(f"council-vic-2026: {len(council['regions'])} regions, VEC update {council.get('updated')}")

    # Final upper house results (hand-checked files in tools/data/upper), so corrections reach the app
    # without a new build.
    sys.path.insert(0, str(ROOT / "tools"))
    import build_upper
    for name, doc in build_upper.documents():
        entry = write_json(name, doc)
        entry.update(kind="council")
        manifest["files"][name] = entry

    import build_nsw_guide
    if "--fetch-public" in args:
        import build_current
        import build_donations
        from zoneinfo import ZoneInfo
        today = datetime.now(ZoneInfo("Australia/Sydney")).date().isoformat()
        current = json.loads(build_current.OUT.read_text())
        gifts = json.loads(build_donations.OUT.read_text())
        if "--fetch-policies" in args or any(c["checked"] < today for c in current.values()):
            build_current.update()
        if min(gifts["giftsChecked"], gifts["expensesChecked"]) < today:
            build_donations.build()
        build_nsw_guide.refresh()
    if build_nsw_guide.COUNCIL.exists():
        council = json.loads(build_nsw_guide.COUNCIL.read_text())
        entry = write_json("council-nsw-2027.json", council)
        entry.update(kind="council", updated=council["updated"])
        manifest["files"]["council-nsw-2027.json"] = entry

    pol = bd.build_policies()
    if pol:
        entry = write_json("policies.json", pol)
        entry.update(kind="policies", updated=pol["fetched"])
        manifest["files"]["policies.json"] = entry
        print(f"policies: {len(pol['policies'])}")
    nsw = bd.build_nsw_votes()
    if nsw:
        bd.attach_state_acts(nsw, "nsw")
        entry = write_json("votes-nsw.json", nsw)
        entry.update(kind="votes", updated=nsw["fetched"])
        manifest["files"]["votes-nsw.json"] = entry
        print(f"NSW votes: {len(nsw['latestVotes'])}")
    vic = bd.build_vic_votes()
    if vic:
        bd.attach_state_acts(vic, "vic")
        entry = write_json("votes-vic.json", vic)
        entry.update(kind="votes", updated=vic["fetched"])
        manifest["files"]["votes-vic.json"] = entry
        print(f"Victorian votes: {len(vic['latestVotes'])}")
    qld = bd.build_qld_votes()
    if qld:
        bd.attach_state_acts(qld, "qld")
        entry = write_json("votes-qld.json", qld)
        entry.update(kind="votes", updated=qld["fetched"])
        manifest["files"]["votes-qld.json"] = entry
        print(f"Queensland votes: {len(qld['latestVotes'])}")
    sa = bd.build_sa_votes()
    if sa:
        bd.attach_state_acts(sa, "sa")
        entry = write_json("votes-sa.json", sa)
        entry.update(kind="votes", updated=sa["fetched"])
        manifest["files"]["votes-sa.json"] = entry
        print(f"South Australian votes: {len(sa['latestVotes'])}")
    ntv = bd.build_nt_votes()
    if ntv:
        bd.attach_state_acts(ntv, "nt")
        entry = write_json("votes-nt.json", ntv)
        entry.update(kind="votes", updated=ntv["fetched"])
        manifest["files"]["votes-nt.json"] = entry
        print(f"NT votes: {len(ntv['latestVotes'])}")
    act = bd.build_act_votes()
    if act:
        bd.attach_state_acts(act, "act")
        entry = write_json("votes-act.json", act)
        entry.update(kind="votes", updated=act["fetched"])
        manifest["files"]["votes-act.json"] = entry
        print(f"ACT votes: {len(act['latestVotes'])}")
    tas = bd.build_tas_votes()
    if tas:
        bd.attach_state_acts(tas, "tas")
        entry = write_json("votes-tas.json", tas)
        entry.update(kind="votes", updated=tas["fetched"])
        manifest["files"]["votes-tas.json"] = entry
        print(f"Tasmanian votes: {len(tas['latestVotes'])}")

    if "--fetch-policies" in args:   # leaders first: their photos are picked up just below
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_leaders.py")])
        if r.returncode:
            print("fetch_leaders.py failed; keeping the previous leaders")
    if "--fetch-policies" in args:
        # Photos are a nice-to-have: if Wikidata or Commons is down, keep the last set rather than fail.
        r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_photos.py")])
        if r.returncode:
            print("fetch_photos.py failed; keeping the previous photos")
    leaders = BUNDLED / "leaders.json"
    if leaders.exists():
        data = leaders.read_bytes()
        (SITE / "leaders.json").write_bytes(data)
        manifest["files"]["leaders.json"] = {"sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data),
                                             "kind": "leaders"}

    videos = BUNDLED / "videos.json"
    if videos.exists():
        data = videos.read_bytes()
        (SITE / "videos.json").write_bytes(data)
        manifest["files"]["videos.json"] = {"sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data),
                                            "kind": "videos"}

    states = json.loads((BUNDLED / "videos-states.json").read_text())
    manifest["files"]["videos-states.json"] = dict(write_json("videos-states.json", states), kind="videos")

    for name, kind in [("videos-vic.json", "videos"), ("current.json", "members"),
                       ("donations.json", "donations"), ("nsw-guide.json", "guide")]:
        data = json.loads((BUNDLED / name).read_text())
        entry = write_json(name, data)
        entry.update(kind=kind, updated=data.get("checked") or data.get("giftsChecked"))
        manifest["files"][name] = entry

    debates = BUNDLED / "debates.json"
    if debates.exists():
        data = debates.read_bytes()
        (SITE / "debates.json").write_bytes(data)
        manifest["files"]["debates.json"] = {"sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data),
                                             "kind": "debates"}

    photos = BUNDLED / "photos.json"
    if photos.exists():
        data = photos.read_bytes()
        (SITE / "photos.json").write_bytes(data)
        manifest["files"]["photos.json"] = {"sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data),
                                            "kind": "photos"}

    econ = BUNDLED / "economy.json"
    if econ.exists():
        doc = json.loads(econ.read_text())
        # The Economy page's sections, colours and links (tools/data/economy_layout.json): editing that file changes
        # the page on the next data update, without an app update. Also written into the bundled copy (committed by
        # the workflow), so the next build starts with the same layout.
        layout_file = ROOT / "tools" / "data" / "economy_layout.json"
        changed = False
        if layout_file.exists():
            layout = {k: v for k, v in json.loads(layout_file.read_text()).items() if not k.startswith("_")}
            if doc.get("layout") != layout:
                doc["layout"], changed = layout, True
        # Major tax changes by government (tools/data/tax_changes.json), for the Home page's Tax changes card.
        tax_file = ROOT / "tools" / "data" / "tax_changes.json"
        if tax_file.exists():
            taxes = {k: v for k, v in json.loads(tax_file.read_text()).items() if not k.startswith("_")}
            if doc.get("taxChanges") != taxes:
                doc["taxChanges"], changed = taxes, True
        # Promise tracker: one file per government in tools/data/promises/ (promises plus the official figures that
        # check them). "promiseGovernments" holds them all; "promises" keeps the current federal government in the
        # older single-government shape, which builds up to 68 read.
        govs = []
        for f in sorted((ROOT / "tools" / "data" / "promises").glob("*.json")):
            g = {k: v for k, v in json.loads(f.read_text()).items() if not k.startswith("_")}
            govs.append(g)
        # Freedom of Information requests about each promise (tools/data/promise_foi.json, refreshed by
        # tools/fetch_foi.py): promise id -> requests, without the hand-written fields the app doesn't need.
        foi_file = ROOT / "tools" / "data" / "promise_foi.json"
        if foi_file.exists():
            if "--fetch-econ" in args:
                r = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "fetch_foi.py")])
                if r.returncode:
                    print("foi: refresh failed; publishing the last good copy", file=sys.stderr)
            reqs = json.loads(foi_file.read_text()).get("requests", {})
            foi = {pid: [{k: it[k] for k in ("url", "title", "body", "date", "status", "why") if k in it}
                         for it in items if "title" in it and not it.get("hidden")]
                   for pid, items in reqs.items()}
            foi = {pid: items for pid, items in foi.items() if items}
            if doc.get("promiseFOI") != foi:
                doc["promiseFOI"], changed = foi, True
        if govs:
            if doc.get("promiseGovernments") != govs:
                doc["promiseGovernments"], changed = govs, True
            fed = next((g for g in govs if g.get("place") == "federal" and g.get("to") is None), None)
            if fed:
                legacy = {"government": fed["government"], "party": fed["party"], "promises": fed["promises"],
                          "series": fed.get("series", {})}
                if doc.get("promises") != legacy:
                    doc["promises"], changed = legacy, True
        import build_fiscal
        build_fiscal.apply(doc)
        if changed or doc != json.loads(econ.read_text()):
            econ.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
        entry = write_json("economy.json", doc)
        entry.update(kind="economy", updated=doc.get("built"))
        manifest["files"]["economy.json"] = entry
        print(f"economy: cash rate {doc['cashRate']['latest']}")

    cyber = BUNDLED / "cyber.json"
    if cyber.exists():
        import build_cyber
        doc = build_cyber.update(annual="--fetch-econ" in args) if "--fetch-cyber" in args else json.loads(cyber.read_text())
        entry = write_json("cyber.json", doc)
        entry.update(kind="cyber", updated=max(doc[key]["updated"] for key in ("alerts", "advisories")))
        manifest["files"]["cyber.json"] = entry

    # Take this snapshot last. A delayed archive refresh must never turn into a
    # fresh live badge. Keep it out of the app's persistent manifest cache.
    if "--fetch-videos" in args:
        import build_broadcasts
        try:
            status = build_broadcasts.snapshot()
        except Exception as exc:
            print("Live video lookup unavailable:", type(exc).__name__)
            status = {"checked": None, "streams": []}
        write_json("broadcasts.json", status)
        print("On-air chamber streams:", len(status["streams"]))
    (SITE / "manifest.json").write_text(json.dumps(manifest, indent=1))
    # The public pages (home, support, privacy) live in web/ and sit at the site root beside v1/.
    web = ROOT / "web"
    if web.exists():
        shutil.copytree(web, SITE.parent, dirs_exist_ok=True)
    icon = ROOT / "docs-app-icon.png"
    if icon.exists():
        shutil.copyfile(icon, SITE.parent / "icon.png")
    print(f"wrote {SITE}")


if __name__ == "__main__":
    main()

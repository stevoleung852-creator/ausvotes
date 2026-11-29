#!/usr/bin/env python3
"""Photos of current federal MPs and senators, from Wikimedia Commons (freely licensed), found via Wikidata.

Who to look for comes from our own data: the people in policies.json (They Vote For You's current members)
and the winners of the latest federal election. Each is matched to Wikidata by electorate (or state, for
senators) plus surname, so a photo can't land on the wrong person. People with no free photo are skipped;
the app then shows their initials.

Needs Pillow (pip install pillow) to crop each photo to a small square.

Downloads are cached in data-raw/photos/ and only redone when the Commons file changes, so a nightly run
is a couple of small requests. Writes VoteMap/Resources/Data/photos.json (images inline as base64, with
the photographer and licence for each, which the app shows as a credit).

    python3 -I tools/fetch_photos.py
"""
import base64
import html
import io
import json
import re
import sys
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "VoteMap" / "Resources" / "Data"
CACHE = ROOT / "data-raw" / "photos"
OUT = DATA / "photos.json"
UA = {"User-Agent": "VoteMap-data-builder/0.1 (AusVotes iOS app; photo credits shown in app)"}
SIZE = 144        # px square; shown at up to ~56pt, cropped to a circle
PROCESS = 2       # bump to redo every cached photo after changing how they're cropped
STATES = {"nsw": "new south wales", "vic": "victoria", "qld": "queensland", "wa": "western australia",
          "sa": "south australia", "tas": "tasmania", "act": "australian capital territory",
          "nt": "northern territory"}

REPS, SENATE = "Q18912794", "Q6814428"   # member of the Australian House of Representatives / Senate
QUERY = """
SELECT ?person ?personLabel ?pos ?districtLabel ?family ?img WHERE {
  VALUES ?pos { wd:%s wd:%s }
  ?person p:P39 ?st . ?st ps:P39 ?pos .
  FILTER NOT EXISTS { ?st pq:P582 ?end }
  OPTIONAL { ?st pq:P768 ?district }
  OPTIONAL { ?person wdt:P734 ?f . ?f rdfs:label ?family FILTER(LANG(?family) = "en") }
  OPTIONAL { ?person wdt:P18 ?img }
  SERVICE wikibase:label { bd:serviceParam wikibase:language "en" }
}""" % (REPS, SENATE)


def norm(s):
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z ]+", " ", s).split()


def key(name):
    """How the app looks people up: lower-case ASCII words of the name."""
    return " ".join(norm(name))


def get_json(url):
    for attempt in range(3):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=90) as r:
                return json.load(r)
        except Exception:
            if attempt == 2:
                raise
            time.sleep(5)


def get_bytes(url):
    for attempt in range(5):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r:
                return r.read()
        except urllib.error.HTTPError as e:
            if e.code != 429 or attempt == 4:
                raise
            time.sleep(10 * (attempt + 1))   # rate limited: back off


def square(raw):
    """Crop to a square from near the top (portraits put the face there) and shrink to SIZE px."""
    from PIL import Image, ImageOps
    im = ImageOps.exif_transpose(Image.open(io.BytesIO(raw))).convert("RGB")
    w, h = im.size
    side = min(w, h)
    top = 0 if h <= w else min(int(h * 0.04), h - side)
    left = (w - side) // 2
    im = im.crop((left, top, left + side, top + side)).resize((SIZE, SIZE), Image.LANCZOS)
    out = io.BytesIO()
    im.save(out, "JPEG", quality=72, optimize=True, progressive=True)
    return out.getvalue()


def our_people():
    """(name, place, house) for everyone the app shows: current members and latest federal winners."""
    people = {}
    for f in (DATA / "policies.json", ROOT / "site" / "v1" / "policies.json"):   # bundled, and tonight's build
        if f.exists():
            add_people(people, json.loads(f.read_text()))
    latest = max(DATA.glob("fed-*.json"), key=lambda f: f.stem)
    for s in json.loads(latest.read_text())["seats"]:
        w = s.get("winner")
        if w and w.get("name"):
            people.setdefault((key(w["name"]), "reps"), (w["name"], s["name"], "reps"))
    return list(people.values())


def add_people(people, pol):
    for p in pol.get("people", []):
        house = "senate" if p["house"] == "senate" else "reps"
        people[(key(p["name"]), house)] = (p["name"], p["electorate"], house)


def place_of(district):
    """'Division of Wentworth' -> 'wentworth'; 'New South Wales' -> 'new south wales'."""
    return " ".join(norm(re.sub(r"^(Division|Electoral division) of ", "", district or "")))


def match(person, candidates):
    name, place, house = person
    words = norm(name)
    where = " ".join(norm(place))
    where = STATES.get(where, where)
    pool = [c for c in candidates if c["house"] == house and c["place"] == where]
    # Same seat (or state) and same surname: the reliable match.
    hits = [c for c in pool if c["family"] and c["family"] in words] or \
           [c for c in pool if words and norm(c["label"])[-1:] == words[-1:]]
    if len(hits) == 1:
        return hits[0]
    if house == "reps" and len(pool) == 1 and set(words) & set(norm(pool[0]["label"])):
        return pool[0]   # one sitting member for the seat and a shared name (e.g. "Tony" / "Anthony" Burke)
    exact = [c for c in pool if key(c["label"]) == key(name)]
    return exact[0] if len(exact) == 1 else None


def commons_meta(files):
    """File name -> {credit, license, licenseURL, page, sha1} from Commons."""
    out = {}
    for i in range(0, len(files), 40):
        titles = "|".join("File:" + f for f in files[i:i + 40])
        url = ("https://commons.wikimedia.org/w/api.php?action=query&format=json&prop=imageinfo"
               "&iiprop=extmetadata|sha1|url&iiurlwidth=330&titles=" + urllib.parse.quote(titles))
        q = get_json(url)["query"]
        back = {n["to"]: n["from"] for n in q.get("normalized", [])}
        for page in q["pages"].values():
            info = (page.get("imageinfo") or [{}])[0]
            m = info.get("extmetadata", {})
            val = lambda k: html.unescape(re.sub(r"<[^>]+>", "", m.get(k, {}).get("value", ""))).strip()
            title = page.get("title", "")
            fname = back.get(title, title).removeprefix("File:")
            artist = re.sub(r"\s+", " ", val("Artist"))[:80]
            out[fname] = {"credit": artist or val("Credit")[:80], "license": val("LicenseShortName"),
                          "licenseURL": val("LicenseUrl"), "page": info.get("descriptionurl", ""),
                          "sha1": info.get("sha1", ""),
                          "thumb": info.get("thumburl", "")}
    return out


def main():
    people = our_people()
    rows = get_json("https://query.wikidata.org/sparql?format=json&query=" + urllib.parse.quote(QUERY))["results"]["bindings"]
    candidates = {}
    for r in rows:
        qid = r["person"]["value"].rsplit("/", 1)[1]
        house = "senate" if r["pos"]["value"].endswith(SENATE) else "reps"
        c = candidates.setdefault((qid, house), {
            "qid": qid, "house": house, "label": r["personLabel"]["value"], "family": None, "img": None,
            "place": place_of(r.get("districtLabel", {}).get("value"))})
        if "family" in r and not c["family"]:
            fam = norm(r["family"]["value"])
            c["family"] = fam[-1] if fam else None
        if "img" in r and not c["img"]:
            c["img"] = urllib.parse.unquote(r["img"]["value"].rsplit("/", 1)[1])
    candidates = list(candidates.values())

    matched, unmatched, no_photo = {}, [], 0
    for person in people:
        c = match(person, candidates)
        if not c:
            unmatched.append(person)
        elif not c["img"]:
            no_photo += 1
        else:
            matched.setdefault(c["qid"], (c, set()))[1].add(person[0])

    # Premiers, chief ministers and prime ministers since 2005 (leaders.json, from fetch_leaders.py).
    leaders_file = DATA / "leaders.json"
    if leaders_file.exists():
        for terms in json.loads(leaders_file.read_text()).values():
            for t in terms:
                if t.get("img") and t.get("qid"):
                    c = {"qid": t["qid"], "img": t["img"], "label": t["name"]}
                    matched.setdefault(t["qid"], (c, set()))[1].add(t["name"])

    CACHE.mkdir(parents=True, exist_ok=True)
    index_file = CACHE / "index.json"
    cache = json.loads(index_file.read_text()) if index_file.exists() else {}
    meta = commons_meta(sorted({c["img"] for c, _ in matched.values()}))

    photos, downloaded = [], 0
    for qid, (c, names) in sorted(matched.items()):
        m = meta.get(c["img"])
        if not m or not m["license"]:
            continue   # no licence information: don't use it
        jpg = CACHE / f"{qid}.jpg"
        cached = cache.get(qid, {})
        if cached.get("sha1") != m["sha1"] or cached.get("v") != PROCESS or not jpg.exists():
            # A direct link to Wikimedia's standard 330px thumbnail, from the batch lookup above
            # (going through Special:FilePath for each photo gets rate limited).
            thumb = m["thumb"]
            if not thumb:
                continue
            try:
                jpg.write_bytes(square(get_bytes(thumb)))
            except Exception as e:
                print("FAILED", c["label"], e)
                continue
            downloaded += 1
            time.sleep(1)
        cache[qid] = {"sha1": m["sha1"], "file": c["img"], "v": PROCESS}
        photos.append({"names": sorted(key(n) for n in names | {c["label"]}),
                       "image": base64.b64encode(jpg.read_bytes()).decode(),
                       "credit": m["credit"], "license": m["license"],
                       "licenseURL": m["licenseURL"], "page": m["page"]})

    keep = {p.stem for p in CACHE.glob("*.jpg")} & set(matched)
    for p in CACHE.glob("*.jpg"):
        if p.stem not in keep:
            p.unlink()   # no longer a member, or the photo was removed
    index_file.write_text(json.dumps({k: v for k, v in cache.items() if k in keep}, indent=1, sort_keys=True))

    doc = {"source": "Wikimedia Commons (via Wikidata)", "photos": photos}
    OUT.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
    print(f"{len(people)} people: {len(photos)} with photos, {no_photo} without a free photo, "
          f"{len(unmatched)} not matched; downloaded {downloaded}; photos.json {OUT.stat().st_size // 1024} KB")
    for name, place, house in unmatched[:15]:
        print("  not matched:", name, "/", place, f"({house})")
    if not photos:
        sys.exit(1)


if __name__ == "__main__":
    main()

# AusVotes (VoteMap project)

SwiftUI iOS app (iOS 18+) for exploring Australian election results by electorate.

- **Map**: every electorate coloured by winner, or shaded by one party's first-preference vote (e.g. Nationals across regional areas). Tap an electorate for candidates, 2CP, margin and its history.
- **Results**: seats won, vote share, and a searchable list of electorates.
- **History**: seats and vote share over time, plus the seats that changed hands at each election.
- **Policies**: how each party in Federal Parliament voted on 279 policies (e.g. a carbon price), with each MP's and senator's score. Data from [They Vote For You](https://theyvoteforyou.org.au).

Covers 50 elections: federal 2007–2025 and every state and territory from 2006–2010 to their latest election.

| | Elections |
|---|---|
| Federal | 2007, 2010, 2013, 2016, 2019, 2022, 2025 |
| NSW | 2007, 2011, 2015, 2019, 2023 |
| VIC | 2006, 2010, 2014, 2018, 2022, 2026 (live count) |
| QLD | 2009, 2012, 2015, 2017, 2020, 2024 |
| WA | 2008, 2013, 2017, 2021, 2025 |
| SA | 2010, 2014, 2018, 2022, 2026 |
| TAS | 2010, 2014, 2018, 2021, 2024, 2025 |
| ACT | 2008, 2012, 2016, 2020, 2024 |
| NT | 2008, 2012, 2016, 2020, 2024 |

Tasmania and the ACT elect 5–7 members per electorate (Hare-Clark); the map colours each electorate by the party with the most members, and the seat view lists every member elected. The jurisdiction dropdown lists only places that have data bundled.

## Build

```bash
xcodegen generate
open VoteMap.xcodeproj
```

## Data

The app bundles the JSON in `VoteMap/Resources/Data/`. To regenerate it:

```bash
tools/build_geo.sh              # simplify boundary shapefiles -> data-build/geo
python3 -I tools/build_data.py  # results + boundaries -> app JSON
```

Sources (raw files in `data-raw/`, simplified boundaries in `data-build/geo/` made with mapshaper in `tools/`):

| What | Source |
|---|---|
| Federal results | AEC tally room CSVs (first preferences, 2CP, members elected) |
| Federal boundaries | ABS CED 2011 (2007–2013), CED 2016, CED 2018 (2019); AEC 2021 (2022) and March 2025 |
| State/territory results | Wikipedia "Results of the <year> <state> election" pages (figures cited to each electoral commission); raw pages in `data-raw/state/` and `data-raw/vic/` |
| State/territory boundaries | ABS SED editions 2011, 2016, 2018, 2021, 2022, 2024, 2025; the script picks the edition whose electorate names best match each election |

## Victoria 2026 (counting in progress)

The 28 Nov 2026 results use the [VEC district pages](https://www.vec.vic.gov.au/results/2026-results/district-election-page). The app distinguishes seat calls from formal declarations. Preference distributions replace the early two-candidate counts, even if the finalists differ from the two first-preference leaders. While the VEC withholds the Ripon preference totals, the app labels [ABC News' call for Megan Read](https://www.abc.net.au/news/elections/vic/2026/guide/ripo) as a projection. A VEC preference count or declaration supersedes that call.

While Victoria 2026 is on screen, the app checks the data site every 10 minutes or on manual refresh. If the site is stale or has invalid preference candidates, the app reads district pages directly from the VEC, two at a time. On failure it keeps the last results and backs off before retrying. See `VoteMap/LiveResults.swift` and `DataStore.refreshLive`.

**Bundled snapshot:** to update the copy that ships inside the app:

```bash
python3 -I tools/fetch_vic2026.py   # re-download the 88 district pages (about 1 minute)
python3 -I tools/fetch_vic2026_council.py  # refresh all eight upper house regions
python3 -I tools/build_data.py      # rebuild the app data
python3 -m unittest discover -s tools -p test_vic2026.py
```

Then rebuild the app. The data folder is bundled as a whole, so no Xcode project changes are needed.

## Policies (They Vote For You)

Needs your personal API key (shown on https://theyvoteforyou.org.au/help/data when logged in) saved in `tools/.tvfy_key`. That file is git-ignored and never bundled into the app. To refresh:

```bash
python3 -I tools/fetch_tvfy.py   # ~370 requests, about 4 minutes
python3 -I tools/build_data.py
```

Each policy also shows **In the news** (up to 5 Guardian Australia headlines, links only, per the key's "links back to the Guardian" terms) and **In Parliament** (up to 6 short Hansard excerpts via OpenAustralia, max 2 per party, each linking to the full debate). Keys go in `tools/.guardian_key` and `tools/.oa_key` (git-ignored):

```bash
python3 -I tools/fetch_oa.py         # ~280-560 requests, ~8 min
python3 -I tools/fetch_guardian.py   # ~360 requests, ~7 min; free key allows 500/day
```

Covers current federal MPs and senators only; provisional policies are skipped. A party's score is the average of its members' agreement scores (0–100), labelled with They Vote For You's wording ("voted consistently for", etc.).

## Data site (live counts and voting records)

Data that changes after the app ships is served as static JSON instead of being bundled; historical results and maps stay inside the app.

- `tools/publish.py` builds `site/v1/` (`manifest.json` with a SHA-256 per file, `vic-2026.json`, `policies.json`). `--fetch-live` and `--fetch-policies` re-download first.
- `.github/workflows/update-data.yml` runs it on GitHub every 10 minutes (live count) and daily at 03:00 (voting records), then deploys `site/` to GitHub Pages. It needs a repository secret `TVFY_KEY`. The 10-minute run also re-checks the RBA cash rate, so a rate decision reaches the app within about 20 minutes. Once the Victorian count is finished, stop VEC polling with `gh variable set LIVE_COUNT --body off` (the RBA check keeps running).
- The app reads the site URL from Info.plist key `VoteMapDataURL`, set by build setting `DATA_BASE_URL` in `project.yml`: both point at the live site https://stevoleung852-creator.github.io/ausvotes/v1/ (switch Debug to `http://localhost:8765/v1/` to test a local copy). It downloads only files whose hash changed and falls back to bundled data offline. With no URL set, live counts are fetched straight from the VEC instead.

Test locally:

```bash
python3 -I tools/publish.py
```
```bash
cd site && python3 -m http.server 8765 --bind 127.0.0.1
```

## Known limitations

- 2007 is drawn on 2011 boundaries, so Kalgoorlie, Lowe and Prospect (abolished in 2009–10) appear in the lists but not on the map. Renamed seats (e.g. Batman → Cooper) keep one history.
- AEC downloadable results start at 2007; 2004 and earlier would need a different source.
- WA 2013 is drawn on 2011 boundaries (no ABS edition matches its 2011 redistribution), so Butler, Mirrabooka, North West Central and Warren-Blackwood are listed but not mapped. NT 2012's Namatjira is the same.
- Party "Other" groups all minor parties; the original party name is kept on each candidate.

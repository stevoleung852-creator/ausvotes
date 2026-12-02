Finished live counts, saved by tools/publish.py once every district is declared (for example
nsw-2027-final.json). The data workflow commits them, later runs serve them instead of re-fetching,
and tools/build_data.py bundles them into the app.
Federal counts also keep fed-<year>-date.txt here: polling day, read from the first files of the count.

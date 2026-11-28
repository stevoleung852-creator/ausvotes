#!/bin/zsh
# Regenerate the app icon (white Australia + tick) from the bundled coastline-clipped state boundaries.
set -euo pipefail
cd "${0:A:h}/.."
D=VoteMap/Resources/Data
python3 -I -c "
import json, sys
files = ['act-sed2024','nt-sed2024','qld-sed2024','sa-sed2025','tas-sed2025','vic-sed2025','wa-sed2025','nsw-sed2022']
feats = [f for n in files for f in json.load(open(f'$D/geo-{n}.json'))['features']]
json.dump({'type': 'FeatureCollection', 'features': feats}, open('build/aus_coast.json', 'w'))"
swiftc -O -o build/make_icon tools/make_icon.swift
build/make_icon build/aus_coast.json VoteMap/Assets.xcassets/AppIcon.appiconset/AppIcon.png
echo "Wrote VoteMap/Assets.xcassets/AppIcon.appiconset/AppIcon.png"

#!/bin/zsh
# Simplify raw boundary shapefiles (data-raw/geo) into small GeoJSON (data-build/geo).
# Each output feature has a single "name" property.
#   Federal: fed<year>.geojson        (one file per boundary edition, whole country)
#   States:  <st>-sed<year>.geojson   (one file per state per ABS SED edition)
set -euo pipefail
cd "${0:A:h}"
M=node_modules/.bin/mapshaper
G=../data-raw/geo
O=../data-build/geo
mkdir -p $O
SKIP='!/No usual|Migratory|Offshore|Outside Australia/.test(NAME) && this.isNull === false'

fed() { # fed <shapefile> <name field> <out>
  $M $G/$1 -rename-fields NAME=$2 -filter "$SKIP" -each 'NAME = String(NAME).replace(/\s*\(.*\)$/, "")' -rename-fields name=NAME -dissolve2 fields=name \
    -filter-fields name -simplify 2% keep-shapes -clean -o $O/$3.geojson precision=0.0005 2>&1 | grep '\[o\]'
}

fed aec2025/AUS_ELB_region.shp      Elect_div   fed2025
fed aec2021/2021_ELB_region.shp     Elect_div   fed2021
fed ced2018/CED_2018_AUST.shp       CED_NAME18  fed2018
fed ced2016/CED_2016_AUST.shp       CED_NAME16  fed2016
fed ced2011/CED_2011_AUST.shp       CED_NAME    fed2011

# ABS state code = first digit of SED code.
typeset -A STATES=(1 nsw 2 vic 3 qld 4 sa 5 wa 6 tas 7 nt 8 act)
# edition -> "shapefile name-field code-field"
typeset -A EDITIONS=(
  2011 "sed2011/SED_2011_AUST.shp SED_NAME SED_CODE"
  2016 "sed2016/SED_2016_AUST.shp SED_NAME16 SED_CODE16"
  2018 "sed2018/SED_2018_AUST.shp SED_NAME18 SED_CODE18"
  2021 "sed2021/SED_2021_AUST_GDA2020.shp SED_NAME21 SED_CODE21"
  2022 "sed2022/SED_2022_AUST_GDA2020.shp SED_NAME22 SED_CODE22"
  2024 "sed2024/SED_2024_AUST_GDA2020.shp SED_NAME24 SED_CODE24"
  2025 "sed2025/SED_2025_AUST_GDA2020.shp SED_NAME25 SED_CODE25"
)
for ed spec in ${(kv)EDITIONS}; do
  parts=(${=spec})
  for code st in ${(kv)STATES}; do
    $M $G/${parts[1]} -rename-fields NAME=${parts[2]},CODE=${parts[3]} \
      -filter "$SKIP && String(CODE).charAt(0)=='$code'" -each 'NAME = String(NAME).replace(/\s*\(.*\)$/, "")' -rename-fields name=NAME -dissolve2 fields=name \
      -filter-fields name -filter-islands min-area=1km2 -simplify interval=350 keep-shapes -clean -o $O/$st-sed$ed.geojson precision=0.0005 2>&1 | grep '\[o\]'
  done
done

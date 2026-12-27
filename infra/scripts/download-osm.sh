#!/usr/bin/env bash
# Download a Geofabrik OSM extract and make region.osm.pbf from it, in routing/data or FOLDER
# (routing/prepare_osm.py: roads and cycle routes only, cycle lanes kept). Needs uv.
# Usage: infra/scripts/download-osm.sh [europe/united-kingdom/england/greater-london] [FOLDER]
set -euo pipefail
REGION="${1:-europe/united-kingdom/england/greater-london}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${2:-$ROOT/routing/data}"
DEST="$OUT/download.osm.pbf"
URL="https://download.geofabrik.de/${REGION}-latest.osm.pbf"
mkdir -p "$(dirname "$DEST")"
echo "Downloading $URL -> $DEST"
# Geofabrik turns away a busy moment's callers, so ask again.
curl -fL --progress-bar --retry 6 --retry-all-errors --retry-delay 20 "$URL" -o "$DEST"
# Geofabrik answers a moved or unknown region with a redirect to its HTML home
# page, which curl happily saves. A real PBF starts with an "OSMHeader" blob.
if ! head -c 64 "$DEST" | grep -aq OSMHeader; then
  rm -f "$DEST"
  echo "Not an OSM PBF: '$REGION' is not a Geofabrik region path (see https://download.geofabrik.de/)." >&2
  exit 1
fi
(cd "$ROOT" && uv run --no-project --with osmium python routing/prepare_osm.py "$DEST" "$OUT/region.osm.pbf")
rm -f "$DEST"
# A graph is built once and then reused, whatever the map beside it says.
rm -rf "$OUT/graph-cache"
[ -z "${2:-}" ] || exit 0
echo "Done. Start GraphHopper with: docker compose -f infra/docker-compose.yml --profile routing up graphhopper"
echo "First import builds the graph cache under routing/data/graph-cache (a minute for a city, several for a country)."

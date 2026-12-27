#!/usr/bin/env bash
# Build the graph that goes inside the router's image, on this machine.
# Usage: [GRAPH_MEMORY=5g] infra/fly/router/build.sh [europe/united-kingdom]
# Needs Docker with 7 GB of memory, uv, and about 8 GB of disk while it runs, and more memory
# for the whole UK: `.github/workflows/router-map.yml` runs it on GitHub's machines.
set -euo pipefail
REGION="${1:-europe/united-kingdom}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
IMAGE="israelhikingmap/graphhopper:10.2"
# A volume, not a folder of the Mac's, which Docker reads and writes slowly.
VOLUME="rr-router-build"

# Its own folder: the map `make osm` keeps for this machine is left as it is.
"$ROOT/infra/scripts/download-osm.sh" "$REGION" "$HERE/osm"
rm -rf "$HERE/config.yml" "$HERE/custom_models" "$HERE/graph-cache"
cp -R "$ROOT/routing/config.yml" "$ROOT/routing/custom_models" "$HERE/"

docker volume create "$VOLUME" >/dev/null
docker run --rm -v "$VOLUME:/data" -v "$HERE/osm:/in:ro" alpine \
  sh -c 'rm -rf /data/graph-cache && cp /in/region.osm.pbf /data/'
# The graph stays in memory while it is built, and is only mapped from disk when it runs.
# England takes about five minutes and comes to 1 GB.
docker run --rm -e JAVA_OPTS="-Xmx${GRAPH_MEMORY:-5g} -Ddw.graphhopper.graph.dataaccess.default_type=RAM_STORE" -v "$VOLUME:/data" \
  -v "$HERE/config.yml:/config.yml:ro" -v "$HERE/custom_models:/custom_models:ro" "$IMAGE" \
  --import --config /config.yml --input /data/region.osm.pbf --graph-cache /data/graph-cache
docker run --rm -v "$VOLUME:/data:ro" -v "$HERE:/out" alpine cp -R /data/graph-cache /out/
docker volume rm "$VOLUME" >/dev/null
rm -rf "$HERE/osm"
du -sh "$HERE/graph-cache"
echo "Done. Next: cd infra/fly/router && fly deploy --remote-only --ha=false --no-public-ips"

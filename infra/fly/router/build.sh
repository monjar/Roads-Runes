#!/usr/bin/env bash
# Build the graph that goes inside the router's image, on this machine.
# Usage: infra/fly/router/build.sh [europe/united-kingdom/england]
# Needs Docker with 7 GB of memory, uv, and about 5 GB of disk while it runs.
set -euo pipefail
REGION="${1:-europe/united-kingdom/england}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
IMAGE="israelhikingmap/graphhopper:10.2"
# A volume, not a folder of the Mac's: landmarks are ten times slower to work out on one.
VOLUME="rr-router-build"

"$ROOT/infra/scripts/download-osm.sh" "$REGION"
rm -rf "$HERE/config.yml" "$HERE/custom_models" "$HERE/graph-cache"
cp -R "$ROOT/routing/config.yml" "$ROOT/routing/custom_models" "$HERE/"

docker volume create "$VOLUME" >/dev/null
docker run --rm -v "$VOLUME:/data" -v "$ROOT/routing/data:/in:ro" alpine \
  sh -c 'rm -rf /data/graph-cache && cp /in/region.osm.pbf /data/'
# The graph stays in memory while it is built. Mapped from disk, as it is when it runs, the
# landmarks rewrite it over and over: 48 GB of writes in six minutes, and not done.
docker run --rm -e JAVA_OPTS="-Xmx5g -Ddw.graphhopper.graph.dataaccess.default_type=RAM_STORE" -v "$VOLUME:/data" \
  -v "$HERE/config.yml:/config.yml:ro" -v "$HERE/custom_models:/custom_models:ro" "$IMAGE" \
  --import --config /config.yml --input /data/region.osm.pbf --graph-cache /data/graph-cache
docker run --rm -v "$VOLUME:/data:ro" -v "$HERE:/out" alpine cp -R /data/graph-cache /out/
docker volume rm "$VOLUME" >/dev/null
du -sh "$HERE/graph-cache"
echo "Done. Next: cd infra/fly/router && fly deploy"

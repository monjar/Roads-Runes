# The router with its map inside: `infra/fly/router/build.sh` puts the graph beside this file.
# The graph is read-only and changes only when the map does, so it is part of the image and
# not on a volume: a new map is a new release, and going back is a rollback.
FROM israelhikingmap/graphhopper:10.2
COPY config.yml /config.yml
COPY custom_models /custom_models
COPY graph-cache /graph
# The rest of the machine's memory is for the graph's own files, which are mapped, not
# loaded. 512 MB ran out under eight requests at once; 900 MB did not.
ENV JAVA_OPTS="-Xmx1500m -Xms512m"
CMD ["--config", "/config.yml", "--input", "/none.osm.pbf", "--graph-cache", "/graph"]
ENTRYPOINT ["./graphhopper.sh"]

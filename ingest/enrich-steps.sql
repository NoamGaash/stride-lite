-- One pass of the enrichment: the oldest sixty pending snapshots of the
-- landing table become typed rows (siri_feed in ingest/enrich.sql takes the
-- batch). ingest/enrich-once.sh repeats it until nothing is pending.
--
-- Same six SELECT bodies as the refreshable chain in ingest/enrich.sql, which
-- defines them as views; this file only decides when they run. Order matters
-- for the same reason DEPENDS ON does there: each step reads the ids the
-- previous one assigned.

INSERT INTO siri_route SELECT * FROM enrich_route_src;
INSERT INTO siri_stop SELECT * FROM enrich_stop_src;
INSERT INTO siri_snapshot SELECT * FROM enrich_snapshot_src;
INSERT INTO siri_ride SELECT * FROM enrich_ride_src;
INSERT INTO siri_ride_stop SELECT * FROM enrich_ride_stop_src;
INSERT INTO siri_vehicle_location SELECT * FROM enrich_vehicle_location_src;

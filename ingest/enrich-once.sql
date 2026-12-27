-- What a day of enrichment ends with, once ingest/enrich-steps.sql has
-- turned its snapshots into typed rows: the day's ride durations and its
-- health. Run both through ingest/enrich-once.sh.
--
--   clickhouse client --database stride --multiquery \
--     --param_day=2026-06-02 < ingest/enrich-once.sql

-- The durations of the day just loaded. Unlike the six steps, this one needs to
-- be told which day: see the comment on enrich_duration_src for why the landing
-- table cannot say. The caller passes the day; backfill-range.sh does.
--
-- The window reaches six hours back so a ride that departed before midnight is
-- measured whole, and `settled_before` is the day's own end rather than now():
-- the last six hours of the day are left to the next day's run, which walks
-- over them again. That is why backfill-range.sh goes oldest-first.
INSERT INTO siri_ride_duration
SELECT * FROM enrich_duration_src(
    from = toDateTime({day:Date}) - INTERVAL 6 HOUR,
    to = toDateTime({day:Date}) + INTERVAL 30 HOUR,
    settled_before = toDateTime({day:Date}) + INTERVAL 24 HOUR);

-- What the day turned out to be worth, recorded where the API can serve it.
-- Last, so it measures the rows the six steps just wrote.
INSERT INTO ingest_day_health SELECT * FROM ingest_day_health_src(day = {day:Date});

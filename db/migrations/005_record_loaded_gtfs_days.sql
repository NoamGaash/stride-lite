-- ingest/gtfs.sh records each day it finishes in backfill_progress, and fetches
-- the days with SIRI and no such row. The days loaded before it did are those
-- with routes. Re-runnable: a day already recorded is not added again.
INSERT INTO backfill_progress (step, day)
SELECT DISTINCT 'gtfs', assumeNotNull(date)
FROM gtfs_route
WHERE date IS NOT NULL
  AND assumeNotNull(date) NOT IN (SELECT day FROM backfill_progress WHERE step = 'gtfs');

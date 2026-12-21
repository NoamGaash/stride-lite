-- Which stages of scripts/first-load.sh have finished in this database, and
-- when. Append-only: the newest row of a stage is its state. `source` is not a
-- stage; it says whether the history came from a backup or from the dump.
--
-- Created by scripts/first-load.sh, and left out of scripts/backup.sh's copy.

CREATE TABLE IF NOT EXISTS first_load
(
    stage  LowCardinality(String),
    status LowCardinality(String),
    at     DateTime64(6, 'UTC') DEFAULT now64(6)
)
ENGINE = MergeTree
ORDER BY at;

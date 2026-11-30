# Hasadna's infrastructure

Nothing here is deployed from this directory. Hasadna runs its projects from two repositories
of its own, where its maintainers review every change:

| What | Where |
|---|---|
| The ClickHouse server (Kamatera, internal network only), its config and its backup bucket | [hasadna-iac](https://github.com/hasadna/hasadna-iac), `modules/openbus/stride_lite.tf` ([#5](https://github.com/hasadna/hasadna-iac/pull/5)) |
| The API, the migrations and the ingest jobs, as images that ArgoCD syncs | [hasadna-k8s](https://github.com/hasadna/hasadna-k8s), `apps/openbus` |

The image is built from this repository by CI. Copies of those files are deliberately not kept
here, because they would drift from what Hasadna actually runs.

## What runs where

| | Runs | Why so |
|---|---|---|
| `stride-lite-api` Deployment | the image's default command, the API | stateless, so it can be replaced at any time |
| `stride-lite-jobs` Deployment, `Recreate` | init container `scripts/apply-all.sh`, then `scripts/schedule.sh` | one writer at a time: the chain mints ids as `max(id) + row_number()`, and two writers at once hand one id to two rows. The migrations finish before the jobs start, the jobs share one pod's `flock` locks, and a new version's pod starts only after the old one stopped |

`scripts/schedule.sh` runs the first load once (resumable, its state in `FIRST_LOAD_STATE`, which
has to outlive the pod), a catch-up hourly and GTFS daily.

## What the image reads

| Variable | For |
|---|---|
| `CH_URL`, `CH_USER`, `CH_PASSWORD`, `CH_DB` | the API (`api/src/ch.ts`) |
| `CH_CLIENT` | the scripts, e.g. `clickhouse client --host … --user … --password …` |
| `BACKUP_URL` | `scripts/first-load.sh` restores from it into an empty database |
| `ARCHIVE_BUCKET` | `scripts/gtfs-archive.sh`, `scripts/naim-rt-request.sh` |
| `API_URL` | `scripts/check-production.sh` |
| `FIRST_LOAD_STATE`, `LOCK_DIR` | `scripts/first-load.sh`'s resumable state, and where `scripts/schedule.sh` keeps its locks |

# Who decided what

[עברית](DECISIONS.he.md)

This repository is one person's brief and an AI agent's execution of it. Those are not the
same thing, and a reader deciding whether to trust a number here needs to know which is
which. Three lists follow: what was asked for, what the agent chose on its own, and what it
actually did.

## What [@NoamGaash](https://github.com/NoamGaash) asked for

**The goal.** Rebuild the Open Bus Stride backend from scratch on ClickHouse, run it locally,
measure what it really costs in resources, price it on AWS, and — if it comes in under
**$150/month** — propose it as a replacement for the current Kamatera infrastructure.

**Definition of done.** An API serving data from a local database and returning the same
results as production.

**Three acceptance criteria**, stated as conditions and not aspirations:

1. **Every API endpoint preserves its behaviour**, proven by comparison against production.
2. **A simple implementation.** No complexity beyond what the problem requires.
3. **Modern infrastructure**: test coverage, infrastructure as code, CI/CD on GitHub Actions.

**Constraints added along the way**, each of which changed the work:

| Constraint | What it ruled out |
| --- | --- |
| Public-transport data must be **byte-for-byte identical**; our own internal ids may change | Settles the id question below — surrogate keys are ours to choose, MOT data is not |
| **Plug and play** — one command, not a mechanism to operate | Multi-step bring-up instructions as the final answer |
| **Do not load the machine.** It is a volunteer's workstation and their livelihood runs on it | Any default that assumes a dedicated server |
| **Do not over-simplify if it costs performance.** "Simple" is not a licence to be slow | Dropping indexes, projections or denormalisation to shorten the code |
| **All of the history on the machine.** Not a recent window | Tiered or partial storage as the default, and with it most of the storage saving |
| **90% availability is enough, and less at night; losing data at the source is not.** Downtime of the API is fine because everything it serves is derived, but a SIRI snapshot nobody stored cannot be asked for again (2026-11-20) | Failover and standby nodes for the API. Not a second requester, nor alarms that reboot a hung node — see [docs/REQUESTER.md](REQUESTER.md) |
| **A second SIRI requester of our own, every 15 seconds, as simple as a `curl`** (2026-11-20, after Hasadna's requester lost 18 hours on 18–19 November) | Asking once a minute as Hasadna does, and running Hasadna's own Python daemon pinned to 2021 dependencies — [#63](https://github.com/NoamGaash/stride-lite/pull/63) |
| **Keep the Ministry's GTFS in both its current and its new 10-day format** (2026-11-20) | Archiving only the format the ingest reads today — [#66](https://github.com/NoamGaash/stride-lite/pull/66) |
| **Shrink the instance before touching storage**, and decide each step on measured peaks (2026-11-20) | HDD or S3 tiers as the next saving while the instance is still oversized — [#67](https://github.com/NoamGaash/stride-lite/issues/67) |
| **The experimental API is the frontend's default**, to put real load on it, measured in Google Analytics (2026-11-17) | Keeping it opt-in until it is "ready" |
| **Lock files are committed**, the dev container's included (2026-11-21) | Floating feature and dependency tags |
| **Only the newest commit waits for deploy approval** (2026-11-21) | A run waiting for review holding the queue, so the next approval deploys an older commit |
| **A week's trial of a t4g.small's memory on the t4g.medium, before shrinking again**: ClickHouse capped at 1.5 GiB, a 2 GiB swap file for heavy nights (2026-11-23) | Shrinking first and finding out from an OOM kill; the two sizes have the same CPU, so memory is the only question |
| **Naim BaSofash's GTFS-RT is asked for every 10 s all week**, not only on weekends (2026-11-30) | A Friday–Saturday schedule, where a wrong hour loses data that cannot be asked for again |
| **Every version of the 10-day GTFS is archived**, not only the first of each day (2026-11-22) | A same-day update by the Ministry lost |
| **Run under Hasadna's ArgoCD like the old project** (2026-11-24): ClickHouse alone on a Kamatera server on the internal network, and the API, migrations and ingest as images in `apps/openbus`. Asked by Hasadna's infrastructure maintainer, who would not run a server that pulls code from GitHub itself. Meanwhile the AWS node keeps deploying from main as today, until switched off by hand | A server outside ArgoCD that nobody but its author can operate |
| **Everything particular to one environment under `deploy/<environment>/`** (2026-11-24): `aws`, `hasadna`, `local`, the code reading only environment variables, so a fork in Hasadna's organisation that sets its own runs end to end | AWS and Hasadna specifics woven through `scripts/` |
| **Hasadna's SIRI requester stays the only one** (2026-11-24); features we want go to it as pull requests | A second requester behind the same allowlisted proxy, which together with Hasadna's would ask more often than the ICD allows |
| **Tel Aviv's weekend lines, "Naim BaSofash", are archived too**: the city's GTFS and its GTFS-RT every 10 s (2026-11-23, [#74](https://github.com/NoamGaash/stride-lite/issues/74)) | A weekend nobody copies is gone; whether the Ministry's feeds carry these lines is unverified |
| **Deletion is not irreversible** where the output is reproducible with compute | Treating 208 GB of intermediate files as precious |
| What the project pays today is **private**; estimates from public rates are fine | Any comparison quoting the real invoice |
| **Where production has a bug, fixing it justifies departing from byte-for-byte** | Inheriting a defect to make a comparison pass — see finding 13 in [docs/FINDINGS.md](FINDINGS.md) |
| **Install whatever is needed to run things.** The session is in a container | Verifying by reading source what could have been executed |
| **A test for a fix must be shown failing without the fix** | A test committed on the strength of passing once |
| **Open by default, in the Workshop's spirit.** Publish anything that does not expose a third party; the owner's own email, the S3 GET bill and his own AWS bill are his to spend (the bill on the status page: [#64](https://github.com/NoamGaash/stride-lite/issues/64)) | Redacting the budget address, and the argument that a public bucket is unsafe because of its cost |
| **Cheapest wins, some performance loss is acceptable** | eu-west-1 for same-region reads, and m7g over a burstable instance |
| **Data quality in the ministry's feed is a public finding, not an embarrassment to hide** | Quietly working around the 2038 timestamps instead of writing them up — see finding 14 |
| A **public repository**, no secrets, Hebrew and English documentation | — |
| **One image for the API, the schema and the jobs, in every environment**, on Node 26 (2026-11-24) | Shell scripts on the node installing a runtime |
| **A deploy reaches AWS only through the deploy workflow, after approval**; nothing on the node polls for commits (2026-11-25) | A timer that deploys a merge before anyone approved it |
| **No dead code and nothing that runs without a purpose. The documentation describes the current state; decisions live here, not in the README** (2026-11-25) | History notes in the docs, and a job that runs only to skip |
| **AI agents must identify themselves** when acting in the project (the repo's own rule) | — |
| **How Hasadna's infrastructure works, and what moving to it takes, is written in `deploy/hasadna/README.md`** (2026-12-21) | Each session working it out again from their repositories |
| **The first load's record lives in ClickHouse, not in a file** (2026-12-21) | A volume in Hasadna's cluster that exists only to hold a few lines about a database on another server |
| **Every problem the review agent found in the first load at Hasadna is fixed, in one PR, and an Opus agent reviews it** (2026-12-22) | A first load there that loses days, or never finishes, with nobody watching it |
| **Everything the Opus review found is fixed: the code, what the documents admit not knowing about Hasadna's infrastructure, and the tooling a standard project has** (2026-12-24) | A move whose unknowns are found out on the day |
| **The ingest reads Hasadna's archive through its CloudFront, `open-bus-data.hasadna.org.il`, now that the bucket refuses direct reads; a proposal to Hasadna's repositories opens only with approval** (2026-12-27) | A node that has stopped taking in data |
| **Nothing is run on the server by hand: what a deploy needs, the code does, through GitHub** (2026-12-27) | A gap filled by a command somebody has to remember |
| **A deploy stops the refreshes while it applies** (2026-12-27) | A deploy that fails because the enrichment holds all the memory |
| **The enrichment catches up after a gap by itself, however long the gap** (2026-12-27) | Locations that stop reaching the API while the landing table fills |
| **The enrichment fits in the memory it has, without raising the cap, by running its steps one after another on small batches** (2026-12-28) | A machine bought bigger to hold a list that grows with the history |
| **GTFS loads well even on a day the Ministry's feed is broken**, read by streaming rather than through local files (2026-12-02) | A day that stops every later day behind it, and temporary files that outlive a failed run |

## What the agent interpreted, chose, or assumed

None of the following was requested. Each is a judgement call, and each could be wrong.

| Decision | Why | What would overturn it |
| --- | --- | --- |
| **ClickHouse**, single node | The workload is append-only analytics over one wide fact table | A write pattern needing real transactions |
| **"Same results" read as byte-identical JSON**, not matching status codes | A weaker reading makes criterion 1 untestable | — |
| **TypeScript** for the API | The generated client and the frontend are already TypeScript | — |
| **Refreshable materialized views as the scheduler** | `system.view_refreshes` already reports what Airflow is deployed to report | Work that genuinely needs a DAG, not a cadence |
| **No dbt, scheduler, queue, cache or ORM** | Criterion 2 — each would have to earn its place | A measurement showing one is needed |
| **Terraform**, as a module beside `hasadna-iac`'s existing ones | Continuation rather than a parallel toolchain | — |
| **The stale dump's window is the test boundary** | Every differential case must sit inside it or fail for a reason that is not a bug | Fresh data — which continuous ingest now provides, so the newer cases compare against today |
| **Sequential surrogate ids**, taken from the dump and continued with `max(id) + row_number()` | It is what the dump holds, so historical responses compare byte for byte | Measured 2026-11-05: identity derived as a hash of the natural key answers the same query ~100x faster and would delete the 52% of the database that exists only to hold these keys. The id constraint permits a wider type, so nothing blocks it but the work — see [db-benchmark](https://github.com/NoamGaash/open-bus-map-search/tree/main/db-benchmark) |
| **Precomputation only where a query cannot do the work** | `gtfs_rides_agg_by_hour` as a plain view exceeds a 4 GiB ceiling, and stored it costs 181 MiB — 0.07% of the database. The identity tables cost 52% and make queries slower | — |
| **`t4g.medium` + 350 GB gp3 in us-east-1** | Ten hours of `/ops/metrics` history on the `t4g.large` showed 1.5 GB in use at p95 and 17% CPU demand on average; on the `t4g.medium` ClickHouse peaked at 2.65 GB in its first nine hours, with no `MEMORY_LIMIT_EXCEEDED` and 1.6 s of memory stall since boot. A query that would need more than the API's 1.5 GiB cap answers "too broad" on any size. The same peak rules out a `t4g.small` (2 GB) | A week of maxima ([#65](https://github.com/NoamGaash/stride-lite/pull/65)) showing the daily GTFS load or a refresh failing |
| **The second requester is a `curl` on a 15-second systemd timer**, not a daemon | A oneshot run killed at 14 s cannot hang, so no watchdog is needed; the key reaches `curl` on stdin, never on a command line; an answer is kept only if its `ResponseTimestamp` is under two minutes old; TLS is verified, where Hasadna's requester turns it off | The Ministry's certificate turning out invalid, which its first real run will show |
| **One public bucket for the Ministry's feeds, `openbus-mot-archive`**, with SIRI at `siri/YYYY/MM/DD/HH/MM/SS.br` and GTFS at `gtfs/YYYY/MM/DD/` (the 10-day format one level deeper, at `HHMMSS/`), and Tel Aviv's weekend lines under `naim/` | Hasadna's per-minute layout has no room for seconds; GTFS is dated by the Ministry's own `Last-Modified`, so a version is fetched once. The current format keeps Hasadna's one-a-day layout so their readers can read ours; nothing reads the 10-day format yet, so it keeps every version | Joining Hasadna's archive instead, if the AWS Open Data application leads there ([#68](https://github.com/NoamGaash/stride-lite/issues/68)) |
| **Alarms that reboot or recover the node, rather than a standby that takes over its address** | Moving the Elastic IP to a standby needs a Lambda, two instances and states that cannot be tested on demand; a reboot keeps the same instance, address and volume, and the requester inside is guarded by `OOMScoreAdjust=-1000` and `CPUWeight=1000` | A host failure that recover does not fix |
| **A fresh instance loads the whole history by itself**, as a `oneshot` unit rather than a command somebody remembers to run | A deploy that leaves an empty database is a deploy that does not work, and "run this afterwards" is a step that gets skipped. Six resumable stages, recorded in the `first_load` table: [docs/DEPLOYMENT.md](DEPLOYMENT.md) §"What the first deploy leaves you with" | — |
| **A restorable copy of the database in our own S3, at $5.86 a month**, preferred over rebuilding from public data | Reading `s3://openbus-stride-public` is billed to Hasadna, so "download once, ever" has to be a property of the design and not a habit. First instance rebuilds and publishes; every later one restores, in 35 minutes and for nothing inside `us-east-1`. A restore from outside AWS, such as Hasadna's, pays egress: about $24 for 270 GB at the public rate | A cheaper storage class, or a project that would rather spend days of compute than $70 a year |
| **us-east-1 stays, re-priced against the bulk load** | eu-west-1 would spend $120.72 a year of ours to save $3.75 of Hasadna's once and $1.32 a year after. Measured both ways from AWS's own price list on 2026-11-07 | A measurement of latency from Israel, which has never been taken |
| **`deploy/hasadna/` holds a README, not copies** | The chart and the server definition live in hasadna-k8s and hasadna-iac, where Hasadna reviews them; a copy here would drift | — |
| **`api_domain` optional and off by default**, with the CloudFront name as the frontend's address | A name in `hasadna.org.il` needs a record in a Cloudflare zone this repository does not own, so it cannot be a precondition for deploying; the frontend's CSP allows `*.cloudfront.net` | — |
| **A deploy names its commit**: the one whose image CI has just published | main may already be at a commit whose image does not exist yet, and nothing retries a failed deploy | — |
| **The SIRI requester's timer is enabled only once the key is in `node.env`** | Without the Ministry's key every run would be skipped, four times a minute | — |
| **In Hasadna's cluster, the schema and the ingest jobs share one `Recreate` pod**: `scripts/apply-all.sh` as its init container, `scripts/schedule.sh` as its container | Separate CronJobs cannot share a `flock`, and two writers mint the same ids; one pod keeps the AWS node's locking as it is | A lock inside ClickHouse that CronJobs could share |
| **A backup leaves out `first_load` and `node_metrics`, and a restore replaces `schema_migrations` with the backup's and then migrates** | The first two describe the database they are in. `RESTORE` refuses a table with rows, and all three have rows a minute after the schema is applied; migrations recorded over empty tables have not run over the restored data | — |
| **A GTFS day with rows and no record of a finished load is deleted and derived again** | Every step mints ids from its table's max, so deriving over a partial day puts each ride stop in twice: 4 rows became 8 in `tests/gtfs-rederive.sh` without this. `ALTER ... DELETE`, because `gtfs_ride_stop` has a projection and a lightweight `DELETE` is refused there | A partial day common enough that rewriting `gtfs_ride_stop`'s parts costs more than it saves |
| **The jobs pod's catch-up and GTFS wait for the first load's `backfill` stage, not for the whole load** | After the backfill nothing else of the load mints ids, and a publish that keeps failing (a wrong key in Vault) would otherwise stop the ingest for good | — |
| **A failed publish does not stop the projections**, and the load still exits non-zero | The node serves without the copy and badly without the projections. The publish is retried with every later attempt | — |
| **`BACKUP_ALREADY_EXISTS` counts as published only when `system.backups` says this server made that copy** | Otherwise another node's copy, or one in the bucket the restore read, passes for this database's. A server restarted since the backup no longer lists it and fails loudly, which is the safe direction | — |
| **The image installs runtime dependencies only, with `tsx` among them** | The compiler, the types and the test runner have no business in production. Compiling to JavaScript would need every import rewritten with an extension | A start-up time where `tsx` shows |
| **CI lints with `shellcheck -S warning` and `actionlint`, and Dependabot proposes updates weekly except for ClickHouse** | Nearly all the logic is bash. ClickHouse's client is copied from the server image, and the two must stay at the server's release, so it moves by hand | — |
| **A GTFS day counts as loaded once `backfill_progress` records it, and migration 005 records every day that already has routes** | A load cut off between the routes and the rides otherwise reads as complete and is never fetched again. The migration cannot tell such a day from a whole one, so it keeps today's reading of them | A day found loaded in part on a node that ran before this |
| **Projections are built last, after the publish** | Filling one rewrites every part of its table, and the published copy is smaller without them. The cost: the endpoints they serve are slow until the stage ends | A build long enough that serving without them matters more than the copy's size |
| **An hour of SIRI is read as its sixty minute names, and the day listing reads every file it names** | CloudFront cannot list a prefix, and with a missing file a 404, `url()` skips it. A query that asks only for `_path` is answered from the glob and names files that do not exist, so the listing filters on the content: about 50 MB a day | Hasadna serving a listing |
| **The dump downloads in 1 GiB ranges** | CloudFront refuses a response much over 50 GB, and the dump is 154.6 GB | — |
| **The hourly catch-up also reads again every hour of the last 14 days that holds no snapshot** | The newest snapshot moves past a gap as soon as the live views work again, so a node that stayed up through a failed ingest is never caught up from it. An hour the requester never wrote costs its sixty 404s on every run | A requester outage long enough that the 404s matter |
| **A deploy removes the API images of earlier deploys before pulling its own** | Each is about 400 MB compressed (measured on the arm64 image of 997c446, 2026-12-27), and the root volume is 20 GB. The running one stays until the restart, so a failed pull leaves the API as it was | — |
| **A backfilled day is read an hour at a time** | At max_threads=2, a day of 2026-12-24 peaked at 646 MiB and an hour at 139 MiB (ClickHouse 26.10.3, 2026-12-27); the AWS node's ClickHouse has 1.5 GiB, shared with the enrichment. The cost is 24 queries a day instead of one | — |
| **A refresh of the enrichment takes the oldest sixty pending snapshots, about an hour; `ingest/enrich-once.sh` repeats the steps until none is left** | After a four-day catch-up on 2026-12-27, `enrich_vehicle_location` read all of it in one insert and ran out of the node's 1.5 GiB on every attempt from 09:25 to past 13:30. Counted over readings with coordinates, so a snapshot that never becomes typed rows does not hold a place. Ids stay `max(id)+row_number()` within each batch. The cost is about one batch per chain cycle, so four days take hours | A batch of sixty that itself does not fit |
| **The six enrichment steps form one line of DEPENDS ON, and the list of typed snapshots each reads starts at the oldest snapshot in the landing table** | Measured on 2026-12-28 on a local copy shaped like production (2.1M snapshots, four days pending, ClickHouse 26.10, two threads): a step built the 2.1M names as a set at 0.50 to 1.26 GB, and route, stop and snapshot ran side by side. Bounded, a step peaks at 14 to 107 MB. The bound comes from the landing table's parts metadata, 0.04 s. The cost: one cycle of the chain is the six steps end to end, 0.4 to 1.5 s each on that copy | A landing table that keeps years of months |
| **`apply-all.sh` stops each refreshable view by name, again after every file, and starts only the ones it stopped** | `SYSTEM STOP VIEW` cancels a refresh in flight, and `CREATE OR REPLACE` starts a view again (both measured on ClickHouse 26.10.2 and 27.1, 2026-12-27). `SYSTEM START VIEWS` would also start a view stopped on purpose. A cancelled refresh runs again from the start after the deploy. With the memory full every query fails until ClickHouse stops the largest, so these are retried for a minute | A file that runs a heavy refresh between creating a view and its own end |
| **A retried first load stops an earlier `RESTORE` and starts over**, rather than waiting for it to finish | One history stage has one writer, and nothing says whether the earlier one was healthy. The cost is reading the backup again from the start | A restore cut off often enough that starting over never finishes |
| **A deploy removes the node's units that the repository no longer has** | A unit deleted from `deploy/aws/node` would otherwise keep running on the node | — |
| **A GTFS row broken across lines is joined back, not skipped** (`ingest/gtfs-stitch.awk`) | Skipping would drop the stop and every ride stop at it; joining keeps its code, coordinates and city, and production has the same coordinates for it. The joined name is the three fragments end to end | A rule for the name that matches production's, which is not known |
| **A date-time filter without a timezone offset answers 422, not production's 500** ([#91](https://github.com/NoamGaash/stride-lite/pull/91), by [@TzivyaFireman](https://github.com/TzivyaFireman)) | It is the client's mistake, and a 500 reads as an outage. An intended departure from byte-for-byte: [finding 16](FINDINGS.md#16-a-date-time-without-a-timezone-is-a-server-error) | — |

## What the agent actually did

Measured, in a session, and reproducible by [docs/LOCAL-DB.md](LOCAL-DB.md):

- Loaded the full 13,728,053,041-row public dump and measured storage per table and per engine.
- Wrote the API: **all 27 endpoints, verified byte-identical** across 48 differential tests.
- Built the continuous SIRI ingest from S3 — three SQL objects, no scheduler.
- Wrote the CI, the Terraform module, and 35 unit tests on SQL generation.
- Capped its own work on the machine: 6 of 24 cores, `nice 19`, and ClickHouse's own
  bandwidth and memory ceilings.

- Built the enrichment, so SIRI flows from S3 to the API with no scheduler.
- Found that neither production nor this implementation compressed anything, and fixed it
  upstream: `/siri_vehicle_locations/list` serves 362,974 bytes where gzip gives 33,503, and
  `/openapi.json` 130,022 where gzip gives 9,186. Opened
  [hasadna/open-bus-stride-api#69](https://github.com/hasadna/open-bus-stride-api/pull/69)
  with three tests, each shown failing without the fix.
- Checked the CloudFront free tier against real traffic: 39,123 page views in 30 days leave
  256 requests and 27 MB of free allowance per view, so egress is projected to cost nothing at
  this scale. The binding limit is requests, not bytes.
- Closed port 22. The instance profile already carries SSM and no key pair is attached, so the
  SSH rule admitted nobody.
- Read the upstream ETL rather than guessing at it, which is what settled the ride-identity
  and coordinate-dropping rules, and what turned up the findings in
  [docs/FINDINGS.md](FINDINGS.md).
- Wrote the first load, so a deployed node holds the whole history rather than whatever
  arrived after it booted: `scripts/first-load.sh`, five resumable stages, started as a
  systemd unit by `deploy/aws/bootstrap.sh`.
- Measured the whole public SIRI archive without downloading any of it — 288,970,717,345
  bytes in 2,794,246 objects, by unsigned `LIST` — and priced all three ways to fill a node
  from AWS's own price list, in both regions, for both payers.
- Found two things in the load path that would have failed on the first real run, by
  reproducing both: `load-from-dump.sh` deadlocked forever on any table the dump has no
  `COPY` block for, which is every table this project added; and `MATERIALIZE PROJECTION`
  rewrites every part even when the projection is already complete, so every deploy rebuilt
  74 GiB of projections.

- Found where the 18-hour gap of 18–19 November 2026 came from, and where it did not: the
  Ministry's files are missing from Hasadna's archive itself (1,214 and 547 of ~1,430), and
  production is empty for the same hours, so neither ingest lost them. The Ministry's own ICD
  (SM 2.8, §7.15 and §7.18) builds a new answer every 15 seconds and allows a request that
  often, which is why the second requester asks four times a minute. The cause itself, as
  the user learned on 2026-11-23: a fault on the Ministry's server, not in Hasadna's requester.
- Resized the node from `t4g.large` to `t4g.medium` on measured memory, and added a week of
  per-minute load and memory history to `/ops/metrics`, as average, p95 and maximum.
- Traced 141,147 `NOT_IMPLEMENTED` errors in `system.errors` to ClickHouse's speculative set
  build for a nested `IN`, which it catches and falls back from at the same speed; reproduced
  on 26.10 with and without nesting. Harmless, and no performance to gain.
- Measured the inputs of an AWS Open Data application on 2026-11-21: Hasadna's SIRI archive
  is 289 GB in 2.79 million files from April 2021, its GTFS archive 272 GB in 6,820 files from
  January 2022.
- Found GTFS stuck at 2026-11-27 on the AWS node on 2026-11-30: `stops.txt` in the Ministry's
  feed for 2026-11-28 and 2026-11-29 has 6 lines that break a row (2 stops), 2026-11-30 has none,
  and each failed run left its download in `/tmp`. Loaded 2026-11-28 with the streaming loader
  on a workstation on 2026-12-02 in 41 s: 3,068 routes, as production has for that day; stop
  6158 at 31.79913, 35.231968, as production has it.
- Found that restoring a backup into a database the schema was already applied to fails with
  `CANNOT_RESTORE_TABLE` on `node_metrics`: on ClickHouse 26.11.1 on 2026-12-21, with one
  vehicle location, against a local S3. `tests/first-load.sh` covers it; the published 270 GB
  backup has not been restored with this version.
- Measured that a `RESTORE` goes on after its client is killed: on ClickHouse 26.11.1 on
  2026-12-21, a 30 MB backup in a local S3 read at 1.5 MB/s was still `RESTORING` at the last look,
  about 8 s after the kill.
- Found, with a review agent, six ways a first load at Hasadna would have gone wrong, and fixed
  each: a client that gives up on a restore after 300 s, a backfill retried from today, a deploy
  installing the ingest chain over a restore in progress, the hourly and daily jobs running during
  the load, a GTFS day counted as loaded when its load was cut off, and no projections after a
  restore. Reproduced the first on ClickHouse 26.11.1 on 2026-12-22, against a local S3: a client
  with `receive_timeout` 3 s exited 159 while the server restored all 15,000 rows of a 15 MB
  table, and a second `BACKUP` to the same path answered `BACKUP_ALREADY_EXISTS`. Each fix was
  reverted alone and its test run: all six failed. The 270 GB backup has not been restored with
  this version.
- Had an Opus agent review #95, hasadna-iac#5 and hasadna-k8s#56, and fixed what it found. In
  #95: a GTFS day derived again held every ride stop twice; a failed publish stopped the ingest
  and the projections for good; a deploy during the backfill added projections; and any
  `BACKUP_ALREADY_EXISTS` counted as published. In the chart: the jobs pod ignored SIGTERM, and
  the ClickHouse password was on a command line. Each fix was reverted alone and its test run, on
  ClickHouse 26.11.1 on 2026-12-24 against a local S3, and each failed. Read the published
  backup's manifest on 2026-12-24: its database is `stride` and it was taken on 2026-11-10.
- Found production's ingest stopped since 2026-12-23 09:57: Hasadna closed `openbus-stride-public`
  to direct reads and serves it through CloudFront, where a missing file answered 403 and failed
  the whole hour. Proposed [hasadna-iac#7](https://github.com/hasadna/hasadna-iac/pull/7), merged
  on 2026-12-27, after which a missing key answers 404. Moved the ingest, the backfill, the day
  listing, the GTFS archive and the dump to the new address. Checked on 2026-12-27 with
  ClickHouse 26.10.3 against the live address: 2026-12-25 10:00 to 10:59 loaded 59 files of 60,
  the running hour loaded as it arrived, the listing of 2026-12-25 named 1,430 files of 1,440,
  and the 2026-12-26 GTFS zip read as before. `tests/siri-archive.sh` serves an hour with
  missing minutes from a directory; with the listing's content filter removed it fails. With
  `http_skip_not_found_url_for_globs` removed it passes, because 26.10 has it on by default.
- Made the catch-up fill the 2026-12-23 to 2026-12-27 gap by itself, instead of a command run on
  the node. `tests/catchup.sh` gives it 16 days with 11 empty hours and the running hour loaded:
  on ClickHouse 26.10.3 on 2026-12-27 it asked for exactly those 11, and none once they were
  filled. Without the change it asked for none.
- The deploy of 997c446 on 2026-12-27 failed with `no space left on device` while pulling the
  API's image: every deploy had pulled one and none was ever removed. `pull-image.sh` now
  removes the earlier ones first and prints the root volume's use to the deploy log. Its test
  holds two old images, the running one and the new one: without the change it removed none.
- On 2026-12-27 the catch-up loaded 2026-12-23 (1,425 snapshots) and then ran out of memory on
  2026-12-24, reading the day in one query; the deploy of c3f43c6 then failed on the same limit
  in `apply-all.sh`. The backfill now reads a day an hour at a time. `tests/siri-archive.sh`
  backfills a day through `ingest/backfill.sh`: without the change it read it in 1 query.
- The deploy of 503f2f3 on 2026-12-27 failed with `MEMORY_LIMIT_EXCEEDED` in `apply-all.sh`:
  the catch-up had just loaded four days, and four enrichment inserts were digesting them.
  `apply-all.sh` now stops the refreshes while it applies. `tests/apply-all-pause.sh` starts it
  with a refresh running and its first query failing as on a full memory: without the change the
  refresh ran during all 10 file applies, and without the retry during 5 of them. Its
  other two checks, that the refresh runs again and a view stopped on purpose stays stopped,
  pass either way.
- From 09:25 on 2026-12-27 no location reached the API: `siri_vehicle_location` stayed at
  7,833,355,410 rows while `enrich_vehicle_location` failed on memory each minute over the four
  days the catch-up had loaded. `siri_feed` now offers sixty pending snapshots at a time.
  `tests/enrich-batch.sh` lands 150: without the change `siri_feed` offered all 150. Its other
  checks, that `enrich-once.sh` types all 150 with ids one apart, were run only with the change.
- Sixty at a time still failed: after the deploy of 2026-12-27 14:30, `enrich_stop`,
  `enrich_snapshot` and `enrich_ride_stop` ran out of memory, because the cost was the history and
  not the batch. The steps now run in one line, and the typed-snapshot list starts at the landing
  table. `tests/enrich-memory.sh` puts 500,000 typed snapshots behind a pending hour and runs a pass
  under 150 MB: without the change both of its checks fail, the chain on its shape and the pass on
  `MEMORY_LIMIT_EXCEEDED` in the snapshot step.

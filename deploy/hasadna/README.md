# Hasadna's infrastructure

Nothing here is deployed from this directory. Hasadna runs its projects from two repositories
of its own, where its maintainers review every change:

| What | Where |
|---|---|
| The ClickHouse server (Kamatera, internal network only), its config and its backup bucket | [hasadna-iac](https://github.com/hasadna/hasadna-iac), `modules/openbus/stride_lite.tf` ([#5](https://github.com/hasadna/hasadna-iac/pull/5)) |
| The API, the migrations and the ingest jobs, as images that ArgoCD syncs | [hasadna-k8s](https://github.com/hasadna/hasadna-k8s), `apps/openbus` |

The image is built from this repository by CI. Copies of those files are deliberately not kept
here, because they would drift from what Hasadna actually runs.

## How Hasadna's infrastructure works

| | How | Where to look |
|---|---|---|
| **Servers, DNS, buckets, Vault secrets** | Terraform in hasadna-iac. Atlantis plans and applies it from the pull request | [`atlantis.yaml`](https://github.com/hasadna/hasadna-iac/blob/main/atlantis.yaml) |
| **What runs in the cluster** | Helm charts in hasadna-k8s, one directory under `apps/` for each. ArgoCD applies what is on `master`; no server pulls code from GitHub | [`docs/argocd.md`](https://github.com/hasadna/hasadna-k8s/blob/master/docs/argocd.md) |
| **A new version of an app** | the app's own CI pushes an image, then commits its tag to `values-hasadna-auto-updated.yaml` in hasadna-k8s with a deploy key | [open-bus-stride-api's CI](https://github.com/hasadna/open-bus-stride-api/blob/main/.github/workflows/ci.yml) |
| **A value from Terraform in a chart** | `~iac:key~`, from the module's `kubernetes_tf_outputs`. **A key that does not exist becomes an empty string**, so the Terraform goes first | [`plugin.py`](https://github.com/hasadna/hasadna-k8s/blob/master/apps/hasadna-argocd/plugin/hasadna_argocd_plugin/plugin.py) |
| **A secret in a chart** | `~vault:path:key~`, already base64-encoded, so only inside a `Secret`'s `data` | the same file |
| **A database** | alone on its own Kamatera server; the cluster reaches it over the internal network | [`stride_db_server.tf`](https://github.com/hasadna/hasadna-iac/blob/main/modules/openbus/stride_db_server.tf) |
| **SSH to a server** | through the access point. A new server's first login uses the password Kamatera generated, which installs the keys | [`rke2.tf`](https://github.com/hasadna/hasadna-iac/blob/main/modules/hasadna/rke2.tf), `rke2_init_ssh` |
| **Monitoring** | Prometheus in the cluster scrapes servers by `ScrapeConfig`; StatusCake checks public addresses from outside | `apps/monitoring` in hasadna-k8s, [`statuscake.tf`](https://github.com/hasadna/hasadna-iac/blob/main/modules/openbus/statuscake.tf) |
| **A volume for a pod** | declared in Terraform, not in the chart | [`storage.tf`](https://github.com/hasadna/hasadna-iac/blob/main/modules/hasadna/storage.tf) |

## What runs where

| | Runs | Why so |
|---|---|---|
| `stride-lite-api` Deployment | the image's default command, the API | stateless, so it can be replaced at any time |
| `stride-lite-jobs` Deployment, `Recreate` | init container `scripts/apply-all.sh`, then `scripts/schedule.sh` | one writer at a time: the chain mints ids as `max(id) + row_number()`, and two writers at once hand one id to two rows. The migrations finish before the jobs start, the jobs share one pod's `flock` locks, and a new version's pod starts only after the old one stopped |

`scripts/schedule.sh` runs the first load once (resumable: the database's
`first_load` table records each stage), a catch-up hourly and GTFS daily. The pod keeps nothing on
disk.

## What the image reads

| Variable | For |
|---|---|
| `CH_URL`, `CH_USER`, `CH_PASSWORD`, `CH_DB` | the API (`api/src/ch.ts`) |
| `CH_CLIENT` | the scripts, e.g. `clickhouse client --host …` |
| `CLICKHOUSE_USER`, `CLICKHOUSE_PASSWORD` | `clickhouse client` itself, so that the password is on no command line |
| `BACKUP_URL` | `scripts/first-load.sh` restores from it into an empty database |
| `BACKUP_PUBLISH` | where `scripts/first-load.sh` publishes its copy once the load is done |
| `BACKUP_DB` | the database's name inside the backup, when it is not `CH_DB`. The published copy's is `stride` |
| `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | `scripts/backup.sh`, for both buckets |
| `MAX_DAYS`, `GTFS_ARCHIVE` | `ingest/gtfs.sh`: how many missing days one run loads (40), and where the feeds are |
| `ARCHIVE_BUCKET` | `scripts/gtfs-archive.sh`, `scripts/naim-rt-request.sh` |
| `API_URL` | `scripts/check-production.sh` |
| `LOCK_DIR` | where `scripts/schedule.sh` keeps its locks |

## Moving there

The server and the chart are in review and nothing runs there yet. In this order, because each
step reads what the one before it wrote:

1. **[hasadna-iac#5](https://github.com/hasadna/hasadna-iac/pull/5) is applied**: the server with
   ClickHouse, the passwords in Vault, the DNS record, the backup bucket.
2. **`strideLiteImage` in [hasadna-k8s#56](https://github.com/hasadna/hasadna-k8s/pull/56) names an
   image built from this repository's `main` that includes
   [#95](https://github.com/NoamGaash/stride-lite/pull/95)**, and #56 is merged. `strideLite.enabled` is `false`,
   so this starts nothing.
3. **`strideLite.enabled: true`**. The jobs pod applies the schema, restores the public backup
   (about 270 GB), fills the gap since the backup and publishes a copy to Hasadna's bucket. If it is
   replaced on the way it carries on from the last finished stage.
4. **`API_URL=https://open-bus-api.hasadna.org.il scripts/check-production.sh` passes.**
5. **The clients move to the new address, and the AWS node is switched off by hand.** Until then it
   keeps deploying from `main`.

## What is known and what is not

Known from Hasadna's repositories, read on 2026-12-22, and cited in the table above: how changes
reach the servers and the cluster, how values and secrets reach a chart, and the conventions for a
database server, SSH, monitoring and volumes.

Not measured, and an estimate at best until it has run there:

- **How long the restore takes.** It has not been run with this version, nor anywhere but on AWS.
  There, the floor is 35 minutes, set by the `gp3` disk at 125 MB/s
  ([DEPLOYMENT.md](../../docs/DEPLOYMENT.md#day-one)). Kamatera's disk and its bandwidth from
  `us-east-1` are not known.
- **How long the backfill takes.** The published backup was taken on 2026-11-10 (its manifest's
  timestamp, read on 2026-12-24), so the backfill covers every day since then. On the AWS node it
  ran at 337 s a day, so 45 days are about four hours there.
- **What the restore costs.** About 270 GB leave AWS `us-east-1` for the internet. At AWS's public
  rate of $0.09 a GB that is about $24, less whatever is left of the 100 GB a month that AWS does
  not bill. It is billed to the account that owns the published backup.
- **Who else downloads the backups.** Both buckets are public-read, because everything in them is
  public data. Anyone can therefore download them, and the bucket owner pays the egress.
- **Whether the resources in the chart are enough.** The API's and the jobs' requests and limits
  are guesses, written before anything ran in the cluster.
- **How long the disk lasts.** 400 GB is 372.5 GiB. A complete history was about 265 GiB on
  2026-11-07, and it grows about 70 GiB a year
  ([DEPLOYMENT.md](../../docs/DEPLOYMENT.md#why-350-gb)). That is about a year and a half.
  `disk_sizes_gb` is in `ignore_changes`, so after that the disk is grown by hand at Kamatera.

What only Hasadna can answer:

- Is `172.16.1.16` free on the internal network? The network is a `/23`, and its rke2 nodes have
  addresses in `172.16.0.x` that Kamatera assigned (hasadna-iac `docs/canal.md`: controlplane1 is
  `172.16.0.17`). Nothing is known to use `172.16.1.x`, which is not the same as knowing it is free.
- Do pods reach `172.16.1.16` from a `172.16.0.0/23` address? The firewall and the ClickHouse users
  admit that range. `docs/canal.md` keeps masquerade on, which suggests the node's address. If pods leave with a pod-network address, both need that range too.
- Is the data disk `/dev/sdb`? The rke2 nodes' Ceph disks are named that way (`rke2.tf`). If it is
  not, the provisioning stops without formatting anything.
- Is installing ClickHouse with Terraform's `remote-exec` acceptable?
- Does letsencrypt's challenge pass through Cloudflare's proxy, which this address needs for its
  cache?
- Which updates the image tag: a deploy key for this repository, or Argo CD Image Updater?
- Does ingress-nginx see the client's address behind Cloudflare's proxy? No real-ip configuration
  was found in hasadna-k8s. Without it the openbus denylist and the request logs see Cloudflare's
  addresses.

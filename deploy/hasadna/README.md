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
| `CH_CLIENT` | the scripts, e.g. `clickhouse client --host … --user … --password …` |
| `BACKUP_URL` | `scripts/first-load.sh` restores from it into an empty database |
| `ARCHIVE_BUCKET` | `scripts/gtfs-archive.sh`, `scripts/naim-rt-request.sh` |
| `API_URL` | `scripts/check-production.sh` |
| `LOCK_DIR` | where `scripts/schedule.sh` keeps its locks |

## Moving there

The server and the chart are in review and nothing runs there yet. In this order, because each
step reads what the one before it wrote:

1. **[hasadna-iac#5](https://github.com/hasadna/hasadna-iac/pull/5) is applied**: the server with
   ClickHouse, the passwords in Vault, the DNS record, the backup bucket.
2. **`strideLiteImage` in [hasadna-k8s#56](https://github.com/hasadna/hasadna-k8s/pull/56) names an
   image built from this repository's `main`**, and #56 is merged. `strideLite.enabled` is `false`,
   so this starts nothing.
3. **`strideLite.enabled: true`**. The jobs pod applies the schema, restores the public backup
   (about 270 GB), fills the gap since the backup and publishes a copy to Hasadna's bucket. If it is
   replaced on the way it carries on from the last finished stage.
4. **`API_URL=https://open-bus-api.hasadna.org.il scripts/check-production.sh` passes.**
5. **The clients move to the new address, and the AWS node is switched off by hand.** Until then it
   keeps deploying from `main`.

What only Hasadna can answer:

- Is `172.16.0.17` free on the internal network?
- Is installing ClickHouse with Terraform's `remote-exec` acceptable?
- Does letsencrypt's challenge pass through Cloudflare's proxy, which this address needs for its
  cache?
- Which updates the image tag: a deploy key for this repository, or Argo CD Image Updater?

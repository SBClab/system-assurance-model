# Pod-side history extraction

`sam-history` is a Linux process in the Kubernetes pod. It verifies historical commits from the read-only observations mirror and records typed rows in DuckDB on the persistent volume. The isolated `sam-history-snapshot` worker verifies one commit and emits CSV; `sam-history-ingest` loads that CSV and advances the DuckDB checkpoint in the same transaction.

`sam-collect` remains on observing hosts: it creates and publishes the current snapshot. It does not read Git history, write Parquet, or access DuckDB. DuckDB and Parquet handling stay in the pod-side history/export path.

Build and push each architecture, then publish the multi-architecture manifest:

```sh
TAG=<engine-revision> ./deploy/kubernetes/sam-export/build-image.sh amd64
TAG=<engine-revision> ./deploy/kubernetes/sam-export/build-image.sh arm64
TAG=<engine-revision> ./deploy/kubernetes/sam-export/build-image.sh manifest
```

The script follows `tla/ci-image.sh`: architecture-specific tags are pushed first, then combined under `$IMAGE:$TAG`. Override `IMAGE` to publish to another registry path.

The image pins DuckDB CLI 1.5.6, verifies its architecture-specific archive checksum, installs the matching JSON extension during the image build, and includes the database schema, derived SQL views, and Parquet export template under `/usr/local/share/sam/`. The query views distinguish counters from gauges using the metric registry table seeded by `history-schema.sql`; keep its rows in sync with `src/telemetry.pl`.

The `history_counter_rates` view emits NULL rates with a `gap_reason` for first samples, unknown observations, non-increasing timestamps, and counter resets. `history_attribute_changes` emits only changed values. `history_series_monthly` labels typed observations by UTC month. To compact data older than a cutoff, substitute the cutoff timestamp and output directory in `history-parquet.sql.in` and execute it with the pinned DuckDB CLI. Run `sam-export ... --parquet-dir /data/parquet` to read the partitioned archive with current DuckDB rows; the commit ledger filters stale archive rows after a host history rebuild. SQL fixture checks run with `make history-query-test DUCKDB=/path/to/duckdb`.

Configure `DUCKDB_HOME` as `/opt/duckdb-home` and mount the DuckDB database and Parquet history on the history PVC.

## Deployment

| File | What |
|---|---|
| `sam-export-run.sh` | CronJob entry point: fetch (`../sam-fetch.sh`), `sam-history` until the checkpoints reach the heads, `sam-export` to `/data/www/export` |
| `base/` | CronJob (suspended), PVC (`longhorn-2replica`), the UI as an nginx Deployment with a ClusterIP Service, NetworkPolicies |
| `example/` | the sbclab overlay: namespace `sam-sbclab`, repository URLs, image tag, git server address |

The image holds the binaries, DuckDB and the built UI. The web pod copies the UI out of it and serves the export from the same volume, so the jobs run on the web pod's node (`ReadWriteOnce`). There is no ingress: use `kubectl port-forward`.

```sh
export KUBECONFIG=~/.kube/config.k3s-local
# 1. image (from a clean checkout; set the same tag in example/kustomization.yaml)
for a in amd64 arm64 manifest; do TAG=7 ./deploy/kubernetes/sam-export/build-image.sh $a; done
# 2. namespace, volume, web pod, suspended CronJob
kubectl apply -k deploy/kubernetes/sam-export/example
# 3. the token, kept SOPS-encrypted (see below)
sops --decrypt <secrets>/sam-export.sops.yaml | kubectl apply --server-side -f -
# 4. backfill: the first run; interrupted runs resume at the checkpoints
kubectl -n sam-sbclab create job sam-backfill --from=cronjob/sam-export
kubectl -n sam-sbclab logs -f job/sam-backfill
# 5. look at it: http://localhost:8080
kubectl -n sam-sbclab port-forward deploy/sam-ui 8080:8080
# 6. only after checking how long a run takes and how large /data is: schedule it
kubectl -n sam-sbclab patch cronjob sam-export -p '{"spec":{"suspend":false}}'
```

### The Secret

Once, to make the encrypted file from `example/secret.template.yaml` in a private place (not this repository). The placeholder is encrypted first, so the token is never written in clear:

```sh
cp deploy/kubernetes/sam-export/example/secret.template.yaml <secrets>/sam-export.sops.yaml
sops --encrypt --in-place --encrypted-regex '^(data|stringData)$' --age <age public key> <secrets>/sam-export.sops.yaml
sops <secrets>/sam-export.sops.yaml          # replace REPLACE_WITH_TOKEN, save
```

`sops` needs the matching private key (`SOPS_AGE_KEY_FILE`). `--server-side` keeps the token out of the `last-applied-configuration` annotation.

`kubectl apply -k` sets `suspend: true` again; remove the field in the overlay once the schedule stays on.

Limits:

- `sam-history` imports a host while the only finding on its head is `stale`. Any other finding skips the host, e.g. `unknown_host`: its key is missing in `allowed_signers`.
- Every run writes every series file anew. Measure after the backfill.
- The history database is worked on a copy on node disk and saved to the volume after every batch (500 commits per host); a killed pod loses at most that batch. Every run that imports something rewrites the whole file on the volume: measure that too before scheduling.
- `Atom table full`, `global stack overflow`: the image sets `MAX_ATOM=1048576` and `GLOBALSZ=262144` (KiB; GNU Prolog defaults 32768), which the programs pass to their workers. Override it in the ConfigMap if more hosts or larger snapshots need it.
- The image is private: the namespace needs the pull secret `pullsecret` (user `ci_sbc`), made from `example/pullsecret.template.yaml` like the Secret above. Push it with `sops --decrypt <file> | kubectl create -f -`, or `kubectl replace -f -` if one exists.

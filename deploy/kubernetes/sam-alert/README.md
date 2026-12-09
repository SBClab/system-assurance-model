# sam-alert on Kubernetes

The alerter of issue #33 ([docs/alerting.md](../../../docs/alerting.md)) as a CronJob every 5 minutes. **Not run on a cluster yet**: the manifests render with `kustomize build` and follow the specification; the image has not been built (no Docker daemon was available), and every point under "To verify" needs the real installation.

| File | What |
|---|---|
| `../Dockerfile.sam-alert` | the image: `sam-alert` (built with `make alert` in the prolog-utilities image), git, ssh-keygen, curl, CA certificates, the wrapper; tag it with the engine commit |
| `sam-alert-run.sh` | the entry point: fetches the observations and the system repository (`../sam-fetch.sh`, shared with sam-export) with the forced git settings of [remote-observer.md](../../../docs/security/remote-observer.md#reading-the-observations-the-engine-side), then runs `sam-alert`, with `--fetch-failed` when the fetch of the observations failed |
| `base/` | generic kustomize base: CronJob, PVC, NetworkPolicy |
| `example/` | what an installation's overlay looks like (names, image tag, repository URLs, addresses, the Secret). The installation's own overlay and Secret live outside this repository |

```sh
docker build -f deploy/kubernetes/Dockerfile.sam-alert -t code.sbclab.net/sbc/sam-alert:$(git rev-parse HEAD) .
kustomize build deploy/kubernetes/sam-alert/example        # look at what an overlay produces
```

## What runs

`concurrencyPolicy: Forbid` and `backoffLimit: 0`: two runs on the same state files would tell things twice, and the next run is the retry. A failed send is not a failed job (exit code 0, a finding in the log); a failed job means the run itself stopped (unreadable state, no system checkout, no repository). Non-root (uid 10001), read-only root file system, no capabilities, no service account token, seccomp `RuntimeDefault`. `/tmp` is an `emptyDir`; `/data` is the volume:

| Path | Holds | If lost |
|---|---|---|
| `observations.git` | the observations (bare). Objects are never pruned: the last accepted commit must stay | fetched again; the last accepted commit is missing, so that host is judged as a first sight |
| `system` | the checkout of the system repository at `SYSTEM_REV` | fetched again |
| `verify.state` | the last accepted commit of each host | a replayed branch looks like news (only the maximum age bounds it) |
| `alert.state` | what was told, the rate samples | everything firing is told again |

## Configuration

| Variable | Where | Meaning |
|---|---|---|
| `OBSERVATIONS_URL`, `SYSTEM_URL`, `SYSTEM_REV` | ConfigMap | `https://` only; a tag or a commit for `SYSTEM_REV` makes a monitor change a reviewed change |
| `READ_TOKEN` | Secret | a Forgejo token with read access to both repositories; passed to git through the environment only |
| the names of `*_env` in the monitor file (`SAM_SMTP_USER`, `SAM_SMTP_PASSWORD`, `SAM_KEYBASE_WEBHOOK_URL`) | Secret | read by `sam-alert`, handed to curl on its standard input |

The NetworkPolicy allows egress to DNS, the git server, the SMTP server (587) and the webhook host (443). It has no host names: the overlay gives the addresses (the base holds documentation-range placeholders).

## One week in dry run, then live

Run the first week with `args: ["--dry-run"]` next to the real job's schedule (or as a manual `kubectl create job --from=cronjob/sam-alert`), read what it would send in the job log, then remove the argument. A dry run writes no state, so it never changes what the live run will tell.

## To verify

- the image builds, and `sam-alert` runs in `debian:stable-slim` (glibc of the build image)
- a fetch of `SYSTEM_REV` as a commit id works against Forgejo (`git fetch --depth 1 <url> <sha>`); a tag or branch does
- SMTP with STARTTLS and the Keybase webhook bot against the real servers (the tests use a fake curl)
- the egress addresses; whether the SMTP relay runs on the same host as the observations repository (then email shares the failure that matters most)

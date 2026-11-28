# Alerting on observations

`sam-alert` watches the observations the engine has **accepted** (the signed snapshots of [sam-verify](cli.md#sam-verify)) and tells people when a value **crosses** a threshold, by email and Keybase. Issue #33. What it never does: alert on data the engine rejected, send a secret, or treat missing information as healthy.

```text
observations.git ─ git fetch ─┐                      ┌─► email  (curl, SMTP + STARTTLS)
                              ├─► sam-alert ─ rules ─┤
sam-<system> (monitors.json) ─┘        │             └─► Keybase (curl, webhook bot)
                                  alert state (what was told)
```

## The monitor file

`alerts/monitors.json` of the system repository, named by the optional manifest key `alerting.monitors` and validated by `sam validate system` against [schemas/monitors.schema.json](../schemas/monitors.schema.json) and the checks below, so a typo fails CI instead of never firing. Example: [examples/systems/alpha/alerts/monitors.json](../examples/systems/alpha/alerts/monitors.json).

```json
{
  "schema_version": "1",
  "ui_base_url": "https://sam.sbclab.net/sbclab/",
  "defaults": { "for_runs": 2, "renotify_s": 21600, "notify": ["ops-email", "ops-keybase"] },
  "builtin_notify": ["ops-keybase"],
  "channels": {
    "ops-email": { "type": "email", "from": "sam@sbclab.net", "to": ["ops@sbclab.net"],
                   "smtp": { "url": "smtp://mail.sbclab.net:587", "starttls": true,
                             "user_env": "SAM_SMTP_USER", "password_env": "SAM_SMTP_PASSWORD" } },
    "ops-keybase": { "type": "keybase_webhook", "url_env": "SAM_KEYBASE_WEBHOOK_URL" }
  },
  "monitors": [
    { "id": "disk-temperature", "metric": "temperature", "select": { "type": "disk" },
      "op": ">", "threshold": 50, "clear": 47, "severity": "warning" },
    { "id": "smart-failed", "metric": "smart_passed", "op": "==", "threshold": false, "for_runs": 1, "severity": "critical" },
    { "id": "net-rx-errors", "metric": "net_rx_errors", "mode": "rate", "op": ">", "threshold": 1,
      "select": { "host": "host:base1" } },
    { "id": "component-health", "health": ["degraded", "critical"], "select": { "type": "disk" }, "severity_from": "health" }
  ]
}
```

| Key | Meaning |
|---|---|
| `defaults` | `for_runs` (default 2), `renotify_s` (default 21600, at least 60), `notify` (channel names) for monitors that do not give their own |
| `builtin_notify` | the channels of the [built-in alerts](#built-in-alerts); `defaults.notify` without it. They cannot be switched off, only routed |
| `channels` | `email` (`from`, `to`, `smtp.url` without user or password, `starttls`, `user_env`, `password_env`) or `keybase_webhook` (`url_env`) |
| `ui_base_url` | messages link to `<ui_base_url>#/entity/<id>` (`:` written `%3A`, [plan_ui_001](../plan_ui_001.md)) |
| `monitors[].metric` | a metric of the registry ([telemetry-model.md](architecture/telemetry-model.md)), not a raw one |
| `select` | `entity` (one id), `host`, `type`, `name` (a regular expression on the entity name), combined with AND; none: every component that has the metric |
| `mode` | `value` (default: the newest accepted observation) or `rate` (counters only: the difference of the last two accepted snapshots per second; a counter that went down is no value, never a negative rate) |
| `op`, `threshold` | `>`, `>=`, `<`, `<=`, `==`, `!=`; the threshold has the value type of the metric (boolean metrics: `true` or `false` with `==` or `!=`) |
| `clear` | hysteresis: once firing, the alert resolves only when the value is beyond `clear`, which must lie on the safe side of the threshold (below it for `>` and `>=`, above it for `<` and `<=`) |
| `for_runs` | the condition must hold in this many consecutive runs before the alert fires |
| `severity` | `warning` (default) or `critical` |
| `health` | instead of a metric: fire when `kb_health/2` ([hardware-health.md](policies/hardware-health.md)) gives `degraded` or `critical`; `severity_from: "health"` makes the severity follow the state |
| `notify` | channels of this monitor |

**Secrets are never in the file.** The SMTP login and the webhook URL are named environment variables (`*_env`); the schema has no key for a password or a URL with a token, so a file that carries one is invalid (`examples/invalid/systems/alert-secret`). `validate system` also refuses: an unknown metric, a threshold of the wrong type, a `select.type` that is not the component type of the metric, `mode: rate` on a gauge, `clear` on the wrong side, a channel that does not exist, a monitor without a route, a duplicate id, an id of a built-in alert, a `select.name` that is not a regular expression.

## What counts

- **Edge-triggered.** The alert state records, for every monitor and entity, `ok` or `firing`, since when, how many runs the condition has held and what was last told. A notification goes out when an alert starts to fire, again after `renotify_s` while it fires (`STILL FIRING`), when it resolves, and when its severity rises. A value that stays over the threshold is told once, not every run.
- **The newest accepted value.** Only observations of a snapshot the engine accepted count. A value older than its freshness limit ([hardware-health.md](policies/hardware-health.md), at the time of the run, not the time of the snapshot) is stale and is not compared.
- **Nothing to judge keeps the state.** The first sample of a rate, a counter reset, an unknown or stale value give no verdict: a firing alert keeps firing, a pending one is not advanced. What is no longer observed at all (a removed disk, a monitor taken out of the file) resolves.
- **One message per channel and run** groups every change (no burst of twenty mails when a host comes back). Critical first, resolved last.
- **A notification is done when the sender succeeded.** A failed send is a finding in the output (exit code 0, so the CronJob does not hide it in restarts) and is made again by the next run. A notice for two channels is done when both succeeded; the channel that did get it may get it twice.

### Built-in alerts

They follow the model's rule that missing information is never healthy. They fire after one run.

| Alert | When |
|---|---|
| `host-verification` | `rejected` or `silent` (critical) or `stale` (warning) host in the verification, with the names of the failed checks (not their text) |
| `value-unknown` / `value-stale` | for every monitor and entity whose newest value is recorded unknown, or is older than its freshness limit |
| `monitor-error` | a monitor that cannot be evaluated |
| `fetch` | the fetch of the observations failed (`--fetch-failed`) |

### What a message holds

Severity, alert, entity, host, value with unit, threshold, observation time, the first 12 characters of the commit the value comes from, since when, a link. No snapshot content beyond that: no serial numbers, addresses or finding texts. Text for email (RFC 5322, ASCII, `Subject: [SAM <system>] <worst severity>: <n firing, m resolved>`), Markdown for Keybase.

## The command

```sh
sam-alert SYSTEM_DIR --repo GITDIR --verify-state FILE --alert-state FILE [--now TIMESTAMP] [--dry-run] [--fetch-failed] [--format text|json]
make alert                      # build build/sam-alert
make alert-test                 # build it and test the binary (crafted repository, fake sender)
```

1. validate the system (and with it the monitor file); verify the heads of the host branches as `sam-verify` does, with its own state file (`--verify-state`); the snapshot of each accepted commit is read from the repository.
2. load the declared model and the accepted snapshots into the knowledge base, evaluate every monitor for every selected component, compare with the alert state, decide the notifications.
3. send, then write the alert state through a rename.

| Option | Meaning |
|---|---|
| `--repo GITDIR` | the local observations repository, as for `sam-verify`; never fetched here |
| `--verify-state FILE` | the last accepted commit of each host (the format of [sam-verify's state](security/remote-observer.md#the-engine-side-sam-verify)); separate from `sam-verify`'s own file if both run |
| `--alert-state FILE` | what was told: `{"schema_version":"1","entries":[...],"samples":[...]}` (the rate samples). An unreadable state stops the run, so what was told is never guessed. Keep it between runs |
| `--now TIMESTAMP` | the clock; default `date -u` |
| `--dry-run` | sends nothing and writes nothing (neither state file), prints what it would send |
| `--fetch-failed` | the caller's fetch failed: raises the `fetch` alert |
| `--curl PATH` | another sender (tests; absolute path) |

Exit codes: 0 the run was made (also with alerts firing, and with a failed send), 1 an invalid system or monitor file, 2 usage or an error that stops the run (no repository, unreadable state, no `alerting.monitors`).

The rate of a counter needs the previous accepted value. The history of the branch is not read for it: the alert state keeps the last sample of every rate monitor and entity, so a rate has no value in the first run after a monitor is added. (A shared history reader for `plan_ui_001` remains to be written.)

### Senders

Both channels use `curl`, run like `git` and `ssh-keygen` through the collectors' runner: an absolute path from the platform table (`/usr/bin/curl`, FreeBSD `/usr/local/bin/curl`), a fixed environment (no `.curlrc`: `-q`), a private temporary directory, a timeout. Email: `curl --ssl-reqd --mail-from … --mail-rcpt … --upload-file <message>`; Keybase: HTTPS POST of `{"msg": "…"}` to the webhook URL, `https` only, no redirects. The SMTP login and the webhook URL reach curl on **standard input** as a curl configuration, never in an argument that `ps` shows; a newline in a secret is refused.

## Deployment

On Kubernetes as a CronJob: [deploy/kubernetes/sam-alert/](../deploy/kubernetes/sam-alert/README.md). The wrapper `sam-alert-run` fetches the system repository and the observations (forced git settings of [remote-observer.md](security/remote-observer.md#reading-the-observations-the-engine-side), the read token in the environment) and runs `sam-alert`, with `--fetch-failed` when the fetch failed.

### Accepted dependencies

The alerter needs the observations repository (`code.sbclab.net`, on `host:base1`) and the Kubernetes cluster. When either fails, no alert is sent: the failure most worth knowing about is the one this process cannot report. Mitigations:

- **Model it**: in the system repository, `service:sam-alert` (`runs_on` the cluster) with `depends_on` the repository's service and the cluster, so `query affected_by_failure host:base1` lists the alerting and the gap is a stated fact.
- **Fetch failures alert** through the channels (`--fetch-failed`). Email shares the failure if the SMTP relay runs on the same host as the repository; Keybase is then the only path (to check for sbclab).
- **A dead man's switch**, a heartbeat or an external check that expects a ping per run, is not part of this: plan 002.

## Not covered

Alerts on `report` findings and Prolog query answers (plan 002, same state machine); other channels (Matrix, SMS, PagerDuty), silences, acknowledgements, escalation; high availability of the alerter.

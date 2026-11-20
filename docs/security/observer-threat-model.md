# Observer threat model

Threats against the remote observer of [remote-observer.md](remote-observer.md) (issue #8) and how the design meets them. The observer runs on every observed host with access to the disks and holds a credential that writes to a shared repository, so it is both a target and a way in.

## Assets

| Asset | Why it matters |
|---|---|
| The observed host's disks | Raw read access reads every file, including secrets; write access destroys data |
| The push credential and the host signing key | Whoever holds them can write observations in the host's name |
| The observation history | The engine reasons on it; forged or replayed data gives wrong assurance results |
| The system repository `sam-<system>` | Its Prolog policies and TLA+ specifications are code that the engine executes |
| Analyst and CI machines running `sam` | They parse data that came from observed hosts |
| The collected data | Serial numbers, addresses, host names, mount points: confidential inventory |

## Attackers

| | Attacker | Capability |
|---|---|---|
| A1 | Network | Intercepts, modifies, redirects traffic between host and git server |
| A2 | Git server | Compromised or malicious Forgejo: arbitrary responses, rewrites branches, ignores protection |
| A3 | Local user | Unprivileged account on the observed host |
| A4 | Hardware and software strings | Controls text the observer reads: USB disk model and serial, NIC and container names, host name, smartctl messages |
| A5 | Compromised host | Root on one observed host: its key, its token, its observer |
| A6 | Other hosts | A5 on another host of the same system |
| A7 | Supply chain | Tampered binary, configuration or package on the host |

Out of scope: a compromised analyst machine, a compromised maintainer of the system repository, a hardware implant.

## Trust boundaries

```text
 ┌ observed host ───────────────────────────────────────────────┐
 │  kernel, firmware, utilities  (trusted, not verified)         │
 │      │ ① strings from devices (A4)                            │
 │  sam-observe ──② spool (file, one direction)──▶ sam-publish   │
 │  (hardware, offline)                           (network)      │
 └──────────────────────────────────────────────────┬────────────┘
                                         ③ HTTPS push (A1)
 ┌ git server (A2) ─────────────────────────────────▼────────────┐
 │  sam-<system>-observations: obs/<host> per host               │
 └──────────────────────────────────────────────────┬────────────┘
                                         ④ read by the engine
 ┌ analyst / CI ────────────────────────────────────▼────────────┐
 │  sam: signature (allowed_signers from sam-<system>), path,    │
 │  seq, freshness, schema, size                                 │
 └───────────────────────────────────────────────────────────────┘
```

Every arrow carries untrusted data into the next box: ① into the observer, ② into the publisher (a compromised observer writes the spool), ③ into the server, ④ into the engine.

## Vectors and mitigations

"Model" names the invariant of [ObserverProtocol.tla](../formal/observer-protocol.md) that covers the vector, where one does.

### Transport and repository (A1, A2)

| # | Vector | Mitigation | Model |
|---|---|---|---|
| 1 | TLS verification switched off through git configuration (`/etc/gitconfig`, `~/.gitconfig`, repository config, `include.path`, `includeIf`) or environment (`GIT_SSL_NO_VERIFY`, `GIT_CONFIG_*`, `CURL_CA_BUNDLE`, `HTTPS_PROXY`) | Empty environment, `GIT_CONFIG_NOSYSTEM=1`, `GIT_CONFIG_GLOBAL=/dev/null`, `HOME=/nonexistent`; TLS settings forced with `-c`, which overrides every file | |
| 2 | Wrong server: DNS spoofing, a CA that issues a certificate for the server name | Shipped CA bundle and `http.pinnedPubkey`; URL, CA and pin compiled into the binary | |
| 3 | Redirect to another host, downgrade to `http://`, `ssh://`, `file://` or `ext::` | `http.followRedirects=false`, `protocol.allow=never`, `protocol.https.allow=always` | |
| 4 | Malicious server responses exploit the git client (packfile parsing, the clone-time submodule and symlink bugs) | Push only: no clone, no fetch, no checkout, no working tree; `transfer.fsckObjects=true` | |
| 5 | Server rewrites or rolls back a branch, replays an old commit, copies a commit to another host's branch | Engine: fast-forward only, `seq` strictly increasing, `generated_at` not older, path must name the branch's host | `Monotonic`, `Authenticity` |
| 6 | Server pushes made-up commits | Engine accepts only commits signed by the branch host's key; the server holds no host key | `Authenticity` |

### Credential and keys (A3, A5, A6)

| # | Vector | Mitigation | Model |
|---|---|---|---|
| 7 | Token read from `/proc/<pid>/cmdline` by a local user | Never on the command line: `GIT_CONFIG_COUNT/KEY/VALUE` environment, readable by the same user and root only | |
| 8 | Token or key file read from disk | Root-owned, mode `0440`, group of the publisher only; on systemd `LoadCredential=` (private to the unit); the observe unit cannot read them | `RoleSeparation` |
| 9 | Stolen token writes to the system repository: Prolog policies are code, so this is code execution on every analyst and CI machine | Token writes only to `sam-<system>-observations`; `allowed_signers` is in the system repository, which hosts cannot write | |
| 10 | Compromised host writes another host's observations | Per-host signing key, verified by the engine against `allowed_signers`; path and branch must name the signing host. Branch protection is a second line, not relied on | `Authenticity` |
| 11 | Compromised host lies about itself | Not preventable: its own stream is untrusted from the compromise on. Detectable only by cross-checks against declared state (the engine's model checks) | (by design not covered) |

### Freshness and replay (A2, A5)

| # | Vector | Mitigation | Model |
|---|---|---|---|
| 12 | Old snapshot replayed to hide a failing disk | `seq` and `generated_at` monotonic per host | `Monotonic` |
| 13 | Publishing stopped to freeze an old, good state | Maximum age per validation profile; a stale host is a finding | `Freshness` |
| 14 | Future-dated snapshot that would block later real ones | Engine rejects `generated_at` beyond the skew tolerance | `Freshness` |
| 15 | Wrong host clock | `published_at` and the server's receive time give a second clock; engine flags skew | |
| 16 | Repository flooded (A5) | One branch per host; size limits per file; Forgejo quota; the engine reads only the head commit | |

### Execution on the host (A3, A4, A7)

| # | Vector | Mitigation | Model |
|---|---|---|---|
| 17 | Arbitrary command execution | No inbound interface at all; finite operation set compiled in; nothing from input becomes a command, a path or an argument | `NoForbiddenExecution`, `RejectOnlyForbidden` |
| 18 | `PATH` hijack (a binary planted earlier in `PATH`), or `SHELL` of the environment (GNU Prolog's `popen/3` and `exec/5` run `$SHELL -c`) | Absolute paths, fixed at build time; fixed environment; programs started by `execve`, never through `popen` or `exec` (`collectors/native/collector_spawn.c`) | |
| 19 | Shell metacharacters in collected strings | Argument vectors without a shell (#18). The only variable arguments, SMART device and type, are restricted to `[A-Za-z0-9_,]`, no leading `-` (`collector_safe_word`), device must exist, type from a fixed set | |
| 20 | Hostile strings end up in a file path, a commit message or the JSON | Paths only from the sanitized host label (`[a-z0-9._-]`, `collector_label`); commit message fixed; strings length-limited, control characters removed, JSON-escaped by the toolbox; snapshot schema-validated before it is written | |
| 21 | A hung command blocks the observer (dying disk, hung network mount) | Per-command timeout with kill; `df -l`; `RuntimeMaxSec` for the unit | (failure: `Observe(_, _, FALSE)`) |
| 22 | Output flood exhausts memory | 4 MiB cap per command, `MemoryMax`, `TasksMax` | |
| 23 | Locale or environment changes the output and the parsing | `LC_ALL=C`, nothing inherited; `TMPDIR` a private directory (mode 0700, owned, not a link), never a shared `/tmp` | |
| 24 | The observer harms the host: load, I/O, or a state change | Read-only commands only, forbidden set; `Nice=19`, `IOSchedulingClass=idle`, memory and task limits | |
| 25 | Over-broad privilege: `disk` group (raw write to all disks), `docker` group (root), `operator` on FreeBSD (read all disks) | No group membership; `DeviceAllow=` read-only on disk devices, `CAP_SYS_RAWIO` only in `sam-observe`; container listing excluded | |
| 26 | Raw disk read access leaks secrets | Read access is needed for SMART; confined to the offline unit, which cannot send anything except through the spool | `RoleSeparation` |
| 27 | A compromised observer attacks the publisher through the spool | The publisher only hashes, size-checks and validates the spool file against the schema; it never executes or interprets it | |
| 28 | Binary or configuration replaced (A7) | Root-owned, read-only to both units; units own only their state directories; packages signed by the distribution or built by Nix | |

### The engine (A2, A4, A5)

| # | Vector | Mitigation | Model |
|---|---|---|---|
| 29 | Observation data treated as code | Observations are JSON, parsed as data; never consulted as Prolog, never used as a regular expression | |
| 30 | Resource exhaustion in the engine (huge files, many distinct strings filling the GNU Prolog atom table) | Size limits per file, string length limits, schema validation before use | |

## Known limitations

- **Protocol verification does not prove that OS utilities or hardware firmware are free of side effects.** The TLA+ model shows that the observer runs only operations of its set and that the engine accepts only fresh, authentic data. It says nothing about what `smartctl`, the kernel or a disk's firmware do when asked to read.
- A compromised host controls its own observations (vector 11).
- FreeBSD lacks the systemd sandbox. Network isolation of the observe job needs a `pf` rule; GNU Prolog cannot use Capsicum.
- The model is bounded (two hosts, few snapshots, one forged and one tampered commit) and abstracts data and signatures; see [observer-protocol.md](../formal/observer-protocol.md).
- The collector part of #18 is done: no shell, absolute paths, a fixed environment, timeouts, output limits, no Docker or Podman listing (`collectors/common/collector_run.pl`, `collectors/native/collector_spawn.c`). The embedded configuration and the publisher (`collectors/common/collector_publish.pl`) are done too. The engine checks and the hardened units are not yet: the observer must not be deployed with elevated privileges before the units of [remote-observer.md](remote-observer.md#deployment) exist, and nothing verifies the published commits before the engine side of #18.

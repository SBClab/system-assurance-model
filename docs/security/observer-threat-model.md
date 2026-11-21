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
| 4 | Malicious server responses exploit the git client (packfile parsing, the clone-time submodule and symlink bugs) | The observer pushes only: no clone, no fetch, no checkout, no working tree; `transfer.fsckObjects=true`. The engine (`sam-verify`) never connects to a server: it reads a local repository with read-only plumbing (`for-each-ref`, `cat-file`, `ls-tree`, `merge-base`), no checkout, no filters, hooks or replace objects. Whoever fetches that repository (CI) uses the forced settings of [remote-observer.md](remote-observer.md#reading-the-observations-the-engine-side) | |
| 5 | Server rewrites or rolls back a branch, replays an old commit, copies a commit to another host's branch | Engine (`sam-verify`): fast-forward of the last accepted commit (`git merge-base --is-ancestor`; a last commit that is missing counts as rewritten), `seq` strictly increasing, `generated_at` not older, the tree is exactly `observations/<label>/{commit.json,snapshot.json}` and `host_id` and `snapshot.path` name the branch's host. The last accepted commit is kept in the state file | `Monotonic`, `Authenticity` |
| 6 | Server pushes made-up commits | Engine accepts only commits signed by the branch host's key (`ssh-keygen -Y verify -I <host id> -n git` against `allowed_signers`: the key must be listed for exactly that host); the server holds no host key. An unsigned commit, or no usable `ssh-keygen`, is a rejection | `Authenticity` |

### Credential and keys (A3, A5, A6)

| # | Vector | Mitigation | Model |
|---|---|---|---|
| 7 | Token read from `/proc/<pid>/cmdline` by a local user | Never on the command line: `GIT_CONFIG_COUNT/KEY/VALUE` environment, readable by the same user and root only | |
| 8 | Token or key file read from disk | Root-owned, mode `0440`, group of the publisher only; on systemd `LoadCredential=` (private to the unit); the observe unit cannot read them | `RoleSeparation` |
| 9 | Stolen token writes to the system repository: Prolog policies are code, so this is code execution on every analyst and CI machine | Token writes only to `sam-<system>-observations`; `allowed_signers` is in the system repository, which hosts cannot write | |
| 10 | Compromised host writes another host's observations | Per-host signing key, verified by the engine against `allowed_signers`; path and branch must name the signing host. Branch protection is a second line, not relied on. A compromised host also cannot smuggle another host's data into its own snapshot: every entity id and observation must lie in the host's namespace (vector 31) | `Authenticity` |
| 11 | Compromised host lies about itself | Not preventable: its own stream is untrusted from the compromise on. Detectable only by cross-checks against declared state (the engine's model checks) | (by design not covered) |

### Freshness and replay (A2, A5)

| # | Vector | Mitigation | Model |
|---|---|---|---|
| 12 | Old snapshot replayed to hide a failing disk | `seq` and `generated_at` monotonic per host (findings `replay`, `older`, `fast_forward`). Needs the state file: without it only the maximum age bounds a replay | `Monotonic` |
| 13 | Publishing stopped to freeze an old, good state | `max_snapshot_age_s` of the validation profile (default 900 s); the last accepted data of a host older than that is the finding `stale`, a host with a key and no branch is `silent` | `Freshness` |
| 14 | Future-dated snapshot that would block later real ones | Engine rejects `generated_at` beyond `clock_skew_s` of the profile (default 60 s): finding `future`. A rejected snapshot never enters the state, so it blocks nothing | `Freshness` |
| 15 | Wrong host clock | `published_at` is a second clock in the record (not yet compared); the engine flags a `generated_at` beyond the skew tolerance (vector 14) | |
| 16 | Repository flooded (A5) | One branch per host; size limits per file, checked with `git cat-file -s` before a file is read (snapshot 16 MiB, record 64 KiB, commit object 16 KiB: finding `size`); Forgejo quota; the engine reads only the head commit | |

### Content of an authenticated snapshot (A5)

| # | Vector | Mitigation | Model |
|---|---|---|---|
| 31 | A compromised host puts another host's entities or observations into its own validly signed snapshot, or names another host in `host_id`, to feed that host's results (the engine attributes data to the host of the path) | The tree is exactly the two files of the host's directory; `host_id` and `snapshot.path` of the record name the branch's host; the snapshot has exactly one host entity, `host:<label>`, every other entity is `<type>:<label>.<name>`, every observation names that host and its components. An id that belongs to another host (a host whose label extends this one: `a` and `a.b`) is foreign too (finding `namespace`) | `Authenticity` (path) |
| 32 | A commit that git reads differently from what its signature covers (a second `gpgsig` header, extra headers, a merge, a NUL) | Only the form the publisher writes is accepted: `tree`, at most one `parent`, `author`, `committer`, at most one `gpgsig`, a message; the signed payload is the commit without that header, as git removes it; anything else is the finding `commit` | |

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
| 25 | Over-broad privilege: `disk` group (raw write to all disks), `docker` group (root), `operator` on FreeBSD (read all disks) | No group membership; `DeviceAllow=` read-only on disk devices, `CAP_SYS_RAWIO` only in `sam-observe`; container listing excluded | FreeBSD: `smartctl` needs read-write access to `/dev/xpt0` and `/dev/pass*` (verified on base1, issue #18): `sam_observe` can send any command to any disk there, so the mitigation is weaker than on Linux. Not narrowed yet (a root helper with fixed arguments would). |
| 26 | Raw disk read access leaks secrets | Read access is needed for SMART; confined to the offline unit, which cannot send anything except through the spool | `RoleSeparation` |
| 27 | A compromised observer attacks the publisher through the spool | The publisher only hashes, size-checks and validates the spool file against the schema; it never executes or interprets it | |
| 28 | Binary or configuration replaced (A7) | Root-owned, read-only to both units; units own only their state directories; packages signed by the distribution or built by Nix | |

### The engine (A2, A4, A5)

| # | Vector | Mitigation | Model |
|---|---|---|---|
| 29 | Observation data treated as code | Observations are JSON, parsed as data; never consulted as Prolog, never used as a regular expression. Text from a repository (paths, ids, messages) is cleaned of control characters and cut at 120 bytes before it reaches a finding. Content is parsed only after the signature, the tree and the sizes are good, and a snapshot only after its digest matches the record | |
| 30 | Resource exhaustion in the engine (huge files, many distinct strings filling the GNU Prolog atom table) | Size limits per file checked before reading (`git cat-file -s`: 16 MiB snapshot, 64 KiB record, 16 KiB commit object), the snapshot written to a file by the runner and never held as a Prolog list, one head commit per host, a timeout per git and ssh-keygen run, schema validation before use. Not covered: the atom table (`MAX_ATOM`) and the JSON parser on a snapshot near the 16 MiB limit are untested | |

## Known limitations

- **Protocol verification does not prove that OS utilities or hardware firmware are free of side effects.** The TLA+ model shows that the observer runs only operations of its set and that the engine accepts only fresh, authentic data. It says nothing about what `smartctl`, the kernel or a disk's firmware do when asked to read.
- A compromised host controls its own observations (vector 11).
- FreeBSD lacks the systemd sandbox. Network isolation of the observe job needs a `pf` rule; GNU Prolog cannot use Capsicum. Reading SMART data there needs read-write access to the CAM nodes (`xpt0`, `pass*`): the observer user is root-equivalent on the disks (vector 25).
- The model is bounded (two hosts, few snapshots, one forged and one tampered commit) and abstracts data and signatures; see [observer-protocol.md](../formal/observer-protocol.md).
- The collector part of #18 is done: no shell, absolute paths, a fixed environment, timeouts, output limits, no Docker or Podman listing (`collectors/common/collector_run.pl`, `collectors/native/collector_spawn.c`). The embedded configuration, the publisher (`collectors/common/collector_publish.pl`) and the engine side (`sam-verify`, `src/observation_rules.pl`) are done too. The hardened units and the Forgejo setup are not yet: the observer must not be deployed with elevated privileges before the units of [remote-observer.md](remote-observer.md#deployment) exist.
- The engine accepts only the head of a branch and checks no commit between the last accepted one and the head. Everything in between is superseded, not verified; the head is what counts (`Engine(b)` of the model).
- `sam-verify` reads a local repository: fetching it, and keeping the last accepted commit in it (never `git gc --prune=now`), is the operator's job. Without the state file a rewound branch looks new, and only the maximum age bounds a replay.

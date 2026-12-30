# Remote observer

How hardware inventory and telemetry get from an observed host into the assurance engine (issue #8). This is the specification. The implementation and the deployment follow in #18. Threats and their mitigations: [observer-threat-model.md](observer-threat-model.md). Formal model: [../formal/observer-protocol.md](../formal/observer-protocol.md).

## Push, not pull

The observer is not a service anybody calls. Nothing connects to the observed host for it: no ssh, no listening port, no socket. It runs on the host on a timer, runs its fixed set of operations, and **pushes** the result with `git` over HTTPS to the observations repository of the system. The engine later reads that repository.

```text
observed host                                          git server (Forgejo)         analyst / CI
┌──────────────────────────────────────────────┐      ┌─────────────────────┐      ┌──────────────┐
│ timer                                        │      │ sam-<system>-       │      │ sam (engine) │
│   │                                          │      │   observations      │      │              │
│   ▼                                          │      │                     │      │ checks sig,  │
│ sam-observe ──spool──▶ sam-publish ──HTTPS───┼─────▶│ obs/<host-a>        │─────▶│ path, seq,   │
│ hardware access        network + credential  │ push │ obs/<host-b>  ...   │ read │ freshness    │
│ no network             no hardware access    │ only │ (no force-push)     │      │              │
└──────────────────────────────────────────────┘      └─────────────────────┘      └──────────────┘
                                                        sam-<system>: allowed_signers ──┘
```

The protocol therefore is: the finite operation set run on the host, plus the **commit contract**, which says what a host may write where, signed by whom, and when the engine accepts it.

## Two units

One process holding both raw disk access and a network credential is the largest single risk. The observer is split in two, each with a dedicated system user:

| Unit | Has | Has not | Does |
|---|---|---|---|
| `sam-observe` | read access to the disk devices, `CAP_SYS_RAWIO` (SMART pass-through) | network, the push credential, the signing key | runs `sam-collect --telemetry`, writes one snapshot into its spool directory |
| `sam-publish` | network to the git server only, the push credential, the host signing key | device access, capabilities | reads the spool, writes the commit record, signs and pushes one commit |

`sam-publish` starts only after `sam-observe` succeeded. A compromised `sam-observe` cannot reach the network; a compromised `sam-publish` cannot read disks. Neither unit has a writable copy of its own binary or configuration (all root-owned, read-only).

## Operation set

Finite, compiled into the binary, the same on every host. Nothing on the host or in the repository can add an operation, a binary or an argument. Each operation is a fixed group of entries of the platform allowlist (`collector_<p>_command/3`, `collector_<p>_telemetry_command/2`, `collectors/common/collector.pl`):

| Operation | Linux | FreeBSD | Privilege |
|---|---|---|---|
| `get_os_information` | `platform`, `date`, `hostname`, `uname`, `os_release` | `platform`, `date`, `hostname`, `uname`, `os_version` | none |
| `get_inventory` | `cpu`, `memory`, `board`, `devicetree`, `pci`, `vram`, `modules`, `nics`, `addrs`, `nic_speed`, `nic_wireless`, `nixos_container` | `sysctl`, `board`, `pci`, `modules`, `nics`, `jails` | none |
| `get_disk_inventory` | `disks`, `mounts`, `df` | `disks`, `mounts`, `df` | none |
| `get_zfs_status` | `zpool` | `zpool` | none |
| `get_cpu_telemetry` | `loadavg`, `uptime`, `temps` | `uptime_load`, `temps` | none |
| `get_memory_telemetry` | `meminfo` | `meminfo` | none |
| `get_disk_statistics` | `diskstats` | `iostat` | none |
| `get_network_statistics` | `netdev` | `netstat` | none |
| `get_smart_health` | `smart_scan`, `smart_<device>` | `smart_scan`, `smart_<device>` | disk device read, `CAP_SYS_RAWIO` |

`get_disk_statistics` carries the disk I/O counters of #7 (`disk_read_bytes`, `disk_write_bytes`, `disk_io_busy_ms`), separate from the SMART health data.

macOS (`collectors/darwin`) is a development platform. It is not deployed as an observer.

### Excluded operations

These are not part of the set and must not be added without a new security review:

- Container listing through `docker ps` and `podman ps`: needs the docker socket, which is equivalent to root. Removed from the allowlists in #18. Jails (`jls`) and `nixos-container list` need no privilege and stay.
- Anything that changes state: SMART self-tests and settings (`smartctl -t`, `-s`, `-o`, `-S`, `-X`, `--set`), `zpool scrub`, `zpool clear`, `ip link set`, `ifconfig <if> <change>`, `sysctl name=value`, module loading, any mount.
- Anything that reads secrets or user data: `dmidecode` (raw `/dev/mem`), `/etc/shadow`, home directories, process environments, logs.
- Running a shell, an interpreter, or any path or argument that comes from input.

## Binaries, arguments and paths

**Arguments are constants.** Every command spec (`run(Bin, Args)`, file reads; `collectors/common/collector_run.pl`) is a compile-time constant. The one exception is SMART per device: `smartctl --json -a -d <type> /dev/<device>`, where device and type come from `smartctl --scan --json`. They must pass `collector_safe_word` (`collectors/common/collector_smart.pl`: letters, digits, `_` and `,`, no leading `-`), the device node must exist under `/dev` and the type must be in the fixed set of `collector_smart_type/1` (ATA, SCSI, SAT, NVMe, USB bridges; no RAID controller types).

**Binaries by absolute path.** No `PATH` lookup. Each platform has a table name → absolute paths, candidates in order (`collector_<p>_binary/2`), fixed at build time. A configured observer can embed the path of each program (`OBSERVER_BINARIES='name=/nix/store/... ...'`, for the NixOS derivation); an embedded path has no fallback. Only an unconfigured development build on NixOS falls back to the system profile `/run/current-system/sw/bin`. Binaries (all read-only uses): `uname`, `lscpu`, `lspci`, `lsblk`, `ip`, `lsmod`, `df`, `zpool`, `nixos-container`, `smartctl` (Linux); `uname`, `date`, `freebsd-version`, `sysctl`, `kenv`, `pciconf`, `geom`, `ifconfig`, `kldstat`, `mount`, `df`, `zpool`, `jls`, `netstat`, `iostat`, `smartctl` (FreeBSD); `uname` and `date` of the common commands run before the platform is known (`collector_posix_binary/2`).

**No shell.** GNU Prolog's `popen/3` and `exec/5` run `$SHELL -c line`, with the shell named by the environment, and `spawn/3`, which takes an argument vector, cannot capture the output. The runner therefore starts programs through a small C function linked into the binary (`collectors/native/collector_spawn.c`, gplc foreign interface): `fork`, then `execve` of the absolute path with the argument vector and the fixed environment, standard input and error on `/dev/null`, standard output on a pipe. It also enforces the timeout and the output limit, so no `timeout` binary is needed.

**Files are read directly, from an allowlist.** `/proc`, `/sys` and `os-release` are read in Prolog, not with `cat`, `grep`, `tr` and `ls`. The observer reads only these paths (`collector_file_allowed/1`; a `*` never matches a name starting with a dot) (Linux; FreeBSD reads no files directly):

```text
/etc/os-release  /usr/lib/os-release
/proc/meminfo  /proc/mounts  /proc/loadavg  /proc/uptime  /proc/net/dev  /proc/diskstats
/proc/device-tree/model
/sys/class/dmi/id/{board_vendor,board_name,board_serial,board_version,sys_vendor,product_name}
/sys/class/drm/card*/device/mem_info_vram_total
/sys/class/net/*/speed  /sys/class/net/*/wireless
/sys/class/thermal/thermal_zone*/{type,temp}  /sys/class/hwmon/hwmon*/{name,temp*_input}
```

Device nodes are opened only by `smartctl`. `board_serial` is readable by root only; the observer gets no `CAP_DAC_READ_SEARCH`, so the serial number is reported as unknown.

**Fixed environment.** Every command runs with `LC_ALL=C`, a fixed `PATH` (for programs the binaries themselves start), `TMPDIR` set to a private directory of the observer, and nothing else inherited. The private directory is `SPOOL/tmp` for `sam-collect --spool` and `STATE/tmp` for `sam-publish`; `collectors/native/collector_spawn.c` creates it with mode 0700 and accepts an existing one only if it is a directory, not a link, owned by the observer's user (group and other permissions are removed). Without a spool `TMPDIR` is `/nonexistent`: a program that wants temporary space fails visibly. No program ever falls back to a shared `/tmp`, which may be readable by others or, as on one test host, not writable at all. The locale matters for correctness too: parsers expect the C locale output.

## Limits, timeouts and errors

| Limit | Value | On violation |
|---|---|---|
| One command | 30 s (`smartctl`: 60 s), then `SIGTERM`, `SIGKILL` 5 s later | status `timeout`, no data from it |
| Output of one command, one file read | 4 MiB | status `oversize`, no data from it |
| One string in the snapshot | 4096 bytes per output line, control characters, U+2028 and U+2029 replaced by spaces | truncated (never inside a UTF-8 sequence) |
| Whole `sam-observe` run | 300 s (`RuntimeMaxSec`) | unit killed, nothing spooled |
| Snapshot file | 16 MiB | `sam-verify` rejects the commit (finding `size`, checked before the file is read) |
| Commit record | 64 KiB | `sam-verify` rejects the commit (finding `size`) |

- A failed operation (error, timeout, oversize, not installed, unparsable) has its status in the commit record. Its data is absent, never partial; the snapshot is still published, with `complete: false` if a required command failed (`sam-collect` exit code 1). Missing data is a finding; silence is not an option.
- A fatal error (`sam-collect` exit code 2: no platform, time or host identity) spools nothing and is logged. The next timer run tries again.
- `df` reads local file systems only (`df -l`): a hung network mount must not block the run. A command in uninterruptible sleep (a dying disk) cannot be killed: the runner leaves it behind 5 s after `SIGKILL` and records `timeout`; `RuntimeMaxSec` bounds the whole run.
- A failed push keeps the snapshot in the spool. A newer snapshot replaces it: the spool holds one snapshot, so an unreachable server costs history, never disk space. The engine sees the gap in `seq`.

## Concurrency

- One `sam-observe` run per host at a time: a systemd oneshot service is not started again while it runs; FreeBSD uses `lockf -t 0`.
- `sam-publish` runs after `sam-observe` and never in parallel with itself.
- Each host writes only its own branch, so hosts never contend. A rejected push (not fast-forward) is logged and stops the run; the publisher never fetches, merges or forces.

## The commit contract

Repository: `sam-<system>-observations`, separate from the system repository `sam-<system>` (which contains Prolog policies, i.e. code the engine runs: a host credential must never be able to write there). One branch per host, `obs/<host label>`; branch protection forbids force-push and deletion.

Each commit writes exactly two files:

```text
observations/<host label>/snapshot.json   the canonical snapshot (schemas/infrastructure.schema.json)
observations/<host label>/commit.json     the commit record (schemas/observation-commit.schema.json)
```

Example record: [../../examples/observation-commit.json](../../examples/observation-commit.json). The commit message is fixed text plus host id and `seq`, never collected strings. The commit is signed with the host's key (`gpg.format=ssh`; `ssh-keygen` signs, no ssh connection is made).

The engine accepts the head commit of `obs/<host>` only if all hold, and reports a finding otherwise:

1. it changes only the two files under `observations/<host>/`, and `host_id` matches;
2. its signature verifies against the key of `<host>` in `allowed_signers`, which lives in the **system repository** (written by its maintainers, not by hosts);
3. it is a fast-forward of the last accepted commit, `seq` is greater and `generated_at` not older than the last accepted;
4. `generated_at` is not in the future (beyond the clock skew tolerance of the validation profile) and not older than the profile's maximum age;
5. both files validate against their schemas and are within the size limits; `snapshot.sha256` and `bytes` match.

A host that stops publishing becomes stale: "no fresh observation" is itself a finding.

### The engine side: `sam-verify`

```sh
build/sam-verify SYSTEM_DIR --repo GITDIR --state FILE [--now TIMESTAMP] [--format text|json] [--no-update]
make verify-observations SYSTEM=<dir> OBSERVATIONS=<git directory> STATE=<file> [NOW=<timestamp>] [FORMAT=json]
```

`sam` itself runs no program, so the check is a binary of its own (`make verify`): `collectors/common/verify_observations.pl` reads the repository with git and verifies signatures with `ssh-keygen`, through the same runner as the collectors (absolute paths, a fixed environment, a private `TMPDIR`, timeouts), and `src/observation_rules.pl` holds the rules, pure and tested on crafted facts. The system must be valid (`validate system` runs first); `observations.allowed_signers` must be in its manifest. The limits come from the selected profile: `max_snapshot_age_s` (default 900) and `clock_skew_s` (default 60).

For every host with a key in `allowed_signers` (a principal `host:<label>`) and every branch `obs/<label>` of the repository it decides about the **head** commit, as `Engine(b)` of the [TLA+ model](../formal/observer-protocol.md) does. Every check of the contract above has a finding:

| Contract | Finding | How |
|---|---|---|
| 1. only the host's two files; `host_id` matches | `path`, `record` | `git ls-tree -r -z` of the head: exactly `observations/<label>/commit.json` and `snapshot.json`, regular files (mode 100644, no link, no submodule), nothing else. The record's `host_id` is `host:<label>` and its `snapshot.path` names the host's directory |
| 2. signed by the host's key | `unsigned`, `signature`, `commit` | The commit object is parsed strictly (`tree`, at most one `parent`, `author`, `committer`, at most one `gpgsig`, a message; no merge, no NUL, at most 16 KiB). The signed payload is the commit without the `gpgsig` header, as git removes it. `ssh-keygen -Y verify -f allowed_signers -I <host id> -n git -s <signature> < payload`: good only for a key listed for exactly that host. No `ssh-keygen` is a rejection |
| 3. fast-forward, `seq` greater, `generated_at` not older | `fast_forward`, `replay`, `older` | Against the state file: `git merge-base --is-ancestor <last accepted> <head>`; a last commit that is missing counts as rewritten |
| 4. not in the future, not stale | `future`, `stale` | `generated_at` against the engine clock (`date`, or `--now`): at most `clock_skew_s` ahead, at most `max_snapshot_age_s` old |
| 5. schemas, sizes, digest | `size`, `record`, `digest`, `snapshot`, `namespace` | Sizes with `git cat-file -s` before anything is read: 16 MiB snapshot, 64 KiB record. The record against `schemas/observation-commit.schema.json`; `snapshot.sha256` and `bytes` against the file; the snapshot against `schemas/infrastructure.schema.json` and the model checks, and its `generated_at` and `schema_version` against the record. **Namespace:** the snapshot has one host entity, `host:<label>`; every other entity is `<type>:<label>.<name>`; every observation names that host. An id of another host, including a host whose label extends this one (`a` and `a.b`), is foreign |
| a host that stops publishing | `stale`, `silent` | The last accepted data older than the maximum age is `stale`; a host with a key and no branch is `silent`; a branch of a host without a key is `unknown_host` |

Content is read only after the earlier checks hold: the commit is parsed before the signature is verified, the tree is checked before a file is read, a snapshot is parsed only after its digest matches the record. A snapshot is written to a file by the runner (never held as a Prolog list), and a file over its limit is never read. Text from the repository that reaches a finding (paths, ids) has its control characters replaced and is cut at 120 bytes. A host never drops out of the result: a rule that fails or throws is a rejection.

**State.** `FILE` is the engine's memory, `{"schema_version":"1","hosts":{"host:<label>":{"commit":…,"seq":…,"generated_at":…,"accepted_at":…}}}`: the last commit accepted for each host, the `last` of the model. It is written (through a rename) after the run, only for accepted hosts; a rejection changes nothing. Without it a rewound or replayed branch looks like news and only the maximum age bounds a replay, so keep it between runs, outside both the observations repository (a host could write it) and the system repository. A state file that cannot be read stops the run (exit 2): the last accepted commits are never guessed. `--no-update` leaves it alone. Decommissioned hosts (no key any more) keep their entry untouched.

**Result.** One line per host: `accepted`, `unchanged` (the head is the last accepted commit; it is not verified again, a commit id is its content), `rejected` or `silent`, with its findings. `--format json` gives the same as an object (`hosts[].status`, `commit`, `seq`, `generated_at`, `complete`, `findings[]`). Exit codes: 0 every host is accepted or unchanged and fresh, 1 any finding or an invalid system, 2 usage or an error that stops the run (no repository, no `allowed_signers`, an unreadable state, nothing to verify). `complete` is the record's flag (a required command failed); the data of an incomplete snapshot is accepted with its unknown facts.

**64-bit only:** timestamps are compared as Unix seconds, like the knowledge base (`kb_epoch/2`); a 32-bit build (armv7) cannot run `sam-verify`.

**Not done by `sam-verify`:** it never connects to a server (fetching is described next), and it does not yet hand the accepted snapshots to the knowledge base: what the report does with them is not part of #18's checklist.

### Reading the observations (the engine side)

The repository is read where it is: a bare repository, or the `.git` of a clone, owned by the user that runs `sam-verify` (git refuses a foreign owner). Keeping it up to date is a `git fetch` of the engine's CI, with the forced settings of the publisher (no configuration file, https only, no redirect, objects checked) and a read-only token, in the environment, never an argument:

```sh
git init --bare observations.git     # once
env -i HOME=/nonexistent GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null PATH=/usr/bin:/bin \
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.extraHeader GIT_CONFIG_VALUE_0="Authorization: token $READ_TOKEN" \
  git --git-dir=observations.git -c protocol.allow=never -c protocol.https.allow=always \
      -c http.followRedirects=false -c http.sslVerify=true -c transfer.fsckObjects=true \
      -c credential.helper= -c core.hooksPath=/dev/null \
      fetch --no-tags --no-recurse-submodules https://…/sam-<system>-observations.git \
      '+refs/heads/obs/*:refs/heads/obs/*'
```

The forced `+` follows a rewritten branch; the objects of the old commits stay, which is how `sam-verify` recognises it (`merge-base --is-ancestor`). **Do not prune objects** (`git gc --prune=now`): the last accepted commit must stay in the repository. `sam-verify` reads with `for-each-ref`, `cat-file`, `ls-tree` and `merge-base` only, under the same forced settings, `GIT_NO_REPLACE_OBJECTS=1` and `GIT_CONFIG_*` empty; a `refs/replace/` namespace in the repository cannot change what it reads.

## Git hardening (sam-publish)

Implemented in `collectors/common/collector_publish.pl` (binary `sam-publish`, built next to `sam-collect` by a configured `make collect`):

```text
sam-collect --telemetry --spool /var/lib/sam/spool          (sam-observe)
sam-publish --spool /var/lib/sam/spool --state /var/lib/sam/repo \
            --token $CREDENTIALS_DIRECTORY/token --key $CREDENTIALS_DIRECTORY/signing-key   (sam-publish)
```

The spool (`collectors/common/collector_spool.pl`) holds one entry: `snapshot.json` and `observe.json`, the observer's record of the run (host id, `generated_at`, schema and observer version, `complete`, the operations with their status, SHA-256 and size of the snapshot). The publisher checks the record and the digest; a mismatch (the observer is writing, or the spool was changed) publishes nothing. Exit codes: 0 published or nothing new, 1 rejected or failed (logged), 2 usage or configuration error.

git reads configuration from `/etc/gitconfig`, `~/.gitconfig`, the repository, includes and the environment, and several settings run programs or weaken TLS. The publisher therefore controls all of it:

- **Push only.** A bare repository (`STATE/repo.git`, created with `init --bare --template=`: no sample hooks); the commit is built with plumbing (`hash-object -w --no-filters`, `mktree` for `observations/<label>/{commit.json,snapshot.json}`, `commit-tree -S`, `update-ref`) and sent with `push --porcelain URL <commit>:refs/heads/obs/<label>`. No clone, no fetch, no checkout, no working tree, no remote in the configuration: nothing the server sends is checked out, and no filters, hooks or submodules run. The commit message is `sam-publish <host id> seq <n>`.
- **Sequence and parent.** `STATE/state.json` records `seq`, the commit, `generated_at` and the snapshot digest of the last successful push, written (through a rename) only after it. The next commit has `seq` + 1 and that commit as its parent. The same snapshot again is "nothing new"; a snapshot with an older `generated_at` is refused; an unreadable state stops the run (the parent is never guessed). A push the server rejects because it is not a fast-forward (the branch was rewritten, or another writer) stops the run and is logged; the publisher never fetches, merges or forces, and the state stays as it was. Before the push the commit is recorded in `STATE/pending.json` (and kept by `refs/sam/pending`). A refused push drops the record. A failed push (network, TLS, pin, token, a lost reply) leaves the outcome unknown: the next run first pushes **that same commit** again, which succeeds if the server already has it, and only then reads the spool. While the retry fails or is refused, nothing new is built. A record that does not follow `state.json` is dropped.
- **Bounded repository.** After a push the repository keeps only the pushed commit: it is written to `repo.git/shallow` and `git prune --expire=now` removes everything else, so the repository holds 6 objects however long the observer runs. The prune at the start of every run removes what failed attempts left. The server keeps the full history.
- **Environment.** Empty, plus `GIT_CONFIG_NOSYSTEM=1`, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_ATTR_NOSYSTEM=1`, `GIT_TERMINAL_PROMPT=0` (never prompt), `HOME=/nonexistent`, `LC_ALL=C`, `PATH=/usr/bin:/bin` and `TMPDIR=STATE/tmp`, the private directory of [Fixed environment](#binaries-arguments-and-paths) (signing hands the commit to `ssh-keygen` in a temporary file). git and `ssh-keygen` come from the platform's binary table by absolute path.
- **Forced settings** (command-line `-c`, which take precedence over every file): `http.sslVerify=true`, `http.sslCAInfo=<shipped CA>`, `http.pinnedPubkey=sha256//<key>`, `protocol.allow=never`, `protocol.https.allow=always`, `http.followRedirects=false`, `http.proxy=`, `credential.helper=`, `core.askPass=`, `core.hooksPath=/dev/null`, `core.fsmonitor=false`, `transfer.fsckObjects=true`, `gpg.format=ssh`, `gpg.ssh.program=<absolute ssh-keygen>`, `user.signingKey=<key file>`, `commit.gpgSign=true`, `user.name=sam-publish`, `user.email=sam-publish@<label>.invalid` (`publish_git_config/2`; the CA is written to `STATE/ca.pem` from the embedded bundle).
- **Host id, repository URL, CA and pin are compiled in.** `make collect OBSERVER_URL=... OBSERVER_HOST_ID=... OBSERVER_PIN=... OBSERVER_CA=...` runs `scripts/embed_observer_config.pl`, which validates the values and writes `build/observer_config_data.pl`; the binary links it (`collectors/common/observer_config.pl`). The file is per host and never committed, and it is linked only in the run that wrote it. Accepted: only `https://` URLs, without user, query, fragment or `/../`; pins in the curl format `sha256//<base64>`, several separated by `;` for a key change; a CA bundle of PEM certificates only (no key or other text, at most 64 KiB); `host:<label>`. Any error fails the build. The values cannot be changed on the host without replacing the binary; `sam-collect --version` shows them. A configured binary uses its host id and refuses another `--host-id`.
- **Credential.** A Forgejo token with write access to the observations repository only, one per host. It is passed through `GIT_CONFIG_COUNT`/`GIT_CONFIG_KEY_0`/`GIT_CONFIG_VALUE_0` (`http.extraHeader: Authorization: token <token>`), in the environment of the push only, never on the command line, where every local user can read it. The token file holds one token of letters, digits and `. _ -`. On systemd it comes from `LoadCredential=`. The signing key is handled the same way: `ssh-keygen -Y sign` reads it (`--key`); the publisher itself never reads it.

## Deployment

### Debian and NixOS (systemd)

The units are files, not text in this document: [deploy/systemd/](../../deploy/systemd/) (`sam-observe.service`, `sam-publish.service`, `sam-observe.timer`), shared by Debian and NixOS. The installation for each OS, the per-host steps (build, signing key, token, `allowed_signers`) and the rotation and decommissioning procedures are in [deploy/README.md](../../deploy/README.md). What the units enforce:

- `sam-observe`: `PrivateNetwork=yes`, `IPAddressDeny=any`, `RestrictAddressFamilies=AF_UNIX`; `DevicePolicy=closed` with read-only `DeviceAllow=` for block and NVMe devices; `CAP_SYS_RAWIO` only; spool group-readable (`sam-spool`); `RuntimeMaxSec=300`, small memory and task limits, idle I/O.
- `sam-publish`: `PrivateDevices=yes`, no capabilities; `IPAddressDeny=any` with `IPAddressAllow=` of the git server and name server from a drop-in; token and signing key through `LoadCredential=` (`%d`), never in the environment; the spool read-only.
- Both: `NoNewPrivileges`, `ProtectSystem=strict`, `ProtectHome`, `PrivateTmp`, the kernel and clock protections, `RestrictNamespaces`, `MemoryDenyWriteExecute`, `SystemCallFilter=@system-service`. `deploy/systemd/check-security.sh` gates the exposure score.

The deployment files are written to this specification but have not been run on a host yet; [deploy/README.md](../../deploy/README.md) lists what to verify.

**Device files need file permission as well as `DeviceAllow=`** (found on `k1`, issue #18): `DeviceAllow=` only lets the cgroup open a device, and `CAP_SYS_RAWIO` does not bypass file permissions. `/dev/nvme0` is `root:root 0600`, so `sam-observe` gets `Permission denied` even with the right `DeviceAllow=`. `deploy/systemd/99-sam-observe.rules` makes the NVMe controller readable (0640) for the group `sam-disk`, which only `sam-observe` is in (`SupplementaryGroups=` of the unit). The units use no membership of the `disk` group (raw write to every disk) or the `docker` group; both are root-equivalent on Debian. SATA and SCSI disks (`/dev/sd*`, `root:disk 0660`) get an ACL entry `g:sam-disk:r` from the same rules file (`RUN+=setfacl`, on every add and change event); the group `disk` keeps its access. The rule is untested: verify on a host with SATA disks (found on a NixOS host, issue #18).

To verify in #18: whether NVMe SMART needs `CAP_SYS_ADMIN` (the NVMe admin pass-through ioctl) or a read-write `DeviceAllow` (`char-nvme rw`) inside the sandbox, whether GNU Prolog binaries run under `MemoryDenyWriteExecute=yes` (they do on `k1` and `base42`: both push), and the exact `DeviceAllow` classes.

**AppArmor (Ubuntu and derivatives).** Some Ubuntu-based systems ship a profile for `/usr/bin/ssh-keygen` (`/etc/apparmor.d/ssh-keygen`, seen on Bianbu 3.0, riscv64) that lets it write only under `~/.ssh`, `/etc/ssh` and `/tmp/snapd*`. Signing then fails: `ssh-keygen -Y sign` must read the key from the credentials directory and write its signature next to git's temporary file in `STATE/tmp`. Such hosts need a local rule in `/etc/apparmor.d/local/ssh-keygen`, e.g. `/run/credentials/sam-publish.service/signing-key r,` and `/var/lib/sam/repo/tmp/** rw,` (to be verified with the deployment of #18). Debian has no such profile; FreeBSD has no AppArmor.

On NixOS the module `deploy/nixos/sam-observer.nix` installs the same units; its derivation (`package.nix`) embeds the store paths of the tools and the repository configuration.

### FreeBSD

Two cron jobs (no daemon runs, so no `rc.d` service; files in [deploy/freebsd/](../../deploy/freebsd/)) under the users `sam_observe` and `sam_publish`, serialized with `lockf -t 0`. `devfs.rules` gives the group `sam_observe` **read-write** access to the CAM nodes `/dev/xpt0` and `/dev/pass*` (verified on FreeBSD 14.3 with smartctl 7.5; read-only fails with "Permission denied"), and the NVMe controller nodes (`nvme*`, also verified). That is as powerful as root on the disks: whoever holds these nodes can send any ATA, SCSI or NVMe command to any disk, writes and secure erase included. The observer itself only runs `smartctl` with fixed read-only operations, but a compromised `sam_observe` is not limited to them. A root helper that runs `smartctl` with fixed arguments would narrow this; it is not built. The `operator` group is not used, since it can read every disk and more. FreeBSD has no equivalent of the systemd sandbox: no network namespace keeps `sam-observe` offline (a `pf` rule by user can), and GNU Prolog cannot use Capsicum. The isolation on FreeBSD is weaker, and the threat model says so.

## Assumptions and limits

- The kernel, `smartctl`, the other utilities, `git`, `libcurl`, the TLS library and the firmware are trusted to do what their documentation says. **The protocol model and its verification do not prove that OS utilities or hardware firmware are free of side effects.** Reading SMART data can wake disks; some USB bridges misbehave on pass-through; reading PCI configuration space has hung buggy hardware.
- Host keys are secret and one per host. A compromised host can still lie about itself: the design limits the damage to its own branch.
- The host clock is roughly right. The engine rejects future-dated snapshots and flags skew; it cannot detect a clock that is consistently slow within the tolerance.
- Collected data (serial numbers, MAC and IP addresses, mount points, host names) is confidential. Access to the observations repository must be restricted accordingly.

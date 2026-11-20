# Collector interface

Collectors observe the hardware and operating system of the machine they run on and turn what they see into a **canonical snapshot** ([canonical-model.md](canonical-model.md), schema 1.0). One program, `sam-collect`, implements the same logical interface for every platform: [Linux](../collectors/linux.md), [FreeBSD](../collectors/freebsd.md) and, minimally, [macOS](../collectors/macos.md).

```sh
sam-collect [--host-id host:NAME] [--telemetry [--interval SECONDS]] [--capture DIR | --replay DIR]
sam-collect --version | --help
```

Running it unattended on observed hosts, with the privileges SMART needs, is specified in [../security/remote-observer.md](../security/remote-observer.md); do not deploy it that way before #18 is done.

It prints one snapshot (JSON) on standard output and notes about failed commands on standard error. Build it with `make collect` (see [development.md](../development.md)); it is a native binary compiled with `gplc`, with the schema and validator of the engine linked in.

| Option | Meaning |
|---|---|
| `--telemetry` | also collect telemetry (SMART, temperatures, load, uptime, I/O and network counters) as `observations`; the snapshot then declares schema 1.1. Off by default: smartctl needs privileges and the data ages in minutes, the inventory in months. See [telemetry-model.md](telemetry-model.md) |
| `--interval SECONDS` | with `--telemetry`: the collection interval of the observations (`collection_interval_s`), from which freshness is derived. Without it the metric class default applies |
| `--host-id host:NAME` | Use this (declared) id for the host instead of one derived from its name. The components are named after it |
| `--capture DIR` | Also store the raw output of every command in `DIR`. This is the only thing the collector ever writes. It is how the parser test fixtures are recorded |
| `--replay DIR` | Run **no command**: read a directory written by `--capture` and produce the snapshot of the host it was captured on. Offline analysis and tests |

| Exit code | Meaning |
|---|---|
| 0 | Snapshot printed; every required command worked. Optional commands may have failed (standard error lists them) |
| 1 | Snapshot printed, but a *required* command failed (`uname`, the processor or memory source). Treat the snapshot as incomplete |
| 2 | Usage error, unsupported platform, no time or host identity, or the snapshot would be invalid. Nothing is printed on standard output |

## Layers

```text
allowlist ──▶ runner ──▶ parser ──▶ items ──▶ normalizer ──▶ snapshot ──▶ schema + model check
 (platform)   (common)   (platform, pure)      (common)
```

| File | Responsibility |
|---|---|
| `collectors/common/collector.pl` | The common logic: detect the platform, run the allowlist, parse, record failures |
| `collectors/common/collector_run.pl` | Command specs, the file allowlist, limits; runners `real`, `fixture(Dir)`, `capture(Dir)` |
| `collectors/native/collector_spawn.c` | Runs one program without a shell: absolute path, fixed environment, timeout, output limit; standard input; output into a file (linked through the gplc foreign interface) |
| `collectors/native/collector_sha256.c` | SHA-256 of a file, for the commit record of the spool (own implementation, see [development.md](../development.md#native-code)) |
| `collectors/common/observer_config.pl` | The configuration an observer binary embeds (host id, repository URL, CA, pin, binary paths): validation for `scripts/embed_observer_config.pl`, lookup |
| `collectors/common/collector_spool.pl` | The spool between `sam-collect --spool` and `sam-publish`: one entry, written through renames, checked by digest |
| `collectors/common/collector_publish.pl`, `scripts/publish_main.pl` | `sam-publish`: one signed commit per spool entry, pushed with git plumbing and forced settings ([security/remote-observer.md](../security/remote-observer.md#git-hardening-sam-publish)) |
| `src/observation_rules.pl`, `collectors/common/verify_observations.pl`, `scripts/verify_main.pl` | `sam-verify`, the engine side: the pure rules for accepting the head of a host's observation branch, and the program that reads the repository with git and `ssh-keygen` ([security/remote-observer.md](../security/remote-observer.md#the-engine-side-sam-verify)) |
| `collectors/common/collector_normalize.pl` | Items to entities, relationships and facts; unknown facts and their reasons |
| `collectors/common/collector_text.pl`, `_posix.pl`, `_bsd.pl` | Text tools; parsers shared by platforms (`uname`, mounts, `df`, `zpool`, NixOS containers; `sysctl` and `ifconfig` for the BSD family) |
| `collectors/common/collector_json.pl`, `collector_cli.pl` | Streaming JSON output; the command line |
| `collectors/linux/`, `collectors/freebsd/`, `collectors/darwin/` | Per platform: the allowlist and the parsers |
| `scripts/collect_main.pl` | Entry point of the binary |

A platform `<p>` (`linux`, `freebsd`, `darwin`) provides five predicates, prefixed `collector_<p>_`:

| Predicate | Meaning |
|---|---|
| `command(?Name, ?Spec, ?Required)` | The allowlist: a read-only command spec (`run(Bin, Args)`, a file read, a sequence; `collector_run.pl`) and whether the run needs it (`required`) or can do without (`optional`) |
| `binary(?Bin, ?Path)` | The absolute path of each program of the specs, candidates in order; no `PATH` lookup |
| `parse(+Name, +Lines, -Items)` | A **pure** function from the output of one command (a list of line atoms) to items. No I/O, so tests feed it captured output |
| `key_source(?Key, ?Name)` | Which command provides a host attribute; used to word the reason when it is unknown |
| `category(?Category, ?Names)` | Which commands enumerate a category (disks, network interfaces, ZFS pools, filesystems, containers) |

Adding a platform means writing these five and adding its name to `collector_platform/2`. Nothing else changes.

### Items

Parsers return `host(Key, Value)`, `cpu(Props)`, `memory(Props)`, `disk(Name, Props)`, `nic(Name, Props)`, `pool(Name, Props)`, `filesystem(Mount, Props)`, `filesystem_usage(Mount, Props)` and `container(Name, Props)`; `Props` is a list `Key=Value` of JSON values. Several items for the same entity (the `ip` link list, the address list and the wireless list all describe interfaces) are merged; the first value of a key wins. A parser reports only what the command printed. The normalizer, not the parser, decides what a missing key means.

## The canonical result

| Entity | Id | Relationship |
|---|---|---|
| `host` | `host:<name>`: the host name, lower-cased, characters outside `a-z0-9._-` replaced; or `--host-id` | |
| `cpu` | `cpu:<host>.cpu<N>` | `hosted_by` host |
| `memory` | `memory:<host>.mem` | `hosted_by` host |
| `disk` | `disk:<host>.<device>` | `hosted_by` host |
| `network_interface` | `network_interface:<host>.<name>` | `hosted_by` host |
| `storage` (ZFS pool) | `storage:<host>.<pool>` | `hosted_by` host |
| `storage` (filesystem) | `storage:<host>.fs-<mountpoint>`; `/` is `fs-root`, `/var/log` is `fs-var-log` | `hosted_by` host |
| `service` (container) | `service:<host>.<runtime>-<name>`, for example `jail-web`, `nixos-container-db` | `runs_on` host |

Everything is `observed` with source `collector:<platform>`, the collection time as timestamp and the command line(s) as provenance. Inventory facts carry no `collection_interval_s`: they are not periodic, so the engine never calls them stale (see [prolog-model.md](prolog-model.md)).

**Ids of components are provisional.** The model says an id belongs to the declared model and that an observed entity without a declared id is reported, not silently invented. The collector has no declared model, so it names components after the host and the kernel's device name (`disk:node-01.sda`). Identity facts (serial, WWN, MAC address) are recorded as attributes so that reconciliation against declared ids, in the system repository (#9), can map them. A device name is not stable across reboots and kernels; do not treat these ids as long-lived.

### Attributes

Names are the same on every platform; a platform that cannot provide one reports it as unknown.

| Entity | Attributes |
|---|---|
| host | `os_name`, `os_version`, `kernel_name`, `kernel_release`, `kernel_version`, `architecture`, `board_vendor`, `board_name`, `board_serial`, `kernel_modules` (list of names), `pci_devices` (list of objects), `gpu_present`, `gpus`, `gpu_vram_bytes`, the counts `disk_count`, `network_interface_count`, `zfs_pool_count`, `filesystem_count`, `container_count`, and `collection_errors`. Reported when available: `os_id`, `board_version`, `system_vendor`, `system_product` |
| cpu | `model`, `architecture`, `cores`, `threads`, `max_mhz`, `platform_data` |
| memory | `size_bytes`, `swap_bytes` |
| disk | `capacity_bytes`, `model`, `serial`, `wwn`, `transport`, `rotational`, `media` (`ssd`, `hdd`, `virtual`), `platform_data` |
| network_interface | `kind` (`ethernet`, `wifi`, `vpn`, `bridge`, `virtual`, `tunnel`, `loopback`, `other`), `mac`, `state`, `mtu`, `speed_mbps`, `addresses`, `platform_data` |
| storage, ZFS pool | `kind` = `zfs-pool`, `size_bytes`, `allocated_bytes`, `free_bytes`, `pool_state` |
| storage, filesystem | `device`, `fstype`, `options`, `mountpoints`, `size_bytes`, `used_bytes`, `available_bytes` |
| service, container | `runtime` (`nixos-container`, `jail`), `container_id`, `container_name`, `image`, `state`, `path` |

Sizes are exact bytes. `platform_data` keeps the original platform-specific data that normalization would lose (every `lscpu` field, the `geom` provider fields, the `ifconfig` flags and groups, the kernel's link type). The canonical fields are the common subset; consumers that need more read `platform_data`.

`pool_state` is the ZFS pool state as `zpool` prints it, not a health judgement; health and SMART data are telemetry observations, see [telemetry-model.md](telemetry-model.md).

## Failure and missing information

- **A command that fails provides nothing.** If it exits with a non-zero status, its output is not parsed, so a half-written or empty output can never read as "no GPU", "no disks" or "no modules".
- **Unknown, with the reason.** A host attribute or an expected component attribute that the run did not obtain is an `unknown` fact (no value) whose provenance says why: `lspci -mm -nn: not_found, command not found (exit status 127)` or `not reported by lscpu`, or `not collected on darwin`.
- **Counts distinguish "none" from "do not know".** `disk_count` is an observed `0` if the enumerating command ran and found nothing, and an unknown fact if no command of the category ran. Entities that could not be enumerated are not invented.
- **Errors are data.** Every failed command appears in the host fact `collection_errors` (command, kind, detail), with kinds `not_found`, `failed`, `timeout`, `oversize` and `unparsable`, and on standard error.
- **Required and optional.** Only a failure of a required command changes the exit code. ZFS, container runtimes, a PCI bus or DMI are optional: a machine without them is normal, but the gap is still recorded.

## Read-only guarantee

- Every command spec is fixed in the source (the allowlist). No input, host name or command output is ever put into an argument; the one exception, the device and type of `smartctl -d TYPE /dev/DEV`, come from `smartctl --scan` and must be a safe word, an existing node under `/dev` and a type of a fixed set (`collector_smart.pl`).
- No shell. GNU Prolog's `popen/3` and `exec/5` run `$SHELL -c` (the shell named by the environment), so programs are started by `collectors/native/collector_spawn.c`: `execve` with the absolute path of the platform's binary table, the environment `LC_ALL=C`, a fixed `PATH` and a private `TMPDIR` only (`/nonexistent` without a spool), standard input and error on `/dev/null`.
- Files of `/proc`, `/sys` and `/etc/os-release` are read by the collector itself, only paths of `collector_file_allowed/1`; a `*` never matches a name starting with a dot.
- Limits: 30 s per program (`smartctl` 60 s; `SIGTERM`, then `SIGKILL` after 5 s), 4 MiB of output per program or file, 4096 bytes per line (one string in the snapshot). A program killed by a limit gives no data.
- `tests/test_collector_pipeline.pl` holds the golden list of every spec (a change needs a security review), checks that no spec has a state-changing argument (SMART tests and settings, `zpool scrub`, `ip ... set`, `sysctl name=value`, ...) and that every program has an absolute path.
- The collector opens no network connection of its own and changes no configuration. Docker and podman containers are not listed: their sockets are root-equivalent.
- `--capture DIR` writes only into `DIR`.

## Platform differences

| | Linux | FreeBSD | macOS |
|---|---|---|---|
| `cores` of a cpu entity | per socket | all cores of the machine | all physical cores |
| cpu entities | one per socket if `lscpu` reports sockets, else one for all processors | one | one |
| memory size | `MemTotal` (usable) | `hw.physmem` (usable); `hw.realmem` in `platform_data` | `hw.memsize` |
| disks | `lsblk` | `geom disk list` | not collected |
| mainboard | DMI, or the device tree on ARM and RISC-V | SMBIOS through `kenv` | not collected |
| GPU memory | AMD only (`mem_info_vram_total`) | not collected | not collected |
| kernel modules | `lsmod` | `kldstat` | not collected |
| containers | nixos-container | jails | not collected |

The tables in the platform documents list every command and its limits.

## Known limits

- **GNU Prolog 1.5 cannot build an atom from about 16000 character codes** (`atom_codes/2` hangs), and `to_json/2` of pl_toolbox hangs on text of about that size. Command output is therefore never held as one atom, only as lines, and the snapshot is written piece by piece (`collector_json.pl`) with `to_json/2` for single values only.
- Timestamps are whole seconds; a fractional part is ignored.
- A host without `uname`, `date` and a host name cannot be collected (exit 2).
- Device-tree names and DMI strings are reported as the firmware gives them, including placeholders such as `To be filled by O.E.M.`.

## Tests

| What | Where |
|---|---|
| Parsers on captured and representative output, per platform | `tests/test_collector_linux.pl`, `tests/test_collector_bsd.pl` |
| Text tools, runner, JSON writer, regressions for the limits above | `tests/test_collector_common.pl` |
| The whole pipeline replayed on fixtures, unknown and failure handling, the allowlist, the knowledge base reading a collected snapshot | `tests/test_collector_pipeline.pl` |
| The compiled binary: fixture replay, collecting this machine, capture then replay is identical | `make collect-test` |
| Fixtures and their origin | `tests/fixtures/` and its README |

Platforms on which the full checks and the binary were run are listed in the platform documents.

## Telemetry (`--telemetry`)

With `--telemetry` the collector runs a second allowlist, per platform, `collector_<p>_telemetry_command/2`, and then `smartctl`: one `smartctl --scan --json`, and for every scanned device `smartctl --json -a -d TYPE /dev/DEV`. These commands are named `smart_scan` and `smart_<dev>`, so `--capture` and `--replay` store and read them like the others. All are optional; a failure is an entry in standard error, not a reason to stop, and the observation of every affected metric is `unknown` with the reason ([smartmontools.md](../collectors/smartmontools.md)).

Telemetry parsers return `obs(Target, Metric, Value)` items (`Target`: `host`, `cpu`, `disk(Dev)`, `nic(Name)`); `collectors/common/collector_observe.pl` resolves them to the entities of the same snapshot, builds the observations, and adds an unknown observation for every expected metric that is missing. Per platform: `collector_<p>_metric_source/2` (which command provides a metric, for the reason of an unknown one) and `collector_<p>_smart_alias/2` (which inventory disk a smartctl device reports on).

| Platform | Telemetry |
|---|---|
| Linux | `/proc/loadavg`, `/proc/uptime`, sysfs thermal zones and hwmon, `/proc/net/dev`, `/proc/diskstats`, smartctl |
| FreeBSD | `sysctl vm.loadavg kern.boottime`, `dev.cpu` and `hw.acpi.thermal` temperatures, `netstat -ibn`, `iostat -x -I`, smartctl |
| macOS | load and uptime only |

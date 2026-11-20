# Linux collector

Implements the [collector interface](../architecture/collector-interface.md) for Linux, in `collectors/linux/collector_linux.pl`. Everything it runs is read-only and runs as an unprivileged user.

## Commands

`Required` commands decide the exit code (see the interface document); a failed optional command is recorded and its facts are unknown. Programs run without a shell, by absolute path (`collector_linux_binary/2`: `/bin`, `/sbin` and `/usr/bin`, `/usr/sbin`, which also hold on merged-`/usr` systems; NixOS: the paths the observer build embeds, `OBSERVER_BINARIES`; a development build falls back to `/run/current-system/sw/bin`), with the environment `LC_ALL=C`, a fixed `PATH` and a private `TMPDIR`. Files are read directly by the collector, from the path allowlist of `collectors/common/collector_run.pl`; "read" below is not `cat`.

| Name | Spec | Required | Provides |
|---|---|---|---|
| `uname` | `uname -s`, `-r`, `-m`, `-v` | yes | kernel name, release, version, architecture |
| `os_release` | read `/etc/os-release`, else `/usr/lib/os-release` | | OS name (`PRETTY_NAME`, else `NAME`), `VERSION_ID`, `ID` |
| `cpu` | `lscpu` | yes | model, architecture, cores, threads, maximum frequency; all fields in `platform_data` |
| `memory` | read `/proc/meminfo` | yes | `MemTotal`, `SwapTotal` |
| `board` | read `/sys/class/dmi/id/{board_vendor,board_name,board_serial,board_version,sys_vendor,product_name}` | | mainboard and system identifiers (DMI) |
| `devicetree` | read `/proc/device-tree/model` (missing: empty) | | board name on ARM and RISC-V, which have no DMI |
| `pci` | `lspci -mm -nn` | | PCI devices, GPU present |
| `vram` | read `/sys/class/drm/card*/device/mem_info_vram_total` | | GPU memory of AMD cards |
| `disks` | `lsblk -b -d -n -P -o NAME,SIZE,ROTA,TYPE,MODEL,SERIAL,WWN,TRAN` | | physical and virtual disks |
| `nics` | `ip -d -o link show` | | interfaces: name, state, MTU, MAC, kind of device |
| `addrs` | `ip -o addr show` | | addresses per interface |
| `nic_speed` | read `/sys/class/net/*/speed` | | link speed in Mbit/s |
| `nic_wireless` | list `/sys/class/net/*/wireless` | | which interfaces are Wi-Fi |
| `modules` | `lsmod` | | loaded kernel modules |
| `mounts` | read `/proc/mounts` | | local filesystems |
| `df` | `df -k -P -l` | | size and usage of the local filesystems (`-l`: a hung network mount cannot block the run) |
| `zpool` | `zpool list -H -p -o name,size,allocated,free,health` | | ZFS pools |
| `nixos_container` | `nixos-container list` | | NixOS containers (names only) |

A glob file read (`*`) gives the lines as `path:content`, the format of `grep -H .`; a file that is missing or cannot be read is skipped, which is "not reported", not an error. Programs that are not installed give status 127 (`not_found`). Every program has a timeout (30 s, `smartctl` 60 s, then `SIGKILL` 5 s after `SIGTERM`: `timeout`) and an output limit (4 MiB: `oversize`); either gives no data. Docker and podman containers are not listed: the docker socket is root-equivalent (docs/security/remote-observer.md#excluded-operations).

## Privileges

All commands work for an unprivileged user, with these limits:

- `board_serial` (`/sys/class/dmi/id/board_serial`) is readable by root only. Without root it is unknown.
- `lspci` and `lsblk` print less (for example no serial numbers of some devices) without root on some systems; what is missing is unknown.

## What is derived

- **cpu.** `lscpu` prints `Socket(s)`, `Core(s) per socket` and `Thread(s) per core`. With a socket count there is one `cpu` entity per socket (`cores` per socket, `threads` = cores times threads per core). ARM and RISC-V kernels often print `-` or `0` for the socket count; then one entity stands for all processors, with `threads` = `CPU(s)` and `cores` from `Core(s) per socket`, or from `Core(s) per cluster` times `Cluster(s)`. A `0` is not data: `cores` is unknown. A `Model name` of `-` is unknown.
- **disks.** Only `TYPE` `disk` with a size above zero. `loop`, `ram` and `zram` devices, optical drives and empty placeholder devices (`nbd0`) are skipped. `media` is `ssd` for NVMe and for `ROTA=0`, `hdd` for `ROTA=1`, `virtual` for `virtio`. The rotational flag of USB bridges is unreliable, so a USB disk has no `media` (unknown).
- **network interface `kind`.** From what `ip -d` reports: `lo` is `loopback`, a wireless interface (`/sys/class/net/<if>/wireless`) is `wifi`, `tun`, `wireguard` and `ppp` are `vpn`, `bridge` is `bridge`, `ipip`, `gre`, `sit` and similar are `tunnel`, `veth`, `vlan`, `macvlan`, `bond`, `dummy` are `virtual`, a plain Ethernet link is `ethernet`. Anything else is `other`. `veth@if3` is named `veth` plus the label; only the part before `@` is the name.
- **filesystems.** Only filesystems on a block device (`/dev/...`, not `loop` or `ram`). Pseudo, memory-backed, network and ZFS filesystems are not listed (a ZFS pool is its own storage entity). A device mounted several times (bind mounts, Kubernetes volumes, btrfs subvolumes) is one filesystem, named after its shortest mountpoint, with all mountpoints in `mountpoints`.
- **GPU.** A PCI device of class `03xx` is a display controller. `gpu_vram_bytes` is the sum of `mem_info_vram_total` of the cards, which only AMD drivers provide. For NVIDIA, Intel and virtual GPUs it is unknown.

## Not collected

Per-DIMM memory data, NUMA topology, CPU caches (only in `platform_data` as `lscpu` prints them), per-sensor temperatures, LXC, LXD and systemd-nspawn containers, container state of `nixos-container`, Kubernetes pods, network counters, routes, USB devices, firmware versions.

## Requirements

`uname`, `cat`, `grep`, `tr`, `ls` and `df` from the base system. `lscpu` and `lsblk` from util-linux (`lsblk` needs the `WWN` and `TRAN` columns, which older versions lack (the command then fails and `disk_count` is unknown)), `ip` from iproute2 with `-d -o`, `lspci` from pciutils, `lsmod` from kmod, `zpool` from OpenZFS. Busybox variants of `lscpu` and `lsblk` print less or different output; what the parsers cannot read is unknown and the run reports `unparsable`.

## Verified on

Parsers were checked against real output of these systems; the binary was built and the full checks (`make check`, `make collect-test`) run on the ones marked "built".

| System | Architecture | Result |
|---|---|---|
| Debian 13 (virtual machine, container) | arm64 | output captured as a fixture (`tests/fixtures/linux-arm64-debian13`) |
| Debian 13 (laptop-class Intel machine) | amd64 | native run of the compiled binary: valid snapshot, exit 0; same result as replaying its capture |
| NixOS 26.05 (older Intel laptop) | amd64 | built in the prolog-utilities container with host networking: checks pass, snapshot valid |
| Armbian 25.2 (Pine64+, Cortex-A53) | arm64 | built in the container: checks pass, snapshot valid |
| Bianbu 3.0 (SpacemiT K1) | riscv64 | built natively with GNU Prolog 1.6.0: checks pass, snapshot valid. `lscpu` reports `Socket(s): 0` and `Core(s) per socket: 0`, handled as unknown |
| Ubuntu 24.04 (Cortex-A, 32-bit) | armv7 | built natively with GNU Prolog 1.6.0: `make collect-test` passes (fixture replays, real collection, replay equals collection). The unit tests (`make check`) do not load there, see the 32-bit note below |

### 32-bit machines (armv7)

GNU Prolog on a 32-bit machine has `max_integer` 2^28-1 (268435455), and a byte count of a disk or of the memory is larger. The collector reads such a number as a float, which is exact up to 2^53, and writes it as an integer (`500107862016`, not `5.0e11`). The schema validator (`src/jsonschema.pl`) accepts a float without fraction as `integer`. On 64-bit nothing changes. The helpers are `collector_number/2`, `collector_mul/3`, `collector_add/3` and `collector_whole/1` in `collectors/common/collector_text.pl`.

Not 32-bit safe: the Prolog model of ticket #5 (`kb_epoch/2` computes Unix seconds above 2^28) and the unit tests with literals larger than 2^28 (`tests/test_kb_load.pl`, parts of `tests/test_collector_*.pl`), so `make check` does not even load there. Run `make check` on a 64-bit machine; on armv7 use `make collect-test`.

## Telemetry (`--telemetry`)

| Command | Metrics |
|---|---|
| read `/proc/loadavg` | `load_average_1m`, `_5m`, `_15m` |
| read `/proc/uptime` | `uptime_seconds` |
| read `/sys/class/thermal/thermal_zone*/{type,temp}`, `/sys/class/hwmon/hwmon*/{name,temp*_input}` | `cpu_temperature`, `board_temperature` |
| read `/proc/net/dev` | `net_rx_bytes`, `net_tx_bytes`, `net_rx_errors`, `net_tx_errors`, `net_rx_dropped`, `net_tx_dropped` |
| read `/proc/diskstats` | `disk_read_bytes`, `disk_write_bytes`, `disk_io_busy_ms` |
| read `/proc/meminfo` | `memory_available_bytes` (`MemAvailable`), `swap_used_bytes` (`SwapTotal` - `SwapFree`) |
| `smartctl --scan --json`, `smartctl --json -a -d TYPE /dev/DEV` | SMART, see [smartmontools.md](smartmontools.md) |

Temperature sensors are classified by the chip name: `coretemp`, `k10temp`, `zenpower`, `x86_pkg_temp`, `cpu_thermal`, `soc_thermal` and similar are the CPU; `acpitz`, `pch_*`, `nct*`, `it87` and similar the mainboard. Other chips (nvme, wifi, gpu, battery) are ignored; the disk temperature comes from smartctl. The maximum of each class is reported. Readings outside -100 to 250 °C are dropped. Sectors in `/proc/diskstats` are 512 bytes. Parsers checked against real `/proc` output of Debian, NixOS, Armbian, Bianbu (riscv64) and Ubuntu (armv7) hosts.

The fixtures `tests/fixtures/linux-telemetry` and `linux-telemetry-nosmart` are synthetic (see their README entry).

The 32-bit limit applies to the Prolog model of #5 and to the health rules (Unix seconds above 2^28), not to the collector: the byte counters are handled as described above.

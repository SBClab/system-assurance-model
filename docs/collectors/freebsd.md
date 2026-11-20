# FreeBSD collector

Implements the [collector interface](../architecture/collector-interface.md) for FreeBSD, in `collectors/freebsd/collector_freebsd.pl`; the `sysctl` and `ifconfig` parsers are shared with macOS (`collectors/common/collector_bsd.pl`). Everything it runs is read-only. The reference capture was made as an unprivileged user.

## Commands

| Name | Spec | Required | Provides |
|---|---|---|---|
| `uname` | `uname -s`, `-r`, `-m`, `-v` | yes | kernel name, release, version, architecture |
| `os_version` | `freebsd-version -ku` | | OS name (`FreeBSD`), userland version, installed kernel version |
| `sysctl` | `sysctl -i hw.model hw.machine hw.machine_arch hw.ncpu hw.clockrate hw.physmem hw.realmem kern.smp.cores kern.smp.threads_per_core vm.swap_total` | yes | processor model, cores, threads, memory, swap |
| `board` | `kenv`, only the lines `smbios.*` (no other loader variable is kept) | | mainboard and system identifiers (SMBIOS) |
| `pci` | `pciconf -lv` | | PCI devices, GPU present |
| `disks` | `geom disk list` | | disks: size, model, serial, rotation |
| `nics` | `ifconfig -a` | | interfaces: state, MTU, MAC, addresses, media, groups |
| `modules` | `kldstat` | | loaded kernel modules |
| `mounts` | `mount -p` | | local filesystems |
| `df` | `df -k -P -l` | | size and usage of the local filesystems |
| `zpool` | `zpool list -H -p -o name,size,allocated,free,health` | | ZFS pools |
| `jails` | `jls -n jid name path` | | running jails |

`sysctl -i` ignores a name the kernel does not know instead of failing, so older and newer releases give what they have. Programs run without a shell, by absolute path (`collector_freebsd_binary/2`: the base system, `smartctl` from `/usr/local/sbin`), with `LC_ALL=C` and a fixed `PATH`, a timeout and an output limit (see [linux.md](linux.md#commands)). Podman containers are not listed (#18: the socket is root-equivalent).

## Evaluation of the commands in the ticket

- **`sysctl`**: used for the processor and memory. It has no socket count, so there is one `cpu` entity for the whole machine; `kern.smp.cores` is the total number of cores.
- **`pciconf -lv`**: used as is. `pciconf` prints the class as a code and text; the class code gives the common `class_id` (the first four hex digits), the subclass text the `class`.
- **`camcontrol devlist`**: not used. It lists only CAM devices (no NVMe `nda`/`nvd`, no memory disks) and no size, serial number or rotation rate. `geom disk list` has all of them for every disk driver, so that is the disk source.
- **`ifconfig -a`**: used for all interface data.

## What is derived

- **disks.** From `geom disk list`: `Mediasize` is the capacity, `descr` the model, `ident` the serial number, `lunid` the WWN. `rotationrate: 0` is `ssd`, a number above 0 is `hdd`, `unknown` leaves `media` unknown. `nda`/`nvd` devices are NVMe.
- **network interfaces.** `state` is `up` for `status: active` or `associated`, `down` for `no carrier`, otherwise the UP flag decides. `speed_mbps` is read from the `media:` line (`1000baseT`, `2500Base-T`, `10Gbase-T`). The `kind` comes from the interface groups the kernel reports: `lo` is `loopback`, `wlan` is `wifi`, `tun` is `vpn`, `bridge` is `bridge`, `epair`, `tap`, `vlan`, `lagg` are `virtual`, `gif`, `stf` are `tunnel`; a plain Ethernet interface is `ethernet`; `pflog`, `pfsync`, `enc` and the like are `other`. An `epair` reports a 10 Gbit/s media line; that is what the kernel says.
- **filesystems.** Only block devices; ZFS datasets are not listed (the pool is a storage entity), `devfs`, `procfs`, `nullfs` and the like are not block devices. A device mounted more than once is one filesystem.
- **jails.** Only running jails (`jls` lists nothing else). The state is `running`; the jail id is `container_id` and the root `path` is kept. bhyve virtual machines are not jails and are not collected.
- **GPU.** A PCI device of class `03xx` is a display controller. `gpu_vram_bytes` is unknown: FreeBSD has no generic interface for it.
- **memory.** `hw.physmem`, the memory the kernel can use. `hw.realmem` is kept in `platform_data`.

## Privileges

No command needs root. `kenv` shows SMBIOS data to every user. `jls` lists the jails visible to the caller; on a host that restricts it (`security.jail`), run the collector as root to see all of them.

## Not collected

Per-DIMM data, per-sensor temperatures, bhyve virtual machines, `vm-bhyve` and `bastille` metadata, GPU memory, CPU sockets and packages, network counters.

## Requirements

Base system tools only, plus `zpool` (OpenZFS) and `smartctl` (smartmontools) where installed. Developed against FreeBSD 14.3.

## Verified on

| System | Architecture | Result |
|---|---|---|
| FreeBSD 14.3 | amd64 | built natively with GNU Prolog 1.6.0: `make check` (173 tests), `make sam-test` and `make collect-test` pass; the real collection is a valid snapshot, exit 0. Real output of all commands (unprivileged user) is the basis of the sanitized fixture `tests/fixtures/freebsd-amd64-14.3` |

The collector itself has **not been compiled or run natively on FreeBSD** by the author of this document: the build there is done manually (`make collect`, GNU Prolog 1.5 or later and the pl_toolbox and pl_regexp libraries as described in [development.md](../development.md)). After building, run `make collect-test` on the FreeBSD machine: it replays all fixtures and collects the machine for real.

## Telemetry (`--telemetry`)

| Command | Metrics |
|---|---|
| `sysctl vm.loadavg kern.boottime`, `date -u +%s` | `load_average_*`, `uptime_seconds` (now minus boot time) |
| `sysctl -i dev.cpu hw.acpi.thermal` (the `*.temperature` lines) | `cpu_temperature` (`dev.cpu.N.temperature`, maximum), `board_temperature` (ACPI thermal zones; absent on many machines: unknown) |
| `netstat -ibn` | `net_rx_bytes`, `net_tx_bytes`, `net_rx_errors`, `net_tx_errors`, `net_rx_dropped` (the `<Link#N>` rows; counters are read from the end of the row because some interfaces have no address column; a `*` after the name, meaning down, is dropped) |
| `iostat -x -I` | `disk_read_bytes`, `disk_write_bytes` (kilobytes since boot times 1024), `disk_io_busy_ms` (seconds busy times 1000) |
| `sysctl -i hw.pagesize vm.stats.vm.v_free_count vm.stats.vm.v_inactive_count` | `memory_available_bytes` (free plus inactive pages); `swap_used_bytes` is not collected (unknown) |
| `smartctl --scan --json`, `smartctl --json -a -d TYPE /dev/DEV` | SMART, see [smartmontools.md](smartmontools.md) |

`smartctl` is in the `smartmontools` package (`/usr/local/sbin`) and needs root. No transmit-drop counter is available from `netstat -ibn`. Parsers checked against real FreeBSD 14.3 output.

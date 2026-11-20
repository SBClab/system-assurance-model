# Collector fixtures

Each directory holds the raw output of the commands of one collector run, in the format of `sam-collect --capture DIR`: `NAME.out` (standard output) and `NAME.status` (exit status) for every command of the platform's allowlist. `sam-collect --replay DIR` and the tests (`tests/test_collector_*.pl`) read them without running anything. A command with no `.out` file counts as not found (status 127).

| Directory | Origin |
|---|---|
| `linux-arm64-debian13/` | Captured: Debian 13, aarch64, in a container on a virtual machine (`sam-collect --capture`). No DMI, no ZFS, no container runtime, a VM's PCI bus. The host name is the container id |
| `freebsd-amd64-14.3/` | Captured from a FreeBSD 14.3 amd64 machine, then **sanitized by hand**: host and pool names, MAC and IP addresses (replaced by documentation ranges, RFC 5737 and RFC 7042), serial numbers, SMBIOS identifiers and jail names. The network interface list is cut down and the `wlan0` block is composed from the documented `ifconfig` format. Mounts, usage, jails and disks are shortened. PCI, sysctl, kldstat and uname output are as captured |
| `linux-minimal/` | Written by hand: only the commands every Linux run needs; all others are "not found". Tests failure handling |

The `docker` and `podman` outputs of the first captures were deleted with those commands (#18).

Fixtures must never contain real host names, addresses, serial numbers or other production facts. Capture on a test machine, or sanitize and review every file before adding it.

To add a platform or architecture: run `sam-collect --capture tests/fixtures/<name>` on it, sanitize, and add a replay test.

## Telemetry fixtures

`linux-telemetry/` and `linux-telemetry-nosmart/` extend the inventory of `linux-arm64-debian13` for `sam-collect --telemetry` (the inventory of `linux-telemetry` is replaced by four disks, `sda`, `sdb`, `nvme0n1`, `sdc`). **Synthetic**: the `/proc` and `/sys` files have the real format (checked against captured output of several hosts) with invented values; the `smartctl` JSON follows the documented smartmontools 7.x structure with invented models and serial numbers (`SN-...`). `sdb` has reallocated and pending sectors (degraded), `nvme0` is a healthy NVMe, `sdc` is not listed by the scan. `linux-telemetry/meminfo.out` (memory telemetry, #18) is a copy of its `memory.out`; `linux-telemetry-nosmart/` has none, so its memory metrics are unknown. `linux-telemetry-nosmart/` is the same without the `smart_*` outputs (smartctl not installed).

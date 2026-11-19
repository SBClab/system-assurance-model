# macOS collector

A minimal implementation of the [collector interface](../architecture/collector-interface.md), in `collectors/darwin/collector_darwin.pl`. macOS is not a target of the inventory work; it exists so that the collector runs on the machines the engine is developed on. It shares the `sysctl` and `ifconfig` parsers with FreeBSD.

| Name | Command line | Required | Provides |
|---|---|---|---|
| `uname` | `uname -s; uname -r; uname -m; uname -v` | yes | kernel name, release, version, architecture |
| `sw_vers` | `sw_vers` | | OS name, version and build |
| `sysctl` | `sysctl -i hw.model hw.machine machdep.cpu.brand_string hw.physicalcpu hw.logicalcpu hw.memsize` | yes | processor model, cores, threads, memory, machine model (`system_product`) |
| `nics` | `ifconfig -a` | | network interfaces |
| `ports` | `networksetup -listallhardwareports` | | which interfaces are Wi-Fi |

Everything else (mainboard, PCI, GPU, kernel extensions, disks, filesystems, ZFS, containers) is an `unknown` fact with the reason `not collected on darwin`, never absent. `utun*` interfaces are `vpn`.

Verified: the compiled binary collects an Apple-silicon (arm64) Mac; `make collect-test` passes. macOS on Intel (amd64) uses the same code but was not run.

## Telemetry (`--telemetry`)

Load averages and uptime only (`sysctl vm.loadavg kern.boottime; date -u +%s`). Temperatures, counters and SMART are not collected: macOS has no read-only command for them that this collector can rely on. Every expected metric that is missing is an `unknown` observation with the reason `not collected on darwin`.

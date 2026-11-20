# Telemetry model

Hardware health changes by the minute; the inventory changes by the month.
Telemetry is therefore modelled apart from the inventory: **observations**,
a list of their own in the snapshot (schema 1.1, [canonical-model.md](canonical-model.md)).
An observation says: this metric of this component had this value at this time,
according to this source. Nothing in it is a verdict. Verdicts (healthy,
degraded, ...) are derived by the Prolog rules ([hardware-health.md](../policies/hardware-health.md))
from observations and the time.

- Schema: `observations` in [`schemas/infrastructure.schema.json`](../../schemas/infrastructure.schema.json) (`observation`, `known_observation`, `unknown_observation`).
- Metric registry: `src/telemetry.pl` (`telemetry_metric/5`).
- Semantic checks: `src/snapshot.pl` (`snapshot_observation_errors/4`).
- Collection: `sam-collect --telemetry` ([smartmontools.md](../collectors/smartmontools.md), [linux.md](../collectors/linux.md), [freebsd.md](../collectors/freebsd.md)).
- Rules: `prolog/generic/kb_health.pl`, loaded by `src/kb_load.pl` ([prolog-model.md](prolog-model.md)).
- Example with every state: [`examples/telemetry-storage-health.json`](../../examples/telemetry-storage-health.json).

## Observation

```json
{
  "host_id": "host:node-01",
  "component_id": "disk:node-01.sda",
  "metric": "temperature",
  "value": 42,
  "unit": "celsius",
  "status": "observed",
  "source": "collector:linux",
  "observed_at": "2026-11-17T10:00:00Z",
  "collection_interval_s": 300,
  "provenance": "smartctl --json -a -d sat /dev/sda"
}
```

| Field | Required | Meaning |
|---|---|---|
| `host_id` | yes | The host (an entity of type `host` of the snapshot) the component belongs to |
| `component_id` | yes | The entity observed: a disk, cpu, network interface or the host itself. It must exist in the snapshot and have the type that the registry gives the metric |
| `metric` | yes | An identifier of the registry, below |
| `value` | known | A number, boolean, string or object; its type is fixed by the registry. **Absent** when the status is `unknown` |
| `unit` | known | The unit of the registry (`celsius`, `bytes`, ...). Optional for an unknown observation |
| `status` | yes | `observed`, `derived`, `assumed` or `unknown` (not `declared`: telemetry is not a statement of intent) |
| `source` | yes | Who made the observation (`collector:linux`) |
| `observed_at` | yes | UTC time of the observation. Never defaulted |
| `collection_interval_s` | no | Seconds between collections; the freshness threshold is derived from it |
| `provenance` | yes | The command, or why the value is unknown |
| `quality` | no | `high`, `medium`, `low`; absent means unspecified |

The example of the ticket has `"quality": "observed"`. In this model `status` carries that word, as for every assertion of the canonical model, and `quality` remains a confidence.

An **unknown observation** has no `value` (the schema rejects one that has a value, and a known one without), and `provenance` says why: `smartctl --scan --json: not_found, command not found (exit status 127)`, `Smartctl open device: /dev/sda [SAT] failed: Permission denied`, `not listed by smartctl --scan --json`. A metric that could not be observed is recorded as unknown, not left out and never replaced by a placeholder.

## Metrics

Units, value types and the component type are fixed by the registry so that two collectors cannot report the same thing differently. The semantic check rejects a metric that is not in the registry, a unit that differs, a value of the wrong type and a component of the wrong type.

| Metric | Component | Unit | Value | Kind | Source |
|---|---|---|---|---|---|
| `smart_passed` | disk | none | boolean | state | SMART overall health (`smart_status.passed`) |
| `smart_raw` | disk | json | object | raw | the whole smartctl JSON, see below |
| `temperature` | disk | celsius | number | gauge | `temperature.current` |
| `power_on_hours` | disk | hours | integer | gauge | `power_on_time.hours` |
| `reallocated_sectors` | disk | count | integer | gauge | ATA attribute 5, raw value |
| `pending_sectors` | disk | count | integer | gauge | ATA attribute 197 |
| `uncorrectable_sectors` | disk | count | integer | gauge | ATA attribute 198 |
| `nvme_critical_warning` | disk | bitmask | integer | state | NVMe health log |
| `nvme_available_spare` | disk | percent | integer | gauge | NVMe health log |
| `nvme_percentage_used` | disk | percent | integer | gauge | NVMe health log |
| `nvme_media_errors` | disk | count | integer | counter | NVMe health log |
| `disk_read_bytes`, `disk_write_bytes` | disk | bytes | integer | counter | `/proc/diskstats`, `iostat -x -I` |
| `disk_io_busy_ms` | disk | milliseconds | integer | counter | time the device was busy |
| `cpu_temperature` | cpu | celsius | number | gauge | maximum over the CPU sensors |
| `board_temperature` | host | celsius | number | gauge | maximum over the mainboard / ACPI thermal sensors |
| `load_average_1m`, `_5m`, `_15m` | host | load | number | gauge | CPU load |
| `uptime_seconds` | host | seconds | integer | gauge | |
| `memory_available_bytes` | memory | bytes | integer | gauge | Linux `MemAvailable`, FreeBSD free plus inactive pages |
| `swap_used_bytes` | memory | bytes | integer | gauge | Linux `SwapTotal` - `SwapFree`; not collected on FreeBSD |
| `net_rx_bytes`, `net_tx_bytes` | network_interface | bytes | integer | counter | |
| `net_rx_errors`, `net_tx_errors`, `net_rx_dropped`, `net_tx_dropped` | network_interface | count | integer | counter | |

A **gauge** is the value at `observed_at`. A **counter** is cumulative since boot (or since the device was reset): a rate (I/O load, network throughput) is the difference of two observations divided by the difference of their times, which needs two snapshots; the collector does not compute it. A **state** is a verdict the device itself reports.

Mapping to the model: there is no mainboard entity (entity types are fixed), so mainboard temperature is a metric of the host. CPU sensors are not mapped to a socket: the maximum is attributed to every `cpu` entity of the host. Interfaces and disks without an inventory entity (partitions, loop devices) are not reported.

## Raw source data

The normalized metrics are what rules use; the raw data is what an operator needs when a rule fires or a normalization turns out wrong. `smart_raw` is an observation like any other (same identity, time and source) whose value is the complete smartctl JSON document, kept unchanged apart from what the reader normalizes (a newline in a string becomes a space). It is not loaded into the Prolog KB (`kb_obs_raw/3` records that it exists). A failed smartctl call (permission denied) also keeps its JSON, which holds the reason in `smartctl.messages`.

## Freshness

An observation is **stale** when, at the evaluation time (`generated_at` of the snapshot), it is older than its threshold. The threshold is two collection intervals when `collection_interval_s` is given (one missed run is tolerated), otherwise a default per metric class: **15 minutes** for gauges and counters of the system and the disk temperature, **1 day** for SMART attributes and verdicts. A stale value is kept and marked, never dropped and never treated as current: see [hardware-health.md](../policies/hardware-health.md). The age is computed by the rules, not stored, so the same snapshot judged later is judged correctly.

When a component has several observations of one metric (snapshots merged), the newest decides, including a newer `unknown`.

## Missing information

- No observation of a metric (**absent**) and an observation recorded as **unknown** are both "not known"; neither is ever evidence of health.
- The collector writes an unknown observation for every metric it expects but could not read, with the reason. Expected: the load averages, uptime and board temperature of the host, the temperature of each cpu, available memory and swap in use of the memory, SMART verdict, temperature and power-on hours of each disk, the byte counters of each interface.
- A collected snapshot declares schema 1.1 only when it has observations; a snapshot without `--telemetry` stays 1.0. A 1.0 snapshot with an `observations` list is rejected.

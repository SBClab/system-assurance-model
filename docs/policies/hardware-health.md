# Hardware health policy

How observations ([telemetry-model.md](../architecture/telemetry-model.md)) become a health state. Implemented in `prolog/generic/kb_health.pl`, tested in `tests/test_telemetry.pl`.

## States

| State | Meaning |
|---|---|
| `healthy` | The key metric is **current** and every judged current observation is within its limits |
| `degraded` | A current observation is beyond its degraded limit: act soon (replace the disk, check the cooling) |
| `critical` | A current observation is beyond its critical limit, or the device itself reports failure |
| `stale` | An observation that has a limit is older than its freshness threshold, and nothing worse is current: the last known value may no longer hold |
| `unknown` | The key metric is unknown (could not be read) or absent (never observed) |

Precedence: critical, degraded, stale, healthy, unknown. A current bad value outranks staleness; a stale value outranks a healthy one; a component is `healthy` only through a current key metric. **Missing observations never imply healthy hardware**: a disk with no SMART data is `unknown`, a disk whose last good reading is two days old is `stale`.

Components with a health model and their key metric: disk (`smart_passed`), cpu (`cpu_temperature`), host (`board_temperature`). A host without a readable board sensor (a virtual machine) is therefore `unknown`, which is the honest answer.

## Freshness thresholds

| Metric class | Without `collection_interval_s` | With it |
|---|---|---|
| SMART attributes and verdicts (`smart_*`, `power_on_hours`, `reallocated_sectors`, `pending_sectors`, `uncorrectable_sectors`, `nvme_*`) | 1 day | 2 × interval |
| everything else (temperatures, load, counters, uptime) | 15 minutes | 2 × interval |

Age is the evaluation time (`generated_at`) minus `observed_at`. The newest observation of a component and metric decides; a newer `unknown` replaces an older value. The generic fact rule of #5 (`kb_is_stale/2`, 2 × interval, never stale without an interval) still governs inventory attributes; it is a different thing, a static fact has no default threshold.

## Limits

| Metric | Degraded | Critical |
|---|---|---|
| `smart_passed` | | `false` |
| `nvme_critical_warning` | | any bit set |
| `reallocated_sectors`, `pending_sectors`, `uncorrectable_sectors`, `nvme_media_errors` | at least 1 | |
| `nvme_percentage_used` | 90 and over | 100 and over |
| `nvme_available_spare` | below 20 % | below 10 % (the usual device threshold) |
| `temperature` (disk) | 55 °C and over | 65 °C and over |
| `cpu_temperature` | 85 °C and over | 95 °C and over |
| `board_temperature` | 70 °C and over | 85 °C and over |

Load averages, uptime and the I/O and network counters have no limit: a load of 8 is normal on 64 cores and a problem on 2, and a counter needs a rate. They are collected for rules and reports that know the machine.

A system repository can set **stricter** limits in `validation/thresholds.json` ([repositories.md](../architecture/repositories.md#validation-profiles-and-thresholds)): lower values for the high limits, higher values for `nvme_available_spare`. `sam validate system` rejects a looser limit and a metric without an engine limit.

## Hardware-specific limits of these thresholds

The thresholds are generic defaults. They are wrong for some hardware, and no rule can know which:

- **Temperatures** differ by model. A hard disk is specified to about 60 °C, a data-centre SSD to 70 to 85 °C, a consumer NVMe drive throttles near 70 to 80 °C and idles at 30 to 45 °C. A laptop CPU runs at 90 °C under load by design; a server CPU does not. The sensors differ too: `x86_pkg_temp`, `coretemp` and `k10temp` report the package or core temperature, a board sensor (`acpitz`) is whatever the firmware chooses. On ARM boards the thermal zone is the SoC. Use the example thresholds as a starting point; a system repository can make them stricter for its hardware (`validation/thresholds.json`). Looser limits for a known hot model need a per-model rule, which does not exist yet.
- **The sensor maximum** is reported for the whole host; a socket-specific limit cannot be applied.
- **Reallocated sectors**: SMART attribute 5 is a vendor attribute. Most drives count remapped sectors in the raw value; some vendors pack other data in it, and SSDs report remapped blocks. "Any" is a conservative reading; a drive that has remapped 1 sector years ago and been stable is `degraded` forever. A rule that looks at growth needs two observations.
- **Pending and uncorrectable sectors** (197, 198) are the strongest generic predictors of failure and also the least standardized across vendors.
- **`smart_passed`** is the drive's own opinion. Drives fail without ever setting it, so `healthy` means "no evidence of failure", never "will not fail".
- **NVMe** values are standardized (percentage used can exceed 100); `available_spare` thresholds are per drive (`available_spare_threshold` is kept in `smart_raw`, not used).
- **RAID and USB bridges** may hide the disks or report the controller's data (see [smartmontools.md](../collectors/smartmontools.md)).
- **Virtual machines and containers** usually have no SMART data and no sensors: their disks and hosts are `unknown`.
- Two observations in a snapshot may have been taken at slightly different moments (the commands run one after the other); this is not corrected.
- Time is the clock of the collecting host. A host with a wrong clock produces wrong ages.

## Example

[`examples/telemetry-storage-health.json`](../../examples/telemetry-storage-health.json) holds one disk of each state. `kb_degraded_storage/2` answers the storage scenario of the ticket:

```prolog
?- kb_load_file('examples/telemetry-storage-health.json', []).
?- kb_degraded_storage(Disk, State).
Disk = 'disk:node-01.degraded', State = degraded ;
Disk = 'disk:node-01.critical', State = critical.
?- kb_health_reason('disk:node-01.degraded', Metric, Severity).
Metric = reallocated_sectors, Severity = degraded.
```

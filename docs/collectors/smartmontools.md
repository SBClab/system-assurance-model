# smartmontools collector

Storage health comes from `smartctl` (smartmontools 7.x, JSON output). It runs
only with `sam-collect --telemetry` ([telemetry-model.md](../architecture/telemetry-model.md));
the code is `collectors/common/collector_smart.pl` (same for every platform)
and `collectors/common/collector_jsonparse.pl`.

## Commands

| Command | Purpose |
|---|---|
| `smartctl --scan --json` | the devices smartctl knows, with their `-d` type (`sat`, `nvme`, `scsi`, ...) |
| `smartctl --json -a -d TYPE /dev/DEV` | one per scanned device: identity, health verdict, attributes, logs |

Both are read-only; no self-test is started (`-t` is never used, and a test checks that no telemetry command can write or escalate). `DEV` and `TYPE` come from the scan output and are used only if they consist of letters, digits, `_` and `,`, so that a device name cannot inject a shell command. The collector never uses `sudo`.

## Privilege

smartctl must open the device: normally root, or membership of the group that owns the device nodes (`disk` on Linux, `operator` on FreeBSD) with a suitable capability. Run `sam-collect --telemetry` as that user. Without the privilege smartctl prints `Smartctl open device: /dev/sda [SAT] failed: Permission denied` in `smartctl.messages`; the collector records every SMART metric of that disk as **unknown** with this text as the reason. It does not fail: the inventory and the system telemetry are still collected.

## Exit status

smartctl returns a bit mask: 1 command line error, 2 device could not be opened, 4 SMART command failed, 8 disk failing, 16 prefail attribute below threshold, 32 attribute was below threshold in the past, 64 error log has errors, 128 self-test log has errors. A set bit still comes with a JSON document, so statuses 1 to 125 are accepted and parsed; the verdict is read from the document, not from the status. Statuses 126 and 127 (not executable, not found) and a failure of `--scan` are collection errors.

## Normalization

| From the JSON | Metric |
|---|---|
| `smart_status.passed` | `smart_passed` (boolean) |
| `temperature.current` | `temperature` |
| `power_on_time.hours` | `power_on_hours` |
| `ata_smart_attributes.table[]`, `id` 5 / 197 / 198, `raw.value` | `reallocated_sectors` / `pending_sectors` / `uncorrectable_sectors` |
| `nvme_smart_health_information_log` `critical_warning`, `available_spare`, `percentage_used`, `media_errors` | `nvme_critical_warning`, `nvme_available_spare`, `nvme_percentage_used`, `nvme_media_errors` |
| the whole document | `smart_raw` |

Only attributes with a vendor-independent meaning are normalized. Other attributes (wear leveling, ECC, end-to-end error) have vendor-specific scales and stay in `smart_raw`.

A value of the wrong type (`"passed": "yes"`, `"current": "hot"`, a fractional `hours`) is dropped: the metric is then unknown, never converted. Output that is not exactly one JSON object (a truncated document, text from a broken tool, trailing garbage) is a parse failure: `unparsable` in `collection_errors` and every SMART metric of the disk unknown. A device without SMART (card reader, some RAID and USB bridges) gives a valid document without `smart_status`; its metrics are unknown too.

## Mapping a device to the inventory

| Platform | Rule |
|---|---|
| Linux | `/dev/sda` is the inventory disk `sda`; the controller `/dev/nvme0` reports on its namespaces `nvme0n1`, `nvme0n2` |
| FreeBSD | `ada0`, `da0` as is; the controller `nvme0` reports on `nda0` or `nvd0` |

A disk the scan does not list gets unknown metrics with the reason `not listed by smartctl --scan --json`; a scanned device with no inventory disk is not reported. Disks behind a hardware RAID controller need `-d megaraid,N` or similar, which the scan may not offer: they appear as unknown. This is a limit, not a verdict.

## Reader

`smartctl --json` prints tens of kilobytes. pl_toolbox needs the text as one atom, and GNU Prolog 1.5 hangs creating atoms of about 16000 characters (see [development.md](../development.md)); `collector_jsonparse.pl` therefore reads the lines as a code list. Strings become atoms, as in pl_toolbox. The result is kept as `smart_raw`. The reader understands the JSON that smartctl prints (escapes, `\u` below 256, numbers, nesting); it is not a general validator.

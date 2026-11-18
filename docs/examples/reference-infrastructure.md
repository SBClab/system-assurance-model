# Reference infrastructure fixture

Small synthetic snapshot of a three-host lab, used by the engine's tests for the schema validator, the CLI (#4), the Prolog knowledge base (#5) and health rules (#7). It contains no production facts, real hostnames or IP addresses.

| File | Content |
|---|---|
| [`examples/reference-infrastructure.json`](../../examples/reference-infrastructure.json) | Baseline, `generated_at` 2026-11-17T12:00:00Z |
| [`examples/reference-infrastructure-failure.json`](../../examples/reference-infrastructure-failure.json) | Same entity ids, `generated_at` 12:30:00Z, rack `lab-r1` failed |
| [`tests/test_reference_fixtures.pl`](../../tests/test_reference_fixtures.pl) | Checks both fixtures (see "Expected validation results") |

Both are schema 1.0 snapshots (see [canonical-model.md](../architecture/canonical-model.md)): 32 entities and 47 relationships each (budget: 40 and 100). The fixtures are where the engine ends: adopting them as the model of `sam-test1` and acceptance scenarios in `sam-acceptance_tests` are separate work.

## Topology

```text
site:lab
├── rack:lab-r1   (failure domain 1)
│   ├── host:node-01   disk0 (healthy), disk1 (unknown), etcd-1, postgresql-primary
│   └── host:node-02   disk0 (degraded), etcd-2, monitoring
└── rack:lab-r2   (failure domain 2)
    └── host:node-03   disk0 (stale), etcd-3, postgresql-replica
network:lab-lan connects all three NICs
```

Each host has `cpu:<host>.cpu0`, `memory:<host>.mem`, `network_interface:<host>.nic0` and `storage:<host>.tank` (ZFS pool), all `hosted_by` the host. `node-01` has a second disk, `disk:node-01.disk1`.

## Services

| Service | Runs on | Notes |
|---|---|---|
| `cluster:k8s` | members: the three hosts | `service:k8s-control-plane` `runs_on` the cluster |
| `cluster:etcd` | members: `service:etcd-1`..`3` | one member per host |
| `service:postgresql-primary` | `host:node-01` | `replicates_to` the replica |
| `service:postgresql-replica` | `host:node-03` | |
| `service:monitoring` | `host:node-02` | target of every `monitored_by` |

## Failure domains

Two racks. Rack `lab-r1` holds two of the three etcd members, so losing it loses etcd quorum. That is a property of the topology, not an inconsistency in the data; the failure fixture plays it out.

## Dependencies

- `service:k8s-control-plane` `depends_on` `cluster:etcd`
- `service:postgresql-primary` `depends_on` `storage:node-01.tank`; the replica on `storage:node-03.tank`
- `depends_transitively` of the control plane is `cluster:etcd`. The rest of the chain (members → hosts → racks) is not `depends_on`: it comes from containment, placement and quorum in the failure-impact rules ([prolog-model.md](../architecture/prolog-model.md)).

## Deliberate inconsistencies (observation cases)

The cases are encoded with the model's own mechanisms, not new statuses. `status` stays epistemic.

| Case | Entity, attribute | Encoding |
|---|---|---|
| Healthy | `disk:node-01.disk0` `smart_health` | `observed`, value `healthy`, fresh |
| Degraded | `disk:node-02.disk0` `smart_health` | `observed`, value `degraded`, fresh |
| Stale | `disk:node-03.disk0` `smart_health` | `observed`, value `healthy`, but timestamp 3 hours before `generated_at` with `collection_interval_s` 300 |
| Unknown | `disk:node-01.disk1` `smart_health` | `status: unknown`, no `value` (smartctl not available) |
| Absent | `service:postgresql-replica` | no `monitored_by` relationship. Absent is not healthy |

Provisional until #7: a fact is stale when `generated_at` minus its `timestamp` exceeds 2 × `collection_interval_s`, and the health values are `healthy` and `degraded`.

## Failure scenario

`reference-infrastructure-failure.json`: the observer reports `host:node-01` and `host:node-02` `reachable = false` (observed 12:29). Services on them (`etcd-1`, `etcd-2`, `postgresql-primary`, `monitoring`) and the control plane carry `state` facts with `status: unknown` and no value: not observable, which is not the same as down. `etcd-3` and `postgresql-replica` are observed `running`. The SMART facts of the disks were collected at 12:29 and are current at 12:30; only `disk:node-03.disk0` (09:00) is stale.

Expected impact (derivation is tested in `tests/test_kb_impact.pl`):

- etcd quorum lost: 2 of 3 members in the failed rack
- Kubernetes control plane lost (depends on etcd)
- PostgreSQL primary lost; the replica survives in `rack:lab-r2` but nothing promotes it
- monitoring lost (runs on `node-02`), so the remaining observations come from the observer only

## Expected validation results

Checked now, by `tests/test_reference_fixtures.pl` in `build/check` and CI:

- both fixtures pass `schema_validate/3` and `snapshot_validate/3` (no errors)
- both have exactly the same entity ids; ids are `<type>:<name>` and unique
- within the size budget
- topology: three hosts, two racks, both clusters, PostgreSQL pair; every host in a rack, in `cluster:k8s` and monitored
- the healthy, degraded, stale and unknown cases are present and distinguishable; the replica is not monitored
- failure fixture: reachability and `state` facts as described above

Checked by the knowledge base tests (#5, `tests/test_kb_*.pl`):

- `kb_affected_by_failure` for `rack:lab-r1` returns the impact above; stale and unknown facts are not treated as healthy; the replica is reported as missing monitoring

Expectations for later tickets (to become tests there):

- #7: health states derived from the five cases above (healthy, degraded, stale, unknown, absent)

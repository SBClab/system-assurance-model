# Prolog knowledge base

GNU Prolog reasons over the [canonical model](canonical-model.md): a validated snapshot is translated into facts, and generic rules answer questions about topology, dependencies, failure impact and the quality of the information. The rules are generic. System-specific facts and policies live in the system repositories (see [repositories.md](repositories.md)); the engine reads them and never embeds them.

| File | Responsibility |
|---|---|
| `src/kb_load.pl` | Snapshot-to-facts adapter, fact declarations, timestamp conversion |
| `prolog/generic/kb_topology.pl` | Inventory, placement, failure domains, dependencies |
| `prolog/generic/kb_impact.pl` | Failure impact |
| `prolog/generic/kb_observation.pl` | Unknown, stale and missing information |
| `tests/test_kb_*.pl` | Tests on the [reference fixtures](../examples/reference-infrastructure.md) |

All predicates are prefixed `kb_` (GNU Prolog has no modules). The KB holds **one snapshot at a time**; loading replaces the previous one.

## Fact representation

Canonical ids are kept verbatim as atoms (`'service:postgresql-primary'`), so identity is never lost or re-derived.

| Fact | Meaning |
|---|---|
| `kb_snapshot_time(Epoch)` | `generated_at`, the evaluation time for freshness |
| `kb_entity(Id, Type)` | An entity |
| `kb_relationship(Type, From, To, Status)` | A relationship in the direction of the snapshot; `Status` is its assertion status |
| `kb_attr(Id, Attr, Value, Status, Epoch, Interval)` | A known fact. `Interval` is `collection_interval_s`, or `none` |
| `kb_attr_unknown(Id, Attr, Epoch)` | A fact with status `unknown`. It has no value argument, so a placeholder cannot be mistaken for one |

`Epoch` is seconds since 1970-01-01T00:00:00Z (a fractional part of a timestamp is dropped). Source, provenance and quality are **not** loaded; a consumer that needs them goes back to the snapshot (to be extended with #7 where health depends on quality).

Load with:

```prolog
?- kb_load_file('examples/reference-infrastructure.json', Errors).   % Errors == [] when loaded
?- kb_load_snapshot(Snapshot).   % an already parsed snapshot that passed snapshot_validate/3
```

`kb_load_file/2` validates structure and semantics with the embedded schema first. If it reports errors the KB is left empty, so nothing can be reasoned over an invalid model. A file that is not JSON throws `error(json_syntax_error(File), _)`.

## Relationship semantics

`kb_rel(Type, From, To)` is an **asserted** relationship: one whose status is not `unknown`. A relationship recorded as `unknown` is available as `kb_unknown_relationship/3` and asserts nothing.

| Relationship | Used by the rules as |
|---|---|
| `hosted_by` | Containment: disk in host in rack in site (`kb_located_in/2`, transitive); a failed container takes down what it hosts |
| `runs_on` | Placement: `kb_runs_on_host/2`; a failed host or cluster takes down what runs on it |
| `member_of` | Cluster membership; the basis of quorum |
| `depends_on` | A needs B: `kb_depends_on/2`, `kb_depends_transitively/2`; a failed B takes down A |
| `monitored_by` | Monitoring coverage |
| `connected_to`, `replicates_to` | Loaded, not used by any rule yet. `replicates_to` is **not** a dependency: a replica does not stop working when its primary fails (what happens next is a behaviour for TLA+, not for these rules) |

## Rules

**Inventory and topology** (`kb_topology.pl`)

- `kb_host/1`, `kb_host_inventory(?Host, ?Type, ?Component)`: components hosted directly by a host.
- `kb_located_in(?Entity, ?Container)`: transitive `hosted_by`.
- `kb_runs_on_host(?Entity, ?Host)`: the host a service runs on. For a service on a cluster: the member hosts, or the hosts of the member services (one level).
- `kb_failure_domain(?Entity, ?Rack)`: the rack of an entity, or of the host a service runs on. A service on several racks has several answers. An entity with no recorded rack has **no answer**: its domain is unknown, not "none".

**Dependencies** (`kb_topology.pl`)

- `kb_depends_transitively(?A, ?B)`: all of B that A needs, directly or indirectly. Cycle-safe: GNU Prolog has no tabling, so the closure is computed breadth first with a visited list (`kb_reach/3`). On a cycle every member depends on every other and on itself, and the query terminates.

**Failure impact** (`kb_impact.pl`)

- `kb_affected_by_failure(+Failed, ?Service)`: the services lost if `Failed` (any entity) fails.
- `kb_failure_closure(+Seeds, -Closure)`: everything lost, any entity type. A least fixpoint over a visited set; it terminates on cyclic dependencies. An entity is lost when what contains it (`hosted_by`), runs it (`runs_on`) or what it needs (`depends_on`) is lost, or when it is a cluster that lost its quorum.
- `kb_quorum_lost(+Cluster, +Failed)`: at least half of the members are lost. **Assumption:** every cluster needs a majority (etcd, a Kubernetes control plane). A cluster with other semantics needs a policy attribute, which schema 1.0 does not have.
- `kb_observed_failed(?Host)` and `kb_affected_by_observed_failure(?Service)`: the same, seeded by hosts whose `reachable` fact is a **current** observation of `false`.
- An id the KB does not know throws `existence_error(kb_entity, Id)`. It does not fail, because "nothing is affected" would be a wrong answer for a typo.

For the reference fixture, `kb_affected_by_failure('rack:lab-r1', S)` gives `service:etcd-1`, `service:etcd-2`, `service:k8s-control-plane`, `service:monitoring` and `service:postgresql-primary`. `service:etcd-3` and `service:postgresql-replica` survive.

**Unknown, stale and missing information** (`kb_observation.pl`)

- `kb_attribute_state(+Id, +Attr, -State)`: exactly one of
  - `current(Value)`: a value that is not stale
  - `stale(Value)`: a value older than the threshold; it may no longer hold
  - `unknown`: recorded as unknown
  - `absent`: no assertion was made
- `kb_stale/2`, `kb_unknown/2`: list the stale and unknown facts.
- `kb_healthy(?Id, ?Attr)`: true only for a **current** value that means healthy (`healthy`; the hardware health states of telemetry are `kb_health/2`, below). Stale, unknown, absent and degraded are never healthy.
- `kb_monitorable/1`, `kb_missing_monitoring(?Entity)`: entities of a type that can be `monitored_by` a service but have no asserted `monitored_by`. This is a coverage question, not a policy: a system repository decides which of them need monitoring.

## Query conventions

- `+` input, `-` output, `?` either. Predicates enumerate on backtracking and do not return duplicates unless stated.
- Success means "the KB asserts it". Failure means "the KB does not assert it", never "it is false". The model has no negative assertions: an absent or unknown relationship, entity or fact is **not evidence** that something is healthy or does not exist.
- Where the difference matters, a predicate returns a state (`kb_attribute_state/3`) instead of failing. A value of `false` (`current(false)`, the host is observed unreachable) is a different answer from `unknown`.

## Unknown and stale information

- **Unknown** facts are stored separately (`kb_attr_unknown/3`) and are never healthy.
- **Stale**: a fact is stale when `kb_snapshot_time` minus its timestamp exceeds 2 × `collection_interval_s`. A fact without `collection_interval_s` has no threshold and is never stale. Staleness is not a status: the fact keeps its value and `kb_attribute_state/3` reports `stale(Value)`.
- Freshness is evaluated at the snapshot's `generated_at`, so a result is reproducible from the snapshot alone.
- Staleness applies to attributes. Relationships and entities are not aged.

## Integration with the canonical model

The adapter reads the output of the validation layers described in [canonical-model.md](canonical-model.md) and trusts it: `kb_load_file/2` validates itself, `kb_load_snapshot/1` expects a snapshot that passed `snapshot_validate/3`. The endpoint table `snapshot_endpoints/3` of `src/snapshot.pl` is the single definition of what can be monitored. A new entity or relationship type in the schema is loaded without change but is ignored by the rules until a rule uses it.

The rules are not part of the `sam` binary yet (the Makefile links `src/` only); the command line interface for queries is future work.

## Telemetry and hardware health (`prolog/generic/kb_health.pl`)

`kb_load.pl` also loads the `observations` of a 1.1 snapshot ([telemetry-model.md](telemetry-model.md)):

```
kb_obs(Host, Comp, Metric, Value, Status, Epoch, Interval)   Epoch is observed_at
kb_obs_unknown(Host, Comp, Metric, Epoch)                    status unknown, no value
kb_obs_raw(Host, Comp, Metric)                               an object (raw source data): only its existence
```

- `kb_obs_state(?Comp, ?Metric, -State)`: the newest observation decides. `current(Value)`, `stale(Value, AgeSeconds)`, `unknown`, `absent`.
- `kb_stale_observation(?Comp, ?Metric)`; `kb_max_age(+Metric, +Interval, -Seconds)`: the freshness threshold (2 × interval, or the default of the metric class).
- `kb_severity(+Metric, +Value, -ok|degraded|critical)`: the limits; fails for a metric without a limit (load, counters).
- `kb_health(?Comp, -State)`: `healthy`, `degraded`, `critical`, `stale` or `unknown`, for disks, cpus and hosts.
- `kb_health_reason(?Comp, ?Metric, ?Severity)`: the current observations that are not ok.
- `kb_degraded_storage(?Disk, -State)`: disks that are `degraded` or `critical`.

Rules, thresholds and their limits: [hardware-health.md](../policies/hardware-health.md). The evaluation time is `kb_snapshot_time/1`, as for facts. The loader and the rules need Unix seconds above 2^28, so they require a 64-bit GNU Prolog (see [linux.md](../collectors/linux.md)).

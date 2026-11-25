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
| `member_of` | Cluster membership; the basis of quorum; a disk or host in a storage pool is a recorded fact only: it takes down nothing, because pool redundancy is not modelled |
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

Every binary links the rules (`src/` and `prolog/generic/`). The checks and queries over a system run in the system's own binary ([below](#system-prolog), [cli.md](../cli.md#report)).

## System Prolog

A system repository may add Prolog: facts and policies of its own, under `prolog/` with the entry point `prolog.entrypoint` of its manifest ([repositories.md](repositories.md)). It is **linked statically**: `make system SYSTEM=<dir>` links the engine and the entry point, with the files it includes, into `build/sam-<system_id>`. sam never consults code at run time.

System code must not be able to change an engine rule silently. Two layers enforce this:

1. **The linker.** GNU Prolog's linker refuses a predicate defined in two files (`duplicate symbol 'predicate(kb_host/1)'`, or `multiple definition` on Linux). This includes the engine's dynamic fact predicates: a system file that adds a `kb_entity/2` fact does not link. No system clause can extend or replace an engine predicate.
2. **The source check** (`src/system_prolog.pl`, part of `sam validate system`, so `make system` runs it before linking). The files are read with `read_term/3` and must contain only:
   - clauses of predicates named `sys_*`; a clause of a [hook](#extension-points) must have the hook's arity
   - the directives `:- include(File)` (a relative `.pl` path below the including file; each file once) and `:- discontiguous(...)` of `sys_*` predicates. No `initialization/1`, `dynamic/1`, `op/3`, ...
   - no builtin that changes the database, flags or files, or runs a program (`assertz`, `retract`, `abolish`, `g_assign`, `set_prolog_flag`, `open`, `shell`, `spawn`, ...), whether called or passed to a meta-call

   Each error names the file and the line the clause ends on.

   **Limit:** a goal built at run time (`=..` or `atom_concat/3`, then `call/1`) evades the scan. System repositories are access-controlled and reviewed (repositories.md); add a run-time guard if that changes.

**What a system may define:** static `sys_*` facts and rules. They may read the KB (`kb_entity/2`, `kb_rel/3`, ...), but they never assert into it. The snapshot facts come from the model only, through `kb_load.pl`. Thresholds and profiles are data (`validation/*.json`), not code.

## Extension points

The generic rules ask a system through declared hooks (`kb_hook/2` in `prolog/generic/kb_hooks.pl`). They never call a hook directly: a binary without that system would not link. `kb_policy/3` and `kb_hook_holds/2` call the hook only if it is defined; otherwise the default applies.

| Hook | Asked by | Default |
|---|---|---|
| `sys_quorum_policy(+Cluster, -Policy)`, Policy `majority`, `all` or `any` | `kb_quorum_lost/2`, and so the failure impact | `majority`: at least half of the members lost loses the cluster. With `all`, one lost member loses it; with `any`, the cluster survives while one member is left |
| `sys_requires_monitoring(?Entity)` | `kb_required_monitoring_missing/1` (check `monitoring`) | every monitorable entity (`kb_monitorable/1`) |

Precedence and conflicts:
- The generic rule decides, with the hook's answer as its input. A hook answers only for the keys it covers (one cluster, some entities); every other key gets the default.
- A hook defined in two files does not link.
- Two different answers for the same key (`sys_quorum_policy('cluster:etcd', all)` and `..., any)`) are a **conflict**: `kb_policy/3` throws `policy_conflict`. The engine never picks one. An answer that is not a policy throws `domain_error`. `sam-<system> report` reports either as a finding of check `policy`, and `query` exits 1.
- A hook clause with the wrong arity is a validation error. Without this, it would never be called, which is silent.

A system names its own helpers `sys_*` too (for example `sys_monitored_type/1` in `examples/systems/gamma`). `examples/systems/gamma` and `examples/systems/delta` share one model and give different answers: gamma's etcd cluster needs all members, and gamma requires monitoring of hosts and clusters only.

## Telemetry and hardware health (`prolog/generic/kb_health.pl`)

`kb_load.pl` also loads the `observations` of a 1.1 snapshot ([telemetry-model.md](telemetry-model.md)):

```
kb_obs(Host, Comp, Metric, Value, Status, Epoch, Interval)   Epoch is observed_at
kb_obs_unknown(Host, Comp, Metric, Epoch)                    status unknown, no value
kb_obs_raw(Host, Comp, Metric)                               an object (raw source data): only its existence
```

- `kb_obs_state(?Comp, ?Metric, -State)`: the newest observation decides. `current(Value)`, `stale(Value, AgeSeconds)`, `unknown`, `absent`.
- `kb_stale_observation(?Comp, ?Metric)`; `kb_max_age(+Metric, +Interval, -Seconds)`: the freshness threshold (2 × interval, or the default of the metric class).
- `kb_severity(+Metric, +Value, -ok|degraded|critical)`: the limits, or the system's stricter thresholds (`kb_threshold/3`, loaded from `validation/thresholds.json` by `sam-<system>`); fails for a metric without a limit (load, counters). `kb_threshold_errors/4` is the rule that a threshold may only be stricter.
- `kb_health(?Comp, -State)`: `healthy`, `degraded`, `critical`, `stale` or `unknown`, for disks, cpus and hosts.
- `kb_health_reason(?Comp, ?Metric, ?Severity)`: the current observations that are not ok.
- `kb_degraded_storage(?Disk, -State)`: disks that are `degraded` or `critical`.

Rules, thresholds and their limits: [hardware-health.md](../policies/hardware-health.md). The evaluation time is `kb_snapshot_time/1`, as for facts. The loader and the rules need Unix seconds above 2^28, so they require a 64-bit GNU Prolog (see [linux.md](../collectors/linux.md)).

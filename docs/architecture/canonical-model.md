# Canonical infrastructure model

The canonical model is the central integration contract. Collectors, adapters (IaC, Kubernetes, monitoring) and system repositories normalize their data into it; nothing downstream (validation, Prolog knowledge base, reports) reads source-specific structures.

- Schema: [`schemas/infrastructure.schema.json`](../../schemas/infrastructure.schema.json), JSON Schema draft 2020-12, version **1.1** (1.1 added `observations`, see [telemetry-model.md](telemetry-model.md)).
- Example: [`examples/minimal-snapshot.json`](../../examples/minimal-snapshot.json). A fuller reference fixture (three hosts, two failure domains, Kubernetes, etcd, PostgreSQL, deliberate degraded, stale and unknown observations) and a failure scenario: [reference-infrastructure.md](../examples/reference-infrastructure.md).
- Implementation: `src/jsonutil.pl` (helpers over the pl_toolbox JSON parser), `src/jsonschema.pl` (validator), `src/snapshot.pl` (semantic checks), `src/kb_load.pl` (translation into Prolog facts, see [prolog-model.md](prolog-model.md)).

A **snapshot** is one JSON document: `schema_version`, `snapshot_id`, optional `system_id`, `generated_at`, a list of `entities` and a list of `relationships`, and, from schema 1.1, an optional list of `observations`: time-sensitive hardware telemetry (SMART, temperatures, load, counters) kept apart from the inventory, see [telemetry-model.md](telemetry-model.md).

## Entities

Every entity has an `id`, a `type`, an optional `name`, optional `attributes` and assertion metadata (see below).

| Type | Meaning |
|---|---|
| `site` | Physical or logical location (data centre, lab) |
| `rack` | Rack or equivalent physical grouping; a typical failure domain |
| `host` | Physical or virtual machine running an OS |
| `cpu` | Processor package or socket of a host |
| `memory` | Memory bank or the host's memory as a whole |
| `disk` | Physical or virtual block device |
| `network_interface` | Network port of a host |
| `network` | Layer-2/3 network, VLAN or fabric |
| `cluster` | Group of hosts or services acting as a unit (Kubernetes, etcd) |
| `service` | Software service or workload (PostgreSQL primary, etcd member) |
| `storage` | Logical storage: ZFS pool, volume, filesystem |

Entity types are fixed by the schema. A new type is a schema change (see Versioning).

## Relationships

A relationship is directed (`from` to `to`) and references entities of the same snapshot by id. It is itself an assertion with status and provenance.

| Type | Meaning | From | To |
|---|---|---|---|
| `runs_on` | The workload executes on this compute | service | host, cluster |
| `hosted_by` | Physical or logical containment | host, rack, cpu, memory, disk, network_interface, storage | host, rack, site, storage (a dataset in its pool) |
| `connected_to` | Network connectivity (treated as symmetric by reasoning) | host, network_interface, network | host, network_interface, network |
| `depends_on` | Needs the target to function (a pool needs the service that manages it) | service, cluster, storage | service, cluster, storage, network, host |
| `replicates_to` | Data or state is replicated to the target | service, storage | service, storage |
| `member_of` | Membership in a group (a disk is a member of its pool: no failure semantics, redundancy is not modelled) | host, service, disk, storage | cluster, storage |
| `monitored_by` | Health is observed by the target | host, service, cluster, storage, network | service |

The schema checks that `type` is one of these and that `from`/`to` are well-formed ids. The endpoint table is checked by `src/snapshot.pl`; the table lives there as `snapshot_endpoints/3`.

## Identifiers

An id is `<type>:<name>` with lowercase letters, digits, `.`, `_` and `-`, for example `host:node-01`, `disk:node-01.ada0`, `service:postgresql-primary`.

- The prefix is the entity's `type`. Ids are unique within a snapshot.
- Ids are **stable**: they identify the real thing, not a property that changes. Never derive an id from an IP address, a device path (`/dev/sda`) or a position that changes. Hardware components are named after their host (`disk:<host>.<device-label>`).
- Ids are assigned by the declared model (the system repository). Collectors map what they observe to declared ids using identity attributes recorded as facts (serial number, WWN, MAC address, machine id). An observed entity with no declared id is reported, not silently invented.
- Renaming is a new entity. Keep the old id out of reuse.

## Assertions, observations and provenance

Entities, relationships and attribute values are all **assertions**: a claim with metadata saying who made it, when and how.

| Field | Required | Meaning |
|---|---|---|
| `status` | yes | `declared`, `observed`, `derived`, `assumed` or `unknown` |
| `source` | yes | Who or what made the assertion: a collector, adapter or file (`collector:freebsd`, `opentofu`) |
| `timestamp` | yes | UTC time of the observation, or of the declaration; RFC 3339 with trailing `Z` |
| `provenance` | yes | How it was obtained: command and version, file and revision, derivation rule |
| `collection_interval_s` | no | Seconds between collections for periodically observed data; used for freshness ([hardware-health.md](../policies/hardware-health.md)) |
| `quality` | no | `high`, `medium` or `low` confidence. Absent means unspecified, never high |

| Status | Meaning |
|---|---|
| `declared` | Stated by configuration or policy: what *should* exist |
| `observed` | Measured or reported by a collector or runtime interface |
| `derived` | Computed from other assertions; `provenance` names the rule and inputs |
| `assumed` | Taken to be true without evidence; must be visible as such |
| `unknown` | Nothing is known |

An attribute is a **fact**: its assertion metadata plus a `value` (any JSON string, number, boolean, array or object; never `null`).

```json
"os": {
  "value": "FreeBSD 15.0",
  "status": "observed",
  "source": "collector:freebsd",
  "timestamp": "2026-11-17T09:59:30Z",
  "collection_interval_s": 300,
  "provenance": "uname -sr",
  "quality": "high"
}
```

## Unknown and missing information

- **Unknown** is explicit: a fact with `status: "unknown"` has **no `value`**. The schema rejects an unknown fact that carries a value and a known fact without one, so a placeholder (`0`, `""`, `"n/a"`) cannot stand in for missing information.
- **Absent** means no assertion was made. An absent attribute, entity or relationship is *not evidence* that something is healthy or does not exist. Reasoning ([Prolog knowledge base](prolog-model.md)) treats absent and unknown as unknown, never as healthy or false.
- An `unknown` fact still has `source`, `timestamp` and `provenance`: when and by whom the gap was recorded (for example, "smartctl not available on host").
- Timestamps are never defaulted. A stale observation is detected by comparing `timestamp` and `collection_interval_s` with the evaluation time; it does not become a different status.

## Versioning

`schema_version` is `MAJOR.MINOR`; the schema file carries it as `x-schema-version`.

- **MINOR** changes are backward compatible for producers: new optional fields, new entity or relationship types. A snapshot declares the lowest minor version that describes it.
- **MAJOR** changes may break producers or consumers: removed or renamed fields, new required fields, changed semantics.
- An engine supports one major version and every minor up to its own. It rejects a snapshot with a different major (`unsupported schema major version`) or a newer minor (`snapshot uses newer schema version`) with an actionable error. It never guesses.
- The schema accepts only its own major version (`^1\.[0-9]+$`); the minor ceiling is enforced in `snapshot_supported_version/2`.
- Every change to the schema updates `x-schema-version`, this document and the tests in the same commit. Compatibility between the engine, schema, system model and manifest versions is specified in #9.

## Validation layers

1. **Structure**: `schema_validate/3` checks a snapshot against the JSON Schema: required fields, types, enums, id and timestamp formats, no unknown properties, unknown-vs-known facts.
2. **Semantics**: `snapshot_validate/3` runs only if the structure is valid and checks what a schema cannot express: unique ids, id prefix equals type, relationship endpoints exist, endpoint types are allowed, schema version compatibility.

Errors are `error(Path, Message)` with a JSON-pointer-like path (`/relationships/2/to`). The command line interface that reports them is #4.

### Validator limits

`src/jsonschema.pl` implements the keywords this schema uses (`$ref` to `#/$defs`, `type`, `enum`, `const`, `required`, `properties`, `additionalProperties`, `items`, `minItems`, `minLength`, `minimum`, `pattern`, `oneOf`). An unsupported keyword raises an error instead of being skipped, so a future schema change cannot silently weaken validation. `pattern` uses `pl_regexp/3` (POSIX extended regular expressions) from the `pl_regexp` library; patterns must come from the engine's own schemas, never from user input. Timestamps are checked for shape, not for calendar validity.

JSON is parsed by `pl_toolbox` (`from_json/2`), which represents strings as atoms. A string equal to `true`, `false`, `null` or `[]` is therefore indistinguishable from the literal or the empty array. The validator treats those four atoms as non-strings, so for example the string `"null"` is rejected where a string is required. Numbers beyond the Prolog integer range arrive as atoms.

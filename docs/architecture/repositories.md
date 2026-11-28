# Engine and system repositories

The generic engine and the systems it models live in **separate repositories** (issue #9).

| | `system-assurance-model` (this repo) | system repository (one per modeled system) |
|---|---|---|
| Role | Generic assurance engine | Data, declarations and policies of one system |
| Owns | CLI, canonical and manifest schemas, generic Prolog rules and libraries, reusable TLA+ modules, collectors, adapters, generic policies, validation and reporting, tests, docs | System identity, infrastructure declarations, hardware and topology, services and dependencies, system-specific Prolog facts and policies, TLA+ compositions and configs, validation profiles and thresholds, selected sanitized observations |
| Must not contain | Production facts, hostnames, credentials | Copies of engine rules or collector code, credentials, high-frequency telemetry |
| Versioned | Independently (engine version) | Independently (system model version) |
| Access control | Engine contributors | Per system |

## Naming

System repositories are named `sam-<system>` (for example `sam-test1`, `sam-production-europe`). The observations that hosts push live in a separate repository, `sam-<system>-observations` (see below).

## Expected system repository layout

```text
sam-<system>/
├── README.md
├── system.json          # manifest: identity, engine version, entry points (see below)
├── engine/              # git submodule: system-assurance-model, pinned to a commit or tag
├── model/               # infrastructure.json, hardware/, services/
├── prolog/              # facts/, policies/, load.pl
├── tla/                 # System.tla, System.cfg, scenarios/
├── validation/          # profiles.json, thresholds.json
├── observers/
│   └── allowed_signers  # host id → public signing key of its observer
└── observations/        # selected, sanitized snapshots only
```

`examples/systems/alpha` (every section) and `examples/systems/beta` (required sections only) are complete examples; `examples/invalid/systems/` holds one broken system per defect.

## The manifest `system.json`

Schema: [`schemas/system.schema.json`](../../schemas/system.schema.json), embedded in the `sam` binary. Unknown properties are errors.

```json
{
  "schema_version": "1",
  "system_id": "production-europe",
  "engine": { "name": "system-assurance-model", "version": "0.1" },
  "model": { "infrastructure": "model/infrastructure.json" },
  "prolog": { "entrypoint": "prolog/load.pl" },
  "tla": { "specification": "tla/System.tla", "configuration": "tla/System.cfg" },
  "validation": {
    "profile": "standard",
    "profiles": "validation/profiles.json",
    "thresholds": "validation/thresholds.json"
  },
  "observations": {
    "repository": "https://code.sbclab.net/SBC/sam-production-europe-observations.git",
    "allowed_signers": "observers/allowed_signers"
  }
}
```

| Field | Required | Meaning and check |
|---|---|---|
| `schema_version` | yes | `"1"`, the manifest schema version |
| `system_id` | yes | `[a-z0-9][a-z0-9-]*`, the `<system>` of `sam-<system>`. The model's `system_id` must be the same |
| `description` | no | Free text |
| `engine.name` | yes | `"system-assurance-model"` |
| `engine.version` | yes | `MAJOR.MINOR` of the engine the system needs (see [Versions](#versions)) |
| `model.infrastructure` | yes | The canonical snapshot of the system ([canonical-model.md](canonical-model.md)); validated like `sam validate model` |
| `prolog.entrypoint` | no | The system's Prolog entry point. Must exist and pass the source check; `make system` links it with the engine ([prolog-model.md](prolog-model.md#system-prolog)) |
| `tla.specification`, `tla.configuration` | no, both or neither | The system's TLA+ composition and TLC configuration. Must exist; `make tla-system` model-checks them ([below](#model-checking-the-composition)) |
| `validation.profile` | no | The selected profile; must be a key of `profiles` in the `validation.profiles` file |
| `validation.profiles`, `validation.thresholds` | no | [Profiles and thresholds](#validation-profiles-and-thresholds); valid against `schemas/profiles.schema.json` and `schemas/thresholds.schema.json` |
| `alerting.monitors` | no | The alert monitors and channels of `sam-alert` ([alerting.md](../alerting.md)); valid against `schemas/monitors.schema.json` and the checks of `src/alert_config.pl`; must exist |
| `observations.repository` | no | The `sam-<system>-observations` repository; `https://` only |
| `observations.allowed_signers` | no | The observer signing keys (#8); must exist |

Every path is relative to the repository root, uses only `A-Za-z0-9._/-`, and has no empty, `.` or `..` segment, so it cannot leave the repository. A referenced file must exist and be a regular file. Symbolic links inside the repository are followed (GNU Prolog's `file_property/2` cannot tell them apart); do not commit links.

## Validating a system repository

```sh
make -C engine validate-system SYSTEM=..              # what a system's CI runs, from the system root
make -C engine validate-system SYSTEM=.. FORMAT=json
make -C engine validate-system SYSTEM=.. TLA_RESULT=build/tlc/<system_id>.json   # with the TLC result
engine/build/sam validate system .                    # ad hoc: no revisions, no pin check
```

`make validate-system` (in the engine) builds `sam` from `engine/`, refuses a system tree with uncommitted changes (which includes `engine/` not at the pinned commit), and calls `sam validate system` with `--system-revision` (the system's `HEAD`) and `--engine-pin` (the commit `HEAD` records for `engine/`). git runs in the Makefile only: `sam` itself runs no programs. Output and exit codes: [cli.md](../cli.md#validate-system).

Order: the manifest structure first, then, if the structure is valid, the engine version, the engine pin, the paths, the infrastructure model, the profiles and thresholds, the system's Prolog source, and, with `--tla-result`, the TLC result. Validation must pass before any system-specific reasoning or formal verification starts.

## The system's own binary

```sh
make -C engine system SYSTEM=..                       # builds engine/build/sam-<system_id>
engine/build/sam-<system_id> report .                 # the selected profile's checks
engine/build/sam-<system_id> query . affected_by_failure host:node-01
```

`make system` validates the system (`sam validate system`, without revisions), then links the engine with the system's `prolog.entrypoint` ([prolog-model.md](prolog-model.md#system-prolog)). The binary refuses a directory of another system. Commands: [cli.md](../cli.md#report).

## Validation profiles and thresholds

`validation/profiles.json` names profiles; the manifest's `validation.profile` selects one.

```json
{
  "profiles": {
    "standard": { "description": "...", "checks": ["monitoring", "hardware_health"], "max_snapshot_age_s": 900 }
  }
}
```

| Field | Meaning |
|---|---|
| `checks` | The checks `sam-<system> report` runs, in report order. Omitted: all of them. Without a selected profile, all of them too |
| `max_snapshot_age_s` | The oldest observed snapshot the engine accepts (`MaxAge` of [observer-protocol.md](../formal/observer-protocol.md)): `sam-verify` reports data older than this as `stale`. Default 900 |
| `clock_skew_s` | How far a snapshot's `generated_at` may lie ahead of the engine's clock before `sam-verify` rejects it as from the future. Default 60 |

| Check | Finding |
|---|---|
| `monitoring` | An entity that must be monitored (hook `sys_requires_monitoring/1`, default every monitorable entity) has no `monitored_by` |
| `hardware_health` | A current observation that is degraded or critical ([hardware-health.md](../policies/hardware-health.md)) |
| `stale` | A stale attribute or observation |
| `unknown` | An attribute or observation recorded as unknown |
| `policy` | Always run: a hook answer that conflicts or is not a policy |

`validation/thresholds.json` sets per-metric limits in place of the engine's. A limit may only be **stricter**: lower for a high limit, higher for a low limit (`nvme_available_spare`). Degraded must not lie beyond critical. A metric without an engine limit is an error. Values not given keep the engine's.

```json
{ "thresholds": { "temperature": { "degraded": 50, "critical": 60 }, "nvme_available_spare": { "degraded": 30 } } }
```

## Model-checking the composition

```sh
make -C engine tla-system SYSTEM=..                   # TLC; writes engine/build/tlc/<system_id>.json
make -C engine validate-system SYSTEM=.. TLA_RESULT=build/tlc/<system_id>.json
```

`make tla-system` validates the system (`sam system-info`), then runs TLC on `tla.specification` with `tla.configuration`:
- with the engine's reusable modules (`tla/modules/`) on the TLA+ library path, so the composition can `INSTANCE` them by name
- only with the pinned jar (`ext/tla2tools.jar.sha256`); any other jar, such as an LFS pointer, is refused
- with `-deadlock`: the bounded models end in states without successors, which is not an error

It writes the log `build/tlc/<system_id>.out` and the result `build/tlc/<system_id>.json` ([`schemas/tlc-result.schema.json`](../../schemas/tlc-result.schema.json)), and exits 0 only if TLC passed:

```json
{"tlc_version":"2.19","jar_sha256":"7a08…","specification":"tla/System.tla","configuration":"tla/System.cfg","outcome":"passed"}
```

`outcome` is `passed`, `violation` (TLC exit codes 10 to 14: a counterexample) or `error` (TLC did not finish). `sam validate system --tla-result FILE` records the result in the metadata (`tla`). The system is invalid if the result is not structurally valid, names another specification or configuration than the manifest, comes from another jar than the engine's, or is not `passed`. The result carries no digest of the spec files, so it must come from the same checkout (the same CI run).

### Reusable modules

A module in `tla/modules/` that systems compose lists its interface in its header comment:
- `CONSTANTS`: what the system supplies, by `INSTANCE ... WITH` or as its own constants of the same name (set in its `.cfg`)
- `VARIABLES`: the system declares them under the same names
- the `Spec`, invariants and properties it defines; a system re-exports the ones it checks (`Authenticity == Obs!Authenticity`), because a `.cfg` cannot name `Obs!Authenticity`

`ObserverProtocol` is the first such module. [`examples/systems/alpha/tla/System.tla`](../../examples/systems/alpha/tla/System.tla) composes it with alpha's bounds; `examples/invalid/systems/tla-violation` is the same composition with an engine that does not check signers, which TLC must refute.

## Versions

- **Engine version.** `sam --version` prints `MAJOR.MINOR.PATCH`. A manifest's `engine.version` names `MAJOR.MINOR`. Before 1.0 the minor version must be equal, because anything may change between minor versions. From 1.0 on the major version must be equal and the engine's minor version at least the manifest's. A mismatch is an error that names both versions.
- **Manifest schema.** `schema_version` `"1"`. A new required field or a changed meaning makes `"2"`; this engine rejects any other value.
- **Canonical schema.** `schema_version` of the model, as for `sam validate model` (supported up to 1.1).
- **Revisions.** `make build-data` writes the engine commit and whether the engine tree had changes into `build/sam_build_data.pl`, which is linked into `sam` (outside a git checkout: unknown). With `--engine-pin` the binary must be built from exactly the pinned commit from an unmodified tree; without it, the result only records the engine's state.

Every result of `validate system` carries a `metadata` object: `system_id`, `system_revision`, `engine_version`, `engine_commit`, `engine_dirty`, `engine_pin`, `manifest_schema_version`, `model_schema_version`, `profile`, and `tla`: the TLC result given with `--tla-result` ([above](#model-checking-the-composition)), or `null`.

## Observations repository

Observed hosts push their snapshots themselves ([remote-observer.md](../security/remote-observer.md), #8) to `sam-<system>-observations`, never to `sam-<system>`: the system repository contains Prolog policies and TLA+ specifications, which the engine executes, so a credential held by an observed host must not be able to write there.

```text
sam-<system>-observations/
  branch obs/<host label>, one per host, no force-push, no deletion:
  └── observations/<host label>/
      ├── snapshot.json    # the canonical snapshot
      └── commit.json      # the commit record, schemas/observation-commit.schema.json
```

- Each host has its own token (write access to this repository only) and its own signing key.
- The engine accepts a branch head only if it is signed by the key that `observers/allowed_signers` in the system repository lists for that host, writes only that host's directory, and is newer and fresh enough ([observer-protocol.md](../formal/observer-protocol.md)). `build/sam-verify` does this ([remote-observer.md](../security/remote-observer.md#the-engine-side-sam-verify), [cli.md](../cli.md#sam-verify)) and keeps the last accepted commit of each host in a state file outside both repositories.
- Access to this repository is restricted like the system's: the snapshots contain serial numbers, addresses and host names.
- High-frequency telemetry does not belong here either; the observation rate is bounded by the timer.

## Engine pinning

A system repository pins the engine it needs as a git submodule at `engine/`. The dependency points one way: the system repo references the engine, and the engine never references a system repo (no system submodules here).

```sh
git submodule add https://code.sbclab.net/SBC/system-assurance-model.git engine
git -C engine checkout <tag-or-commit>    # then commit the new pointer in the system repo
git clone --recursive <system-repo>       # a plain clone leaves engine/ empty
```

- `engine.version` in `system.json` must be compatible with the pinned engine ([Versions](#versions)).
- The engine tree is read-only for system authors. `make validate-system` fails if `engine/` has uncommitted changes or is not at the recorded commit, so system data cannot silently modify engine rules.
- Validation results record the engine commit (embedded in the binary, checked against the submodule pointer) and the system repo commit.
- The acceptance tests (`alex/sam-acceptance_tests`) build one engine and validate every system with it, without `--engine-pin`: they test that this engine accepts each system's manifest and model. The pin check belongs to each system's own CI.
- Pinning by released binary or container image tag is the later alternative once the engine has releases. The manifest contract stays the same.

## Rules

- The engine reads system repositories and never embeds them; system data never modifies engine rules. A system's Prolog is linked into a binary of its own (`make system`), never consulted at run time; it extends the generic rules only through the declared hooks ([prolog-model.md](prolog-model.md#extension-points)), and the linker refuses any redefinition of an engine predicate.
- Every validation result records the engine revision, system repository revision and schema versions, and, with a TLC result, the checker version and the SHA-256 of its jar.
- The TLA+ tools (TLC) are owned by the engine: `ext/tla2tools.jar`, reached from a system repository as `engine/ext/tla2tools.jar`. System repositories do not vendor their own copy; the pinned engine fixes the checker version, and the jar's SHA-256 is pinned in `ext/tla2tools.jar.sha256`.
- Credentials, private keys and secrets are never committed to either repository.

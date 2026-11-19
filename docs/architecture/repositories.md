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
| `prolog.entrypoint` | no | The system's Prolog entry point. Must exist; linking it with the generic rules is #20 |
| `tla.specification`, `tla.configuration` | no, both or neither | The system's TLA+ composition and TLC configuration. Must exist; checking them is #20 |
| `validation.profile` | no | The selected profile; must be a key of `profiles` in the `validation.profiles` file |
| `validation.profiles`, `validation.thresholds` | no | JSON files; their content is defined with profile execution (#20) |
| `observations.repository` | no | The `sam-<system>-observations` repository; `https://` only |
| `observations.allowed_signers` | no | The observer signing keys (#8); must exist |

Every path is relative to the repository root, uses only `A-Za-z0-9._/-`, and has no empty, `.` or `..` segment, so it cannot leave the repository. A referenced file must exist and be a regular file. Symbolic links inside the repository are followed (GNU Prolog's `file_property/2` cannot tell them apart); do not commit links.

## Validating a system repository

```sh
make -C engine validate-system SYSTEM=..              # what a system's CI runs, from the system root
make -C engine validate-system SYSTEM=.. FORMAT=json
engine/build/sam validate system .                    # ad hoc: no revisions, no pin check
```

`make validate-system` (in the engine) builds `sam` from `engine/`, refuses a system tree with uncommitted changes (which includes `engine/` not at the pinned commit), and calls `sam validate system` with `--system-revision` (the system's `HEAD`) and `--engine-pin` (the commit `HEAD` records for `engine/`). git runs in the Makefile only: `sam` itself runs no programs. Output and exit codes: [cli.md](../cli.md#validate-system).

Order: the manifest structure first, then, if the structure is valid, the engine version, the engine pin, the paths, the infrastructure model and the profile. Validation must pass before any system-specific reasoning or formal verification starts.

## Versions

- **Engine version.** `sam --version` prints `MAJOR.MINOR.PATCH`. A manifest's `engine.version` names `MAJOR.MINOR`. Before 1.0 the minor version must be equal, because anything may change between minor versions. From 1.0 on the major version must be equal and the engine's minor version at least the manifest's. A mismatch is an error that names both versions.
- **Manifest schema.** `schema_version` `"1"`. A new required field or a changed meaning makes `"2"`; this engine rejects any other value.
- **Canonical schema.** `schema_version` of the model, as for `sam validate model` (supported up to 1.1).
- **Revisions.** `make build-data` writes the engine commit and whether the engine tree had changes into `build/sam_build_data.pl`, which is linked into `sam` (outside a git checkout: unknown). With `--engine-pin` the binary must be built from exactly the pinned commit from an unmodified tree; without it, the result only records the engine's state.

Every result of `validate system` carries a `metadata` object: `system_id`, `system_revision`, `engine_version`, `engine_commit`, `engine_dirty`, `engine_pin`, `manifest_schema_version`, `model_schema_version`, `profile`. The TLC version and configuration are added with #20.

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
- The engine accepts a branch head only if it is signed by the key that `observers/allowed_signers` in the system repository lists for that host, writes only that host's directory, and is newer and fresh enough ([observer-protocol.md](../formal/observer-protocol.md)).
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

- The engine reads system repositories and never embeds them; system data never modifies engine rules. A system's Prolog is linked into a binary of its own, never consulted at run time; overrides and extensions go through explicit mechanisms (#20).
- Every validation result records the engine revision, system repository revision and schema versions; the TLA+ checker version follows with #20.
- The TLA+ tools (TLC) are owned by the engine: `ext/tla2tools.jar`, reached from a system repository as `engine/ext/tla2tools.jar`. System repositories do not vendor their own copy; the pinned engine fixes the checker version, and the jar's SHA-256 is recorded in `docs/development.md`.
- Credentials, private keys and secrets are never committed to either repository.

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

System repositories are named `sam-<system>` (for example `sam-test1`, `sam-production-europe`).

## Expected system repository layout

```text
sam-<system>/
├── README.md
├── system.yaml          # manifest: identity, engine version, entry points (schema in #9)
├── engine/              # git submodule: system-assurance-model, pinned to a commit or tag
├── model/               # infrastructure.json, hardware/, services/
├── prolog/              # facts/, policies/, load.pl
├── tla/                 # System.tla, System.cfg, scenarios/
├── validation/          # profiles and thresholds
└── observations/        # selected, sanitized snapshots only
```

The manifest format and loading rules are defined by #9. They are not implemented yet.

## Engine pinning

A system repository pins the engine it needs as a git submodule at `engine/`. The dependency points one way: the system repo references the engine, and the engine never references a system repo (no system submodules here).

```sh
git submodule add https://code.sbclab.net/SBC/system-assurance-model.git engine
git -C engine checkout <tag-or-commit>    # then commit the new pointer in the system repo
git clone --recursive <system-repo>       # a plain clone leaves engine/ empty
```

- `engine.version` in `system.yaml` must match the pinned submodule; the engine rejects a mismatch (#9).
- The engine tree is read-only for system authors. Validation fails if `engine/` has uncommitted changes or is not at the recorded commit, so system data cannot silently modify engine rules.
- Validation results record the engine commit (from the submodule pointer) and the system repo commit.
- Pinning by released binary or container image tag is the later alternative once the engine has releases. The manifest contract stays the same.

## Rules

- The engine reads system repositories and never embeds them; system data never modifies engine rules. Overrides and extensions go through explicit mechanisms (defined in #9).
- Every validation result records the engine revision, system repository revision, schema version and TLA+ checker version.
- The TLA+ tools (TLC) are owned by the engine: `ext/tla2tools.jar`, reached from a system repository as `engine/ext/tla2tools.jar`. System repositories do not vendor their own copy; the pinned engine fixes the checker version, and the jar's SHA-256 is recorded in `docs/development.md`.
- Credentials, private keys and secrets are never committed to either repository.

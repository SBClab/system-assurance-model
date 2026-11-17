# Development

## Repository structure

This repository is the **generic assurance engine**. System-specific data lives in separate repositories (see [architecture/repositories.md](architecture/repositories.md)).

| Path | Responsibility |
|---|---|
| `docs/` | Architecture, collector, security and policy documentation |
| `schemas/` | JSON Schemas for the canonical model and the system manifest (the integration contracts) |
| `examples/` | Small reference fixtures shared by all tests (synthetic, never production data) |
| `src/` | GNU Prolog: snapshot loading, validation, adapters, CLI (`sam`) |
| `prolog/generic/` | Generic reasoning rules, independent of any system |
| `prolog/libraries/` | Reusable Prolog libraries |
| `tla/modules/` | Reusable TLA+ modules; system compositions live in system repos |
| `ext/` | Vendored external tools: `tla2tools.jar` (TLA+ tools, includes the TLC model checker) |
| `adapters/` | Infrastructure adapters (IaC, Kubernetes, ...), always optional |
| `collectors/common/` | Collector interface and shared parsing helpers |
| `collectors/linux/`, `collectors/freebsd/` | Platform-specific, read-only collectors |
| `tests/` | Automated tests |
| `scripts/` | Project scripts, written in GNU Prolog and compiled |
| `.forgejo/workflows/` | Forgejo CI |

Collectors normalize into the canonical schema; they must not invent their own data structures.

## Environment

GNU Prolog is the implementation basis. No Python.

- Container image with GNU Prolog 1.5 and `gplc`: `ghcr.io/codiepp/prolog-utilities:latest`, or the local `code.sbclab.net/alex/prolog-utilities-ci:latest`. CI uses the local one.
- Or install [GNU Prolog](http://www.gprolog.org/) >= 1.5 directly. `gplc` builds native binaries on Linux and FreeBSD.
- For TLA+ work: a Java runtime (not part of the GNU Prolog image) and the vendored `ext/tla2tools.jar`. Run TLC from the repository root:

  ```sh
  java -cp ext/tla2tools.jar tlc2.TLC -config tla/<Spec>.cfg tla/<Spec>.tla
  ```

  From a system repository the jar is `engine/ext/tla2tools.jar`. The vendored jar is TLC 2.19 (8 August 2024, rev `5a47802`), pinned by checksum (SHA-256 `7a081106cccc86a6f739bfc1f79c0240758b08fd863b3ee9cb5634f958da73f6`). Update both values whenever the jar is replaced, and record the checker version in validation results (#9). Verified with OpenJDK 27; the CI image `prolog-utilities` still has no Java.
- No runtime dependency on Prometheus, Kubernetes or a specific infrastructure provider; those are optional adapters. There is no package manager: dependencies are vendored under `prolog/libraries/` or provided by the image.

## Test and lint

```sh
mkdir -p build && gplc -o build/check scripts/check.pl && build/check
```

`scripts/check.pl` compiles every source under `src/` and `prolog/` with `gplc -c` (this is the lint step: GNU Prolog has no formatter or linter), then loads the sources and runs all tests. It exits non-zero on any lint failure, test failure or error. CI runs the same command.

In the container:

```sh
docker run --rm -v "$PWD:/w" -w /w --entrypoint sh ghcr.io/codiepp/prolog-utilities:latest \
  -c 'mkdir -p build && gplc -o build/check scripts/check.pl && build/check'
```

### Writing tests

Add `tests/test_<topic>.pl`. Every zero-arity predicate named `test_*` is a test and passes if it succeeds. Test files contain only tests; sources are loaded first. Fixtures come from `examples/` or captured command output; unit tests never touch live infrastructure.

## Conventions

- GNU Prolog has no module system: prefix predicates with their component (`sam_`, `snapshot_`, `kb_`, `collector_`) and keep one concern per file.
- `snake_case` atoms and predicates; `Capitalised` variables; 4-space indentation.
- Comment each exported-style predicate with `% name(+In, -Out): description`.
- GNU Prolog lacks `foldl/4` and `format(atom(_), ...)`; use plain recursion and `format_to_atom/3`.
- TLA+: one small spec per protocol; `PascalCase` module names matching the file name.
- Schemas and snapshots: JSON, `snake_case` keys, stable entity identifiers (defined in #2).
- Facts carry provenance, timestamp and quality. Missing information is `unknown`, never silently healthy.
- Collectors are read-only: no configuration-changing commands.
- No production facts, hostnames, credentials or high-frequency telemetry in this repository.

## Contributing

1. Pick or open an issue; discuss large changes first.
2. Branch from `main`: `git switch -c <issue-number>-short-name`.
3. Make the change with tests and documentation.
4. Run the check above; it must pass (CI runs the same).
5. Open a pull request referencing the issue. Consequential infrastructure-facing changes need human review.

# Development

## Repository structure

This repository is the **generic assurance engine**. System-specific data lives in separate repositories (see [architecture/repositories.md](architecture/repositories.md)).

| Path | Responsibility |
|---|---|
| `docs/` | Architecture, collector, security and policy documentation |
| `schemas/` | JSON Schemas for the canonical model and the system manifest (the integration contracts) |
| `examples/` | Small reference fixtures shared by all tests (synthetic, never production data); `examples/invalid/` holds one deliberately broken snapshot per defect |
| `src/` | GNU Prolog: JSON helpers, JSON Schema subset validator, snapshot validation, snapshot-to-Prolog adapter (`kb_load.pl`), CLI (`sam`) |
| `prolog/generic/` | Generic reasoning rules of the knowledge base (`kb_*.pl`), independent of any system; see [architecture/prolog-model.md](architecture/prolog-model.md) |
| `prolog/libraries/` | Reusable Prolog libraries |
| `tla/modules/` | Reusable TLA+ modules; system compositions live in system repos |
| `ext/` | Vendored external tools: `tla2tools.jar` (TLA+ tools, includes the TLC model checker) |
| `adapters/` | Infrastructure adapters (IaC, Kubernetes, ...), always optional |
| `collectors/common/` | Collector interface and shared parsing helpers |
| `collectors/linux/`, `collectors/freebsd/` | Platform-specific, read-only collectors |
| `tests/` | Automated tests |
| `scripts/` | Project scripts, written in GNU Prolog and compiled |
| `Makefile` | Build, check and container targets (wraps `gplc`; see "Test and lint") |
| `.forgejo/workflows/` | Forgejo CI |

Collectors normalize into the canonical schema; they must not invent their own data structures.

## Environment

GNU Prolog is the implementation basis. No Python.

- Container image with GNU Prolog 1.5, `gplc` and the built libraries below: `ghcr.io/codiepp/prolog-utilities:latest`. CI uses it, with `PLLIB=/home/user/lib/gprolog`. It also has `node` and `git`, which the checkout action needs. The `code.sbclab.net/alex/prolog-utilities-ci:latest` image (the build environment for prolog-utilities itself) has the same tools and the libraries in `/opt/lib/gprolog`, so it works as well.
- Or install [GNU Prolog](http://www.gprolog.org/) >= 1.5 directly. `gplc` builds native binaries on Linux and FreeBSD.
- Libraries from [prolog-utilities](https://github.com/CodiePP/prolog-utilities) (included in the image under `/home/user/lib/gprolog`): `pl_toolbox` (JSON parser `from_json/2`, `json_from_file/2`, strings, streams) and `pl_regexp` (`pl_regexp/3`, POSIX regular expressions). Do not write own JSON or regex code. Outside the image build them with `./make.sh pl_toolbox pl_regexp` and point `PLLIB` at the directory holding `libpltoolbox-$(uname -s).a` and `libplregexp-$(uname -s).a`.
- For TLA+ work: a Java runtime (not part of the GNU Prolog image) and the vendored `ext/tla2tools.jar`. Run TLC from the repository root:

  ```sh
  java -cp ext/tla2tools.jar tlc2.TLC -config tla/<Spec>.cfg tla/<Spec>.tla
  ```

  From a system repository the jar is `engine/ext/tla2tools.jar`. The vendored jar is TLC 2.19 (8 August 2024, rev `5a47802`), pinned by checksum (SHA-256 `7a081106cccc86a6f739bfc1f79c0240758b08fd863b3ee9cb5634f958da73f6`). Update both values whenever the jar is replaced, and record the checker version in validation results (#9). Verified with OpenJDK 27; the CI image `prolog-utilities` still has no Java.
- No runtime dependency on Prometheus, Kubernetes or a specific infrastructure provider; those are optional adapters. There is no package manager: dependencies are vendored under `prolog/libraries/` or provided by the image.

## Test and lint

The `Makefile` wraps the commands below (plain make, works with GNU and BSD make); CI uses it.

| Target | Does |
|---|---|
| `make check` | lint and run all tests |
| `make sam` | build `build/sam` (see [cli.md](cli.md)) |
| `make sam-test` | build `sam` and test the binary on the fixtures: exit codes 0, 1 and 2, and JSON output. `make check` tests the Prolog code, this tests the compiled executable |
| `make embed` | regenerate `src/sam_schema_data.pl` after a schema change |
| `make docker-check`, `docker-sam`, `docker-sam-test`, `docker-embed` | the same inside the `prolog-utilities` image (needs Docker). The Linux binaries get the suffix `-docker` (`build/sam-docker`, `build/check-docker`) so they coexist with the native ones; run `build/sam-docker` inside the image: `docker run --rm -v "$PWD:/w" -w /w --entrypoint build/sam-docker ghcr.io/codiepp/prolog-utilities:latest validate model FILE` |
| `make clean` | remove `build/` |

`PLLIB` defaults to the image's `/home/user/lib/gprolog`; set it for a local install, for example `make PLLIB=$HOME/lib/gprolog check`. `IMAGE` selects another container image.

The equivalent without make:

```sh
export PLLIB=/home/user/lib/gprolog    # adjust outside the image
mkdir -p build && gplc -o build/check scripts/check.pl \
  $PLLIB/libpltoolbox-$(uname -s).a $PLLIB/libplregexp-$(uname -s).a && build/check
```

`scripts/check.pl` compiles every source under `src/` and `prolog/` with `gplc -c` (this is the lint step: GNU Prolog has no formatter or linter), then loads the sources and runs all tests. It exits non-zero on any lint failure, test failure or error. Tests run failure-driven (one `forall`), so each test's heap is reclaimed; a plain recursive loop exhausted the default stacks and appeared to hang once the suite grew. CI runs the same command. The libraries are linked explicitly; `check.pl` holds a never-called reference to them so `gplc` pulls them in although the sources are consulted at run time.

## Build the CLI

`make sam`, or without make:

```sh
mkdir -p build && gplc -o build/sam scripts/sam_main.pl src/*.pl \
  $PLLIB/libpltoolbox-$(uname -s).a $PLLIB/libplregexp-$(uname -s).a
build/sam validate model examples/reference-infrastructure.json
```

See [cli.md](cli.md). The binary carries the schema it was built with: `src/sam_schema_data.pl` is generated from `schemas/infrastructure.schema.json` and committed. After every schema change regenerate it with `make embed` (`test_cli_embedded_schema_is_current` fails otherwise); without make:

```sh
gplc -o build/embed_schema scripts/embed_schema.pl && build/embed_schema > src/sam_schema_data.pl
```

`scripts/sam_main.pl` is the entry point; it lives outside `src/` so that sourcing `src/` (tests, `check.pl`) does not run it.

In the container:

```sh
docker run --rm -v "$PWD:/w" -w /w -e PLLIB=/home/user/lib/gprolog \
  --entrypoint sh ghcr.io/codiepp/prolog-utilities:latest \
  -c 'mkdir -p build && gplc -o build/check scripts/check.pl $PLLIB/libpltoolbox-$(uname -s).a $PLLIB/libplregexp-$(uname -s).a && build/check'
```

### Writing tests

Add `tests/test_<topic>.pl`. Every zero-arity predicate named `test_*` is a test and passes if it succeeds, so nothing else may start with `test_`. Test files contain only tests and helpers named `t_*` (unique across files, all tests share one namespace); sources are loaded first. Fixtures come from `examples/` or captured command output; unit tests never touch live infrastructure.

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

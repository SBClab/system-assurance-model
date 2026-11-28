# Development

## Repository structure

This repository is the **generic assurance engine**. System-specific data lives in separate repositories (see [architecture/repositories.md](architecture/repositories.md)).

| Path | Responsibility |
|---|---|
| `docs/` | Architecture, collector, security and policy documentation |
| `schemas/` | JSON Schemas for the canonical model, the system manifest and a system's validation profiles and thresholds (the integration contracts) |
| `examples/` | Small reference fixtures shared by all tests (synthetic, never production data); `examples/invalid/` holds one deliberately broken snapshot per defect |
| `src/` | GNU Prolog: metric registry (`telemetry.pl`), JSON helpers, JSON Schema subset validator, snapshot validation, snapshot-to-Prolog adapter (`kb_load.pl`), system validation (`system.pl`, `system_prolog.pl`), CLI (`sam.pl`, `sam_report.pl`), the model editor's pure parts: list and search (`model_query.pl`), templates (`model_template.pl`), changes (`model_edit.pl`), the canonical file layout (`model_write.pl`), the alerting rules (`alert_config.pl` the monitor file, `alert_rules.pl` evaluation and state, `alert_message.pl` messages and curl) |
| `editor/` | `sam-edit`, the CLI that lists, searches and edits a system's model (`edit_cli.pl`; it writes the model file and runs the editor, so it is not part of `sam`); see [cli.md](cli.md#sam-edit) |
| `prolog/generic/` | Generic reasoning rules of the knowledge base (`kb_*.pl`; hardware health in `kb_health.pl`, extension points in `kb_hooks.pl`, profile checks and queries in `kb_checks.pl`), independent of any system; see [architecture/prolog-model.md](architecture/prolog-model.md) |
| `prolog/libraries/` | Reusable Prolog libraries |
| `tla/modules/` | Reusable TLA+ modules; system compositions live in system repos |
| `ext/` | Vendored external tools: `tla2tools.jar` (TLA+ tools, includes the TLC model checker) and its pin `tla2tools.jar.sha256` |
| `adapters/` | Infrastructure adapters (IaC, Kubernetes, ...), always optional |
| `collectors/common/` | Collector interface (`sam-collect`): runner, normalizer, shared parsers and text tools, `verify_observations.pl` (`sam-verify`), `alert_run.pl` (`sam-alert`); see [architecture/collector-interface.md](architecture/collector-interface.md) |
| `collectors/linux/`, `collectors/freebsd/`, `collectors/darwin/` | Platform-specific, read-only collectors: the command allowlist and the parsers ([Linux](collectors/linux.md), [FreeBSD](collectors/freebsd.md), [macOS](collectors/macos.md)) |
| `tests/` | Automated tests; `tests/fixtures/` holds captured command output for the collector tests (see its README) |
| `scripts/` | Project scripts, written in GNU Prolog and compiled |
| `deploy/kubernetes/` | `sam-alert` as a CronJob: image, wrapper script, kustomize base ([README](../deploy/kubernetes/sam-alert/README.md)) |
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

  `make tla-check` runs the engine's own models (`tla/modules/ObserverProtocol.tla`, [docs/formal/observer-protocol.md](formal/observer-protocol.md)); `JAVA=...` selects the runtime. From a system repository the jar is `engine/ext/tla2tools.jar`. `make tla-system SYSTEM=<dir>` checks a system's composition ([repositories.md](architecture/repositories.md#model-checking-the-composition)). The vendored jar is TLC 2.19 (8 August 2024, rev `5a47802`), pinned by its SHA-256 in `ext/tla2tools.jar.sha256` (`sha256sum -c` format). That file is embedded in `sam` (`make embed`): `make tla-system` runs only the pinned jar, and `sam validate system --tla-result` accepts only results of it. Replace the jar and the pin together, then `make embed`. Verified with OpenJDK 27 and 21; the CI TLA+ job runs in image `code.sbclab.net/sbc/tla-ci:2` (prolog-utilities plus Java, so `make tla-system` can build `sam`), built from [tla/Dockerfile](../tla/Dockerfile) with [tla/ci-image.sh](../tla/ci-image.sh).
- No runtime dependency on Prometheus, Kubernetes or a specific infrastructure provider; those are optional adapters. There is no package manager: dependencies are vendored under `prolog/libraries/` or provided by the image.

## Test and lint

The `Makefile` wraps the commands below (plain make, works with GNU and BSD make); CI uses it.

| Target | Does |
|---|---|
| `make check` | lint and run all tests |
| `make sam` | build `build/sam` (see [cli.md](cli.md)) |
| `make sam-test` | build `sam` and test the binary on the fixtures: exit codes 0, 1 and 2, and JSON output. `make check` tests the Prolog code, this tests the compiled executable |
| `make system SYSTEM=<dir>` | build `build/sam-<system_id>`: the engine linked with the system's Prolog; see [architecture/repositories.md](architecture/repositories.md#the-systems-own-binary) |
| `make system-test` | build the binaries of `examples/systems/gamma` and `delta` and test them: same model, different policies, different answers; a system that redefines an engine predicate is refused by validation and by the linker |
| `make tla-system SYSTEM=<dir>` | model-check the system's TLA+ composition with TLC; writes `build/tlc/<system_id>.json` (needs `sam` and Java) |
| `make tla-system-test` | the TLC flow on the fixtures: `alpha` passes and its result validates, `tla-violation` violates Authenticity and its result makes the system invalid |
| `make collect` | build `build/sam-collect`, the hardware inventory collector (see below) |
| `make collect-test` | build `sam` and `sam-collect` and test the collector binary: replay of every fixture, collecting this machine for real, and capture-then-replay giving the identical snapshot |
| `make verify`, `make verify-test`, `make verify-observations SYSTEM=<dir> OBSERVATIONS=<git dir> STATE=<file>` | build `build/sam-verify`, the engine side of the observation protocol; test the binary (exit codes, a silent host); run it on a local copy of the observations repository (see [below](#verify-the-observations)) |
| `make alert`, `make alert-test` | build `build/sam-alert` (alerting on the accepted observations; [alerting.md](alerting.md)); test the binary with a signed crafted observations repository and a fake sender (`tests/alert-test.sh`, `tests/fake-curl.sh`) |
| `make edit`, `make edit-test` | build `build/sam-edit` (list, search, add, modify and delete the entities of a system's model; [cli.md](cli.md#sam-edit)); test the binary on copies of the example systems |
| `make embed` | regenerate `src/sam_schema_data.pl` after a schema change or a new TLC pin |
| `make build-data` | write `build/sam_build_data.pl` (not committed): the engine commit and whether the tree has changes, linked into `sam` and `sam-collect` and loaded by `check`; those targets run it themselves. Outside a git checkout the commit is unknown |
| `make validate-system SYSTEM=<dir> [FORMAT=json]` | validate a system repository with its revisions and engine pin; see [architecture/repositories.md](architecture/repositories.md#validating-a-system-repository) |
| `make docker-check`, `docker-sam`, `docker-sam-test`, `docker-system-test`, `docker-collect`, `docker-collect-test`, `docker-verify`, `docker-verify-test`, `docker-alert`, `docker-alert-test`, `docker-edit`, `docker-edit-test`, `docker-embed` | the same inside the `prolog-utilities` image (needs Docker). The Linux binaries get the suffix `-docker` (`build/sam-docker`, `build/check-docker`) so they coexist with the native ones; run `build/sam-docker` inside the image: `docker run --rm -v "$PWD:/w" -w /w --entrypoint build/sam-docker ghcr.io/codiepp/prolog-utilities:latest validate model FILE` |
| `make clean` | remove `build/` |

`PLLIB` defaults to the image's `/home/user/lib/gprolog`; set it for a local install, for example `make PLLIB=$HOME/lib/gprolog check`. `IMAGE` selects another container image.

The equivalent without make:

```sh
export PLLIB=/home/user/lib/gprolog    # adjust outside the image
make build-data && gplc -o build/check scripts/check.pl collectors/native/*.pl collectors/native/*.c \
  $PLLIB/libpltoolbox-$(uname -s).a $PLLIB/libplregexp-$(uname -s).a && MAX_ATOM=131072 build/check
```

`tests/test_publish.pl` runs real git against a local bare repository; its signed test needs `ssh-keygen` and is skipped, with a message, where there is none or where AppArmor confines it. The CI images install it (`openssh-client` in `tla/Dockerfile` and in the prolog-utilities image); until those are rebuilt the `check` job skips the test. `MAX_ATOM=131072`: GNU Prolog never frees atoms, and the whole suite in one process needs more than the default 32768.

`scripts/check.pl` compiles every source under `src/` and `prolog/` with `gplc -c` (this is the lint step: GNU Prolog has no formatter or linter), then loads the sources and runs all tests. It exits non-zero on any lint failure, test failure or error. Tests run failure-driven (one `forall`), so each test's heap is reclaimed; a plain recursive loop exhausted the default stacks and appeared to hang once the suite grew. CI runs the same command. The libraries are linked explicitly; `check.pl` holds a never-called reference to them so `gplc` pulls them in although the sources are consulted at run time. The collector's C runner (`collectors/native/`) is linked, not consulted: its `foreign/1` declaration only works compiled, so that directory is not in the source list of `check.pl`.

## Build the CLI

`make sam`, or without make:

```sh
make build-data && gplc -o build/sam scripts/sam_main.pl src/*.pl prolog/generic/*.pl build/sam_build_data.pl \
  $PLLIB/libpltoolbox-$(uname -s).a $PLLIB/libplregexp-$(uname -s).a
build/sam validate model examples/reference-infrastructure.json
```

See [cli.md](cli.md). The binary carries the schemas it was built with: `src/sam_schema_data.pl` is generated from the schemas in `schemas/` and `ext/tla2tools.jar.sha256` (the `embedded/2` table of `scripts/embed_schema.pl`) and committed. After every change of one of them regenerate it with `make embed` (the `test_*_embedded_*` tests fail otherwise); without make:

```sh
gplc -o build/embed_schema scripts/embed_schema.pl && build/embed_schema > src/sam_schema_data.pl
```

`scripts/sam_main.pl` is the entry point; it lives outside `src/` so that sourcing `src/` (tests, `check.pl`) does not run it. `build/sam_build_data.pl` holds `sam_build(Commit, Dirty)`; `sam validate system` reports it and checks it against `--engine-pin`.

In the container:

```sh
docker run --rm -v "$PWD:/w" -w /w -e PLLIB=/home/user/lib/gprolog \
  --entrypoint sh ghcr.io/codiepp/prolog-utilities:latest \
  -c 'mkdir -p build && gplc -o build/check scripts/check.pl collectors/native/*.pl collectors/native/*.c $PLLIB/libpltoolbox-$(uname -s).a $PLLIB/libplregexp-$(uname -s).a && MAX_ATOM=131072 build/check'
```

## Build the collector

`make collect` builds `build/sam-collect`, the hardware inventory collector ([architecture/collector-interface.md](architecture/collector-interface.md)); without make:

```sh
make build-data && gplc -o build/sam-collect scripts/collect_main.pl src/*.pl prolog/generic/*.pl build/sam_build_data.pl collectors/*/*.pl collectors/native/*.c \
  $PLLIB/libpltoolbox-$(uname -s).a $PLLIB/libplregexp-$(uname -s).a
build/sam-collect > snapshot.json && build/sam validate model snapshot.json
```

An observer for one host embeds its configuration (issue #18, [security/remote-observer.md](security/remote-observer.md#git-hardening-sam-publish)):

```sh
make collect OBSERVER_HOST_ID=host:node-01 \
  OBSERVER_URL=https://code.example.org/SBC/sam-mysystem-observations.git \
  OBSERVER_PIN=sha256//<base64 of the server key> OBSERVER_CA=path/to/ca.pem \
  [OBSERVER_BINARIES='uname=/nix/store/.../bin/uname ...']
build/sam-collect --version     # shows the embedded configuration
```

`scripts/embed_observer_config.pl` validates the values (an invalid one fails the build) and writes `build/observer_config_data.pl`, which only this build links. A configured build also links `build/sam-publish`, the publisher. Without `OBSERVER_URL` the binary is unconfigured, the normal development build. The pin is the SHA-256 of the server's public key in base64, e.g. `openssl s_client -connect HOST:443 -servername HOST < /dev/null | openssl x509 -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | base64`.

It links the same schema and validator as `sam`, so a binary needs nothing but the system's own tools at run time. One binary per platform: build it on (or for) every operating system and architecture you collect on. `make collect-test` checks the result; run it after building on a new platform (FreeBSD, Linux on arm64, riscv64 or armv7, macOS).

Build requirements per platform: GNU Prolog 1.5 or later (`gplc`), the C compiler it uses (`gcc` or `cc`; `gplc` compiles `collectors/native/*.c` with it, see [Native code](#native-code)) and the two libraries. Debian 13 and Ubuntu 24.04 have no GNU Prolog package for arm64 and riscv64 and an old one for amd64; build it from the source tarball as `ci/install-deps.sh` of prolog-utilities does. On 32-bit ARM, GNU Prolog 1.5.0 does not build in a Debian 13 container (`gplc` crashes in `Fd2C`); see the status in [collectors/linux.md](collectors/linux.md).

Both libraries can be built without SWI-Prolog: `make -C pl_toolbox libpltoolbox-$(uname -s).a` and `make -C pl_regexp libplregexp-$(uname -s).a` in the prolog-utilities tree.

### Writing tests

Add `tests/test_<topic>.pl`. Every zero-arity predicate named `test_*` is a test and passes if it succeeds, so nothing else may start with `test_`. Test files contain only tests and helpers named `t_*` (unique across files, all tests share one namespace); sources are loaded first. Fixtures come from `examples/` or captured command output; unit tests never touch live infrastructure.

## Verify the observations

`make verify` builds `build/sam-verify` (collectors, the engine and the C runner linked, no observer configuration). It reads a local bare repository of the observations and the system's `allowed_signers`, and writes the state file ([cli.md](cli.md#sam-verify), [security/remote-observer.md](security/remote-observer.md#the-engine-side-sam-verify)):

```sh
make verify-observations SYSTEM=../sam-mysystem OBSERVATIONS=observations.git STATE=build/observations-state.json
```

It needs `git` and `ssh-keygen` (OpenSSH) at their usual absolute paths (`collector_<p>_binary/2`). `tests/test_verify.pl` tests the rules on crafted facts and the whole flow with real git and real signatures (a first acceptance, unchanged, the next snapshot, a rewound branch, a foreign signer, an unsigned commit, hostile trees and records); `tests/craft-commit.sh` makes the hostile signed commits. The signed cases need an `ssh-keygen` that can write a key and are skipped, with a message, otherwise (an AppArmor-confined `ssh-keygen`).

## Native code

`collectors/native/` holds the only C of the project, linked into `sam-collect`, `sam-publish` and `build/check` through the gplc foreign interface (`collector_spawn.pl` declares it; it is linked, never consulted). It needs nothing but libc:

| File | Why it is C |
|---|---|
| `collector_spawn.c` | GNU Prolog's `popen/3` and `exec/5` run `$SHELL -c`, and `spawn/3` cannot capture output: programs are started with `execve`, an argument vector and a fixed environment, with a timeout and an output limit ([security/remote-observer.md](security/remote-observer.md#binaries-arguments-and-paths)); their output can go into a file instead of a list (`collector_spawn_file_c`: blobs of the observations repository, up to 16 MiB, never held in memory; no file is left after a timeout or an overflow) |
| `collector_sha256.c` | GNU Prolog has no digest. The commit record carries the SHA-256 of the snapshot (`snapshot.sha256`, [schemas/observation-commit.schema.json](../schemas/observation-commit.schema.json)) |

**SHA-256 is our own implementation, not OpenSSL's libcrypto** (decided in #18). Linking libcrypto is feasible: OpenSSL 3 with headers is present on every build host (FreeBSD base system, `libssl-dev` on Debian and Ubuntu, the CI image) except macOS, where it comes from Homebrew. It was rejected because:

- **Binary size.** Linked statically, libcrypto adds several MB to every binary. Linked dynamically, the binaries are no longer self-contained: they depend on a `libcrypto.so` at run time, and hosts carry several versions side by side (the arm64 test host has 1.1 and 3).
- **Complexity of an external dependency.** A new build requirement (`libssl-dev`, Homebrew paths in the Makefile on macOS, an input of the NixOS derivation) for about 70 lines of C.
- **The risk is covered by tests.** The digest protects no secret, so constant time and hardware acceleration do not matter; what matters is correctness, and SHA-256 is deterministic: `test_colc_sha256_nist_vectors` checks the FIPS 180-2 examples (empty, one block, the 448- and 896-bit messages across the padding boundary, one million `a`), and the implementation was compared with `shasum -a 256` at the padding edge sizes (0, 55, 56, 63, 64, 119, 120 bytes, 1 MB).

Revisit the decision if the project needs more cryptography than this one digest (signature checks run `ssh-keygen`, TLS is git's).

## Conventions

- GNU Prolog has no module system: prefix predicates with their component (`sam_`, `snapshot_`, `kb_`, `collector_`) and keep one concern per file.
- System repositories name every predicate `sys_*`; nothing in the engine starts with `sys_`. A hook is a `sys_*` predicate the generic rules ask through `kb_hook/2` (prolog/generic/kb_hooks.pl); a new hook needs a `kb_hook/2` entry, a documented default and a test with the hook defined and undefined. See [architecture/prolog-model.md](architecture/prolog-model.md#extension-points).
- `snake_case` atoms and predicates; `Capitalised` variables; 4-space indentation.
- Comment each exported-style predicate with `% name(+In, -Out): description`.
- GNU Prolog lacks `foldl/4` and `format(atom(_), ...)`; use plain recursion and `format_to_atom/3`.
- GNU Prolog 1.5 pitfalls met so far (the first two have regression tests in `tests/test_collector_common.pl`): `atom_codes/2` hangs when it builds an atom from about 16000 codes, so command output is handled as lines, and the pl_toolbox `to_json/2` hangs on text of that size, so the collector writes its JSON piece by piece (`collectors/common/collector_json.pl`); there is no `append/2`, `sumlist/2` or `exclude/3`; `truncate/1` only accepts a float; `format_to_atom/3` rejects a format string containing `%s`; an atom that is an operator (`'/'`, `'-'`) as an operand needs brackets; a `!` in one clause of a predicate that is called through `findall` also cuts the clauses after it; `gplc -c` prints a warning, not an error, for a discontiguous predicate and ignores the late clauses (check for warnings after editing).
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

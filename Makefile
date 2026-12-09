# Build, check and containers. Plain make, portable to GNU make and BSD make
# (the engine targets Linux and FreeBSD): no GNU extensions, targets are phony. BSD make
# runs recipes with sh -e: a command that is expected to fail needs `|| ...`.
#
#   make            build build/sam
#   make check      lint and run all tests (same as CI)
#   make sam-test   build sam and test the binary on the fixtures
#   make system SYSTEM=<dir>
#                   build build/sam-<system_id>: the engine linked with the system's Prolog
#   make system-test  build the example systems gamma and delta and test their binaries
#   make collect    build build/sam-collect (the hardware inventory collector)
#   make collect OBSERVER_URL=https://... OBSERVER_HOST_ID=host:NAME OBSERVER_PIN=sha256//... OBSERVER_CA=<pem> [OBSERVER_BINARIES='name=/path ...']
#                   the same for one observer host, with its configuration embedded
#   make collect-test  build both and test sam-collect: fixture replay, this machine
#   make verify     build build/sam-verify: which host observations the engine accepts (#18)
#   make verify-observations SYSTEM=<dir> OBSERVATIONS=<git dir> STATE=<file> [FORMAT=json] [NOW=<timestamp>]
#                   verify the heads of the observation branches against the system's allowed_signers
#   make verify-test  build sam-verify and test the binary
#   make history-snapshot SYSTEM=<dir> OBSERVATIONS=<git dir> HOST=host:ID COMMIT=OID
#                   verify one historical commit in an isolated worker and print typed CSV
#   make history-ingest DB=<file> CSV=<file> DUCKDB_HOME=<dir> [SCHEMA=export/history-schema.sql]
#                   create the DuckDB schema and transactionally ingest one worker CSV
#   make history SYSTEM=<dir> OBSERVATIONS=<git dir> DB=<file> VERIFY_STATE=<file> DUCKDB_HOME=<dir>
#                   verify heads, walk from DuckDB checkpoints and ingest a bounded historical batch
#   make history-pod  build the pod-side history binaries with Linux platform tools only
#   make export SYSTEM=<dir> OBSERVATIONS=<git dir> DB=<file> VERIFY_STATE=<file> DUCKDB_HOME=<dir> OUT=<dir> [PARQUET_DIR=<dir>]
#                   write the static UI export from verified heads and DuckDB history
#   make export-test  run the exporter end-to-end on a crafted signed observation repo
#   make alert      build build/sam-alert: alerts on the accepted observations (#33)
#   make alert-test build sam-alert and test the binary with a crafted observations repository and a fake sender
#   make edit       build build/sam-edit: list, search, add, modify and delete entities of a system's model
#   make edit-test  build sam-edit and test the binary on copies of the example systems
#   make embed      regenerate src/sam_schema_data.pl after a schema change
#   make build-data write build/sam_build_data.pl: the engine commit and whether the tree
#                   is modified (done by sam, collect and check)
#   make validate-system SYSTEM=<dir> [FORMAT=json] [TLA_RESULT=build/tlc/<system_id>.json]
#                   validate a system repository with its revisions and engine pin
#                   (what a system's CI runs: make -C engine validate-system SYSTEM=..)
#   make tla-check  model-check the TLA+ specs with TLC (needs Java; runs in the CI image code.sbclab.net/sbc/tla-ci)
#   make tla-system SYSTEM=<dir>
#                   model-check the system's TLA+ composition: build/tlc/<system_id>.json
#   make tla-system-test  the TLC flow on the fixtures (alpha passes, tla-violation fails)
#   make docker-check | docker-sam | docker-sam-test | docker-system-test | docker-collect | docker-collect-test | docker-verify | docker-verify-test | docker-alert | docker-alert-test | docker-edit | docker-edit-test | docker-embed
#                   the same inside the prolog-utilities image; the binaries get the
#                   suffix -docker (build/sam-docker, build/check-docker, ...) so they
#                   coexist with the native ones
#   make clean
#
# PLLIB: directory with libpltoolbox-$(uname -s).a and libplregexp-$(uname -s).a
# (default: the location inside the container image).
# SUFFIX: appended to the names of the binaries in build/ (default: none).

PLLIB  ?= /home/user/lib/gprolog
IMAGE  ?= ghcr.io/codiepp/prolog-utilities:latest
GPLC   ?= gplc
JAVA   ?= java
SUFFIX ?=
FORMAT ?= text

LIBS = $(PLLIB)/libpltoolbox-$$(uname -s).a $(PLLIB)/libplregexp-$$(uname -s).a

# The engine: every binary links all of it (src/ refers to the generic rules).
ENGINE = src/*.pl prolog/generic/*.pl

# The collector runs programs through C (collectors/native/collector_spawn.c: no shell);
# gplc compiles it with the C compiler it links with.
NATIVE_C = collectors/native/*.c

SAM = build/sam$(SUFFIX)
COLLECT = build/sam-collect$(SUFFIX)
PUBLISH = build/sam-publish$(SUFFIX)
VERIFY = build/sam-verify$(SUFFIX)
EDIT = build/sam-edit$(SUFFIX)
ALERT = build/sam-alert$(SUFFIX)
HISTORY_SNAPSHOT = build/sam-history-snapshot$(SUFFIX)
HISTORY_INGEST = build/sam-history-ingest$(SUFFIX)
HISTORY = build/sam-history$(SUFFIX)
EXPORTER = build/sam-export$(SUFFIX)

.PHONY: all sam sam-test edit edit-test alert alert-test system system-test collect collect-test verify verify-observations verify-test history-benchmark history-snapshot history-ingest history history-pod history-query-test export export-test check embed build-data validate-system tla-check tla-system tla-system-test clean docker-check docker-sam docker-sam-test docker-system-test docker-collect docker-collect-test docker-verify docker-verify-test docker-alert docker-alert-test docker-edit docker-edit-test docker-embed

all: sam

# The engine revision embedded in the binaries (issue #9): only from a git checkout
# whose top level is this directory (never the enclosing system repository). Untracked
# files count as modifications (src/*.pl is a glob). Where git fails (the docker image
# on a foreign-owned checkout) an existing file is kept, so the docker-* targets carry
# the revision written on the host.
BUILD_DATA = build/sam_build_data.pl

build-data:
	@mkdir -p build; \
	if [ "$$(git rev-parse --show-toplevel 2>/dev/null)" = "$$(pwd -P)" ] && \
	   c=$$(git rev-parse HEAD 2>/dev/null) && s=$$(git status --porcelain 2>/dev/null); then \
	  if [ -z "$$s" ]; then d=false; else d=true; fi; \
	  printf "%% GENERATED by make build-data. Do not edit.\nsam_build('%s', %s).\n" "$$c" "$$d" > $(BUILD_DATA); \
	elif [ ! -f $(BUILD_DATA) ]; then \
	  printf "%% GENERATED by make build-data outside a git checkout.\nsam_build(unknown, true).\n" > $(BUILD_DATA); \
	fi

sam: build-data
	$(GPLC) -o $(SAM) scripts/sam_main.pl $(ENGINE) $(BUILD_DATA) $(LIBS)

# The observer configuration (collectors/common/observer_config.pl): with OBSERVER_URL
# set, scripts/embed_observer_config.pl validates the values and the binary embeds them;
# without it the binary is unconfigured (a development build). A configured build also links
# the publisher, build/sam-publish (collectors/common/collector_publish.pl). The data file is
# written and linked in the same run only, so no other host's configuration is reused.
OBSERVER_DATA = build/observer_config_data.pl

collect: build-data
	@rm -f $(OBSERVER_DATA); cfg=; \
	if [ -n "$(OBSERVER_URL)" ]; then \
	  $(GPLC) -o build/embed_observer_config$(SUFFIX) scripts/embed_observer_config.pl collectors/common/observer_config.pl && \
	  build/embed_observer_config$(SUFFIX) --host-id "$(OBSERVER_HOST_ID)" --url "$(OBSERVER_URL)" \
	    --pin "$(OBSERVER_PIN)" --ca "$(OBSERVER_CA)" --binaries "$(OBSERVER_BINARIES)" > $(OBSERVER_DATA).new && \
	  mv $(OBSERVER_DATA).new $(OBSERVER_DATA) || { rm -f $(OBSERVER_DATA).new; exit 2; }; \
	  cfg=$(OBSERVER_DATA); echo "observer configuration: $(OBSERVER_HOST_ID), $(OBSERVER_URL)"; \
	fi; \
	echo "$(GPLC) -o $(COLLECT) scripts/collect_main.pl $(ENGINE) $(BUILD_DATA) $$cfg collectors/*/*.pl $(NATIVE_C) $(LIBS)"; \
	$(GPLC) -o $(COLLECT) scripts/collect_main.pl $(ENGINE) $(BUILD_DATA) $$cfg collectors/*/*.pl $(NATIVE_C) $(LIBS) && \
	if [ -n "$$cfg" ]; then \
	  echo "$(GPLC) -o $(PUBLISH) scripts/publish_main.pl ... $$cfg ..."; \
	  $(GPLC) -o $(PUBLISH) scripts/publish_main.pl $(ENGINE) $(BUILD_DATA) $$cfg collectors/*/*.pl $(NATIVE_C) $(LIBS); \
	fi

# The system repository's revision and its engine pin come from git here, so that
# sam itself runs no programs. A modified system tree (including engine/ not at the
# pinned commit) is refused before sam runs. TLA_RESULT: the file make tla-system wrote,
# recorded in the result (sam validate system --tla-result).
validate-system: sam
	@if [ -z "$(SYSTEM)" ]; then echo "usage: make validate-system SYSTEM=<system repository>"; exit 2; fi; \
	s=$$(git -C "$(SYSTEM)" status --porcelain) || exit 2; \
	if [ -n "$$s" ]; then echo "validate-system: $(SYSTEM) has uncommitted changes:"; echo "$$s"; exit 1; fi; \
	rev=$$(git -C "$(SYSTEM)" rev-parse HEAD) || exit 2; \
	pin=$$(git -C "$(SYSTEM)" rev-parse HEAD:engine 2>/dev/null) || { echo "validate-system: $(SYSTEM) has no engine/ submodule"; exit 1; }; \
	if [ -n "$(TLA_RESULT)" ]; then set -- --tla-result "$(TLA_RESULT)"; else set --; fi; \
	$(SAM) validate system "$(SYSTEM)" --system-revision "$$rev" --engine-pin "$$pin" "$$@" --format $(FORMAT)

# A system's own binary (issue #20, docs/architecture/prolog-model.md#system-prolog):
# the engine and the system's prolog.entrypoint (with the files it includes) linked
# into build/sam-<system_id>. The system must pass `sam validate system` first, which
# also checks its Prolog source; the linker then refuses any system clause of an
# engine predicate (duplicate symbol). The paths come from `sam system-info`, so
# make parses no JSON.
system: sam
	@if [ -z "$(SYSTEM)" ]; then echo "usage: make system SYSTEM=<system repository>"; exit 2; fi; \
	info=$$($(SAM) system-info "$(SYSTEM)") || exit 1; \
	id=$$(echo "$$info" | sed -n 's/^system_id=//p'); \
	pl=$$(echo "$$info" | sed -n 's/^prolog=//p'); \
	printf "%% GENERATED by make system. Do not edit.\nsam_system_id('%s').\n" "$$id" > build/sam_system_$$id.pl; \
	if [ -n "$$pl" ]; then pl="$(SYSTEM)/$$pl"; fi; \
	$(GPLC) -o build/sam-$$id$(SUFFIX) scripts/sam_main.pl $(ENGINE) $$pl $(BUILD_DATA) build/sam_system_$$id.pl $(LIBS) && \
	echo "built build/sam-$$id$(SUFFIX)"

# The model editor (editor/edit_cli.pl, docs/cli.md#sam-edit): a binary of its own
# because it writes the model file and runs the operator's editor, which `sam` never does. It links
# the collectors for the clock (date) and SHA-256.
edit: build-data
	$(GPLC) -o $(EDIT) scripts/edit_main.pl $(ENGINE) editor/*.pl $(BUILD_DATA) collectors/*/*.pl $(NATIVE_C) $(LIBS)

# Black-box test of the compiled binary: exit codes and output on the fixtures.
# (The unit tests of src/sam.pl are in tests/test_cli.pl, run by `make check`.)
sam-test: sam
	@fail=0; \
	expect() { want=$$1; shift; rc=0; "$$@" >/dev/null 2>&1 || rc=$$?; \
	  if [ $$rc -eq $$want ]; then echo "ok   [$$want] $$*"; \
	  else echo "FAIL [exit $$rc, want $$want] $$*"; fail=1; fi; }; \
	for f in examples/minimal-snapshot.json examples/reference-infrastructure.json \
	         examples/reference-infrastructure-failure.json; do \
	  expect 0 $(SAM) validate schema $$f; expect 0 $(SAM) validate model $$f; \
	done; \
	for f in examples/invalid/*.json; do expect 1 $(SAM) validate model $$f; done; \
	expect 0 $(SAM) validate schema examples/invalid/duplicate-id.json; \
	expect 2 $(SAM); \
	expect 2 $(SAM) validate model examples/does-not-exist.json; \
	expect 2 $(SAM) validate bogus examples/minimal-snapshot.json; \
	for d in examples/systems/*/; do expect 0 $(SAM) validate system $$d; done; \
	for d in examples/invalid/systems/*/; do \
	  case $$d in *no-manifest/) expect 2 $(SAM) validate system $$d;; \
	              *tla-violation/) expect 0 $(SAM) validate system $$d;; \
	              *) expect 1 $(SAM) validate system $$d;; esac; \
	done; \
	expect 2 $(SAM) validate system examples/systems/alpha --engine-pin HEAD; \
	expect 1 $(SAM) validate system examples/invalid/systems/tla-violation --tla-result examples/invalid/tlc/violation.json; \
	for f in examples/invalid/tlc/*.json; do expect 1 $(SAM) validate system examples/systems/alpha --tla-result $$f; done; \
	expect 0 $(SAM) validate system examples/systems/alpha --tla-result examples/tlc/alpha.json; \
	expect 2 $(SAM) validate system examples/systems/alpha --tla-result examples/does-not-exist.json; \
	out=$$($(SAM) validate model examples/invalid/duplicate-id.json --format json) || true; \
	case $$out in \
	  '{"valid":false,'*) echo "ok   json output of an invalid snapshot";; \
	  *) echo "FAIL json output: $$out"; fail=1;; \
	esac; \
	exit $$fail

# Black-box test of sam-edit: list and search on a system, add, modify and delete on a copy
# of beta (its model is in the canonical layout, so add then delete restores the bytes),
# exit codes 0/1/2/3. The editor loop needs a terminal and is not run here; tests/test_edit.pl
# covers the rest (make check).
edit-test: sam edit
	@fail=0; \
	expect() { want=$$1; shift; rc=0; "$$@" >/dev/null 2>&1 </dev/null || rc=$$?; \
	  if [ $$rc -eq $$want ]; then echo "ok   [$$want] $$*"; else echo "FAIL [exit $$rc, want $$want] $$*"; fail=1; fi; }; \
	G=examples/systems/gamma; \
	expect 0 $(EDIT) --version; expect 0 $(EDIT) --help; expect 2 $(EDIT); expect 2 $(EDIT) --bogus; \
	expect 0 $(EDIT) list sites $$G; expect 0 $(EDIT) list racks $$G --site site:lab; \
	expect 0 $(EDIT) list hosts $$G --format json; expect 0 $(EDIT) list $$G host:node-01 --type disk; \
	expect 0 $(EDIT) search name $$G etcd; expect 0 $(EDIT) search name $$G no-such-thing; \
	expect 0 $(EDIT) search dependents $$G host:node-01 --transitive; \
	expect 2 $(EDIT) list sites examples/does-not-exist; expect 2 $(EDIT) search dependents $$G host:nope; \
	expect 2 $(EDIT) search name $$G '['; expect 2 $(EDIT) list $$G service:etcd-1; \
	expect 1 $(EDIT) list sites examples/invalid/systems/path-escape; \
	rm -rf build/edit-test; mkdir -p build/edit-test; cp -R examples/systems/beta build/edit-test/beta; B=build/edit-test/beta; \
	cp $$B/model/infrastructure.json build/edit-test/original.json; \
	printf "entity(host, nixos31, [status(declared), provenance('test'), attr(role, build, declared)]).\nhosted_by('site:beta-lab', assumed).\n" > build/edit-test/host.pl; \
	printf "entity(host, 'Bad', [status(declared), provenance('test')]).\n" > build/edit-test/bad.pl; \
	expect 0 $(EDIT) add host $$B --template; \
	expect 1 $(EDIT) add host $$B --from build/edit-test/bad.pl; \
	expect 2 $(EDIT) add host $$B; \
	expect 2 $(EDIT) add host $$B --from build/edit-test/does-not-exist.pl; \
	expect 0 $(EDIT) add host $$B --from build/edit-test/host.pl --now 2030-01-01T00:00:00Z; \
	expect 0 $(SAM) validate system $$B; \
	expect 1 $(EDIT) add host $$B --from build/edit-test/host.pl; \
	expect 0 $(EDIT) modify $$B host:nixos31 --template; \
	expect 3 $(EDIT) delete $$B host:nixos31; \
	expect 0 $(EDIT) delete $$B --name '^nixos' --yes; \
	if cmp -s $$B/model/infrastructure.json build/edit-test/original.json; then echo "ok   add then delete restores the model byte for byte"; \
	else echo "FAIL add then delete changed the model"; fail=1; fi; \
	if [ -e $$B/model/infrastructure.json.sam-edit ]; then echo "FAIL a temporary file is left"; fail=1; else echo "ok   no temporary file is left"; fi; \
	exit $$fail

# Black-box test of per-system binaries: gamma and delta share the model and the
# generic rules, but gamma's etcd cluster needs all members (sys_quorum_policy/2) and
# gamma requires monitoring of fewer entities (sys_requires_monitoring/1), so their
# answers differ. A system that redefines an engine predicate is refused by
# validation, and by the linker when forced past it.
system-test: sam
	@fail=0; \
	expect() { want=$$1; shift; rc=0; "$$@" >/dev/null 2>&1 || rc=$$?; \
	  if [ $$rc -eq $$want ]; then echo "ok   [$$want] $$*"; \
	  else echo "FAIL [exit $$rc, want $$want] $$*"; fail=1; fi; }; \
	for s in gamma delta; do \
	  $(MAKE) system SYSTEM=examples/systems/$$s > build/system-$$s.out 2>&1 || \
	    { echo "FAIL make system SYSTEM=examples/systems/$$s (build/system-$$s.out)"; fail=1; }; \
	done; \
	G=build/sam-gamma$(SUFFIX); D=build/sam-delta$(SUFFIX); \
	expect 0 $$G query examples/systems/gamma depends_on service:k8s-control-plane; \
	expect 0 $$G query examples/systems/gamma missing_monitoring --format json; \
	g=$$($$G query examples/systems/gamma affected_by_failure host:node-01); \
	d=$$($$D query examples/systems/delta affected_by_failure host:node-01); \
	case "$$g" in *service:k8s-control-plane*) echo "ok   gamma (quorum all): host:node-01 takes down service:k8s-control-plane";; \
	  *) echo "FAIL gamma affected_by_failure host:node-01: $$g"; fail=1;; esac; \
	case "$$d" in *service:k8s-control-plane*) echo "FAIL delta affected_by_failure host:node-01: $$d"; fail=1;; \
	  *) echo "ok   delta (quorum majority): service:k8s-control-plane survives host:node-01";; esac; \
	g=$$($$G query examples/systems/gamma missing_monitoring); \
	d=$$($$D query examples/systems/delta missing_monitoring); \
	if [ "$$g" != "$$d" ]; then echo "ok   gamma and delta differ in missing_monitoring"; \
	else echo "FAIL gamma and delta give the same missing_monitoring: $$g"; fail=1; fi; \
	expect 0 $$G report examples/systems/gamma; \
	expect 1 $$D report examples/systems/delta; \
	expect 1 $$D report examples/systems/delta --format json; \
	expect 2 $$G report examples/systems/delta; \
	expect 2 $$G query examples/systems/gamma health host:does-not-exist; \
	expect 2 $$G query examples/systems/gamma bogus; \
	expect 2 $$G query examples/systems/gamma affected_by_failure; \
	expect 2 $(SAM) report examples/systems/gamma; \
	expect 0 $(SAM) system-info examples/systems/beta; \
	expect 1 $(SAM) system-info examples/invalid/systems/prolog-redefines-kb; \
	expect 2 $(SAM) system-info examples/does-not-exist; \
	rc=0; $(MAKE) system SYSTEM=examples/invalid/systems/prolog-redefines-kb > build/system-refused.out 2>&1 || rc=$$?; \
	if [ $$rc -ne 0 ]; then echo "ok   make system refuses prolog-redefines-kb"; \
	else echo "FAIL make system built prolog-redefines-kb"; fail=1; fi; \
	if $(GPLC) -o build/sam-forced$(SUFFIX) scripts/sam_main.pl $(ENGINE) examples/invalid/systems/prolog-redefines-kb/prolog/load.pl \
	     $(BUILD_DATA) $(LIBS) > build/forced.out 2>&1; then echo "FAIL the linker accepted a redefined kb_ predicate"; fail=1; \
	elif grep -qiE 'duplicate|multiple definition' build/forced.out; then echo "ok   the linker refuses a redefined kb_ predicate"; \
	else echo "FAIL the forced link failed for another reason (build/forced.out)"; fail=1; fi; \
	exit $$fail

# Black-box test of sam-collect: the fixtures are replayed (no command runs) and must
# give valid snapshots (the telemetry ones with --telemetry); then this machine is collected
# for real, with and without telemetry, and the capture of that
# run, replayed, must give the identical snapshot.
# The engine side of the observation protocol (issue #18, collectors/common/verify_observations.pl):
# sam-verify decides which host observations the engine accepts. It reads a local copy of
# the observations repository and writes the state file (the last accepted commits).
verify: build-data
	$(GPLC) -o $(VERIFY) scripts/verify_main.pl $(ENGINE) $(BUILD_DATA) collectors/*/*.pl $(NATIVE_C) $(LIBS)

# Benchmark bounded history verification against a local mirror. Input repositories remain read-only.
history-benchmark: build-data
	$(GPLC) -o build/sam-history-benchmark$(SUFFIX) scripts/history_benchmark_main.pl $(ENGINE) $(BUILD_DATA) collectors/*/*.pl $(NATIVE_C) $(LIBS)
	@if [ -z "$(SYSTEM)" ] || [ -z "$(OBSERVATIONS)" ] || [ -z "$(HOST)" ] || [ -z "$(COMMITS)" ]; then echo "usage: make history-benchmark SYSTEM=<dir> OBSERVATIONS=<git dir> HOST=host:ID COMMITS=N"; exit 2; fi
	build/sam-history-benchmark$(SUFFIX) "$(SYSTEM)" --repo "$(OBSERVATIONS)" --host "$(HOST)" --commits "$(COMMITS)"

# Verify one historical commit in an isolated process and emit normalized CSV.
history-snapshot: build-data
	$(MAKE) history-pod
	@if [ -z "$(SYSTEM)" ] || [ -z "$(OBSERVATIONS)" ] || [ -z "$(HOST)" ] || [ -z "$(COMMIT)" ]; then echo "usage: make history-snapshot SYSTEM=<dir> OBSERVATIONS=<git dir> HOST=host:ID COMMIT=OID"; exit 2; fi
	$(HISTORY_SNAPSHOT) "$(SYSTEM)" --repo "$(OBSERVATIONS)" --host "$(HOST)" --commit "$(COMMIT)"

history-ingest: history-pod
	@if [ -z "$(DB)" ] || [ -z "$(CSV)" ] || [ -z "$(DUCKDB_HOME)" ]; then echo "usage: make history-ingest DB=<file> CSV=<file> DUCKDB_HOME=<dir> [SCHEMA=export/history-schema.sql]"; exit 2; fi
	$(HISTORY_INGEST) "$(DB)" "$(CSV)" "$(DUCKDB_HOME)" "$(if $(SCHEMA),$(SCHEMA),export/history-schema.sql)"

history: history-pod
	@if [ -z "$(SYSTEM)" ] || [ -z "$(OBSERVATIONS)" ] || [ -z "$(DB)" ] || [ -z "$(VERIFY_STATE)" ] || [ -z "$(DUCKDB_HOME)" ]; then echo "usage: make history SYSTEM=<dir> OBSERVATIONS=<git dir> DB=<file> VERIFY_STATE=<file> DUCKDB_HOME=<dir> [MAX_COMMITS=500] [SCHEMA=export/history-schema.sql] [NOW=TIMESTAMP]"; exit 2; fi
	@if [ -n "$(NOW)" ]; then set -- --now "$(NOW)"; else set --; fi; \
	$(HISTORY) "$(SYSTEM)" --repo "$(OBSERVATIONS)" --db "$(DB)" --verify-state "$(VERIFY_STATE)" --duckdb-home "$(DUCKDB_HOME)" --max-commits "$(if $(MAX_COMMITS),$(MAX_COMMITS),500)" --schema "$(if $(SCHEMA),$(SCHEMA),export/history-schema.sql)" "$$@"

export: history-pod
	@if [ -z "$(SYSTEM)" ] || [ -z "$(OBSERVATIONS)" ] || [ -z "$(DB)" ] || [ -z "$(VERIFY_STATE)" ] || [ -z "$(DUCKDB_HOME)" ] || [ -z "$(OUT)" ]; then echo "usage: make export SYSTEM=<dir> OBSERVATIONS=<git dir> DB=<file> VERIFY_STATE=<file> DUCKDB_HOME=<dir> OUT=<dir> [NOW=TIMESTAMP]"; exit 2; fi
	@if [ -n "$(NOW)" ]; then set -- --now "$(NOW)"; else set --; fi; \
	$(EXPORTER) "$(SYSTEM)" --repo "$(OBSERVATIONS)" --history "$(DB)" --verify-state "$(VERIFY_STATE)" --duckdb-home "$(DUCKDB_HOME)" --out "$(OUT)" --schema "$(if $(SCHEMA),$(SCHEMA),export/history-schema.sql)" --queries "$(if $(QUERIES),$(QUERIES),export/history-queries.sql)" $(if $(PARQUET_DIR),--parquet-dir "$(PARQUET_DIR)") "$$@"

export-test: history-pod
	SAM_EXPORT="$(EXPORTER)" SAM_HISTORY="$(HISTORY)" SAM_HISTORY_SNAPSHOT="$(HISTORY_SNAPSHOT)" SAM_HISTORY_INGEST="$(HISTORY_INGEST)" SAM_DUCKDB="$(if $(DUCKDB),$(DUCKDB),duckdb)" sh tests/export-test.sh

# Pod binaries are built for the target Linux architecture by the export image build.
history-pod: build-data
	@case "$$(uname -s)" in Linux) ;; *) echo "history-pod binaries must be built in the Linux target image"; exit 2 ;; esac
	$(GPLC) -o $(HISTORY) scripts/history_main.pl $(ENGINE) $(BUILD_DATA) export/history_runtime.pl export/history_platform_linux.pl collectors/common/*.pl collectors/native/*.pl $(NATIVE_C) $(LIBS)
	$(GPLC) -o $(HISTORY_SNAPSHOT) scripts/history_snapshot_main.pl $(ENGINE) $(BUILD_DATA) export/history_runtime.pl export/history_platform_linux.pl collectors/common/*.pl collectors/native/*.pl $(NATIVE_C) $(LIBS)
	$(GPLC) -o $(HISTORY_INGEST) scripts/history_ingest_main.pl $(ENGINE) $(BUILD_DATA) export/history_runtime.pl export/history_platform_linux.pl collectors/common/*.pl collectors/native/*.pl $(NATIVE_C) $(LIBS)
	$(GPLC) -o $(EXPORTER) scripts/export_main.pl $(ENGINE) $(BUILD_DATA) export/history_runtime.pl export/history_platform_linux.pl export/export_run.pl collectors/common/*.pl collectors/native/*.pl $(NATIVE_C) $(LIBS)

history-query-test:
	DUCKDB="$(if $(DUCKDB),$(DUCKDB),duckdb)" sh tests/test_history_queries.sh

verify-observations: verify
	@if [ -z "$(SYSTEM)" ] || [ -z "$(OBSERVATIONS)" ] || [ -z "$(STATE)" ]; then \
	  echo "usage: make verify-observations SYSTEM=<system repository> OBSERVATIONS=<git directory> STATE=<state file> [FORMAT=json] [NOW=<timestamp>]"; exit 2; fi; \
	if [ -n "$(NOW)" ]; then set -- --now "$(NOW)"; else set --; fi; \
	$(VERIFY) "$(SYSTEM)" --repo "$(OBSERVATIONS)" --state "$(STATE)" "$$@" --format $(FORMAT)

# Black-box test of sam-verify: usage and error exit codes, a repository without a branch for
# a host that has a key (a finding, exit 1, the clock from date), no state written.
# The signed flows are tested in tests/test_verify.pl (make check).
verify-test: verify
	@fail=0; \
	expect() { want=$$1; shift; rc=0; "$$@" >/dev/null 2>&1 || rc=$$?; \
	  if [ $$rc -eq $$want ]; then echo "ok   [$$want] $$*"; else echo "FAIL [exit $$rc, want $$want] $$*"; fail=1; fi; }; \
	expect 0 $(VERIFY) --version; expect 2 $(VERIFY); expect 2 $(VERIFY) --bogus; \
	rm -rf build/verify-test; mkdir -p build/verify-test; \
	expect 2 $(VERIFY) examples/systems/alpha --repo build/verify-test/no-such --state build/verify-test/state.json; \
	git init -q --bare build/verify-test/repo.git; \
	expect 2 $(VERIFY) examples/systems/alpha --repo build/verify-test/repo.git --state build/verify-test/state.json; \
	expect 2 $(VERIFY) examples/systems/gamma --repo build/verify-test/repo.git --state build/verify-test/state.json; \
	cp -R examples/systems/alpha build/verify-test/system; \
	echo "host:node-01 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" > build/verify-test/system/observers/allowed_signers; \
	expect 1 $(VERIFY) build/verify-test/system --repo build/verify-test/repo.git --state build/verify-test/state.json; \
	$(VERIFY) build/verify-test/system --repo build/verify-test/repo.git --state build/verify-test/state.json --format json > build/verify-test/out.json 2>&1 || true; \
	if grep -q '"status":"silent"' build/verify-test/out.json && grep -q '"command":"verify"' build/verify-test/out.json; \
	then echo "ok   a host with a key and no branch is silent"; else echo "FAIL silent host"; cat build/verify-test/out.json; fail=1; fi; \
	if [ ! -e build/verify-test/state.json ]; then echo "ok   no state written without an acceptance"; else echo "FAIL state written"; fail=1; fi; \
	exit $$fail

# Alerting on the accepted observations (issue #33, collectors/common/alert_run.pl, docs/alerting.md):
# sam-alert verifies the heads as sam-verify does, evaluates the monitors of the system and sends
# the changes with curl. It reads the same local copy of the observations repository.
alert: build-data
	$(GPLC) -o $(ALERT) scripts/alert_main.pl $(ENGINE) $(BUILD_DATA) collectors/*/*.pl $(NATIVE_C) $(LIBS)

# Black-box test of sam-alert: usage and error exit codes, then a signed crafted repository, a
# fake sender that records its input (tests/alert-test.sh). The flows are tested in
# tests/test_alert_rules.pl and tests/test_alert_run.pl (make check).
alert-test: sam alert collect
	@SAM=$(SAM) ALERT=$(ALERT) COLLECT=$(COLLECT) sh tests/alert-test.sh

collect-test: sam collect
	@fail=0; \
	expect() { want=$$1; shift; rc=0; "$$@" >/dev/null 2>&1 || rc=$$?; \
	  if [ $$rc -eq $$want ]; then echo "ok   [$$want] $$*"; \
	  else echo "FAIL [exit $$rc, want $$want] $$*"; fail=1; fi; }; \
	expect 0 $(COLLECT) --version; expect 0 $(COLLECT) --help; \
	expect 2 $(COLLECT) --bogus; expect 2 $(COLLECT) --host-id notahostid; \
	expect 2 $(COLLECT) --replay tests/fixtures/does-not-exist; \
	for d in tests/fixtures/*/; do \
	  expect 0 $(COLLECT) --replay $$d; \
	  $(COLLECT) --replay $$d > build/replay.json 2>/dev/null; \
	  expect 0 $(SAM) validate model build/replay.json; \
	done; \
	for d in tests/fixtures/linux-telemetry tests/fixtures/linux-telemetry-nosmart; do \
	  expect 0 $(COLLECT) --replay $$d --telemetry --interval 300; \
	  $(COLLECT) --replay $$d --telemetry --interval 300 > build/replay.json 2>/dev/null || true; \
	  expect 0 $(SAM) validate model build/replay.json; \
	done; \
	expect 2 $(COLLECT) --interval 0 --telemetry; \
	obs=build/sam-collect-observer$(SUFFIX); \
	ocfg="OBSERVER_URL=https://git.example.org/SBC/sam-test-observations.git OBSERVER_HOST_ID=host:observer-test OBSERVER_CA=tests/observer-ca.pem"; \
	pin=OBSERVER_PIN=sha256//AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=; \
	if $(MAKE) collect COLLECT=$$obs PUBLISH=build/sam-publish-observer$(SUFFIX) $$ocfg $$pin > build/observer-build.log 2>&1; then echo "ok   build a configured observer"; \
	else echo "FAIL build a configured observer (build/observer-build.log)"; fail=1; fi; \
	if $$obs --version | grep -q "^observer: host:observer-test, https://git.example.org"; then echo "ok   --version shows the embedded configuration"; \
	else echo "FAIL --version of the configured observer"; fail=1; fi; \
	if $$obs --replay tests/fixtures/linux-minimal 2>/dev/null | grep -q '"id":"host:observer-test"'; then echo "ok   the embedded host id is the default"; \
	else echo "FAIL the embedded host id is not used"; fail=1; fi; \
	expect 2 $$obs --host-id host:other --replay tests/fixtures/linux-minimal; \
	pub=build/sam-publish-observer$(SUFFIX); \
	rm -rf build/test-spool; expect 0 $$obs --replay tests/fixtures/linux-minimal --spool build/test-spool; \
	if [ -s build/test-spool/snapshot.json ] && grep -q '"snapshot_sha256":"' build/test-spool/observe.json; then echo "ok   --spool writes snapshot.json and observe.json"; \
	else echo "FAIL --spool"; fail=1; fi; \
	if $$pub --version 2>&1 | grep -q "^observer: host:observer-test"; then echo "ok   sam-publish --version shows the embedded configuration"; \
	else echo "FAIL sam-publish --version"; fail=1; fi; \
	expect 2 $$pub; expect 2 $$pub --spool build/test-spool --state build/test-state --token /nonexistent --key /nonexistent; \
	rc=0; $(MAKE) collect COLLECT=build/sam-collect-bad$(SUFFIX) $$ocfg $$pin OBSERVER_URL=http://git.example.org/r.git > build/observer-bad.log 2>&1 || rc=$$?; \
	if [ $$rc -ne 0 ] && grep -q "only https://" build/observer-bad.log && [ ! -f build/sam-collect-bad$(SUFFIX) ] && [ ! -f build/observer_config_data.pl ]; \
	then echo "ok   an http:// URL fails the build"; else echo "FAIL an http:// URL did not fail the build"; fail=1; fi; \
	rm -rf build/collect-capture; \
	rc=0; $(COLLECT) --capture build/collect-capture > build/real.json 2>build/real.err || rc=$$?; \
	if [ $$rc -le 1 ]; then echo "ok   [$$rc] collect this machine"; else echo "FAIL [exit $$rc] collect this machine"; cat build/real.err; fail=1; fi; \
	expect 0 $(SAM) validate model build/real.json; \
	$(COLLECT) --replay build/collect-capture > build/real-replay.json 2>/dev/null || true; \
	if cmp -s build/real.json build/real-replay.json; then echo "ok   replay of the capture equals the collection"; \
	else echo "FAIL replay of the capture differs from the collection"; fail=1; fi; \
	rc=0; $(COLLECT) --telemetry --interval 300 > build/real-telemetry.json 2>build/real-telemetry.err || rc=$$?; \
	if [ $$rc -le 1 ]; then echo "ok   [$$rc] collect this machine with telemetry"; else echo "FAIL [exit $$rc] collect this machine with telemetry"; cat build/real-telemetry.err; fail=1; fi; \
	expect 0 $(SAM) validate model build/real-telemetry.json; \
	exit $$fail

# GNU Prolog never frees atoms; the whole suite in one process needs more than the
# default 32768 (a single run of sam, sam-collect or sam-publish does not).
check: build-data
	$(GPLC) -o build/check$(SUFFIX) scripts/check.pl collectors/native/*.pl $(NATIVE_C) $(LIBS)
	MAX_ATOM=131072 build/check$(SUFFIX)

embed:
	mkdir -p build
	$(GPLC) -o build/embed_schema$(SUFFIX) scripts/embed_schema.pl
	build/embed_schema$(SUFFIX) > src/sam_schema_data.pl.new
	mv src/sam_schema_data.pl.new src/sam_schema_data.pl

# TLC on tla/modules/ObserverProtocol.tla (issue #8, docs/formal/observer-protocol.md):
# the model must pass; the negative model (engine without signer check) must violate
# Authenticity, which shows the invariant is not vacuous. -deadlock: the bounded
# model ends in states without successors, which is not an error here.
TLC = $(JAVA) -XX:+UseParallelGC -cp ext/tla2tools.jar tlc2.TLC -deadlock -workers auto -metadir build/tlc

tla-check:
	@mkdir -p build/tlc; fail=0; \
	if $(TLC) -config tla/modules/ObserverProtocol.cfg tla/modules/ObserverProtocol.tla > build/tlc/observer.out 2>&1; \
	then echo "ok   ObserverProtocol: no invariant violated"; \
	else echo "FAIL ObserverProtocol (build/tlc/observer.out)"; fail=1; fi; \
	$(TLC) -config tla/modules/ObserverProtocolNoSigner.cfg tla/modules/ObserverProtocol.tla > build/tlc/observer-nosigner.out 2>&1 || true; \
	if grep -q 'Invariant Authenticity is violated' build/tlc/observer-nosigner.out; \
	then echo "ok   ObserverProtocolNoSigner: Authenticity violated as expected"; \
	else echo "FAIL ObserverProtocolNoSigner: expected an Authenticity violation (build/tlc/observer-nosigner.out)"; fail=1; fi; \
	exit $$fail

# TLC on a system's composition (issue #20, docs/architecture/repositories.md):
# tla.specification with tla.configuration (from `sam system-info`), with the engine's
# reusable modules (tla/modules) on the TLA+ library path. TLC runs in the spec's own
# directory: given a path with a directory, TLC 2.19 ignores TLA-Library. Only the
# pinned jar runs (ext/tla2tools.jar.sha256). Writes build/tlc/<system_id>.json
# (schemas/tlc-result.schema.json) and the log build/tlc/<system_id>.out; exit 0 only
# if TLC passed. TLC exit codes 10-14 are violations, anything else an error.
tla-system: sam
	@if [ -z "$(SYSTEM)" ]; then echo "usage: make tla-system SYSTEM=<system repository>"; exit 2; fi; \
	info=$$($(SAM) system-info "$(SYSTEM)") || exit 1; \
	id=$$(echo "$$info" | sed -n 's/^system_id=//p'); \
	spec=$$(echo "$$info" | sed -n 's/^tla_specification=//p'); \
	cfg=$$(echo "$$info" | sed -n 's/^tla_configuration=//p'); \
	if [ -z "$$spec" ]; then echo "tla-system: $(SYSTEM) has no tla.specification"; exit 1; fi; \
	sha=$$( { sha256sum ext/tla2tools.jar 2>/dev/null || shasum -a 256 ext/tla2tools.jar 2>/dev/null || sha256 -r ext/tla2tools.jar; } | cut -d' ' -f1); \
	pin=$$(cut -d' ' -f1 ext/tla2tools.jar.sha256); \
	if [ "$$sha" != "$$pin" ]; then echo "tla-system: ext/tla2tools.jar has SHA-256 $$sha, pinned is $$pin (an LFS pointer? git lfs pull)"; exit 1; fi; \
	root=$$(pwd -P); sys=$$(cd "$(SYSTEM)" && pwd -P); mkdir -p build/tlc; \
	rc=0; ( cd "$$sys/$$(dirname "$$spec")" && \
	  $(JAVA) -DTLA-Library="$$root/tla/modules" -XX:+UseParallelGC -cp "$$root/ext/tla2tools.jar" tlc2.TLC \
	    -deadlock -workers auto -metadir "$$root/build/tlc/$$id" -config "$$sys/$$cfg" "$$(basename "$$spec")" \
	) > "build/tlc/$$id.out" 2>&1 || rc=$$?; \
	case $$rc in 0) outcome=passed ;; 1[0-4]) outcome=violation ;; *) outcome=error ;; esac; \
	ver=$$(sed -n 's/^TLC2 Version \([^ ]*\) .*/\1/p' "build/tlc/$$id.out" | head -n 1); \
	printf '{"tlc_version":"%s","jar_sha256":"%s","specification":"%s","configuration":"%s","outcome":"%s"}\n' \
	  "$${ver:-unknown}" "$$sha" "$$spec" "$$cfg" "$$outcome" > "build/tlc/$$id.json"; \
	echo "TLC $${ver:-unknown} $$outcome: build/tlc/$$id.json (log build/tlc/$$id.out)"; \
	[ "$$outcome" = passed ]

# The TLC flow on the fixtures: alpha's composition passes and its result validates;
# tla-violation's (the engine without signer check) violates Authenticity, so its
# result says violation and makes the system invalid; beta has no composition.
tla-system-test: sam
	@fail=0; \
	expect() { want=$$1; shift; rc=0; "$$@" >/dev/null 2>&1 || rc=$$?; \
	  if [ $$rc -eq $$want ]; then echo "ok   [$$want] $$*"; \
	  else echo "FAIL [exit $$rc, want $$want] $$*"; fail=1; fi; }; \
	rc=0; $(MAKE) tla-system SYSTEM=examples/systems/alpha > build/tla-system-alpha.out 2>&1 || rc=$$?; \
	if [ $$rc -eq 0 ] && grep -q '"outcome":"passed"' build/tlc/alpha.json; then echo "ok   alpha: TLC passed"; \
	else echo "FAIL alpha: TLC did not pass (build/tlc/alpha.out)"; fail=1; fi; \
	expect 0 $(SAM) validate system examples/systems/alpha --tla-result build/tlc/alpha.json; \
	rc=0; $(MAKE) tla-system SYSTEM=examples/invalid/systems/tla-violation > build/tla-system-violation.out 2>&1 || rc=$$?; \
	if [ $$rc -ne 0 ] && grep -q '"outcome":"violation"' build/tlc/beta.json && \
	   grep -q 'Invariant Authenticity is violated' build/tlc/beta.out; then echo "ok   tla-violation: TLC reports the Authenticity violation"; \
	else echo "FAIL tla-violation: expected an Authenticity violation (build/tlc/beta.out)"; fail=1; fi; \
	expect 1 $(SAM) validate system examples/invalid/systems/tla-violation --tla-result build/tlc/beta.json; \
	rc=0; $(MAKE) tla-system SYSTEM=examples/systems/beta > build/tla-system-beta.out 2>&1 || rc=$$?; \
	if [ $$rc -ne 0 ] && grep -q 'has no tla.specification' build/tla-system-beta.out; then echo "ok   beta: refused, no composition"; \
	else echo "FAIL beta: expected 'has no tla.specification' (build/tla-system-beta.out)"; fail=1; fi; \
	exit $$fail

clean:
	rm -rf build

# Run a target inside the image. It runs as the image user (uid 1000), the only one
# that can read the libraries, so build/ and src/ must be writable by it: always true
# with Docker Desktop; on a Linux host with another uid run `chmod -R a+rwX build src`.
# The binaries are for the image's platform (Linux), hence the -docker suffix.
DOCKER = docker run --rm -v "$$PWD:/w" -w /w \
	-e PLLIB=/home/user/lib/gprolog --entrypoint make $(IMAGE)

docker-check: build-data
	$(DOCKER) check SUFFIX=-docker

docker-sam: build-data
	$(DOCKER) sam SUFFIX=-docker

docker-sam-test: build-data
	$(DOCKER) sam-test SUFFIX=-docker

docker-system-test: build-data
	$(DOCKER) system-test SUFFIX=-docker

docker-collect: build-data
	$(DOCKER) collect SUFFIX=-docker

docker-collect-test: build-data
	$(DOCKER) collect-test SUFFIX=-docker

docker-verify: build-data
	$(DOCKER) verify SUFFIX=-docker

docker-verify-test: build-data
	$(DOCKER) verify-test SUFFIX=-docker

docker-alert: build-data
	$(DOCKER) alert SUFFIX=-docker

docker-alert-test: build-data
	$(DOCKER) alert-test SUFFIX=-docker

docker-edit: build-data
	$(DOCKER) edit SUFFIX=-docker

docker-edit-test: build-data
	$(DOCKER) edit-test SUFFIX=-docker

docker-embed:
	$(DOCKER) embed SUFFIX=-docker

# Svelte static UI (separate from the Prolog check suite).
.PHONY: ui ui-test ui-fixture
ui:
	cd ui && npm ci && npm run build

# Vitest, then the Playwright smoke test on ui/fixtures/export (needs: cd ui && npx playwright install chromium).
ui-test:
	cd ui && npm ci && npm test && npx playwright test

# Regenerate ui/fixtures/export from examples/ (synthetic data only).
ui-fixture:
	node ui/fixtures/generate.mjs

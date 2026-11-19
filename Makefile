# Build, check and containers. Plain make, portable to GNU make and BSD make
# (the engine targets Linux and FreeBSD): no GNU extensions, targets are phony. BSD make
# runs recipes with sh -e: a command that is expected to fail needs `|| ...`.
#
#   make            build build/sam
#   make check      lint and run all tests (same as CI)
#   make sam-test   build sam and test the binary on the fixtures
#   make collect    build build/sam-collect (the hardware inventory collector)
#   make collect-test  build both and test sam-collect: fixture replay, this machine
#   make embed      regenerate src/sam_schema_data.pl after a schema change
#   make tla-check  model-check the TLA+ specs with TLC (needs Java; not in the CI image)
#   make docker-check | docker-sam | docker-sam-test | docker-collect | docker-collect-test | docker-embed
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

LIBS = $(PLLIB)/libpltoolbox-$$(uname -s).a $(PLLIB)/libplregexp-$$(uname -s).a

SAM = build/sam$(SUFFIX)
COLLECT = build/sam-collect$(SUFFIX)

.PHONY: all sam sam-test collect collect-test check embed tla-check clean docker-check docker-sam docker-sam-test docker-collect docker-collect-test docker-embed

all: sam

sam:
	mkdir -p build
	$(GPLC) -o $(SAM) scripts/sam_main.pl src/*.pl $(LIBS)

collect:
	mkdir -p build
	$(GPLC) -o $(COLLECT) scripts/collect_main.pl src/*.pl collectors/*/*.pl $(LIBS)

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
	out=$$($(SAM) validate model examples/invalid/duplicate-id.json --format json) || true; \
	case $$out in \
	  '{"valid":false,'*) echo "ok   json output of an invalid snapshot";; \
	  *) echo "FAIL json output: $$out"; fail=1;; \
	esac; \
	exit $$fail

# Black-box test of sam-collect: the fixtures are replayed (no command runs) and must
# give valid snapshots (the telemetry ones with --telemetry); then this machine is collected
# for real, with and without telemetry, and the capture of that
# run, replayed, must give the identical snapshot.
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

check:
	mkdir -p build
	$(GPLC) -o build/check$(SUFFIX) scripts/check.pl $(LIBS)
	build/check$(SUFFIX)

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

clean:
	rm -rf build

# Run a target inside the image. It runs as the image user (uid 1000), the only one
# that can read the libraries, so build/ and src/ must be writable by it: always true
# with Docker Desktop; on a Linux host with another uid run `chmod -R a+rwX build src`.
# The binaries are for the image's platform (Linux), hence the -docker suffix.
DOCKER = docker run --rm -v "$$PWD:/w" -w /w \
	-e PLLIB=/home/user/lib/gprolog --entrypoint make $(IMAGE)

docker-check:
	$(DOCKER) check SUFFIX=-docker

docker-sam:
	$(DOCKER) sam SUFFIX=-docker

docker-sam-test:
	$(DOCKER) sam-test SUFFIX=-docker

docker-collect:
	$(DOCKER) collect SUFFIX=-docker

docker-collect-test:
	$(DOCKER) collect-test SUFFIX=-docker

docker-embed:
	$(DOCKER) embed SUFFIX=-docker

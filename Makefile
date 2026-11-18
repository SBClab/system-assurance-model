# Build, check and containers. Plain make, portable to GNU make and BSD make
# (the engine targets Linux and FreeBSD): no GNU extensions, targets are phony.
#
#   make            build build/sam
#   make check      lint and run all tests (same as CI)
#   make sam-test   build sam and test the binary on the fixtures
#   make embed      regenerate src/sam_schema_data.pl after a schema change
#   make docker-check | docker-sam | docker-sam-test | docker-embed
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
SUFFIX ?=

LIBS = $(PLLIB)/libpltoolbox-$$(uname -s).a $(PLLIB)/libplregexp-$$(uname -s).a

SAM = build/sam$(SUFFIX)

.PHONY: all sam sam-test check embed clean docker-check docker-sam docker-sam-test docker-embed

all: sam

sam:
	mkdir -p build
	$(GPLC) -o $(SAM) scripts/sam_main.pl src/*.pl $(LIBS)

# Black-box test of the compiled binary: exit codes and output on the fixtures.
# (The unit tests of src/sam.pl are in tests/test_cli.pl, run by `make check`.)
sam-test: sam
	@fail=0; \
	expect() { want=$$1; shift; "$$@" >/dev/null 2>&1; rc=$$?; \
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
	out=$$($(SAM) validate model examples/invalid/duplicate-id.json --format json); \
	case $$out in \
	  '{"valid":false,'*) echo "ok   json output of an invalid snapshot";; \
	  *) echo "FAIL json output: $$out"; fail=1;; \
	esac; \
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

docker-embed:
	$(DOCKER) embed SUFFIX=-docker

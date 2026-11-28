# `sam` command line interface

`sam` validates canonical infrastructure snapshots (see [architecture/canonical-model.md](architecture/canonical-model.md)) and system repositories (see [architecture/repositories.md](architecture/repositories.md)). It validates data only: it never modifies its input, connects to infrastructure or runs other programs. Build it as described in [development.md](development.md#build-the-cli).

The schemas are embedded in the binary: a `sam` binary validates against the schema versions it was built with, whatever the current directory. It also carries the engine commit it was built from.

## Commands

```sh
sam validate schema FILE [--format text|json]
sam validate model FILE [--format text|json]
sam validate system DIR [--system-revision SHA] [--engine-pin SHA] [--tla-result FILE] [--format text|json]
sam system-info DIR
sam-<system> report DIR [--format text|json]
sam-<system> query DIR NAME [ID] [--format text|json]
sam --version
sam --help
```

A separate binary, `build/sam-verify` (`make verify`), decides which host observations the engine accepts ([below](#sam-verify)):

```sh
sam-verify SYSTEM_DIR --repo GITDIR --state FILE [--now TIMESTAMP] [--format text|json] [--no-update]
sam-verify --version
```

Another binary, `build/sam-alert` (`make alert`), alerts on the accepted observations ([below](#sam-alert), [alerting.md](alerting.md)):

```sh
sam-alert SYSTEM_DIR --repo GITDIR --verify-state FILE --alert-state FILE [--now TIMESTAMP] [--dry-run] [--fetch-failed] [--format text|json]
sam-alert --version
```

Another binary, `build/sam-edit` (`make edit`), lists and searches the entities of a system's model and edits it ([below](#sam-edit)). It is the only binary that writes a model file:

```sh
sam-edit list sites|racks|hosts DIR [--site ID | --rack ID] [--format text|json]
sam-edit list DIR HOST [--type TYPE] [--format text|json]
sam-edit search name DIR REGEXP [--type TYPE] [--format text|json]
sam-edit search dependents DIR ID [--transitive] [--format text|json]
sam-edit add TYPE DIR [--parent ID] [--template | --from FILE|-] [--yes]
sam-edit modify DIR (ID | --name REGEXP) [--template | --from FILE|-] [--yes]
sam-edit delete DIR (ID | --name REGEXP) [--yes]
sam-edit --version
```

`report` and `query` run in a system's own binary `build/sam-<system_id>` only (`make system`, [repositories.md](architecture/repositories.md#the-systems-own-binary)): they need the system's Prolog. Plain `sam` answers them with exit code 2.

| Command | Checks |
|---|---|
| `validate schema` | Structure only: JSON Schema (required fields, types, enums, id and timestamp formats, unknown properties, unknown-versus-known facts) |
| `validate model` | Structure, then, if the structure is valid, semantics: unique ids, id prefix equals type, relationship endpoints exist and have allowed types, schema version compatibility |
| `validate system` | A system repository: the manifest `DIR/system.json`, then engine version and pin, referenced paths, the infrastructure model (as `validate model`), the profiles and thresholds, the system's Prolog source, and a TLC result. See [below](#validate-system) |
| `system-info` | The paths `make system` needs, for a valid system. See [below](#system-info) |
| `report` | The checks of the system's selected profile over its model. See [below](#report) |
| `query` | One named question over the system's model. See [below](#query) |

`--format` defaults to `text`. FILE and DIR are read, never written.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | The snapshot (system) is valid |
| 1 | The snapshot (system) is invalid, including a file that is not valid JSON |
| 2 | Usage error (unknown command or option, missing or extra argument, a revision that is not a full lowercase SHA) or the file (`DIR/system.json`) cannot be read |

Usage and I/O errors (code 2) print a message to standard error and nothing to standard output. Reports (codes 0 and 1) go to standard output.

## Error format

An error has a **path**, a **message** and an **entity**.

- `path`: JSON pointer to the offending value (`/relationships/2/to`). The empty path is the whole document. Source line numbers are not reported: the JSON parser does not provide them.
- `message`: what is wrong, with the identifiers involved.
- `entity`: the id of the entity the error is about, or `null`. For `/entities/N/...` it is entity N; for `/relationships/N/...` it is the `from` entity of relationship N; `null` if the path points elsewhere or the id is not available.

Structural errors are reported first. The semantic layer runs only when the structure is valid, so `validate model` reports either structural errors or semantic errors, never both.

### Text output

```text
examples/invalid/dangling-relationship.json: invalid (model), 1 error(s)
  /relationships/1/to: relationship references unknown entity service:missing [entity service:s]
```

A valid file prints `FILE: valid (schema|model)`. An error at the document root prints `(document)` instead of the empty path.

### JSON output

One line, written with `--format json`:

```json
{"valid":false,"command":"model","file":"examples/invalid/dangling-relationship.json","errors":[{"path":"/relationships/1/to","message":"relationship references unknown entity service:missing","entity":"service:s"}]}
```

| Key | Type | Meaning |
|---|---|---|
| `valid` | boolean | `true` if `errors` is empty |
| `command` | string | `schema` or `model` |
| `file` | string | The file argument as given |
| `errors` | array | Objects with `path` (string), `message` (string) and `entity` (string or `null`), in report order |

The keys and their order are stable (covered by tests). Messages are meant for people; scripts should rely on `valid`, the exit code and `path`.

## Examples

```sh
sam validate model examples/reference-infrastructure.json
# examples/reference-infrastructure.json: valid (model)

sam validate schema examples/invalid/duplicate-id.json     # exit 0: structure is fine
sam validate model examples/invalid/duplicate-id.json      # exit 1
# examples/invalid/duplicate-id.json: invalid (model), 1 error(s)
#   /entities/1/id: entity id host:a is used more than once [entity host:a]

sam validate model examples/invalid/malformed.json --format json
# {"valid":false,"command":"model","file":"examples/invalid/malformed.json","errors":[{"path":"","message":"file is not valid JSON","entity":null}]}

sam validate model missing.json                            # exit 2, "sam: cannot read missing.json" on stderr
```

In CI: `sam validate model snapshot.json || exit 1` fails the job for any non-zero code; test for `1` separately to tell an invalid snapshot from a usage error.

## validate system

```sh
sam validate system DIR [--system-revision SHA] [--engine-pin SHA] [--tla-result FILE] [--format text|json]
```

DIR is the root of a system repository ([repositories.md](architecture/repositories.md#the-manifest-systemjson)). `sam` runs no git: the revisions are given by the caller, normally `make validate-system` in the engine ([repositories.md](architecture/repositories.md#validating-a-system-repository)).

| Option | Meaning |
|---|---|
| `--system-revision SHA` | The system repository commit; recorded in the result |
| `--engine-pin SHA` | The engine commit the system pins (`git rev-parse HEAD:engine`). The binary must be built from exactly this commit, from an unmodified tree; otherwise the system is invalid |
| `--tla-result FILE` | The TLC result `make tla-system` wrote ([repositories.md](architecture/repositories.md#model-checking-the-composition)); checked against the manifest and the engine's pinned jar, and recorded in `metadata.tla`. A FILE that cannot be read is exit code 2 |

An error has a **file** (relative to DIR), a **path** (JSON pointer into that file) and a **message**. Errors of the manifest are on `system.json`, errors of the model on its file, with the same paths as `validate model`. Errors of a TLC result are on FILE as given.

```text
examples/invalid/systems/bad-engine-version: invalid (system), 1 error(s)
  system.json/engine/version: system needs engine 9.9, this engine is 0.1.0: pin engine/ to a 9.9 release or change engine.version
  system beta at unknown, engine 0.1.0 at 639f22047e32f4f454131074e18ea126da529750
```

The last line is the metadata: the system and its revision, the engine version and commit (`(modified)` if the engine tree had changes), and with `--tla-result` the TLC version and outcome (`, TLC 2.19 passed`). `unknown` where a value was not given or not known.

With `--format json`, one line:

```json
{"valid":true,"command":"system","dir":"..","metadata":{"system_id":"beta","system_revision":"3b5e…","engine_version":"0.1.0","engine_commit":"178c…","engine_dirty":false,"engine_pin":"178c…","manifest_schema_version":"1","model_schema_version":"1.0","profile":null,"tla":null},"errors":[]}
```

| Key | Type | Meaning |
|---|---|---|
| `valid`, `command`, `dir` | boolean, `"system"`, string | As for the other commands; `dir` is DIR as given |
| `metadata` | object | `system_id`, `system_revision`, `engine_version`, `engine_commit`, `engine_dirty` (boolean), `engine_pin`, `manifest_schema_version`, `model_schema_version`, `profile`, `tla` (the TLC result: `tlc_version`, `jar_sha256`, `specification`, `configuration`, `outcome`). Strings or `null` where unknown (a manifest that is not structurally valid gives `null` for its fields) |
| `errors` | array | Objects with `file`, `path` and `message` (strings), in report order |

`examples/systems/` holds four valid systems, `examples/invalid/systems/` one broken system per defect:
- engine version, path outside the repository, missing model, invalid model, model of another system
- undefined profile, unknown check, looser threshold
- unknown manifest field, malformed manifest, no manifest
- Prolog that redefines an engine predicate, asserts, includes outside its directory or in a cycle, or defines a hook with the wrong arity
- `tla-violation`: valid, but its composition does not hold; with its TLC result (`make tla-system-test`) it is invalid

`examples/tlc/alpha.json` is a TLC result of alpha, `examples/invalid/tlc/` holds one broken result per defect: violation, other jar, other specification, unknown field.

## system-info

```sh
sam system-info DIR
```

For a valid system, four lines `key=value`: `system_id`, `prolog` (the entry point), `tla_specification`, `tla_configuration`, each empty when the manifest has none. This is what `make system` reads, so that make parses no JSON. Exit codes:
- 1: an invalid system, with the validation report on standard error
- 2: as for `validate system`

## report

```sh
sam-<system> report DIR [--format text|json]
```

Validates the system in DIR first; an invalid system prints its validation report and exits 1. DIR must be the system the binary was built for (exit 2 otherwise). Then the model and the thresholds are loaded, and the checks of the selected profile run ([repositories.md](architecture/repositories.md#validation-profiles-and-thresholds)). Exit 0 without findings, 1 with findings.

```text
examples/systems/delta: 12 finding(s), profile full [monitoring,hardware_health,stale,unknown]
  monitoring service:etcd-1: must be monitored, but has no monitored_by relationship
  unknown disk:node-01.disk1: attribute smart_health is unknown
  system delta at unknown, engine 0.1.0 at 639f…
```

With `--format json`, one line: `{"command":"report","dir":..,"profile":..,"checks":[..],"findings":[{"check":..,"entity":..,"message":..}],"metadata":{..}}`. `metadata` is the same as for `validate system`; `entity` is `null` for a finding that is about no single entity.

## sam-verify

```sh
sam-verify SYSTEM_DIR --repo GITDIR --state FILE [--now TIMESTAMP] [--format text|json] [--no-update]
make verify-observations SYSTEM=<dir> OBSERVATIONS=<git directory> STATE=<file> [NOW=<timestamp>] [FORMAT=json]
```

The engine side of the observation protocol (issue #18). It is a binary of its own because `sam` runs no program: it runs git and `ssh-keygen`. It validates the system in SYSTEM_DIR first (an invalid system prints its validation report and exits 1), then decides, for every host with a key in `observations.allowed_signers` and every branch `obs/<label>` of the local repository GITDIR, whether the head commit is accepted: signature, tree, record, digest, snapshot, namespace, order and freshness. The rules, the findings and the state file are described in [security/remote-observer.md](security/remote-observer.md#the-engine-side-sam-verify).

| Option | Meaning |
|---|---|
| `--repo GITDIR` | A bare git repository, or a clone (its `.git` is used). Read only; never fetched here |
| `--state FILE` | The last accepted commit of each host; created on the first acceptance, written only for accepted hosts. An unreadable state stops the run |
| `--now TIMESTAMP` | The engine clock, `YYYY-MM-DDTHH:MM:SSZ`; default the output of `date -u` (for tests and replays) |
| `--no-update` | Verify without writing the state |

The profile's `max_snapshot_age_s` (default 900) and `clock_skew_s` (default 60) set the freshness limits. Exit codes: 0 every host accepted or unchanged and fresh, 1 findings or an invalid system, 2 usage or an error that stops the run.

```text
examples/systems/alpha: 3 host(s) in obs.git: 1 accepted, 1 unchanged, 1 rejected, 0 silent (now 2026-11-18T20:15:00Z, max age 900 s, clock skew 60 s)
  host:node-01  accepted  seq 2  generated 2026-11-18T20:12:31Z  commit 1a2b3c4d5e
  host:node-02  unchanged  seq 1  generated 2026-11-18T12:00:00Z
      stale: the newest data (2026-11-18T12:00:00Z) is 29700 s old, the profile accepts 900 s
  host:node-03  rejected  commit 9f8e7d6c5b
      signature: the signature does not verify for host:node-03 with a key of allowed_signers (ssh-keygen status 255)
```

With `--format json`, one line: `{"command":"verify","dir":..,"repository":..,"now":..,"max_snapshot_age_s":..,"clock_skew_s":..,"hosts":[{"host_id":..,"status":..,"commit":..,"seq":..,"generated_at":..,"complete":..,"findings":[{"check":..,"message":..}]}]}`.

## sam-alert

```sh
sam-alert SYSTEM_DIR --repo GITDIR --verify-state FILE --alert-state FILE [--now TIMESTAMP] [--dry-run] [--fetch-failed] [--format text|json]
```

Alerting on observations (issue #33). It validates the system, verifies the heads of the host branches as [sam-verify](#sam-verify) does (its own state file `--verify-state`), evaluates the monitors of `alerting.monitors` over the accepted snapshots, decides what to tell against the alert state `--alert-state`, and sends one message per channel with `curl` (email over SMTP, Keybase through a webhook bot). It never fetches. The monitor file, the rules, the state and the senders are in [alerting.md](alerting.md). Exit codes: 0 the run was made (alerts firing and a failed send are output, not failure), 1 an invalid system or monitor file, 2 usage or an error that stops the run. `--dry-run` sends nothing and writes nothing; `--format json` prints `{"command":"alert","dir":..,"now":..,"dry_run":..,"hosts":[..],"firing":[..],"notices":[..],"sends":[..],"findings":[..]}`.

## sam-edit

```sh
sam-edit list sites DIR [--format text|json]
sam-edit list racks DIR [--site ID] [--format text|json]
sam-edit list hosts DIR [--rack ID | --site ID] [--format text|json]
sam-edit list DIR HOST [--type TYPE] [--format text|json]
sam-edit search name DIR REGEXP [--type TYPE] [--format text|json]
sam-edit search dependents DIR ID [--transitive] [--format text|json]
sam-edit add TYPE DIR [--parent ID] [--template | --from FILE|-] [--now TIMESTAMP] [--yes]
sam-edit modify DIR (ID | --name REGEXP) [--template | --from FILE|-] [--now TIMESTAMP] [--yes]
sam-edit delete DIR (ID | --name REGEXP) [--yes]
```

Maintains a system's declared model (`model.infrastructure` of its manifest, for example `model/infrastructure.json` of `sam-sbclab`) without editing thousands of lines of JSON by hand. It is a binary of its own because it writes a file and runs the operator's editor, which `sam` never does; like `sam-verify` it links the collectors (the clock, SHA-256). `sam` and every other command stay read-only. The commands say `sites`, as the schema's entity type does.

`DIR` is validated first, as `validate system` does (no engine pin, no TLC result); an invalid system prints its validation report and exits 1, so nothing is edited on top of an error. `sam-edit` never commits: review the change with `git -C DIR diff -- model/` and commit it yourself.

### list and search

These use the generic knowledge base only (no system hooks), so they work for any system.

| Command | Answers |
|---|---|
| `list sites` | The entities of type `site` |
| `list racks [--site ID]` | The racks, or those `hosted_by` the site |
| `list hosts [--rack ID \| --site ID]` | The hosts by rack, or the hosts in the rack or (through `hosted_by`, transitively) in the site. A host without a rack is listed last under `(no rack)`, never dropped: an unknown failure domain is not "none" |
| `list DIR HOST [--type TYPE]` | Everything on the host: hosted by it, transitively (disks, storage, datasets in its pools), or running on it (services, also those on a cluster the host belongs to). Grouped by type, sorted by id |
| `search name DIR REGEXP [--type TYPE]` | Entities whose `name` or `id` matches the POSIX regular expression (not anchored) |
| `search dependents DIR ID [--transitive]` | The entities with a relationship to ID, grouped by relationship type. `--transitive` adds the closure of `depends_on`, `runs_on` and `hosted_by`: what is lost if ID fails, without a quorum policy (`sam-<system> query affected_by_failure` answers with the policy) |

`list sites|racks|hosts DIR` is read as the keyword form; write `./hosts` for a directory of that name. Text lines are `ID  status  name`; with `--format json` one line `{"command":..,"results":[..]}`, rows `{"id":..,"type":..,"name":..,"status":..}` (hosts: `{"rack":ID|null,"hosts":[..]}`).

### add, modify, delete

`TYPE` is an entity type of the schema (`site`, `rack`, `host`, `service`, `disk`, `storage`, `network`, `network_interface`, `cluster`, `cpu`, `memory`). The operator edits a **template**, a text file of Prolog terms. It is read with `read_term/3` (nothing is executed, no operators beyond the defaults, no variables), converted to the canonical JSON and validated; the JSON is the only stored format. `%` starts a comment, so the template explains each field and lists the relationship types and target types the schema allows for the entity type.

```prolog
entity(host, nixos31, [
    status(declared),
    provenance('model/infrastructure.json, added by the operator'),
    attr(role, build, declared)
]).
hosted_by('rack:sbclab-r1', assumed).
connected_to('network:sbclab-lan', assumed).
% dependent(depends_on, 'service:other', declared).
```

- `entity(Type, IdName, Options)`: the id is `Type:IdName`. Options: `status(S)` and `provenance(Text)` (required; status `declared`, `assumed` or `unknown`: `observed` and `derived` are for collectors), `name(Text)` (default the id name), `quality(high|medium|low)`, `collection_interval_s(N)`, `attr(Name, Value, Status)`, `attr(Name, Value, Status, Provenance)`, `attr_unknown(Name)`. A value is text, a number, `true`, `false`, a list or `json([key=Value, ...])`. Text is in single quotes.
- `RelationshipType(Target, Status)` for any relationship type the entity type may start (the end points of the schema); this entity is the `from` end.
- `dependent(RelationshipType, FromId, Status)`: a relationship from another entity to this one. It adds or updates; one is removed by changing the other entity.
- The id and the type never change: a rename is `add` plus `delete`.

`source` of what is new is `sam-<system_id>`, `timestamp` the current UTC time (`--now` for tests and replays); `sam-edit` sets both. Values that did not change keep their object, so their timestamp and provenance stay.

| Option | Meaning |
|---|---|
| `--template` | Print the template (`add`: empty, `modify`: filled with the current values) and exit 0 |
| `--from FILE` | Apply a template from FILE, or from standard input with `-`. A template that is refused prints its errors (`line N: ...`) and exits 1; nothing is written |
| `--parent ID` | `add`: pre-fills the containment (`hosted_by`, or `runs_on` for a service) and, for the components of a host, the id prefix `<host>.` |
| `--name REGEXP` | `modify`, `delete`: select by name instead of id. One match is used, several are listed numbered and the operator picks one (exit 2 without a terminal), none is exit 2 |
| `--yes` | `delete`: no confirmation. `add` and `modify` do not ask |

Without `--template` and `--from`, `add` and `modify` open the template in `$VISUAL`, `$EDITOR`, else `vi`, but only when standard input is a terminal (otherwise exit 2). A template that cannot be read or does not validate is shown again with the errors as `% error:` lines at the top; `[e]dit again / [c]ancel`. `modify` shows the entity with all its relationships in both directions first. `delete` shows the same, plus the entities that lose their place (`hosted_by` the deleted one; they are not deleted) and the dependents (`search dependents --transitive`), then asks `[c]ancel / [d]elete` (default cancel); without a terminal it needs `--yes` (otherwise exit 3). Every relationship to or from the deleted entity goes with it.

Every write produces a model that passes `validate model` and `validate system`; otherwise nothing is written (exit 1). The only file written is the manifest's `model.infrastructure`, resolved inside DIR by the checks of `validate system`. The write: the new model goes to `<model>.sam-edit` next to it (an existing file is refused: another `sam-edit` is running, or one stopped), the SHA-256 of the model is checked against the one read first (someone edited it meanwhile: refused, nothing changed), then it is renamed over the model.

The layout is the one of the existing model files (`sam-sbclab`): two-space indentation, one key or array item per line, key order `id, type, name, status, source, timestamp, provenance, attributes`. Existing entities and relationships keep their order, new ones go to the end of their section, so `git diff` shows only the change. A model file in another layout (the compact fixtures of `examples/`) is rewritten in this one on its first edit.

Exit codes: 0 done (also: no answers), 1 the system or the result is invalid, the template is refused (nothing written), 2 usage, an unknown id, a regular expression that is not valid, an unreadable file or a write that is refused, 3 cancelled (`delete` not confirmed, an editor session cancelled).

```text
$ sam-edit add host ../sam-sbclab --from nixos31.pl
added host:nixos31, 2 relationship(s)
review: git -C ../sam-sbclab diff -- model/infrastructure.json
```

## query

```sh
sam-<system> query DIR NAME [ID] [--format text|json]
```

One question from a fixed list; arbitrary goals are never accepted. The answers are sorted, one per line in text, or in `results` with `--format json` (with `query`, `arguments`, `metadata`). The system is validated and loaded as for `report`.

| NAME | ID | Answers |
|---|---|---|
| `affected_by_failure` | any entity | The services lost if ID fails (with the system's quorum policy) |
| `failure_domain` | an entity | Its racks |
| `depends_on` | an entity | Everything it needs, directly or indirectly |
| `health` | a component | `healthy`, `degraded`, `critical`, `stale` or `unknown` |
| `missing_monitoring` | | The entities that must be monitored and are not |
| `stale` | | `ID attribute` of every stale attribute or observation |

Exit codes:
- 0: answered, also with no answers
- 1: an invalid system, or a policy error (conflicting hook answers)
- 2: a usage error, an unknown NAME, an ID the model does not have, or another system's DIR

## Invalid fixtures

`examples/invalid/` holds one small broken snapshot per defect, used by `tests/test_cli.pl`:

| File | Defect |
|---|---|
| `duplicate-id.json` | two entities with the id `host:a` (semantic) |
| `dangling-relationship.json` | relationship to a missing entity (semantic) |
| `bad-endpoint-type.json` | `runs_on` from a host (semantic) |
| `newer-schema-version.json` | `schema_version` 1.9, newer than the engine supports (semantic) |
| `unknown-entity-type.json` | entity type `toaster` (structural) |
| `malformed.json` | truncated JSON |

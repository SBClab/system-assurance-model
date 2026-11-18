# `sam` command line interface

`sam` validates canonical infrastructure snapshots (see [architecture/canonical-model.md](architecture/canonical-model.md)). It validates data only: it never modifies its input, connects to infrastructure or runs other programs. Build it as described in [development.md](development.md#build-the-cli).

The schema is embedded in the binary: a `sam` binary validates against the schema version it was built with, whatever the current directory.

Validating a system repository (manifest, entry points, engine pin) is not part of this CLI yet (#9).

## Commands

```sh
sam validate schema FILE [--format text|json]
sam validate model FILE [--format text|json]
sam --version
sam --help
```

| Command | Checks |
|---|---|
| `validate schema` | Structure only: JSON Schema (required fields, types, enums, id and timestamp formats, unknown properties, unknown-versus-known facts) |
| `validate model` | Structure, then, if the structure is valid, semantics: unique ids, id prefix equals type, relationship endpoints exist and have allowed types, schema version compatibility |

`--format` defaults to `text`. FILE is read, never written.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | The snapshot is valid |
| 1 | The snapshot is invalid, including a file that is not valid JSON |
| 2 | Usage error (unknown command or option, missing or extra argument) or the file cannot be read |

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

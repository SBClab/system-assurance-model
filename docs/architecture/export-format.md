# Static UI export format

`sam-export` writes a read-only JSON view of one system and its accepted observation history. The browser only reads these files. The output directory is served as static content and must have the same access controls as the observations repository.

## Files

- `manifest.json` identifies the system, engine and system revisions, export time, and the verification status and accepted sequence for each observer host. `commits_exported` and `commits_skipped` are counts from DuckDB.
- `model.json` contains the declared and latest observed entities, with `origin` set to `declared`, `observed-only`, or `declared-not-observed`. `declared_attributes` and `observed_attributes` preserve each source; `attributes` is the latest observed attribute object used by the UI. Relationships are the union of the declared model and latest accepted snapshots.
- `derived.json` contains engine-computed placement, entity lists for hosts and sites, direct dependencies and dependents, transitive `depends_on` closure, component health, and per-attribute state (`current`, `stale`, `unknown`, `absent`). `placement` lists the hosts, rack and site of each entity, including components hosted through disks or pools; an entity with no known host has an empty `hosts` list. The browser does not reproduce model rules.
- `series/<percent-encoded-entity>/<metric>/<YYYY-MM>.json` is a JSON array of point objects. Each point carries UTC Unix seconds (`time`), status, typed value columns, unit, and, for counters, `rate_per_second` or a `gap_reason`. Empty typed value columns are JSON null.
- `changes/<percent-encoded-entity>.json` contains attribute changes with the previous and current values, commit IDs and timestamps.
- `raw/<percent-encoded-entity>/smart_raw.json` contains the most recent accepted SMART document only.

Entity IDs encode `:` as `%3A` in paths. Percent encoding is applied to the colon used by the current ID grammar; IDs otherwise use the canonical model's lowercase identifier alphabet.

The file and directory names contain a literal `%3A`. A static server decodes the request URL once before looking up the file, so a client must request `series/network_interface%253Anode-01.em0/...` (the `%` of the name encoded again). The UI does this in `ui/src/lib/data.js`.

There is no index of series files. For a range the UI requests the UTC months it covers, and for `all` the last 24 months; a missing month file (404) means no data in that month, not an error.

Counter rates use successive accepted samples ordered by observation time. A reset, unknown sample, non-increasing timestamp, or first sample has a null rate and a `gap_reason`; no negative rates are emitted. Attribute changes compare consecutive known values in accepted sequence order; a first value is a baseline, not a change.

The exporter builds files before renaming `manifest.json` into place. A reader should load the manifest last when coordinating its own refresh. Pass `--parquet-dir` to read compacted partitions alongside DuckDB rows; archived rows are joined to the DuckDB commit ledger and de-duplicated by host, commit and observation index. Parquet is a derived cache on the pod volume; the JSON files are the browser contract.

## Manifest schema

The manifest is the export's publication marker. Validate it with [manifest.schema.json](manifest.schema.json).

Run an export with `make export SYSTEM=... OBSERVATIONS=... DB=... VERIFY_STATE=... DUCKDB_HOME=... OUT=...`. The pod image carries `sam-export`, DuckDB, the schema, and SQL views; mount the persistent history volume and pass the corresponding schema and query file paths when invoking the binaries directly.

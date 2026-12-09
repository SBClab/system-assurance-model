#!/bin/sh
# End-to-end sam-export test with one signed observation snapshot and DuckDB history.
set -eu
D=${TMPDIR:-/tmp}/sam-export-test.$$
if [ "${KEEP_EXPORT_TEST:-0}" != 1 ]; then trap 'rm -rf "$D"' EXIT HUP INT TERM; fi
rm -rf "$D"; mkdir -p "$D/tmp" "$D/duckdb-home"
git init -q --bare "$D/repo.git"
ssh-keygen -q -t ed25519 -N '' -C test -f "$D/key" </dev/null
cp -R examples/systems/alpha "$D/system"
printf '{"profiles":{"standard":{}}}\n' > "$D/system/validation/profiles.json"
echo "host:node-01 $(cut -d' ' -f1,2 "$D/key.pub")" > "$D/system/observers/allowed_signers"
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
PREVIOUS=$(date -u -d "$NOW - 6 seconds" +%Y-%m-%dT%H:%M:%SZ)
sed -e "s|@NOW@|$NOW|g" -e "s|@PREVIOUS@|$PREVIOUS|g" tests/fixtures/ui-export-snapshot.json.in > "$D/snapshot.json"
if command -v sha256sum >/dev/null 2>&1; then sha=$(sha256sum "$D/snapshot.json" | cut -d' ' -f1); else sha=$(shasum -a 256 "$D/snapshot.json" | cut -d' ' -f1); fi
bytes=$(wc -c < "$D/snapshot.json" | tr -d ' ')
gen=$(sed -n 's/.*"generated_at":"\([^"]*\)".*/\1/p' "$D/snapshot.json" | head -1)
sv=$(sed -n 's/.*"schema_version":"\([^"]*\)".*/\1/p' "$D/snapshot.json" | head -1)
cat > "$D/commit.json" <<EOT
{"contract_version":"1","host_id":"host:node-01","seq":1,"generated_at":"$gen","published_at":"$gen","observer":{"name":"sam-collect","version":"0.0.0"},"operations":[{"operation":"get_os_information","status":"ok"}],"snapshot":{"path":"observations/node-01/snapshot.json","sha256":"$sha","bytes":$bytes,"schema_version":"$sv"},"complete":true}
EOT
TMPDIR=$D/tmp sh tests/craft-commit.sh "$D/repo.git" node-01 node-01 "$D/commit.json" "$D/snapshot.json" - "$D/key" - >/dev/null
# the workers must inherit MAX_ATOM through the clean child environment
printf '#!/bin/sh\necho "$MAX_ATOM" > "%s/max-atom"\nexec "%s" "$@"\n' "$D" "$(realpath "$SAM_HISTORY_SNAPSHOT")" > "$D/snapshot-worker"
chmod +x "$D/snapshot-worker"
export MAX_ATOM=1048576
export SAM_DUCKDB SAM_HISTORY_SUPERVISOR="$SAM_HISTORY" SAM_HISTORY_SNAPSHOT="$D/snapshot-worker" SAM_HISTORY_INGEST
TMPDIR=$D/tmp "$SAM_HISTORY" "$D/system" --repo "$D/repo.git" --db "$D/history.duckdb" --verify-state "$D/verify.json" --duckdb-home "$D/duckdb-home" --schema export/history-schema.sql --now "$NOW" >/dev/null
grep -qx "$MAX_ATOM" "$D/max-atom"
# a stale head is imported, whether the engine has accepted it before (seen) or never (unseen)
LATER=$(date -u -d "$NOW + 2 days" +%Y-%m-%dT%H:%M:%SZ)
cp "$D/verify.json" "$D/seen.json"
for state in seen unseen; do
  TMPDIR=$D/tmp "$SAM_HISTORY" "$D/system" --repo "$D/repo.git" --db "$D/stale-$state.duckdb" --verify-state "$D/$state.json" --duckdb-home "$D/duckdb-home" --schema export/history-schema.sql --now "$LATER" | grep -q 'processed=1 accepted=1'
done
# a failed import names the commit and the status of the import process
if TMPDIR=$D/tmp SAM_HISTORY_INGEST=/bin/false "$SAM_HISTORY" "$D/system" --repo "$D/repo.git" --db "$D/failed.duckdb" --verify-state "$D/failed.json" --duckdb-home "$D/duckdb-home" --schema export/history-schema.sql --now "$NOW" >/dev/null 2>"$D/failed.err"; then exit 1; fi
grep -q 'transaction failed (host:node-01 commit .*, status 1)' "$D/failed.err"
"$SAM_DUCKDB" "$D/history.duckdb" -f export/history-queries.sql
sed -e 's|@CUTOFF@|2999-01-01T00:00:00Z|g' -e "s|@OUT@|$D/parquet|g" export/history-parquet.sql.in > "$D/parquet.sql"
"$SAM_DUCKDB" -bail "$D/history.duckdb" -f "$D/parquet.sql"
TMPDIR=$D/tmp "$SAM_EXPORT" "$D/system" --repo "$D/repo.git" --history "$D/history.duckdb" --verify-state "$D/verify.json" --duckdb-home "$D/duckdb-home" --parquet-dir "$D/parquet" --out "$D/out" --schema export/history-schema.sql --queries export/history-queries.sql --now "$NOW"
grep -Eq '"status":"(accepted|unchanged)"' "$D/out/manifest.json"
grep -q '"host:node-01"' "$D/out/model.json"
grep -q 'network_interface:node-01.em0' "$D/out/derived.json"
# an entity known only from the host's snapshot is placed through its observed hosted_by relationship
grep -q '"network_interface:node-01.em0":{"hosts":\["host:node-01"\]' "$D/out/derived.json"
find "$D/out/series" -name '*.json' -type f | grep -q .
echo 'ok   sam-export writes verified manifest, model, derived facts and series'
# A cache checkpoint that is not on the branch's first-parent chain is reset and rebuilt.
"$SAM_DUCKDB" "$D/history.duckdb" -c "UPDATE checkpoints SET commit_id='0000000000000000000000000000000000000000' WHERE host_id='host:node-01'"
TMPDIR=$D/tmp "$SAM_EXPORT" "$D/system" --repo "$D/repo.git" --history "$D/history.duckdb" --verify-state "$D/verify.json" --duckdb-home "$D/duckdb-home" --parquet-dir "$D/parquet" --out "$D/out" --schema export/history-schema.sql --queries export/history-queries.sql --now "$NOW"
"$SAM_DUCKDB" -csv -noheader "$D/history.duckdb" -c "SELECT commit_id FROM checkpoints WHERE host_id='host:node-01'" | grep -q "$(git --git-dir="$D/repo.git" rev-parse refs/heads/obs/node-01)"
echo 'ok   sam-export rebuilds invalid history checkpoint ancestry'
# A long backfill in one process frees its heap per commit: 3001 commits in 8 MiB, workers stubbed.
git init -q --bare "$D/long.git"
i=0; while [ $i -lt 3000 ]; do i=$((i+1)); printf 'commit refs/heads/obs/node-01\ncommitter t <t@example.invalid> %s +0000\ndata 0\n\n' $((1700000000+i)); done |
  git --git-dir="$D/long.git" fast-import --quiet
TMPDIR=$D/tmp sh tests/craft-commit.sh "$D/long.git" node-01 node-01 "$D/commit.json" "$D/snapshot.json" - "$D/key" "$(git --git-dir="$D/long.git" rev-parse refs/heads/obs/node-01)" >/dev/null
GLOBALSZ=8192 TMPDIR=$D/tmp SAM_HISTORY_SNAPSHOT=/bin/true SAM_HISTORY_INGEST=/bin/true "$SAM_HISTORY" "$D/system" --repo "$D/long.git" --db "$D/long.duckdb" --verify-state "$D/long.json" --duckdb-home "$D/duckdb-home" --schema export/history-schema.sql --max-commits 3001 --now "$NOW" > "$D/long.out"
grep -q 'processed=3001 ' "$D/long.out"
echo 'ok   sam-history imports 3001 commits in one run'
# sam-export-run stops after the first batch in which no host filled the batch: the next pass would import nothing
mkdir -p "$D/stub" "$D/data"
sed "s|/usr/local/bin/|$D/stub/|g" deploy/kubernetes/sam-export/sam-export-run.sh > "$D/run.sh"
printf 'sam_fetch() { SYS=/nonexistent; OBS=/nonexistent; }\n' > "$D/fetch.sh"
printf '#!/bin/sh\ntouch "$1"\n' > "$D/stub/duckdb"
printf '#!/bin/sh\necho x >> "%s/export-calls"\n' "$D" > "$D/stub/sam-export"
printf '#!/bin/sh\necho x >> "%s/history-calls"\nif [ "$(wc -l < "%s/history-calls")" = 1 ]; then echo "host=host:a status=accepted processed=2 accepted=2"; echo "host=host:b status=accepted processed=1 accepted=1"; else echo "host=host:a status=accepted processed=1 accepted=1"; echo "host=host:b status=unchanged processed=0 accepted=0"; fi\n' "$D" "$D" > "$D/stub/sam-history"
chmod +x "$D/stub/duckdb" "$D/stub/sam-export" "$D/stub/sam-history"
PATH="$D/stub:$PATH" SAM_FETCH="$D/fetch.sh" DATA_DIR="$D/data" TMPDIR="$D/tmp" MAX_COMMITS=2 sh "$D/run.sh" >/dev/null
[ "$(wc -l < "$D/history-calls")" = 2 ] && [ "$(wc -l < "$D/export-calls")" = 1 ]
echo 'ok   sam-export-run skips the empty pass after a short batch'

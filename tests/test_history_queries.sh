#!/bin/sh
set -eu

DUCKDB=${DUCKDB:-duckdb}
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/sam-history-sql.XXXXXX")
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

"$DUCKDB" -no-stdin "$TMP/history.db" -f "$ROOT/export/history-schema.sql"
"$DUCKDB" -no-stdin "$TMP/history.db" -f "$ROOT/export/history-queries.sql"
"$DUCKDB" -bail -no-stdin "$TMP/history.db" -f "$ROOT/tests/history_queries.sql"
sed -e "s|@CUTOFF@|2026-12-01T00:00:00Z|g" \
    -e "s|@OUT@|$TMP/parquet|g" "$ROOT/export/history-parquet.sql.in" > "$TMP/parquet.sql"
"$DUCKDB" -bail -no-stdin "$TMP/history.db" -f "$TMP/parquet.sql"
"$DUCKDB" -bail -no-stdin "$TMP/history.db" -c \
    "LOAD json; SELECT CASE WHEN (SELECT count(*) FROM read_parquet('$TMP/parquet/host_id=*/component_id=*/metric=*/month=*/*.parquet', hive_partitioning=true)) = 3 AND (SELECT max(observed_at) FROM read_parquet('$TMP/parquet/host_id=*/component_id=*/metric=*/month=*/*.parquet', hive_partitioning=true)) < TIMESTAMPTZ '2026-12-01T00:00:00Z' THEN true ELSE error('Parquet export did not preserve the pre-cutoff rows') END;"

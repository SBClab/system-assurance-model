#!/bin/sh
# Entry point of the sam-export CronJob: fetch, import new history into DuckDB until the
# checkpoints reach the heads, then write the static export to $DATA/www/export.
# The first run is the backfill; it is the same run, only longer. It resumes from the
# checkpoints if it is interrupted.
#
# Environment: as for sam-fetch.sh. Optional: DATA_DIR (/data), MAX_COMMITS (500, per host
# and batch).
set -u

. "${SAM_FETCH:-/usr/local/lib/sam-fetch.sh}"
DATA=${DATA_DIR:-/data}
mkdir -p "$DATA/www/export" || exit 2
# one writer of the DuckDB file: a manual (backfill) job and the CronJob may overlap
exec 9>"$DATA/export.lock"
flock -n 9 || { echo "sam-export-run: another run holds the lock, nothing to do"; exit 0; }
sam_fetch sam-export-run

# A DuckDB commit on the network volume takes seconds: work on a copy on node disk and save it
# after every batch, a failed one too. It is a cache: what was not saved is imported again.
DB=${TMPDIR:-/tmp}/history.duckdb
SAVED=$DATA/history.duckdb
if [ -f "$SAVED" ]; then
  cp "$SAVED" "$DB" || exit 2
  [ ! -f "$SAVED.wal" ] || cp "$SAVED.wal" "$DB.wal" || exit 2
fi
save() {
  HOME="${DUCKDB_HOME:-/opt/duckdb-home}" duckdb "$DB" -bail -no-stdin -c 'LOAD json; CHECKPOINT' >/dev/null &&
    cp "$DB" "$SAVED.new" && sync "$SAVED.new" && rm -f "$SAVED.wal" && mv "$SAVED.new" "$SAVED" ||
    { echo "sam-export-run: saving the history to the volume failed" >&2; return 1; }
}

MAX=${MAX_COMMITS:-500}
last=
while :; do
  report=$(/usr/local/bin/sam-history "$SYS" --repo "$OBS" --db "$DB" \
    --verify-state "$DATA/verify.state" --duckdb-home "${DUCKDB_HOME:-/opt/duckdb-home}" \
    --schema /usr/local/share/sam/history-schema.sql --max-commits "$MAX") || { save; exit 2; }
  echo "$report"
  case $report in *" processed="[1-9]*) save || exit 2 ;; *) break ;; esac
  # a host that filled the batch may have more; done when none did. The same report twice
  # means no progress.
  more=0
  for n in $(echo "$report" | sed -n 's/.* processed=\([0-9]*\).*/\1/p'); do
    [ "$n" -ge "$MAX" ] && more=1
  done
  [ "$more" = 1 ] || break
  [ "$report" != "$last" ] || { echo "sam-export-run: history makes no progress" >&2; exit 2; }
  last=$report
done

/usr/local/bin/sam-export "$SYS" --repo "$OBS" --history "$DB" \
  --verify-state "$DATA/verify.state" --duckdb-home "${DUCKDB_HOME:-/opt/duckdb-home}" \
  --schema /usr/local/share/sam/history-schema.sql --queries /usr/local/share/sam/history-queries.sql \
  --out "$DATA/www/export" || exit 2
echo "sam-export-run: export written"

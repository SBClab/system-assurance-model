#!/bin/sh
# The CronJob's entry point (issue #33, docs/alerting.md): fetch, then sam-alert.
#
# sam-alert itself never connects to a server. sam-fetch.sh keeps the local copies of the
# observations and the system repository up to date. A failed fetch of the observations is
# not the end of the run: sam-alert is started with --fetch-failed, which is an alert of its
# own, and judges the last accepted data. A system repository that cannot be fetched is used
# as it was left by the last run; without one the run stops (exit 2).
#
# Environment (all required): OBSERVATIONS_URL, SYSTEM_URL, SYSTEM_REV (a commit, a tag or a
# branch), READ_TOKEN (a Forgejo token with read access to both). Optional: DATA_DIR
# (default /data). Further arguments are given to sam-alert (--dry-run, --format ...).
# The SMTP and Keybase secrets are read by sam-alert from its own environment.
set -u

. "${SAM_FETCH:-/usr/local/lib/sam-fetch.sh}"
sam_fetch sam-alert-run

exec /usr/local/bin/sam-alert "$SYS" --repo "$OBS" --verify-state "$DATA/verify.state" \
     --alert-state "$DATA/alert.state" $FETCH_FAILED "$@"

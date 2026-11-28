#!/bin/sh
# The CronJob's entry point (issue #33, docs/alerting.md): fetch, then sam-alert.
#
# sam-alert itself never connects to a server. This script keeps two local copies up to date
# with the forced git settings of docs/security/remote-observer.md (no configuration file,
# https only, no redirect, objects checked) and the read-only token in the environment,
# never in an argument:
#   $DATA/observations.git   the observations (bare), all obs/* branches; objects are never pruned
#   $DATA/system             the system repository at SYSTEM_REV (no submodules)
# A failed fetch of the observations is not the end of the run: sam-alert is started with
# --fetch-failed, which is an alert of its own, and judges the last accepted data. A system
# repository that cannot be fetched is used as it was left by the last run; without one the
# run stops (exit 2).
#
# Environment (all required): OBSERVATIONS_URL, SYSTEM_URL, SYSTEM_REV (a commit, a tag or a
# branch), READ_TOKEN (a Forgejo token with read access to both). Optional: DATA_DIR
# (default /data). Further arguments are given to sam-alert (--dry-run, --format ...).
# The SMTP and Keybase secrets are read by sam-alert from its own environment.
set -u

for v in OBSERVATIONS_URL SYSTEM_URL SYSTEM_REV READ_TOKEN; do
  eval "[ -n \"\${$v:-}\" ]" || { echo "sam-alert-run: $v is not set" >&2; exit 2; }
done
DATA=${DATA_DIR:-/data}
OBS=$DATA/observations.git
SYS=$DATA/system

# git as sam-verify reads it: nothing but what is forced here
sgit() {
  env -i HOME=/nonexistent LC_ALL=C PATH=/usr/bin:/bin GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
      GIT_ATTR_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 TMPDIR=/tmp \
      GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.extraHeader "GIT_CONFIG_VALUE_0=Authorization: token $READ_TOKEN" \
      /usr/bin/git -c protocol.allow=never -c protocol.https.allow=always -c http.followRedirects=false \
      -c http.sslVerify=true -c transfer.fsckObjects=true -c credential.helper= -c core.hooksPath=/dev/null \
      -c core.fsmonitor=false -c core.askPass= "$@"
}

case $OBSERVATIONS_URL$SYSTEM_URL in
  https://*https://*) ;;
  *) echo "sam-alert-run: the repository URLs must be https://" >&2; exit 2 ;;
esac

mkdir -p "$DATA" || exit 2

# the observations: a bare repository, every host branch, forced (a rewritten branch is followed)
FETCH_FAILED=
[ -d "$OBS" ] || sgit init -q --bare --template= "$OBS" || exit 2
sgit --git-dir="$OBS" fetch -q --no-tags --no-recurse-submodules "$OBSERVATIONS_URL" \
     '+refs/heads/obs/*:refs/heads/obs/*' >/dev/null 2>&1 \
  || { FETCH_FAILED=--fetch-failed; echo "sam-alert-run: fetching the observations failed" >&2; }

# the system repository at the pinned revision, in a work tree the run may read
[ -d "$SYS/.git" ] || sgit init -q --template= "$SYS" || exit 2
if sgit -C "$SYS" fetch -q --depth 1 --no-tags --no-recurse-submodules "$SYSTEM_URL" "$SYSTEM_REV" >/dev/null 2>&1; then
  sgit -C "$SYS" checkout -q --force --detach FETCH_HEAD >/dev/null 2>&1 \
    || { echo "sam-alert-run: cannot check out $SYSTEM_REV" >&2; exit 2; }
elif [ -f "$SYS/system.json" ]; then
  echo "sam-alert-run: fetching the system repository failed, using the last checkout" >&2
else
  echo "sam-alert-run: fetching the system repository failed and there is no checkout" >&2
  exit 2
fi

exec /usr/local/bin/sam-alert "$SYS" --repo "$OBS" --verify-state "$DATA/verify.state" \
     --alert-state "$DATA/alert.state" $FETCH_FAILED "$@"

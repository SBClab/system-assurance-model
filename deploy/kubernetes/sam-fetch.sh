# Sourced by sam-alert-run and sam-export-run: keep a local copy of the observations and of the
# system repository with the forced git settings of docs/security/remote-observer.md (no
# configuration file, https only, no redirect, objects checked) and the read-only token in the
# environment, never in an argument.
#
# Needs OBSERVATIONS_URL, SYSTEM_URL, SYSTEM_REV, READ_TOKEN; optional DATA_DIR (default /data).
# sam_fetch NAME sets:
#   $OBS  $DATA/observations.git, bare, all obs/* branches; objects are never pruned
#   $SYS  $DATA/system, the system repository at SYSTEM_REV (no submodules)
#   $FETCH_FAILED  --fetch-failed if the observations could not be fetched (the last copy stays)
# It exits 2 on bad configuration and when there is no system checkout at all.

# git as sam-verify reads it: nothing but what is forced here
sgit() {
  env -i HOME=/nonexistent LC_ALL=C PATH=/usr/bin:/bin GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
      GIT_ATTR_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 TMPDIR=/tmp \
      GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.extraHeader "GIT_CONFIG_VALUE_0=Authorization: token $READ_TOKEN" \
      /usr/bin/git -c protocol.allow=never -c protocol.https.allow=always -c http.followRedirects=false \
      -c http.sslVerify=true -c transfer.fsckObjects=true -c credential.helper= -c core.hooksPath=/dev/null \
      -c core.fsmonitor=false -c core.askPass= -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 "$@"
}

sam_fetch() {
  for v in OBSERVATIONS_URL SYSTEM_URL SYSTEM_REV READ_TOKEN; do
    eval "[ -n \"\${$v:-}\" ]" || { echo "$1: $v is not set" >&2; exit 2; }
  done
  case $OBSERVATIONS_URL in https://*) ;; *) echo "$1: the repository URLs must be https://" >&2; exit 2 ;; esac
  case $SYSTEM_URL in https://*) ;; *) echo "$1: the repository URLs must be https://" >&2; exit 2 ;; esac
  DATA=${DATA_DIR:-/data}
  OBS=$DATA/observations.git
  SYS=$DATA/system
  mkdir -p "$DATA" || exit 2

  # the observations: every host branch, forced (a rewritten branch is followed)
  FETCH_FAILED=
  [ -d "$OBS" ] || sgit init -q --bare --template= "$OBS" || exit 2
  sgit --git-dir="$OBS" fetch -q --no-tags --no-recurse-submodules "$OBSERVATIONS_URL" \
       '+refs/heads/obs/*:refs/heads/obs/*' >/dev/null \
    || { FETCH_FAILED=--fetch-failed; echo "$1: fetching the observations failed" >&2; }

  # the system repository at the pinned revision, in a work tree the run may read
  [ -d "$SYS/.git" ] || sgit init -q --template= "$SYS" || exit 2
  if sgit -C "$SYS" fetch -q --depth 1 --no-tags --no-recurse-submodules "$SYSTEM_URL" "$SYSTEM_REV" >/dev/null; then
    sgit -C "$SYS" checkout -q --force --detach FETCH_HEAD >/dev/null 2>&1 \
      || { echo "$1: cannot check out $SYSTEM_REV" >&2; exit 2; }
  elif [ -f "$SYS/system.json" ]; then
    echo "$1: fetching the system repository failed, using the last checkout" >&2
  else
    echo "$1: fetching the system repository failed and there is no checkout" >&2
    exit 2
  fi
}

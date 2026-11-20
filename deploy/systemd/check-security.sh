#!/bin/sh
# CI gate (issue #18): the exposure score of the units must stay at or below a threshold.
# Needs systemd >= 250 (systemd-analyze security --offline --threshold). Lower is better;
# the threshold is a starting point: set SAM_SCORE_MAX once the score on real hardware is known.
set -eu
here=$(dirname "$0")
max=${SAM_SCORE_MAX:-30}
status=0
for unit in sam-observe.service sam-publish.service; do
  echo "== $unit (threshold $max)"
  systemd-analyze security --offline=true --threshold="$max" --no-pager "$here/$unit" || status=1
done
exit $status

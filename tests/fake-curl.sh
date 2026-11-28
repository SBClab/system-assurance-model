#!/bin/sh
# Test helper (tests/test_alert_run.pl, tests/alert-test.sh): stands in for curl when sam-alert
# is run with --curl. It records what a sender would have been given, in the directory of
# this script: the arguments and the standard input (curl's configuration, where the secrets
# are) in calls.log, and the message file in message-N. It answers with the exit status in
# the file `status`, 0 without one. Not part of the product.
d=$(dirname "$0")
n=1
while [ -e "$d/message-$n" ]; do n=$((n + 1)); done
{
  echo "== call $n"
  echo "args: $*"
  echo "stdin:"
  cat
} >> "$d/calls.log"
prev=
for a in "$@"; do
  case $prev in
    --upload-file) cp "$a" "$d/message-$n" ;;
    --data-binary) cp "${a#@}" "$d/message-$n" ;;
  esac
  prev=$a
done
[ -e "$d/message-$n" ] || : > "$d/message-$n"
if [ -e "$d/status" ]; then exit "$(cat "$d/status")"; fi
exit 0

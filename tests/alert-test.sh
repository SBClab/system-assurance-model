#!/bin/sh
# Black-box test of sam-alert (make alert-test, issue #33): exit codes, then a signed crafted
# observations repository (tests/craft-commit.sh, a snapshot replayed from tests/fixtures by
# sam-collect) and a fake sender (tests/fake-curl.sh) that records what curl would have been
# given. The flows are tested in tests/test_alert_run.pl (make check). Needs SAM, ALERT and
# COLLECT (the binaries), git and ssh-keygen.
fail=0
D=build/alert-test
expect() { want=$1; shift; rc=0; "$@" >/dev/null 2>&1 </dev/null || rc=$?
  if [ $rc -eq $want ]; then echo "ok   [$want] $*"; else echo "FAIL [exit $rc, want $want] $*"; fail=1; fi; }
check() { if "$@"; then echo "ok   $DESC"; else echo "FAIL $DESC"; fail=1; fi; }

expect 0 $ALERT --version; expect 2 $ALERT; expect 2 $ALERT --bogus
rm -rf $D; mkdir -p $D
git init -q --bare $D/repo.git
V="--verify-state $D/verify.json --alert-state $D/alert.json"
expect 2 $ALERT examples/systems/alpha --repo $D/no-such.git $V
expect 2 $ALERT examples/systems/gamma --repo $D/repo.git $V
expect 1 $ALERT examples/invalid/systems/alert-unknown-metric --repo $D/repo.git $V
expect 1 $ALERT examples/invalid/systems/alert-secret --repo $D/repo.git $V
expect 2 $ALERT examples/systems/alpha --repo $D/repo.git $V --curl relative/curl
expect 0 $SAM validate system examples/systems/alpha

# a signing key of the host, the system with the test monitors, the fake sender
if ! ssh-keygen -q -t ed25519 -N "" -C test -f $D/key </dev/null >/dev/null 2>&1; then
  echo "skip the crafted repository: ssh-keygen cannot write a key here"; exit $fail
fi
cp -R examples/systems/alpha $D/system
printf '{"profiles": {"standard": {}}}\n' > $D/system/validation/profiles.json
echo "host:node-01 $(cut -d' ' -f1,2 $D/key.pub)" > $D/system/observers/allowed_signers
# the mail needs a login, the hook is a second channel: both secrets come from the environment
sed -e 's/"starttls": true/"starttls": true, "user_env": "SAM_TEST_USER", "password_env": "SAM_TEST_PASS"/' \
    -e 's/"url_env": "SAM_TEST_HOOK_URL_NOT_SET"/"url_env": "SAM_TEST_HOOK_URL"/' \
    -e 's/"notify": \["mail"\]/"notify": ["mail", "hook"]/' tests/alert-monitors.json > $D/system/alerts/monitors.json
cp tests/fake-curl.sh $D/fake-curl.sh
CURL=$(pwd)/$D/fake-curl.sh

# a signed commit of the replayed telemetry snapshot of host:node-01
$COLLECT --replay tests/fixtures/linux-telemetry --telemetry --interval 300 --host-id host:node-01 > $D/snapshot.json 2>/dev/null
if command -v sha256sum >/dev/null 2>&1; then sha=$(sha256sum $D/snapshot.json | cut -d' ' -f1); else sha=$(shasum -a 256 $D/snapshot.json | cut -d' ' -f1); fi
bytes=$(wc -c < $D/snapshot.json | tr -d ' ')
gen=$(sed -n 's/.*"generated_at":"\([^"]*\)".*/\1/p' $D/snapshot.json | head -1)
sv=$(sed -n 's/.*"schema_version":"\([^"]*\)".*/\1/p' $D/snapshot.json | head -1)
cat > $D/commit.json <<EOT
{"contract_version":"1","host_id":"host:node-01","seq":1,"generated_at":"$gen","published_at":"$gen","observer":{"name":"sam-collect","version":"0.0.0"},"operations":[{"operation":"get_os_information","status":"ok"}],"snapshot":{"path":"observations/node-01/snapshot.json","sha256":"$sha","bytes":$bytes,"schema_version":"$sv"},"complete":true}
EOT
mkdir -p $D/tmp
TMPDIR=$(pwd)/$D/tmp sh tests/craft-commit.sh $D/repo.git node-01 node-01 $D/commit.json $D/snapshot.json - $D/key - > /dev/null

NOW=2026-11-18T20:15:00Z
RUN="$ALERT $D/system --repo $D/repo.git $V --curl $CURL --now $NOW"
export SAM_TEST_USER=sam-user SAM_TEST_PASS=pw-SECRET SAM_TEST_HOOK_URL=https://hook.example.org/hook-SECRET

# a dry run sends and writes nothing
expect 0 $RUN --dry-run
DESC="a dry run writes no state and sends nothing"
check sh -c "[ ! -e $D/verify.json ] && [ ! -e $D/alert.json ] && [ ! -e $D/calls.log ]"
$RUN --dry-run > $D/dry.out 2>&1
DESC="a dry run prints what it would send"
check grep -q "would send to mail" $D/dry.out

# the first run tells: one message per channel, the secrets in the standard input only
expect 0 $RUN
DESC="one message to each of the two channels"
check sh -c "[ \$(grep -c '^== call' $D/calls.log) -eq 2 ]"
DESC="the state files are written"
check sh -c "[ -s $D/verify.json ] && [ -s $D/alert.json ]"
DESC="the SMTP login is in the standard input of curl"
check grep -q 'user = "sam-user:pw-SECRET"' $D/calls.log
DESC="the webhook URL is in the standard input of curl"
check grep -q 'url = "https://hook.example.org/hook-SECRET"' $D/calls.log
DESC="no secret in the arguments of curl"
check sh -c "! grep '^args:' $D/calls.log | grep -q 'SECRET'"
DESC="the message names the alert, the entity and the link"
check sh -c "grep -q 'FIRING pending-sectors: disk:node-01.sdb' $D/message-1 && grep -q 'entity/disk%3Anode-01.sdb' $D/message-1"
DESC="the message holds nothing but the alert (no snapshot content)"
check sh -c "! grep -qi 'serial\\|smartctl\\|provenance' $D/message-1"

# nothing new, nothing sent
expect 0 $RUN
DESC="a second run sends nothing"
check sh -c "[ \$(grep -c '^== call' $D/calls.log) -eq 2 ]"
$RUN --format json > $D/out.json 2>&1
DESC="json output"
check grep -q '"command":"alert"' $D/out.json

# a failing sender: a finding, exit 0, and the next run tells again
rm -f $D/alert.json; echo 7 > $D/status
expect 0 $RUN
$RUN > $D/failed.out 2>&1
DESC="a failed send is a finding"
check grep -q 'sending to mail failed: curl ended with 7' $D/failed.out
rm -f $D/status; n=$(grep -c '^== call' $D/calls.log)
expect 0 $RUN
DESC="the next run sends again"
check sh -c "[ \$(grep -c '^== call' $D/calls.log) -gt $n ]"
rm -f $D/status
echo "not json" > $D/alert.json
expect 2 $RUN
exit $fail

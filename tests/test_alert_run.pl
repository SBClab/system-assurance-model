% sam-alert end to end (issue #33, collectors/common/alert_run.pl) on real git, real
% signatures and a fake sender (tests/fake-curl.sh, which records its input): the command
% line, a dry run, a first run that tells, a run with nothing new, a renotification, a failed
% send that is made again, a resolution, a stale host. The signed cases need an ssh-keygen
% that can write a key and are skipped with a message otherwise (helpers of test_verify.pl).

t_alx_dir('build/test-verify').

t_alx_file(Name, Path) :- t_alx_dir(D), format_to_atom(Path, '~w/~w', [D, Name]).

t_alx_write(Path, Text) :- open(Path, write, S), write(S, Text), close(S).

t_alx_has(Text, Part) :- sub_atom(Text, _, _, _, Part), !.

% the fake sender and the state of the system and the server
t_alx_setup :-
    t_alx_dir(D),
    t_vf_sh('cp -R examples/systems/alpha ~w/system && cp tests/fake-curl.sh ~w/fake-curl.sh', [D, D]),
    t_vf_sh('cp tests/alert-monitors.json ~w/system/alerts/monitors.json', [D]),
    t_alx_file('system/validation/profiles.json', Prof),
    t_alx_write(Prof, '{"profiles": {"standard": {}}}\n'),
    t_vf_allow('host:node-01', k1),
    t_vf_sh('cp ~w/allowed_signers ~w/system/observers/allowed_signers', [D, D]).

t_alx_args(Extra, Args) :-
    t_alx_dir(D), t_vf_server(Srv), t_pub_abs(D, AD),
    t_alx_file('system', Sys), t_alx_file('verify.json', V), t_alx_file('alert.json', A),
    format_to_atom(Curl, '~w/fake-curl.sh', [AD]),
    append([Sys, '--repo', Srv, '--verify-state', V, '--alert-state', A, '--curl', Curl], Extra, Args).

% the number of messages the fake sender was given, and its n-th message
t_alx_calls(N) :-
    t_alx_dir(D), format_to_atom(Cmd, 'ls ~w | grep -c "^message-" > ~w/n.txt || true', [D, D]), shell(Cmd, _),
    t_alx_file('n.txt', F), collector_read_file(F, T), collector_trim(T, A), atom_codes(A, Cs), number_codes(N, Cs).

t_alx_message(N, Text) :- format_to_atom(Name, 'message-~w', [N]), t_alx_file(Name, F), collector_read_file(F, Text).

t_alx_calls_log(Text) :- t_alx_file('calls.log', F), collector_read_file(F, Text).

t_alx_status(Code) :- t_alx_file('status', F), format_to_atom(T, '~w~n', [Code]), t_alx_write(F, T).

t_alx_state_entries(Entries) :-
    t_alx_file('alert.json', F), sam_load(F, ok(J)), alert_state_parse(J, st(Entries, _)).

t_alx_firing_ids(Ids) :-
    t_alx_state_entries(Es),
    findall(Id-En, member(e(k(Id, _, En), _, firing, _, _, _, _), Es), L), sort(L, Ids).

test_alx_command_line :-
    alert_cli(['--version'], 0, V, ''), t_alm_has(V, 'sam-alert'),
    alert_cli([], 2, '', _),
    alert_cli(['--bogus'], 2, '', _),
    alert_cli(['examples/systems/alpha', '--repo', r], 2, '', _),
    alert_cli(['examples/systems/alpha', '--repo', r, '--verify-state', v, '--alert-state', a, '--format', yaml], 2, '', _),
    alert_cli(['examples/systems/alpha', '--repo', r, '--verify-state', v, '--alert-state', a, '--curl', 'relative/curl'], 2, '', _),
    % an invalid system and an invalid monitor file: 1; no monitors at all, no repository: 2
    alert_cli(['examples/invalid/systems/alert-unknown-metric', '--repo', r, '--verify-state', v, '--alert-state', a], 1, _, _),
    alert_cli(['examples/invalid/systems/prolog-assert', '--repo', r, '--verify-state', v, '--alert-state', a], 1, _, _),
    alert_cli(['build/no-such-system', '--repo', r, '--verify-state', v, '--alert-state', a], 2, _, _),
    alert_cli(['examples/systems/gamma', '--repo', r, '--verify-state', v, '--alert-state', a], 2, '', E1),
    t_alm_has(E1, 'alerting.monitors'),
    alert_cli(['examples/systems/alpha', '--repo', 'build/no-such-repo', '--verify-state', 'build/test-alert-v.json',
               '--alert-state', 'build/test-alert-a.json'], 2, '', E2), t_alm_has(E2, 'no repository'),
    \+ file_exists('build/test-alert-a.json').

test_alx_flow :-
    (   \+ t_pub_has_git -> t_vf_skip(test_alx_flow, 'no git')
    ;   t_vf_setup, \+ t_vf_keygen(k1)
    ->  t_vf_skip(test_alx_flow, 'ssh-keygen cannot write a key here (AppArmor profile?)'), t_vf_teardown
    ;   t_alx_setup, t_alx_flow, t_vf_teardown
    ).

t_alx_flow :-
    t_vf_publish('node-01', 'linux-telemetry', [telemetry], k1, published(1, _)),
    Now1 = '2026-11-18T20:15:00Z',
    t_alx_args(['--now', Now1], Args1),
    % 1. a dry run tells what it would send and writes nothing
    append(Args1, ['--dry-run'], Dry),
    alert_cli(Dry, 0, O0, ''),
    t_alm_has(O0, 'dry run'), t_alm_has(O0, 'would send to mail'),
    t_alm_has(O0, 'critical FIRING pending-sectors: disk:node-01.sdb'),
    t_alm_has(O0, 'FIRING disk-temperature: disk:node-01.nvme0n1'),
    t_alm_has(O0, 'value 2 count (> 0), observed 2026-11-18T20:12:31Z'),
    t_alm_has(O0, 'link https://sam.example.org/alpha/#/entity/disk%3Anode-01.sdb'),
    t_alm_has(O0, 'value of disk-temperature is unknown: disk:node-01.sdc'),
    \+ t_alm_has(O0, 'eth0-errors'),                                          % the first sample of a rate has no value
    \+ file_exists('build/test-verify/verify.json'), \+ file_exists('build/test-verify/alert.json'),
    t_alx_calls(0),
    % 2. the first real run: one message with every change, the states written
    alert_cli(Args1, 0, O1, ''), t_alm_has(O1, 'sent  mail'),
    t_alx_calls(1), t_alx_message(1, M1),
    t_alm_has(M1, 'Subject: [SAM alpha] critical: 4 firing'),
    t_alm_has(M1, 'From: sam@example.org\r\n'), t_alm_has(M1, 'To: ops@example.org\r\n'),
    t_alm_has(M1, 'commit '), t_alm_has(M1, 'host host:node-01'),
    \+ t_alm_has(M1, 'serial'), \+ t_alm_has(M1, 'smartctl'),                  % nothing of the snapshot but the facts
    t_alx_calls_log(Log), t_alm_has(Log, 'args: -q --silent'), t_alm_has(Log, 'stdin:\nurl = "smtp://mail.example.org:587"'),
    t_alx_firing_ids(Ids1),
    Ids1 == ['disk-temperature'-'disk:node-01.nvme0n1', 'disk-temperature'-'disk:node-01.sdb',
             'pending-sectors'-'disk:node-01.sdb', 'value-unknown'-'disk:node-01.sdc'],
    t_alx_file('verify.json', VF), sam_load(VF, ok(VJ)), obsv_state_parse(VJ, state(['host:node-01'-s(_, 1, _, Now1)])),
    % 3. the same run again: nothing is told twice
    alert_cli(Args1, 0, O3, ''), \+ t_alm_has(O3, 'sent'), t_alx_calls(1),
    % 4. renotify_s later (60 s, the data is still fresh): told again
    t_alx_args(['--now', '2026-11-18T20:16:30Z'], Args4),
    alert_cli(Args4, 0, O4, ''), t_alm_has(O4, 'sent  mail'), t_alx_calls(2), t_alx_message(2, M4),
    t_alm_has(M4, 'STILL FIRING pending-sectors: disk:node-01.sdb'),
    % 5. a failed send is a finding, not a failure, and is made again by the next run
    t_alx_status(1),
    t_alx_args(['--now', '2026-11-18T20:18:00Z'], Args5),
    alert_cli(Args5, 0, O5, ''), t_alm_has(O5, 'sending to mail failed: curl ended with 1'), t_alx_calls(3),
    kb_epoch('2026-11-18T20:16:30Z', E4), t_alx_state_entries(Es5),
    memberchk(e(k('pending-sectors', '', 'disk:node-01.sdb'), _, firing, _, _, firing, E4), Es5),   % still the old notification
    alert_cli(Args5, 0, O5j, ''), t_alm_has(O5j, 'sending to mail failed'),
    alert_cli(['--format', json|Args5], 0, O5b, ''), t_alm_has(O5b, '"status":"failed"'), t_alm_has(O5b, '"check":"send"'),
    t_alx_dir(D), t_vf_sh('rm -f ~w/status', [D]),
    t_alx_args(['--now', '2026-11-18T20:18:30Z'], Args5c),
    alert_cli(Args5c, 0, O5c, ''), t_alm_has(O5c, 'sent  mail'),
    kb_epoch('2026-11-18T20:18:30Z', E5), t_alx_state_entries(Es5c),
    memberchk(e(k('pending-sectors', '', 'disk:node-01.sdb'), _, firing, _, _, firing, E5), Es5c),
    % 6. the next snapshot has no SMART data: the pending sectors are gone (resolved), the
    % temperatures are unknown (the alerts hold and the unknown values are told)
    t_vf_publish('node-01', 'linux-telemetry-nosmart', [telemetry], k1, published(2, _)),
    t_alx_args(['--now', '2026-11-18T20:19:00Z'], Args6),
    t_alx_calls(N6a), alert_cli(Args6, 0, O6, ''), t_alm_has(O6, 'sent  mail'), N6b is N6a + 1, t_alx_calls(N6b),
    t_alx_message(N6b, M6),
    t_alm_has(M6, 'RESOLVED pending-sectors: disk:node-01.sdb'),
    t_alm_has(M6, 'value of disk-temperature is unknown: disk:node-01.sdb'),
    \+ t_alm_has(M6, 'RESOLVED disk-temperature'),
    t_alx_firing_ids(Ids6),
    memberchk('disk-temperature'-'disk:node-01.sdb', Ids6), \+ memberchk('pending-sectors'-_, Ids6),
    memberchk('value-unknown'-'disk:node-01.sdb', Ids6),
    % 7. a day later nothing newer has come: the host is stale, which the built-in alert tells
    % also through the channel that cannot be reached (its URL variable is not set)
    t_vf_sh('sed ''s/"defaults"/"builtin_notify": ["mail", "hook"], "defaults"/'' tests/alert-monitors.json > ~w/system/alerts/monitors.json', [D]),
    t_alx_args(['--now', '2026-11-19T20:30:00Z'], Args7),
    alert_cli(Args7, 0, O7, ''),
    t_alm_has(O7, 'sent  mail'), t_alm_has(O7, 'sending to hook failed: SAM_TEST_HOOK_URL_NOT_SET is not set to an https URL'),
    t_alx_calls(N7), t_alx_message(N7, M7),
    t_alm_has(M7, 'host verification stale: host:node-01'),
    t_alm_has(M7, 'value of eth0-errors is stale'),
    t_alx_state_entries(Es7),
    memberchk(e(k('host-verification', stale, 'host:node-01'), _, firing, _, _, none, _), Es7),    % not settled: hook failed
    % 8. a state file that is not valid stops the run; so does an unreadable verify state
    t_alx_file('alert.json', AF), t_alx_write(AF, 'not json'),
    alert_cli(Args7, 2, '', E8), t_alm_has(E8, 'alert state'),
    t_vf_sh('rm -f ~w', [AF]).

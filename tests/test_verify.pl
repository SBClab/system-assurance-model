% Tests of the engine side of the observation protocol (issue #18):
% src/observation_rules.pl (pure rules) and collectors/common/verify_observations.pl
% (sam-verify). Run from the repository root. Part one feeds crafted facts to the rules;
% part two runs real git (and ssh-keygen where it can write a key) on repositories the
% publisher and git plumbing produce.

% --- helpers -----------------------------------------------------------------------------------

t_vf_codes(Atom, Cs) :- atom_codes(Atom, Cs).

t_vf_checks(Findings, Checks) :- findall(C, member(finding(C, _), Findings), Checks).

t_vf_tree('4b825dc642cb6eb9a060e54bf8d69288fbee4904').
t_vf_parent('1111111111111111111111111111111111111111').

t_vf_signed_text(Text) :-
    t_vf_tree(T), t_vf_parent(P),
    format_to_atom(Text, 'tree ~w\nparent ~w\nauthor sam-publish <a@b.invalid> 1700000000 +0000\ncommitter sam-publish <a@b.invalid> 1700000000 +0000\ngpgsig -----BEGIN SSH SIGNATURE-----\n U1NIU0lH\n AAAA\n -----END SSH SIGNATURE-----\n\nsam-publish host:node-01 seq 2\n', [T, P]).

t_vf_payload_text(Text) :-
    t_vf_tree(T), t_vf_parent(P),
    format_to_atom(Text, 'tree ~w\nparent ~w\nauthor sam-publish <a@b.invalid> 1700000000 +0000\ncommitter sam-publish <a@b.invalid> 1700000000 +0000\n\nsam-publish host:node-01 seq 2\n', [T, P]).

t_vf_parse(Text, Result) :- atom_codes(Text, Cs), obsv_parse_commit(Cs, Result).

t_vf_error(Text) :- t_vf_parse(Text, error(_)).

% a snapshot of a fixture as host HostId would have collected it
t_vf_snapshot(Fixture, HostId, Options, Snap) :-
    atom_concat('tests/fixtures/', Fixture, Dir),
    collector_collect([host_id(HostId)|Options], fixture(Dir), Snap, _).

t_vf_record(Snap, Label, Seq, Record) :-
    json_get(Snap, generated_at, Gen), json_get(Snap, schema_version, SV),
    format_to_atom(Path, 'observations/~w/snapshot.json', [Label]),
    atom_concat('host:', Label, Host),
    atom_codes(Sha, "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
    Record = json([contract_version='1', host_id=Host, seq=Seq, generated_at=Gen, published_at=Gen,
                   observer=json([name='sam-collect', version='0.0.0']),
                   operations=[json([operation=get_os_information, status=ok])],
                   snapshot=json([path=Path, sha256=Sha, bytes=1, schema_version=SV]), complete=true]).

t_vf_schemas(RecSchema, SnapSchema) :-
    json_load('schemas/observation-commit.schema.json', RecSchema), sam_schema(SnapSchema).

% --- the commit object ----------------------------------------------------------------------------

test_vf_commit_signed_is_split_into_signature_and_payload :-
    t_vf_signed_text(Text), t_vf_parse(Text, commit(Tree, [Parent], Sig, Payload)),
    t_vf_tree(Tree), t_vf_parent(Parent),
    Sig == '-----BEGIN SSH SIGNATURE-----\nU1NIU0lH\nAAAA\n-----END SSH SIGNATURE-----\n',
    t_vf_payload_text(PT), atom_codes(PT, Payload).

test_vf_commit_unsigned_and_root :-
    t_vf_payload_text(Text), t_vf_parse(Text, commit(_, [_], none, Payload)),
    atom_codes(Text, Payload),
    t_vf_tree(T),
    format_to_atom(Root, 'tree ~w\nauthor x <a@b> 1 +0000\ncommitter x <a@b> 1 +0000\n\nmsg\n', [T]),
    t_vf_parse(Root, commit(_, [], none, _)).

% only the header gpgsig is removed: the message may say anything
test_vf_commit_message_is_kept_verbatim :-
    t_vf_signed_text(S0), atom_concat(S0, 'gpgsig fake\n gpgsig-continuation\n\n', S),
    t_vf_parse(S, commit(_, _, Sig, Payload)),
    sub_atom(Sig, 0, _, _, '-----BEGIN'),
    atom_codes(A, Payload), sub_atom(A, _, _, 0, 'seq 2\ngpgsig fake\n gpgsig-continuation\n\n').

% what the signature covers and what git reads must not differ
test_vf_commit_other_forms_are_refused :-
    t_vf_tree(T), t_vf_parent(P),
    t_vf_signed_text(Signed),
    % a second signature, an extra header, a merge, a NUL, headers in another order, no message
    atom_concat('tree ', _, Signed),
    format_to_atom(TwoSigs, '~wgpgsig -----BEGIN SSH SIGNATURE-----\n x\n', [Signed]),   % after the message: part of it
    t_vf_parse(TwoSigs, commit(_, _, _, _)),
    format_to_atom(Dup, 'tree ~w\nparent ~w\nauthor a <a@b> 1 +0000\ncommitter a <a@b> 1 +0000\ngpgsig x\n y\ngpgsig z\n w\n\nm\n', [T, P]),
    t_vf_error(Dup),
    format_to_atom(Extra, 'tree ~w\nparent ~w\nauthor a <a@b> 1 +0000\ncommitter a <a@b> 1 +0000\nmergetag object 1\n\nm\n', [T, P]),
    t_vf_error(Extra),
    format_to_atom(Enc, 'tree ~w\nauthor a <a@b> 1 +0000\ncommitter a <a@b> 1 +0000\nencoding latin1\n\nm\n', [T]),
    t_vf_error(Enc),
    format_to_atom(Merge, 'tree ~w\nparent ~w\nparent ~w\nauthor a <a@b> 1 +0000\ncommitter a <a@b> 1 +0000\n\nm\n', [T, P, P]),
    t_vf_parse(Merge, error(M)), sub_atom(M, _, _, _, merge),
    format_to_atom(Order, 'tree ~w\ncommitter a <a@b> 1 +0000\nauthor a <a@b> 1 +0000\n\nm\n', [T]),
    t_vf_error(Order),
    format_to_atom(NoMsg, 'tree ~w\nauthor a <a@b> 1 +0000\ncommitter a <a@b> 1 +0000\n', [T]),
    t_vf_error(NoMsg),
    format_to_atom(NoCommitter, 'tree ~w\nauthor a <a@b> 1 +0000\n\nm\n', [T]),
    t_vf_error(NoCommitter),
    format_to_atom(BadTree, 'tree 4b825dc6\nauthor a <a@b> 1 +0000\ncommitter a <a@b> 1 +0000\n\nm\n', []),
    t_vf_error(BadTree),
    format_to_atom(Upper, 'tree ~w\nauthor a <a@b> 1 +0000\ncommitter a <a@b> 1 +0000\n\nm\n', ['4B825DC642CB6EB9A060E54BF8D69288FBEE4904']),
    t_vf_error(Upper),
    t_vf_payload_text(Ok), atom_codes(Ok, Cs), obsv_parse_commit([0|Cs], error(Nul)), sub_atom(Nul, _, _, _, 'NUL'),
    length(Big, 20000), maplist(=(0'a), Big), append(Cs, Big, Huge), obsv_parse_commit(Huge, error(_)).

test_vf_signature_findings :-
    obsv_signature_findings(none, good, [finding(unsigned, _)]),
    obsv_signature_findings(none, bad(x), [finding(unsigned, _)]),          % no signature: unsigned, whatever ssh-keygen said
    obsv_signature_findings('sig', good, []),
    obsv_signature_findings('sig', bad('no'), [finding(signature, no)]).

% --- the tree ------------------------------------------------------------------------------------------

t_vf_entry(Path, e('100644', blob, 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', Path)).

test_vf_tree_exactly_the_two_files :-
    t_vf_entry('observations/node-01/commit.json', E1), t_vf_entry('observations/node-01/snapshot.json', E2),
    obsv_tree_findings('node-01', [E1, E2], [], blobs(_, _)),
    % another host's directory, extra files, missing files
    t_vf_entry('observations/node-02/commit.json', O1), t_vf_entry('observations/node-02/snapshot.json', O2),
    obsv_tree_findings('node-01', [O1, O2], Fs, none),
    t_vf_checks(Fs, [path, path, path]),
    t_vf_entry('prolog/load.pl', X),
    obsv_tree_findings('node-01', [E1, E2, X], [finding(path, M)], none), sub_atom(M, _, _, _, 'prolog/load.pl'),
    obsv_tree_findings('node-01', [E1], [finding(path, M2)], none), sub_atom(M2, _, _, _, 'snapshot.json is missing'),
    obsv_tree_findings('node-01', [], [_, _], none).

% a symbolic link, an executable, a submodule: not a regular file
test_vf_tree_only_regular_files :-
    t_vf_entry('observations/node-01/snapshot.json', S),
    forall(member(Mode-Type, ['120000'-blob, '100755'-blob, '160000'-commit, '040000'-tree]),
           ( E = e(Mode, Type, 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', 'observations/node-01/commit.json'),
             obsv_tree_findings('node-01', [E, S], [finding(path, M)], none),
             sub_atom(M, _, _, _, 'not a regular file') )).

% the paths come from a repository: control characters never reach a message
test_vf_tree_paths_are_sanitized :-
    append("observations/node-01/a", [27|"[31mred"], P0), append(P0, [10, 10|"injected"], P1), atom_codes(P, P1),
    t_vf_entry(P, E), t_vf_entry('observations/node-01/commit.json', E1), t_vf_entry('observations/node-01/snapshot.json', E2),
    obsv_tree_findings('node-01', [E, E1, E2], [finding(path, M)], none),
    atom_codes(M, Cs), \+ ( member(C, Cs), ( C < 32 ; C =:= 127 ) ),
    length(Many, 10), maplist(=(0'x), Many), atom_codes(Long, Many),
    obsv_safe(Long, Long),
    length(Huge, 500), maplist(=(0'y), Huge), atom_codes(HugeA, Huge), obsv_safe(HugeA, Cut), atom_length(Cut, 123).

test_vf_parse_tree :-
    atom_codes('100644 blob aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\tobservations/n/commit.json', A),
    atom_codes('100644 blob bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\tobservations/n/with space\tand tab', B),
    append(A, [0|B], AB), append(AB, [0], Z),
    obsv_parse_tree(Z, tree([e('100644', blob, _, 'observations/n/commit.json'),
                             e('100644', blob, _, 'observations/n/with space\tand tab')])),
    obsv_parse_tree([], tree([])),
    obsv_parse_tree("garbage", error(_)),
    atom_codes('100644 blob zz\tx', Bad), append(Bad, [0], BadZ), obsv_parse_tree(BadZ, error(_)).

test_vf_size_findings :-
    obsv_limit(snapshot_bytes, 16777216), obsv_limit(record_bytes, 65536),
    obsv_size_findings('snapshot.json', 16777216, 16777216, []),
    obsv_size_findings('snapshot.json', 16777217, 16777216, [finding(size, M)]), sub_atom(M, _, _, _, '16777217').

% --- the record, the digest -------------------------------------------------------------------------

test_vf_record_findings :-
    t_vf_schemas(RS, _), json_load('examples/observation-commit.json', Ex),
    obsv_record_findings(RS, node1, Ex, []),
    % another host's branch: host and path name another host
    obsv_record_findings(RS, node2, Ex, Fs), t_vf_checks(Fs, [record, record]),
    json_put(Ex, seq, 0, Bad), obsv_record_findings(RS, node1, Bad, [finding(record, M)|_]), sub_atom(M, _, _, _, seq),
    json_put(Ex, command, 'rm -rf /', Extra), obsv_record_findings(RS, node1, Extra, [finding(record, _)|_]),
    json_put(Ex, contract_version, '2', V2), obsv_record_findings(RS, node1, V2, [finding(record, _)|_]).

test_vf_digest_findings :-
    json_load('examples/observation-commit.json', Ex),
    Sha = '9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08',
    obsv_digest_findings(Ex, Sha, 48213, []),
    obsv_digest_findings(Ex, Sha, 48214, [finding(digest, _)]),
    obsv_digest_findings(Ex, 'abc', 48213, [finding(digest, _)]),
    obsv_digest_findings(Ex, 'abc', 1, [finding(digest, _), finding(digest, _)]).

% --- the snapshot and its namespace -------------------------------------------------------------------

test_vf_snapshot_of_the_host_is_accepted :-
    t_vf_schemas(_, SS), t_vf_snapshot('linux-telemetry', 'host:node-01', [telemetry], Snap),
    t_vf_record(Snap, 'node-01', 1, Rec),
    obsv_snapshot_findings(SS, 'node-01', ['node-01', 'node-02'], Rec, Snap, []).

% data attributed to the host of the path must be about that host
test_vf_snapshot_of_another_host_is_refused :-
    t_vf_schemas(_, SS), t_vf_snapshot('linux-telemetry', 'host:node-02', [telemetry], Snap),
    t_vf_record(Snap, 'node-01', 1, Rec),
    obsv_snapshot_findings(SS, 'node-01', ['node-01', 'node-02'], Rec, Snap, Fs),
    t_vf_checks(Fs, [namespace|_]), Fs = [finding(_, M)|_], sub_atom(M, _, _, _, 'outside the namespace of host:node-01').

% hosts a and a.b: a's data may not claim a.b's ids
test_vf_snapshot_namespace_of_extending_labels :-
    t_vf_schemas(_, SS), t_vf_snapshot('linux-telemetry', 'host:node-01.x', [telemetry], Snap),
    t_vf_record(Snap, 'node-01', 1, Rec),
    obsv_snapshot_findings(SS, 'node-01', ['node-01', 'node-01.x'], Rec, Snap, Fs),
    Fs = [finding(namespace, M)|_], sub_atom(M, _, _, _, 'node-01.x'),
    % the other direction is fine: node-01.x describing itself
    t_vf_record(Snap, 'node-01.x', 1, Rec2),
    obsv_snapshot_findings(SS, 'node-01.x', ['node-01', 'node-01.x'], Rec2, Snap, []).

% an observation about another host, or a component of another host
test_vf_observations_of_another_host_are_refused :-
    t_vf_schemas(_, SS), t_vf_snapshot('linux-telemetry', 'host:node-01', [telemetry], Snap),
    t_vf_record(Snap, 'node-01', 1, Rec),
    json_get(Snap, observations, [O|Os]),
    json_put(O, host_id, 'host:node-02', O2), json_put(Snap, observations, [O2|Os], Snap2),
    % the snapshot validator refuses an observation of a host that is not in the snapshot ...
    obsv_snapshot_findings(SS, 'node-01', ['node-01', 'node-02'], Rec, Snap2, [finding(snapshot, M0)|_]),
    sub_atom(M0, _, _, _, 'is not a host of the snapshot'),
    % ... and the namespace rule does not rely on that
    obsv_namespace_findings('node-01', ['node-01', 'node-02'], Snap2, [finding(namespace, M)]),
    sub_atom(M, _, _, _, 'host:node-02'),
    json_put(O, component_id, 'disk:node-02.sda', O3), json_put(Snap, observations, [O3|Os], Snap3),
    obsv_namespace_findings('node-01', ['node-01', 'node-02'], Snap3, [finding(namespace, M3)]),
    sub_atom(M3, _, _, _, 'disk:node-02.sda').

test_vf_snapshot_must_match_the_record :-
    t_vf_schemas(_, SS), t_vf_snapshot('linux-telemetry', 'host:node-01', [], Snap),
    t_vf_record(Snap, 'node-01', 1, Rec),
    json_put(Rec, generated_at, '2026-01-01T00:00:00Z', R1),
    obsv_snapshot_findings(SS, 'node-01', ['node-01'], R1, Snap, [finding(snapshot, M)]), sub_atom(M, _, _, _, generated_at),
    json_get(Rec, snapshot, S), json_put(S, schema_version, '1.1', S2), json_put(Rec, snapshot, S2, R2),
    obsv_snapshot_findings(SS, 'node-01', ['node-01'], R2, Snap, [finding(snapshot, _)]).

% a snapshot that is not valid is not looked at further
test_vf_invalid_snapshot_is_a_finding :-
    t_vf_schemas(_, SS), t_vf_snapshot('linux-telemetry', 'host:node-01', [], Snap),
    t_vf_record(Snap, 'node-01', 1, Rec),
    json_del(Snap, entities, S1),
    obsv_snapshot_findings(SS, 'node-01', ['node-01'], Rec, S1, [finding(snapshot, _)|_]),
    json_put(Snap, schema_version, '2.0', S2),
    obsv_snapshot_findings(SS, 'node-01', ['node-01'], Rec, S2, [finding(snapshot, _)|_]).

% --- order and time ---------------------------------------------------------------------------------------

test_vf_order_findings :-
    t_vf_record(json([generated_at='2026-11-18T12:00:00Z', schema_version='1.0']), 'n', 5, R0),
    R = R0,
    Last = state('cccccccccccccccccccccccccccccccccccccccc', 5, '2026-11-18T12:00:00Z'),
    obsv_order_findings(none, R, no, []),                                         % first sight: nothing to compare
    obsv_order_findings(state(c, 4, '2026-11-18T11:00:00Z'), R, yes, []),          % newer on every count
    obsv_order_findings(Last, R, yes, Fs1), t_vf_checks(Fs1, [replay]),            % same seq: a replay
    json_put(R, seq, 6, R6), obsv_order_findings(Last, R6, no, Fs2), t_vf_checks(Fs2, [fast_forward]),
    json_put(R6, generated_at, '2026-11-18T11:59:59Z', Old), obsv_order_findings(Last, Old, yes, Fs3), t_vf_checks(Fs3, [older]),
    obsv_order_findings(Last, Old, no, Fs4), t_vf_checks(Fs4, [fast_forward, older]),
    json_put(R, seq, 1, R1), obsv_order_findings(Last, R1, no, Fs5), t_vf_checks(Fs5, [fast_forward, replay]),
    obsv_order_findings(Last, R6, yes, []),                                        % the same time is not older
    R = R.

test_vf_time_findings :-
    Now = '2026-11-18T12:10:00Z',
    obsv_time_findings(Now, 900, 60, '2026-11-18T12:00:00Z', []),                 % 600 s old
    obsv_time_findings(Now, 900, 60, '2026-11-18T11:55:00Z', []),                 % exactly 900 s
    obsv_time_findings(Now, 900, 60, '2026-11-18T11:54:59Z', [finding(stale, M)]), sub_atom(M, _, _, _, '901'),
    obsv_time_findings(Now, 900, 60, '2026-11-18T12:11:00Z', []),                 % 60 s ahead: within the skew
    obsv_time_findings(Now, 900, 60, '2026-11-18T12:11:01Z', [finding(future, _)]),
    obsv_time_findings(Now, 900, 0, '2026-11-18T12:10:01Z', [finding(future, _)]),
    obsv_time_findings(Now, 1, 0, '2026-11-18T12:09:58Z', [finding(stale, _)]).

% --- allowed_signers and the state file -----------------------------------------------------------------------

test_vf_signer_hosts :-
    obsv_signer_hosts(['# comment', '',
                       'host:node-01 ssh-ed25519 AAAA comment',
                       'host:node-02,host:node-03 namespaces="git" ssh-ed25519 BBBB',
                       'host:node-01 ssh-ed25519 CCCC rotated',               % a second key of the same host
                       '*@example.org ssh-ed25519 DDDD', 'host:* ssh-ed25519 EEEE', 'other ssh-rsa FFFF',
                       'host:Bad_Label ssh-ed25519 GGGG'],
                      ['host:node-01', 'host:node-02', 'host:node-03']).

test_vf_state_roundtrip_and_validation :-
    P = ['host:node-01'-s('cccccccccccccccccccccccccccccccccccccccc', 3, '2026-11-18T12:00:00Z', '2026-11-18T12:05:00Z')],
    obsv_state_json(P, J), obsv_state_parse(J, state(P)),
    obsv_state_json([], J0), obsv_state_parse(J0, state([])),
    forall(member(Bad, [json([]), json([schema_version='2', hosts=json([])]), [a], json([schema_version='1', hosts=[]]),
                        json([schema_version='1', hosts=json(['node-01'=json([commit=c])])]),
                        json([schema_version='1', hosts=json(['host:node-01'=json([commit='cccccccccccccccccccccccccccccccccccccccc',
                                                                                 seq=0, generated_at='2026-11-18T12:00:00Z',
                                                                                 accepted_at='2026-11-18T12:00:00Z'])]) ])]),
           obsv_state_parse(Bad, error(_))).

test_vf_timestamp_and_label_and_hex :-
    obsv_timestamp('2026-11-18T12:00:00Z'),
    \+ obsv_timestamp('2026-11-18 12:00:00Z'), \+ obsv_timestamp('2026-11-18T12:00:00'), \+ obsv_timestamp('2026-11-18T12:00:0aZ'),
    \+ obsv_timestamp('2026-11-18T12:00:00.5Z'),
    obsv_label('node-01'), obsv_label('a.b_c-9'), \+ obsv_label('Node'), \+ obsv_label('-x'), \+ obsv_label(''),
    \+ obsv_label('a/b'), \+ obsv_label('a b'),
    obsv_host_label('host:node-01', 'node-01'), \+ obsv_host_label('disk:node-01', _),
    obsv_hex_atom('4b825dc642cb6eb9a060e54bf8d69288fbee4904'), \+ obsv_hex_atom('4B825DC642CB6EB9A060E54BF8D69288FBEE4904'),
    \+ obsv_hex_atom('4b825dc'), \+ obsv_hex_atom('zz').

test_vf_command_line :-
    vobs_args(['sys', '--repo', r, '--state', s], [], O), memberchk(dir=sys, O),
    vobs_args(['--format', json, 'sys', '--repo', r, '--state', s, '--now', '2026-11-18T12:00:00Z', '--no-update'], [], _),
    \+ vobs_args(['sys', '--repo', r], [], _),                                    % no state
    \+ vobs_args(['--repo', r, '--state', s], [], _),                             % no system
    \+ vobs_args(['sys', '--repo', r, '--state', s, '--format', xml], [], _),
    \+ vobs_args(['sys', '--repo', r, '--repo', r2, '--state', s], [], _),
    \+ vobs_args(['sys', 'other', '--repo', r, '--state', s], [], _),
    \+ vobs_args(['sys', '--repo', r, '--state', s, '--now', yesterday], [], _),
    \+ vobs_args(['sys', '--repo', r, '--state', s, '--unknown'], [], _),
    vobs_cli([], 2, '', Usage), sub_atom(Usage, 0, _, _, 'usage: sam-verify'),
    vobs_cli(['--version'], 0, V, ''), sub_atom(V, 0, _, _, 'sam-verify ').

% --- part two: real git ---------------------------------------------------------------------------------
% The publisher (tests/test_publish.pl helpers t_pub_*) and git plumbing produce the branches;
% sam-verify's rules read them. Signed cases need an ssh-keygen that can write a key (not an
% AppArmor-confined one) and are skipped with a message otherwise.

t_vf_dir('build/test-verify').

t_vf_sh(Fmt, Args) :- format_to_atom(Cmd, Fmt, Args), shell(Cmd, 0).

t_vf_server(S) :- t_vf_dir(D), atom_concat(D, '/server.git', S0), t_pub_abs(S0, S).

% a fresh server repository, a private TMPDIR for the verifier, an empty allowed_signers
t_vf_setup :-
    t_vf_dir(D),
    t_vf_sh('rm -rf ~w && mkdir -p ~w && git init -q --bare ~w/server.git && : > ~w/allowed_signers', [D, D, D, D]),
    atom_concat(D, '/vtmp', Tmp), collector_use_tmpdir(Tmp).

t_vf_teardown :- g_assign(collector_tmpdir, 0).

t_vf_keygen(Name) :-
    t_vf_dir(D),
    t_vf_sh('ssh-keygen -q -t ed25519 -N "" -C ~w -f ~w/~w < /dev/null > /dev/null 2>&1 && chmod 400 ~w/~w', [Name, D, Name, D, Name]).

% a key of the host in allowed_signers; the key file is D/Name
t_vf_allow(Host, Name) :-
    t_vf_dir(D),
    t_vf_sh('echo "~w $(cut -d'' '' -f1,2 ~w/~w.pub)" >> ~w/allowed_signers', [Host, D, Name, D]).

% a line that never verifies anything: for hosts whose commits are refused before ssh-keygen
t_vf_allow_fake(Host) :-
    t_vf_dir(D),
    t_vf_sh('echo "~w ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" >> ~w/allowed_signers', [Host, D]).

t_vf_key(Name, Abs) :- t_vf_dir(D), format_to_atom(R, '~w/~w', [D, Name]), t_pub_abs(R, Abs).

% t_vf_publish(+Label, +Fixture, +Options, +KeyName|none, -Result): the publisher's run
t_vf_publish(Label, Fixture, Options, KeyName, Result) :-
    t_vf_dir(D), atom_concat('host:', Label, Host),
    format_to_atom(Spool, '~w/spool-~w', [D, Label]), format_to_atom(State, '~w/state-~w', [D, Label]),
    atom_concat('tests/fixtures/', Fixture, FD),
    collector_collect([host_id(Host)|Options], fixture(FD), Snap, Errors, Names),
    collector_spool_write(Spool, Snap, Errors, Names),
    t_vf_server(S), atom_concat('file://', S, Url),
    (   KeyName == none
    ->  Sign = [sign=false, extra=['protocol.file.allow=always', 'commit.gpgSign=false']]
    ;   t_vf_key(KeyName, Key), Sign = [key=Key, extra=['protocol.file.allow=always']]
    ),
    append(Sign, [host=Host, label=Label, url=Url, state=State, spool=Spool], Extra),
    t_pub_ctx(Extra, Ctx),
    publish_run(Ctx, Result).

t_vf_cfg(Now, State, cfg(P, GitDir, Allowed, 900, 60, Now, State)) :-
    t_vf_server(GitDir), t_vf_dir(D), atom_concat(D, '/allowed_signers', A0), t_pub_abs(A0, Allowed),
    t_pub_platform(P).

t_vf_verify(Now, State, Results) :- t_vf_cfg(Now, State, Cfg), vobs_verify(Cfg, Results).

% t_vf_result(+Results, +Host, ?Status, -Checks)
t_vf_result(Results, Host, Status, Checks) :-
    memberchk(r(Host, Status, _, _, Fs, _), Results), t_vf_checks(Fs, Checks).

t_vf_usable_keys :- t_vf_keygen(k1), t_vf_keygen(k2), t_vf_keygen(k3).

t_vf_skip(Test, Why) :- format("skip ~w: ~w~n", [Test, Why]).

% craft a signed commit: t_vf_craft(+Label, +DirLabel, +RecordFile, +SnapshotFile, +Extra|-, +KeyName, +Parent|-)
t_vf_craft(Label, DirLabel, Rec, Snap, Extra, KeyName, Parent) :-
    t_vf_server(S), t_vf_key(KeyName, Key), t_vf_dir(D),
    format_to_atom(Tmp, '~w/vtmp', [D]), t_pub_abs(Tmp, TmpAbs),
    t_vf_sh('TMPDIR=~w sh tests/craft-commit.sh ~w ~w ~w ~w ~w ~w ~w ~w > /dev/null',
            [TmpAbs, S, Label, DirLabel, Rec, Snap, Extra, Key, Parent]).

t_vf_head(Label, Oid) :-
    t_vf_server(S), format_to_atom(Ref, 'refs/heads/obs/~w', [Label]),
    format_to_atom(Cmd, 'git --git-dir=~w rev-parse ~w > build/test-verify/head.txt', [S, Ref]), shell(Cmd, 0),
    t_vf_dir(D), atom_concat(D, '/head.txt', F), collector_read_file(F, T0), collector_trim(T0, Oid).

t_vf_set_branch(Label, Oid) :-
    t_vf_server(S), t_vf_sh('git --git-dir=~w update-ref refs/heads/obs/~w ~w', [S, Label, Oid]).

% Without ssh-keygen: what is refused before any signature is looked at, and the hosts
% that have no branch or no key.
test_vf_unsigned_unknown_and_silent :-
    (   \+ t_pub_has_git -> t_vf_skip(test_vf_unsigned_unknown_and_silent, 'no git')
    ;   t_vf_setup,
        t_vf_allow_fake('host:node-01'), t_vf_allow_fake('host:node-03'),
        t_vf_publish('node-01', 'linux-minimal', [], none, published(1, C1)),
        t_vf_publish('node-02', 'linux-minimal', [], none, published(1, _)),     % no key: unknown
        t_vf_server(S),
        t_vf_sh('git --git-dir=~w update-ref refs/heads/obs/Bad_Label ~w', [S, C1]),
        t_vf_verify('2026-11-18T12:05:00Z', [], R),
        t_vf_result(R, 'host:node-01', rejected, [unsigned]),
        t_vf_result(R, 'host:node-03', silent, [silent]),
        t_vf_result(R, 'host:node-02', rejected, [unknown_host]),
        member(r(Ref, rejected, _, _, [finding(unknown_host, M)], none), R), sub_atom(Ref, _, _, _, 'Bad_Label'), !,
        sub_atom(M, _, _, _, 'not a branch'),
        length(R, 4),
        \+ memberchk(r(_, accepted, _, _, _, _), R),
        vobs_new_state([], R, []),                                                % nothing accepted: no state
        t_vf_teardown
    ).

% The whole story with real signatures: first acceptance, unchanged, the next snapshot, a
% rewound branch, a foreign signer, no signature, hostile trees and records.
test_vf_flow_signed :-
    (   \+ t_pub_has_git -> t_vf_skip(test_vf_flow_signed, 'no git')
    ;   t_vf_setup,
        \+ t_vf_usable_keys
    ->  t_vf_skip(test_vf_flow_signed, 'ssh-keygen cannot write a key here (AppArmor profile?)'), t_vf_teardown
    ;   t_vf_flow_signed
    ).

t_vf_flow_signed :-
    t_vf_allow('host:node-01', k1), t_vf_allow('host:node-02', k2), t_vf_allow('host:node-03', k3),
    t_vf_publish('node-01', 'linux-minimal', [], k1, published(1, C1a)),
    t_vf_publish('node-02', 'linux-minimal', [], k2, published(1, _)),
    % 1. first sight: both accepted, node-03 never published
    Now1 = '2026-11-18T12:05:00Z',
    t_vf_verify(Now1, [], R1),
    t_vf_result(R1, 'host:node-01', accepted, []), t_vf_result(R1, 'host:node-02', accepted, []),
    t_vf_result(R1, 'host:node-03', silent, [silent]),
    memberchk(r('host:node-01', accepted, C1a, d(1, '2026-11-18T12:00:00Z', true),
                _, s(C1a, 1, '2026-11-18T12:00:00Z', Now1)), R1),
    vobs_new_state([], R1, S1), length(S1, 2),
    % 2. nothing new: unchanged
    t_vf_verify(Now1, S1, R2),
    t_vf_result(R2, 'host:node-01', unchanged, []), t_vf_result(R2, 'host:node-02', unchanged, []),
    % 3. the next snapshot of node-01; node-02 stays silent and its data becomes stale
    t_vf_publish('node-01', 'linux-telemetry', [telemetry], k1, published(2, C1b)),
    Now2 = '2026-11-18T20:15:00Z',
    t_vf_verify(Now2, S1, R3),
    t_vf_result(R3, 'host:node-01', accepted, []),
    t_vf_result(R3, 'host:node-02', unchanged, [stale]),
    vobs_new_state(S1, R3, S2), memberchk('host:node-01'-s(C1b, 2, _, _), S2), memberchk('host:node-02'-s(_, 1, _, _), S2),
    % 4. the server rewinds node-01 to the first commit: not a fast-forward, a replay, older data
    t_vf_set_branch('node-01', C1a),
    t_vf_verify(Now2, S2, R4),
    t_vf_result(R4, 'host:node-01', rejected, Cs4),
    forall(member(C, [fast_forward, replay, older]), memberchk(C, Cs4)),
    vobs_new_state(S2, R4, S2b), memberchk('host:node-01'-s(C1b, 2, _, _), S2b),     % the state does not move
    t_vf_set_branch('node-01', C1b),
    % 5. a commit signed with a key of another host (k3 is node-03's), and one not signed at all
    t_vf_publish('node-02', 'linux-telemetry', [telemetry], k3, published(2, _)),
    t_vf_verify(Now2, S2, R5),
    t_vf_result(R5, 'host:node-02', rejected, Cs5), memberchk(signature, Cs5), \+ memberchk(unsigned, Cs5),
    t_vf_publish('node-02', 'linux-arm64-debian13', [], none, published(3, _)),
    t_vf_verify(Now2, S2, R6),
    t_vf_result(R6, 'host:node-02', rejected, Cs6), memberchk(unsigned, Cs6),
    % 6. the same signed commit read as another host's: the key does not carry over
    t_vf_hostile(C1b, S2, Now2),
    t_vf_teardown.

% commits that carry node-01's valid signature but are not what the publisher writes
t_vf_hostile(C1b, S2, Now2) :-
    t_vf_dir(D), t_vf_server(S),
    t_vf_sh('git --git-dir=~w show ~w:observations/node-01/commit.json > ~w/rec-good.json', [S, C1b, D]),
    t_vf_sh('echo "{}" > ~w/small.json && head -c 16777217 /dev/zero > ~w/big.bin && echo extra > ~w/extra.txt', [D, D, D]),
    format_to_atom(Small, '~w/small.json', [D]), format_to_atom(Big, '~w/big.bin', [D]),
    format_to_atom(Good, '~w/rec-good.json', [D]), format_to_atom(Extra, '~w/extra.txt', [D]),
    % the directory of another host on node-01's branch
    t_vf_craft('node-01', 'node-02', Small, Small, '-', k1, C1b),
    t_vf_verify(Now2, S2, R1), t_vf_result(R1, 'host:node-01', rejected, [path, path, path]),
    % an additional file
    t_vf_craft('node-01', 'node-01', Small, Small, Extra, k1, C1b),
    t_vf_verify(Now2, S2, R2), t_vf_result(R2, 'host:node-01', rejected, [path]),
    % a snapshot over the limit (never read)
    t_vf_craft('node-01', 'node-01', Small, Big, '-', k1, C1b),
    t_vf_verify(Now2, S2, R3), t_vf_result(R3, 'host:node-01', rejected, [size]),
    % a record that is not a commit record
    t_vf_craft('node-01', 'node-01', Small, Small, '-', k1, C1b),
    t_vf_verify(Now2, S2, R4), t_vf_result(R4, 'host:node-01', rejected, Cs4), memberchk(record, Cs4),
    % a good record that describes another snapshot
    t_vf_craft('node-01', 'node-01', Good, Small, '-', k1, C1b),
    t_vf_verify(Now2, S2, R5), t_vf_result(R5, 'host:node-01', rejected, Cs5), memberchk(digest, Cs5),
    \+ memberchk(snapshot, Cs5),                                                  % the file is not parsed
    t_vf_set_branch('node-01', C1b),
    t_vf_verify(Now2, S2, R6), t_vf_result(R6, 'host:node-01', unchanged, []).

% the command line over a real system directory
test_vf_cli :-
    (   \+ t_pub_has_git -> t_vf_skip(test_vf_cli, 'no git')
    ;   t_vf_setup, t_vf_dir(D),
        t_vf_sh('cp -R examples/systems/alpha ~w/system', [D]),
        format_to_atom(Sys, '~w/system', [D]), format_to_atom(Prof, '~w/system/validation/profiles.json', [D]),
        open(Prof, write, S0),
        write(S0, '{"profiles": {"standard": {"max_snapshot_age_s": 900, "clock_skew_s": 60}}}'), nl(S0), close(S0),
        format_to_atom(Allowed, '~w/system/observers/allowed_signers', [D]),
        t_vf_dir(D), t_vf_server(Srv),
        format_to_atom(State, '~w/state.json', [D]),
        t_vf_cli_checks(Sys, Allowed, Srv, State),
        t_vf_teardown
    ).

t_vf_cli_checks(Sys, Allowed, Srv, State) :-
    t_vf_dir(D),
    Base = [Sys, '--repo', Srv, '--state', State, '--now', '2026-11-18T12:05:00Z'],
    % an empty repository and no host with a key: nothing to verify is an error, not a pass
    vobs_cli(Base, 2, '', E0), sub_atom(E0, _, _, _, 'nothing to verify'),
    % a host with a key and no branch: a finding
    t_vf_sh('echo "host:node-01 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" > ~w', [Allowed]),
    append(Base, ['--format', json], Json),
    vobs_cli(Json, 1, Out1, ''), sub_atom(Out1, _, _, _, '"command":"verify"'), sub_atom(Out1, _, _, _, '"status":"silent"'),
    sub_atom(Out1, _, _, _, '"max_snapshot_age_s":900'), sub_atom(Out1, _, _, _, '"clock_skew_s":60'),
    \+ file_exists(State),                                                          % nothing accepted: no state written
    vobs_cli(Base, 1, Out2, ''), sub_atom(Out2, _, _, _, 'silent'), sub_atom(Out2, _, _, _, '0 accepted'),
    % a state file that is not valid stops the run: the last accepted commits are never guessed
    open(State, write, S1), write(S1, 'not json'), close(S1),
    vobs_cli(Base, 2, '', E1), sub_atom(E1, _, _, _, 'state file'),
    t_vf_sh('rm -f ~w', [State]),
    % a directory that is no repository
    format_to_atom(NoRepo, '~w/nothing', [D]),
    vobs_cli([Sys, '--repo', NoRepo, '--state', State, '--now', '2026-11-18T12:05:00Z'], 2, '', E2), sub_atom(E2, _, _, _, 'no repository'),
    % a system without allowed_signers, an invalid system, a system that does not exist
    vobs_cli(['examples/systems/gamma', '--repo', Srv, '--state', State, '--now', '2026-11-18T12:05:00Z'], 2, '', E3),
    sub_atom(E3, _, _, _, 'observations.allowed_signers'),
    vobs_cli(['examples/invalid/systems/prolog-assert', '--repo', Srv, '--state', State], 1, _, _),
    vobs_cli(['build/no-such-system', '--repo', Srv, '--state', State], 2, _, _).

% signed: accepted, recorded, unchanged, stale a day later; --no-update leaves the state alone
test_vf_cli_signed :-
    (   \+ t_pub_has_git -> t_vf_skip(test_vf_cli_signed, 'no git')
    ;   t_vf_setup, \+ t_vf_keygen(k1)
    ->  t_vf_skip(test_vf_cli_signed, 'ssh-keygen cannot write a key here (AppArmor profile?)'), t_vf_teardown
    ;   t_vf_cli_signed
    ).

t_vf_cli_signed :-
    t_vf_dir(D), t_vf_server(Srv),
    t_vf_sh('cp -R examples/systems/alpha ~w/system', [D]),
    format_to_atom(Sys, '~w/system', [D]), format_to_atom(Prof, '~w/system/validation/profiles.json', [D]),
    open(Prof, write, S0), write(S0, '{"profiles": {"standard": {}}}'), nl(S0), close(S0),   % the defaults: 900 s, 60 s
    t_vf_allow('host:node-01', k1),
    t_vf_sh('cp ~w/allowed_signers ~w/system/observers/allowed_signers', [D, D]),
    t_vf_publish('node-01', 'linux-minimal', [], k1, published(1, _)),
    format_to_atom(State, '~w/state.json', [D]),
    Args = [Sys, '--repo', Srv, '--state', State, '--now', '2026-11-18T12:05:00Z'],
    append(Args, ['--no-update'], DryArgs),
    vobs_cli(DryArgs, 0, O0, ''), sub_atom(O0, _, _, _, '1 accepted'),
    \+ file_exists(State),
    vobs_cli(Args, 0, O1, ''), sub_atom(O1, _, _, _, '1 accepted'),
    sam_load(State, ok(J)),
    obsv_state_parse(J, state(['host:node-01'-s(_, 1, '2026-11-18T12:00:00Z', '2026-11-18T12:05:00Z')])),
    vobs_cli(Args, 0, O2, ''), sub_atom(O2, _, _, _, '1 unchanged'),
    vobs_cli([Sys, '--repo', Srv, '--state', State, '--now', '2026-11-19T12:05:00Z'], 1, O3, ''),
    sub_atom(O3, _, _, _, 'stale'),
    t_vf_teardown.

% verify_observations.pl: sam-verify, the engine's side of the observation protocol
% (issue #18, docs/security/remote-observer.md#the-commit-contract).
%
%   sam-verify SYSTEM_DIR --repo GITDIR --state FILE [--now TIMESTAMP] [--format text|json] [--no-update]
%
% For every host with a key in the system's allowed_signers (and every branch of the
% observations repository) it decides whether the head of branch obs/<label> is accepted:
% signature, path, record, digest, snapshot, namespace, order and freshness
% (src/observation_rules.pl; each check of the TLA+ `Acceptable` has a rule and a test).
% Accepted heads are recorded in the state file, the engine's memory of the last accepted
% commit of each host: without it a replayed or rewound branch cannot be told from news.
%
% sam itself runs no program. This binary reads the repository with git and verifies with
% ssh-keygen -Y verify, through the runner of the collectors: absolute paths, a fixed
% environment, a private TMPDIR, timeouts. git only ever reads: for-each-ref, cat-file, ls-tree,
% merge-base. The repository is a local one (a bare mirror kept by `git fetch`, which is not
% done here): this program never connects to a server.
%
% Exit codes: 0 every host is accepted or unchanged and fresh, 1 findings or an invalid
% system, 2 usage or an error that stops the run (repository, state file, clock).

% --- command line ------------------------------------------------------------------------------

vobs_usage('usage: sam-verify SYSTEM_DIR --repo GITDIR --state FILE [--now TIMESTAMP] [--format text|json] [--no-update]\n').

% vobs_cli(+Args, -Code, -Out, -Err)
vobs_cli(Args, Code, Out, Err) :-
    catch(vobs_cli_(Args, Code, Out, Err), E, vobs_cli_error(E, Code, Out, Err)).

vobs_cli_error(vobs(M), 2, '', Err) :- !, format_to_atom(Err, 'sam-verify: ~w~n', [M]).
vobs_cli_error(error(collector_fatal(M), _), 2, '', Err) :- !, format_to_atom(Err, 'sam-verify: ~w~n', [M]).
vobs_cli_error(E, 2, '', Err) :- format_to_atom(Err, 'sam-verify: internal error: ~w~n', [E]).

vobs_cli_(['--version'], 0, Out, '') :- !,
    collector_version(V), format_to_atom(Out, 'sam-verify ~w~n', [V]).
vobs_cli_(Args, Code, Out, Err) :-
    (   vobs_args(Args, [], Opts)
    ->  vobs_run(Opts, Code, Out, Err)
    ;   Code = 2, Out = '', vobs_usage(Err)
    ).

% options as Key=Value; the system directory is the one positional argument
vobs_args([], O, O) :- memberchk(dir=_, O), memberchk(repo=_, O), memberchk(state=_, O).
vobs_args(['--no-update'|T], O0, O) :- !, \+ memberchk(update=_, O0), vobs_args(T, [update=false|O0], O).
vobs_args([F, V|T], O0, O) :-
    memberchk(F-K, ['--repo'-repo, '--state'-state, '--now'-now, '--format'-format]), !,
    \+ memberchk(K=_, O0),
    (   K == format -> memberchk(V, [text, json]) ; K == now -> obsv_timestamp(V) ; true ),
    vobs_args(T, [K=V|O0], O).
vobs_args([A|T], O0, O) :-
    \+ sub_atom(A, 0, 1, _, '-'), \+ memberchk(dir=_, O0),
    vobs_args(T, [dir=A|O0], O).

vobs_opt(Opts, K, Default, V) :- ( memberchk(K=V0, Opts) -> V = V0 ; V = Default ).

vobs_run(Opts, Code, Out, Err) :-
    memberchk(dir=Dir, Opts), vobs_opt(Opts, format, text, Format),
    sam_build(C, D),
    system_validate(Dir, build(C, D), opts(none, none, none), Result),
    (   Result = result([], _)
    ->  vobs_run_system(Opts, Dir, Format, Code, Out, Err)
    ;   sam_system_result(Result, Dir, Format, Code, Out, Err)
    ).

vobs_run_system(Opts, Dir, Format, Code, Out, Err) :-
    vobs_verify_system(Opts, Dir, Cfg, Results, State, NewState),
    Cfg = cfg(_, _, _, MaxAge, Skew, Now, _),
    memberchk(repo=Repo0, Opts), memberchk(state=StateFile, Opts),
    vobs_opt(Opts, update, true, Update),
    (   Update == true, NewState \== State
    ->  vobs_write_state(StateFile, NewState)
    ;   true
    ),
    (   forall(member(r(_, S, _, _, Fs, _), Results), ( memberchk(S, [accepted, unchanged]), Fs == [] ))
    ->  Code = 0 ; Code = 1 ),
    vobs_output(Format, Dir, Repo0, Now, MaxAge, Skew, Results, Out),
    Err = ''.

% vobs_verify_system(+Opts, +Dir, -Cfg, -Results, -State, -NewState): the verification of a
% valid system (used by sam-alert as well): nothing is written but the private TMPDIR next
% to the state file. State is what the file held, NewState with the accepted hosts.
vobs_verify_system(Opts, Dir, Cfg, Results, State, NewState) :-
    sam_manifest(Dir, Manifest),
    (   json_get(Manifest, observations, O), json_get(O, allowed_signers, Rel)
    ->  system_join(Dir, Rel, Allowed0)
    ;   throw(vobs('the manifest has no observations.allowed_signers: nobody can sign for a host'))
    ),
    vobs_absolute(Allowed0, Allowed),
    obsv_default(max_snapshot_age_s, DA), obsv_default(clock_skew_s, DS),
    system_profile_value(Manifest, Dir, max_snapshot_age_s, DA, MaxAge),
    system_profile_value(Manifest, Dir, clock_skew_s, DS, Skew),
    memberchk(repo=Repo0, Opts), memberchk(state=StateFile, Opts),
    vobs_absolute(StateFile, AbsState), vobs_private_tmp(AbsState),
    vobs_git_dir(Repo0, GitDir),
    collector_common(real, platform, Uname),
    ( collector_platform(Uname, Platform) -> true ; throw(vobs('unsupported platform')) ),
    (   memberchk(now=Now, Opts) -> true ; collector_common(real, date, Now) ),
    vobs_read_state(StateFile, State),
    Cfg = cfg(Platform, GitDir, Allowed, MaxAge, Skew, Now, State),
    vobs_verify(Cfg, Results),
    (   Results == [] -> throw(vobs('allowed_signers lists no host (principals host:<label>) and the repository has no branch obs/<label>: nothing to verify')) ; true ),
    vobs_new_state(State, Results, NewState).

% --- files ---------------------------------------------------------------------------------------

% the program's private TMPDIR: next to the state file
vobs_private_tmp(StateFile) :-
    atom_concat(StateFile, '.tmp', Tmp),
    vobs_dirname(Tmp, Parent), collector_make_dirs(Parent),
    collector_use_tmpdir(Tmp).

vobs_dirname(Path, Dir) :-
    atom_codes(Path, Cs),
    (   append(D, [47|F], Cs), \+ memberchk(47, F) -> ( D == [] -> Dir = ('/') ; atom_codes(Dir, D) )
    ;   Dir = '.'
    ).

vobs_absolute(Path, Abs) :-
    (   atom_concat('/', _, Path) -> Abs = Path
    ;   working_directory(C), ( sub_atom(C, _, 1, 0, '/') -> C1 = C ; atom_concat(C, '/', C1) ),
        atom_concat(C1, Path, Abs)
    ).

% the git directory: a bare repository, or the .git of a clone
vobs_git_dir(Repo0, GitDir) :-
    atom_concat(Repo0, '/.git', Dot),
    (   file_exists(Dot) -> G = Dot ; G = Repo0 ),
    (   file_exists(G) -> vobs_absolute(G, GitDir)
    ;   format_to_atom(M, 'no repository at ~w', [Repo0]), throw(vobs(M))
    ).

vobs_read_state(File, State) :-
    (   \+ file_exists(File) -> State = []
    ;   sam_load(File, Loaded),
        (   Loaded = ok(J), obsv_state_parse(J, state(Pairs)) -> State = Pairs
        ;   format_to_atom(M, 'the state file ~w is not readable or not valid: stop (the last accepted commits are never guessed)', [File]),
            throw(vobs(M))
        )
    ).

% written through a rename
vobs_write_state(File, State) :-
    obsv_state_json(State, Json),
    atom_concat(File, '.new', Tmp),
    (   catch(( open(Tmp, write, S), collector_write_json(S, Json), nl(S), close(S), rename_file(Tmp, File) ), _, fail)
    ->  true
    ;   format_to_atom(M, 'cannot write the state file ~w: the accepted commits are not recorded', [File]),
        throw(vobs(M))
    ).

% vobs_new_state(+Old, +Results, -New): Old with the accepted hosts replaced
vobs_new_state(Old, Results, New) :-
    findall(H-S, ( member(H-S, Old), \+ memberchk(r(H, accepted, _, _, _, _), Results) ), Kept),
    findall(H-S, member(r(H, accepted, _, _, _, S), Results), Acc),
    append(Kept, Acc, New).

% --- git and ssh-keygen ----------------------------------------------------------------------------

% the environment of every program: collector_env/1 (LC_ALL, PATH, the private TMPDIR) and
% git's own; git reads no system or user configuration, no replacement objects
vobs_env(Env) :-
    collector_env(E0),
    append(E0, ['HOME=/nonexistent', 'GIT_CONFIG_NOSYSTEM=1', 'GIT_CONFIG_GLOBAL=/dev/null',
                'GIT_ATTR_NOSYSTEM=1', 'GIT_TERMINAL_PROMPT=0', 'GIT_NO_REPLACE_OBJECTS=1',
                'GIT_OPTIONAL_LOCKS=0'], Env).

% vobs_git(+Cfg, +Args, +MaxBytes, -Status, -Codes): the forced settings beat every file
vobs_git(cfg(Platform, GitDir, _, _, _, _, _), Args, Max, Status, Codes) :-
    atom_concat('--git-dir=', GitDir, GD),
    Argv0 = [GD, '-c', 'core.hooksPath=/dev/null', '-c', 'core.fsmonitor=false', '-c', 'core.askPass=',
             '-c', 'protocol.allow=never'],
    append(Argv0, Args, Argv),
    vobs_env(Env),
    collector_spawn_raw(Platform, git, Argv, Env, '', Max, Status, Codes).

% vobs_git_ok(+Cfg, +Args, +Max, -Codes): fails unless git exits 0
vobs_git_ok(Cfg, Args, Max, Codes) :- vobs_git(Cfg, Args, Max, 0, Codes).

% the output of a git command as one line of text without its newline
vobs_line(Codes, Line) :-
    ( append(Cs, [10], Codes) -> true ; Cs = Codes ),
    atom_codes(Line, Cs).

% --- the branches ------------------------------------------------------------------------------------

% vobs_branches(+Cfg, -Branches): b(Label, Oid, Type) of refs/heads/obs/<label>, and
% bad(Ref) for a ref of that tree that is not a host label
vobs_branches(Cfg, Branches) :-
    (   vobs_git_ok(Cfg, ['for-each-ref', '--format=%(objectname) %(objecttype) %(refname)', 'refs/heads/obs/'],
                    1048576, Codes)
    ->  obsv_split(Codes, 10, Ls0), ( append(Ls, [[]], Ls0) -> true ; Ls = Ls0 ),
        findall(B, ( member(L, Ls), atom_codes(A, L), vobs_branch(A, B) ), Branches)
    ;   throw(vobs('git cannot read the repository (is it a git directory? is it owned by this user?)'))
    ).

vobs_branch(Line, B) :-
    collector_words(Line, [Oid, Type, Ref]),
    (   atom_concat('refs/heads/obs/', Label, Ref), obsv_label(Label), obsv_hex_atom(Oid)
    ->  B = b(Label, Oid, Type)
    ;   B = bad(Ref)
    ).

% --- verification --------------------------------------------------------------------------------------

% vobs_verify(+Cfg, -Results): Cfg = cfg(Platform, GitDir, AllowedSigners, MaxAge, Skew, Now,
% State), State the pairs of obsv_state_parse/2. Results: r(HostId, Status, Commit, Details,
% Findings, Accepted); Status accepted | unchanged | rejected | silent; Details d(Seq,
% GeneratedAt, Complete) or none; Accepted s(Commit, Seq, GeneratedAt, AcceptedAt) or none.
vobs_verify(Cfg, Results) :-
    Cfg = cfg(_, _, Allowed, _, _, _, State),
    (   collector_read_limited(Allowed, codes(Cs)), collector_codes_lines(Cs, Lines) -> true
    ;   format_to_atom(M, 'cannot read allowed_signers ~w', [Allowed]), throw(vobs(M))
    ),
    obsv_signer_hosts(Lines, Hosts),
    findall(L, ( member(H, Hosts), obsv_host_label(H, L) ), Known),
    vobs_branches(Cfg, Branches),
    findall(R, ( member(H, Hosts), obsv_host_label(H, L),
                 ( memberchk(b(L, Oid, Type), Branches) -> true ; Oid = none, Type = none ),
                 memberchk_state(H, State, S),
                 vobs_host_safe(Cfg, H, L, Oid, Type, S, Known, R) ),
            R1),
    findall(r(H, rejected, none, none, [finding(unknown_host, M)], none),
            ( member(b(L, _, _), Branches), atom_concat('host:', L, H), \+ memberchk(H, Hosts),
              format_to_atom(M, 'branch obs/~w: ~w has no key in allowed_signers', [L, H]) ),
            R2),
    findall(r(Ref, rejected, none, none, [finding(unknown_host, M)], none),
            ( member(bad(Ref0), Branches), obsv_safe(Ref0, Ref),
              format_to_atom(M, '~w is not a branch obs/<host label>', [Ref]) ),
            R3),
    append(R1, R2, R12), append(R12, R3, Results).

memberchk_state(H, State, S0) :- ( memberchk(H-S, State) -> S0 = S ; S0 = none ).

% A host never drops out of the results: a rule that fails or throws is a rejection.
vobs_host_safe(Cfg, H, L, Oid, Type, S, Known, R) :-
    (   catch(vobs_host(Cfg, H, L, Oid, Type, S, Known, R0), E, ( R0 = error(E) ))
    ->  (   R0 = error(E1)
        ->  obsv_safe(E1, SE), format_to_atom(M, 'internal error: ~w', [SE]),
            R = r(H, rejected, none, none, [finding(git, M)], none)
        ;   R = R0
        )
    ;   R = r(H, rejected, none, none, [finding(git, 'internal error: the rules failed')], none)
    ).

% vobs_host(+Cfg, +HostId, +Label, +HeadOid|none, +Type, +State|none, +Known, -Result)
vobs_host(Cfg, H, Label, none, _, State, _, r(H, silent, none, Details, [finding(silent, M)|Stale], none)) :- !,
    format_to_atom(M, '~w has a key but no branch obs/~w: nothing was ever published', [H, Label]),
    vobs_state_details(State, Details),
    vobs_stale(Cfg, State, Stale).
vobs_host(Cfg, H, Label, Oid, Type, State, Known, Result) :-
    (   Type \== commit
    ->  format_to_atom(M, 'the tip of the branch is a ~w, not a commit', [Type]),
        vobs_state_details(State, D0), vobs_stale(Cfg, State, Stale),
        Result = r(H, rejected, Oid, D0, [finding(git, M)|Stale], none)
    ;   State = s(Oid, _, _, _)
    ->  vobs_state_details(State, D0), vobs_stale(Cfg, State, Stale),    % the same commit: already verified
        Result = r(H, unchanged, Oid, D0, Stale, none)
    ;   vobs_judge(Cfg, H, Label, Oid, State, Known, Findings, Details, Seq, Gen),
        (   Findings == []
        ->  Cfg = cfg(_, _, _, _, _, Now, _),
            Result = r(H, accepted, Oid, Details, [], s(Oid, Seq, Gen, Now))
        ;   ( Details == none -> vobs_state_details(State, D1) ; D1 = Details ),
            vobs_stale(Cfg, State, Stale),
            append(Findings, Stale, All),
            Result = r(H, rejected, Oid, D1, All, none)
        )
    ).

vobs_state_details(none, none).
vobs_state_details(s(_, Seq, Gen, _), d(Seq, Gen, unknown)).

% the data we hold for the host (the last accepted) must be fresh: no fresh observation is
% a finding of its own
vobs_stale(_, none, []).
vobs_stale(cfg(_, _, _, MaxAge, Skew, Now, _), s(_, _, Gen, _), Fs) :-
    obsv_time_findings(Now, MaxAge, Skew, Gen, Fs0),
    findall(F, ( member(F, Fs0), F = finding(stale, _) ), Fs).

% vobs_judge(+Cfg, +HostId, +Label, +Oid, +State, +Known, -Findings, -Details, -Seq, -Gen):
% the checks in order. Content is parsed only after the signature and the tree are good,
% a file only after its size is within the limit and its digest matches.
vobs_judge(Cfg, H, Label, Oid, State, Known, Findings, Details, Seq, Gen) :-
    (   vobs_git_ok(Cfg, ['cat-file', commit, Oid], 20000, Codes)
    ->  obsv_parse_commit(Codes, Parsed),
        (   Parsed = error(M) -> Findings = [finding(commit, M)], Details = none
        ;   Parsed = commit(_, _, Sig, Payload),
            vobs_signature(Cfg, H, Sig, Payload, SigFs),
            vobs_tree(Cfg, Label, Oid, TreeFs, Blobs),
            append(SigFs, TreeFs, Early),
            (   Early \== [] -> Findings = Early, Details = none
            ;   vobs_content(Cfg, H, Label, Oid, State, Known, Blobs, Findings, Details, Seq, Gen)
            )
        )
    ;   Findings = [finding(git, 'git cannot read the commit object')], Details = none
    ).

vobs_signature(Cfg, H, Sig, Payload, Fs) :-
    (   Sig == none -> obsv_signature_findings(none, none, Fs)
    ;   vobs_verify_signature(Cfg, H, Sig, Payload, Verdict),
        obsv_signature_findings(Sig, Verdict, Fs)
    ).

% ssh-keygen -Y verify -f allowed_signers -I <host id> -n git -s <signature file> < payload:
% good only for a key listed for exactly this host. Failing closed: no ssh-keygen is bad.
vobs_verify_signature(cfg(Platform, _, Allowed, _, _, _, _), H, Sig, Payload, Verdict) :-
    collector_tmpdir(Tmp), atom_concat(Tmp, '/commit.sig', SigFile),
    (   catch(( open(SigFile, write, S), write(S, Sig), close(S) ), _, fail),
        atom_codes(PayloadAtom, Payload)
    ->  vobs_env(Env),
        collector_spawn_raw(Platform, 'ssh-keygen', ['-Y', verify, '-f', Allowed, '-I', H, '-n', git, '-s', SigFile],
                            Env, PayloadAtom, 4096, St, Out),
        delete_file(SigFile),
        (   St == 0, vobs_good_line(Out, H) -> Verdict = good
        ;   St == 127
        ->  Verdict = bad('ssh-keygen is not available: signatures cannot be verified, so no commit is accepted')
        ;   format_to_atom(M, 'the signature does not verify for ~w with a key of allowed_signers (ssh-keygen status ~w)', [H, St]),
            Verdict = bad(M)
        )
    ;   Verdict = bad('the commit cannot be handed to ssh-keygen (no private TMPDIR, or not text)')
    ).

vobs_good_line(Out, H) :-
    atom_codes(Prefix0, "Good \"git\" signature for "), atom_concat(Prefix0, H, P1), atom_concat(P1, ' with ', Prefix),
    atom_codes(A, Out), atom_concat(Prefix, _, A).

% the tree of the commit
vobs_tree(Cfg, Label, Oid, Findings, Blobs) :-
    (   vobs_git_ok(Cfg, ['ls-tree', '-r', '-z', '--full-tree', Oid], 1048576, Codes)
    ->  obsv_parse_tree(Codes, Parsed),
        (   Parsed = tree(Entries) -> obsv_tree_findings(Label, Entries, Findings, Blobs)
        ;   Parsed = error(M), Findings = [finding(path, M)], Blobs = none
        )
    ;   Findings = [finding(git, 'git cannot list the tree of the commit')], Blobs = none
    ).

% sizes, record, digest, snapshot, namespace, order, time
vobs_content(Cfg, _, Label, Oid, State, Known, blobs(RO, SO), Findings, Details, Seq, Gen) :-
    obsv_limit(record_bytes, MaxR), obsv_limit(snapshot_bytes, MaxS),
    vobs_blob_size(Cfg, RO, RS), vobs_blob_size(Cfg, SO, SS),
    (   ( RS == unknown ; SS == unknown )
    ->  Findings = [finding(git, 'git cannot read the size of a file of the commit')], Details = none
    ;   obsv_size_findings('commit.json', RS, MaxR, F1), obsv_size_findings('snapshot.json', SS, MaxS, F2),
        append(F1, F2, SizeFs),
        (   SizeFs \== [] -> Findings = SizeFs, Details = none
        ;   vobs_record(Cfg, Label, RO, MaxR, Record, RecFs),
            (   RecFs \== [] -> Findings = RecFs, Details = none
            ;   vobs_after_record(Cfg, Label, Oid, State, Known, SO, MaxS, Record, Findings, Details, Seq, Gen)
            )
        )
    ).

vobs_blob_size(Cfg, Oid, Size) :-
    (   vobs_git_ok(Cfg, ['cat-file', '-s', Oid], 32, Codes), vobs_line(Codes, L), atom_codes(L, Cs),
        Cs \== [], \+ ( member(C, Cs), \+ ( C >= 0'0, C =< 0'9 ) ), number_codes(Size, Cs)
    ->  true
    ;   Size = unknown
    ).

% a blob into a file of the private TMPDIR, deleted by the caller
vobs_blob_file(Cfg, Oid, Name, Max, File, Status) :-
    Cfg = cfg(Platform, GitDir, _, _, _, _, _),
    collector_tmpdir(Tmp), atom_concat(Tmp, '/', T1), atom_concat(T1, Name, File),
    atom_concat('--git-dir=', GitDir, GD),
    Argv = [GD, '-c', 'core.hooksPath=/dev/null', '-c', 'core.fsmonitor=false', '-c', 'core.askPass=',
            '-c', 'protocol.allow=never', 'cat-file', blob, Oid],
    vobs_env(Env),
    collector_spawn_to_file(Platform, git, Argv, Env, '', File, Max, Status, _).

vobs_record(Cfg, Label, Oid, Max, Record, Findings) :-
    vobs_blob_file(Cfg, Oid, 'commit.json', Max, File, Status),
    (   Status \== 0 -> Findings = [finding(git, 'git cannot read commit.json')]
    ;   sam_load(File, Loaded),
        delete_file(File),
        (   Loaded = ok(Record), Record = json(_)
        ->  sam_observation_commit_schema_text(Text), from_json(Text, Schema),
            obsv_record_findings(Schema, Label, Record, Findings)
        ;   Findings = [finding(record, 'commit.json is not a JSON object')]
        )
    ).

vobs_after_record(Cfg, Label, Oid, State, Known, SO, MaxS, Record, Findings, Details, Seq, Gen) :-
    json_get(Record, seq, Seq), json_get(Record, generated_at, Gen), json_get(Record, complete, Complete),
    Details = d(Seq, Gen, Complete),
    Cfg = cfg(_, _, _, MaxAge, Skew, Now, _),
    % order and time need only the record
    (   State = s(Last, LSeq, LGen, _)
    ->  (   vobs_git(Cfg, ['merge-base', '--is-ancestor', Last, Oid], 64, 0, _) -> FF = yes ; FF = no ),
        obsv_order_findings(state(Last, LSeq, LGen), Record, FF, OrderFs)
    ;   OrderFs = []
    ),
    obsv_time_findings(Now, MaxAge, Skew, Gen, TimeFs),
    (   vobs_snapshot(Cfg, Label, SO, MaxS, Known, Record, SnapFs) -> true ; SnapFs = [finding(git, 'internal error reading snapshot.json')] ),
    append(OrderFs, TimeFs, F1), append(F1, SnapFs, Findings).

% the snapshot: digest first, then structure, then what it says about the host
vobs_snapshot(Cfg, Label, Oid, Max, Known, Record, Findings) :-
    vobs_blob_file(Cfg, Oid, 'snapshot.json', Max, File, Status),
    (   Status \== 0 -> Findings = [finding(git, 'git cannot read snapshot.json')]
    ;   collector_sha256_file(File, Sha, Bytes),
        obsv_digest_findings(Record, Sha, Bytes, DigestFs),
        (   DigestFs \== [] -> Findings = DigestFs
        ;   sam_load(File, Loaded),
            (   Loaded = ok(Snapshot), Snapshot = json(_)
            ->  sam_schema(Schema), obsv_snapshot_findings(Schema, Label, Known, Record, Snapshot, Findings)
            ;   Findings = [finding(snapshot, 'snapshot.json is not a JSON object')]
            )
        ),
        delete_file(File)
    ).

% vobs_accepted_snapshot(+Cfg, +HostId, +Commit, -Snapshot): snapshot.json of a commit that was
% accepted, in this run or an earlier one (sam-alert): a commit id is its content, so the
% verdict is not repeated. Fails when the commit cannot be read.
vobs_accepted_snapshot(Cfg, H, Oid, Snapshot) :-
    obsv_host_label(H, Label),
    vobs_tree(Cfg, Label, Oid, [], blobs(_, SO)),
    obsv_limit(snapshot_bytes, MaxS),
    vobs_blob_file(Cfg, SO, 'snapshot.json', MaxS, File, 0),
    sam_load(File, Loaded),
    delete_file(File),
    Loaded = ok(Snapshot), Snapshot = json(_).

% --- output -----------------------------------------------------------------------------------------------

vobs_output(text, Dir, Repo, Now, MaxAge, Skew, Results, Out) :-
    length(Results, N),
    findall(x, member(r(_, accepted, _, _, _, _), Results), A), length(A, NA),
    findall(x, member(r(_, unchanged, _, _, _, _), Results), U), length(U, NU),
    findall(x, member(r(_, rejected, _, _, _, _), Results), R), length(R, NR),
    findall(x, member(r(_, silent, _, _, _, _), Results), S), length(S, NS),
    format_to_atom(Head, '~w: ~w host(s) in ~w: ~w accepted, ~w unchanged, ~w rejected, ~w silent (now ~w, max age ~w s, clock skew ~w s)~n',
                   [Dir, N, Repo, NA, NU, NR, NS, Now, MaxAge, Skew]),
    findall(L, ( member(r(H, St, C, D, Fs, _), Results), vobs_host_lines(H, St, C, D, Fs, Ls), member(L, Ls) ), Lines),
    sam_concat_all([Head|Lines], Out).
vobs_output(json, Dir, Repo, Now, MaxAge, Skew, Results, Out) :-
    findall(json([host_id=H, status=St, commit=CJ, seq=Seq, generated_at=Gen, complete=Cm, findings=FJ]),
            ( member(r(H, St, C, D, Fs, _), Results),
              ( C == none -> CJ = null ; CJ = C ),
              vobs_details_json(D, Seq, Gen, Cm),
              findall(json([check=Ch, message=M]), member(finding(Ch, M), Fs), FJ) ),
            Hosts),
    to_json(json([command=verify, dir=Dir, repository=Repo, now=Now, max_snapshot_age_s=MaxAge,
                  clock_skew_s=Skew, hosts=Hosts]), J),
    format_to_atom(Out, '~w~n', [J]).

vobs_details_json(none, null, null, null).
vobs_details_json(d(Seq, Gen, Complete), Seq, Gen, CJ) :- ( Complete == unknown -> CJ = null ; CJ = Complete ).

vobs_host_lines(H, St, C, D, Fs, [Line|FLs]) :-
    ( C == none -> CS = '' ; sub_atom(C, 0, 10, _, C10), format_to_atom(CS, '  commit ~w', [C10]) ),
    (   D = d(Seq, Gen, _) -> format_to_atom(DS, '  seq ~w  generated ~w', [Seq, Gen]) ; DS = '' ),
    format_to_atom(Line, '  ~w  ~w~w~w~n', [H, St, DS, CS]),
    findall(L, ( member(finding(Ch, M), Fs), format_to_atom(L, '      ~w: ~w~n', [Ch, M]) ), FLs).

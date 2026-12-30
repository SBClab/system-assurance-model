% collector_publish.pl: sam-publish, the publisher of the observer (issue #18,
% docs/security/remote-observer.md#git-hardening-sam-publish).
%
%   sam-publish --spool DIR --state DIR --token FILE --key FILE
%
% Reads the spool entry of sam-observe (collector_spool.pl) and pushes it as one signed
% commit to branch obs/<host label> of the observations repository embedded in the
% binary (observer_config.pl). Push only: a bare repository in STATE/repo.git, the
% commit built with plumbing (hash-object, mktree, commit-tree, update-ref) on the
% parent recorded in STATE/state.json, never a clone, fetch, merge or checkout. A
% rejected push (not a fast-forward) stops the run; nothing is retried by force. A
% commit is recorded (STATE/pending.json) before its push; while the outcome is unknown
% the next run pushes that same commit again, so a lost reply does not stop the host. After
% a push the repository keeps only the pushed commit (shallow, pruned): its size is
% bounded however long the observer runs. Exit codes: 0 published or nothing new,
% 1 rejected or failed (logged on standard error), 2 usage or configuration error.
%
% Every git runs with the environment of publish_env/2 and the forced settings of
% publish_git_config/2 (command-line -c, which beat every configuration file). The
% token only ever is in the environment of the push (GIT_CONFIG_COUNT), never an argument.

publish_limit(snapshot_bytes, 16777216).
publish_limit(record_bytes, 65536).

% Ctx: a list of Key=Value: host, label, url, pin, ca (the PEM lines), token, key (path of
% the signing key), state, spool, platform; tests add sign=false and extra=[Setting, ...].
publish_opt(Ctx, K, V) :- memberchk(K=V, Ctx).

publish_path(Ctx, Name, Path) :-
    publish_opt(Ctx, state, D), atom_concat(D, '/', D1), atom_concat(D1, Name, Path).

% publish_env(+Ctx, -Env): nothing inherited; git reads no system or user configuration.
% TMPDIR: signing writes the commit to a temporary file for ssh-keygen; it goes into the
% publisher's own STATE/tmp, never a shared /tmp (which may not even be writable).
publish_env(Ctx, ['LC_ALL=C', 'PATH=/usr/bin:/bin', 'HOME=/nonexistent', Tmp, 'GIT_CONFIG_NOSYSTEM=1',
                  'GIT_CONFIG_GLOBAL=/dev/null', 'GIT_ATTR_NOSYSTEM=1', 'GIT_TERMINAL_PROMPT=0']) :-
    publish_path(Ctx, tmp, T), atom_concat('TMPDIR=', T, Tmp).

% the push alone gets the token, as configuration from the environment
publish_push_env(Ctx, Env) :-
    publish_env(Ctx, Env0), publish_opt(Ctx, token, T),
    atom_concat('GIT_CONFIG_VALUE_0=Authorization: token ', T, V),
    append(Env0, ['GIT_CONFIG_COUNT=1', 'GIT_CONFIG_KEY_0=http.extraHeader', V], Env).

% publish_git_config(+Ctx, -Settings): the forced settings of every git command
publish_git_config(Ctx, Settings) :-
    publish_path(Ctx, 'ca.pem', Ca), publish_opt(Ctx, pin, Pin), publish_opt(Ctx, key, Key),
    publish_opt(Ctx, platform, P), publish_opt(Ctx, label, L),
    (   collector_binary_path(P, 'ssh-keygen', SshKeygen) -> true ; SshKeygen = '/nonexistent/ssh-keygen' ),
    atom_concat('user.email=sam-publish@', L, E0), atom_concat(E0, '.invalid', Email),
    findall(S, ( member(K-V, ['http.sslVerify'-true, 'http.sslCAInfo'-Ca, 'http.pinnedPubkey'-Pin,
                               'protocol.allow'-never, 'protocol.https.allow'-always,
                               'http.followRedirects'-false, 'http.proxy'-'', 'credential.helper'-'',
                               'core.askPass'-'', 'core.hooksPath'-'/dev/null', 'core.fsmonitor'-false,
                               'transfer.fsckObjects'-true, 'gpg.format'-ssh, 'gpg.ssh.program'-SshKeygen,
                               'user.signingKey'-Key, 'commit.gpgSign'-true, 'user.name'-'sam-publish']),
                 atom_concat(K, '=', K1), atom_concat(K1, V, S) ),
            S0),
    append(S0, [Email], S1),
    ( publish_opt(Ctx, extra, X) -> append(S1, X, Settings) ; Settings = S1 ).

% publish_git_args(+Ctx, +Args, -Argv): --git-dir, every forced setting as -c, then Args
publish_git_args(Ctx, Args, Argv) :-
    publish_path(Ctx, 'repo.git', Repo), atom_concat('--git-dir=', Repo, GD),
    publish_git_config(Ctx, Settings),
    findall(X, ( member(S, Settings), member(X, ['-c', S]) ), Cs),
    append([GD|Cs], Args, Argv).

% publish_git(+Ctx, +Env, +Args, +Input, -Status, -Lines)
publish_git(Ctx, Env, Args, Input, Status, Lines) :-
    publish_git_args(Ctx, Args, Argv),
    publish_opt(Ctx, platform, P),
    collector_spawn(P, git, Argv, Env, Input, Status, Lines).

% one line of output of a git command that must succeed, else throw publish(Message)
publish_git1(Ctx, Args, Input, Line) :-
    publish_env(Ctx, Env),
    publish_git(Ctx, Env, Args, Input, St, Lines),
    (   St == 0, Lines = [Line|_] -> true
    ;   St == 0, Lines == [] -> Line = ''
    ;   Args = [Cmd|_], format_to_atom(M, 'git ~w failed: status ~w', [Cmd, St]), throw(publish(M))
    ).

% publish_run(+Ctx, -Result): published(Seq, Commit), nothing_new, rejected(Message) or
% failed(Message)
publish_run(Ctx, Result) :-
    catch(publish_run_(Ctx, Result), publish(M), Result = failed(M)).

publish_run_(Ctx, Result) :-
    publish_resume(Ctx, Resume),
    ( Resume == ok -> publish_spool(Ctx, Result) ; Result = Resume ).

publish_spool(Ctx, Result) :-
    publish_opt(Ctx, spool, Spool),
    collector_spool_read(Spool, Entry),
    (   Entry == none -> Result = nothing_new
    ;   Entry = error(M) -> Result = failed(M)
    ;   Entry = spool(R, Snap),
        publish_opt(Ctx, host, H),
        json_get(R, host_id, H0), json_get(R, snapshot_bytes, B), json_get(R, snapshot_sha256, Sha),
        json_get(R, generated_at, Gen),
        publish_state(Ctx, State),
        publish_limit(snapshot_bytes, MaxB),
        (   H0 \== H -> format_to_atom(M, 'the spool is for ~w, this publisher is for ~w', [H0, H]), Result = failed(M)
        ;   B > MaxB -> format_to_atom(M, 'the snapshot has ~w bytes, the limit is ~w', [B, MaxB]), Result = failed(M)
        ;   State = state(_, _, _, Sha) -> Result = nothing_new
        ;   State = state(_, _, G0, _), Gen @< G0
        ->  format_to_atom(M, 'the snapshot of ~w is older than the last published one of ~w', [Gen, G0]),
            Result = failed(M)
        ;   publish_commit(Ctx, R, Snap, State, Result)
        )
    ).

% publish_state(+Ctx, -State): state(Seq, Commit, GeneratedAt, SnapshotSha) of the last
% push, or none before the first one
publish_state(Ctx, State) :-
    publish_path(Ctx, 'state.json', F),
    (   \+ file_exists(F) -> State = none
    ;   publish_read_state(F, State0) -> State = State0
    ;   throw(publish('state.json is unreadable: stop (never guess the parent)'))
    ).

% state.json and pending.json; fails if the file is not such a record
publish_read_state(F, state(Seq, C, G, Sha)) :-
    collector_read_limited(F, codes(Cs)), collector_codes_lines(Cs, Lines),
    catch(collector_parse_json(Lines, J), _, fail),
    json_get(J, seq, Seq), integer(Seq), Seq >= 1, json_get(J, commit, C), json_get(J, generated_at, G),
    json_get(J, snapshot_sha256, Sha).

publish_commit(Ctx, R, Snap, State, Result) :-
    publish_repo(Ctx),
    publish_git1(Ctx, [prune, '--expire=now'], '', _),          % objects of failed attempts
    (   State = state(Seq0, Parent, _, _) -> Seq is Seq0 + 1, PArgs = ['-p', Parent]
    ;   Seq = 1, PArgs = []
    ),
    publish_opt(Ctx, label, L), publish_opt(Ctx, host, H),
    publish_record(Ctx, R, Seq, Record),
    publish_path(Ctx, 'commit.json', RecFile),
    collector_spool_json(RecFile, Record),
    collector_sha256_file(RecFile, _, RB), publish_limit(record_bytes, MaxR),
    ( RB =< MaxR -> true ; throw(publish('the commit record exceeds 64 KiB')) ),
    publish_git1(Ctx, ['hash-object', '-w', '--no-filters', RecFile], '', RecBlob),
    publish_git1(Ctx, ['hash-object', '-w', '--no-filters', Snap], '', SnapBlob),
    format_to_atom(In1, '100644 blob ~w\tcommit.json\n100644 blob ~w\tsnapshot.json\n', [RecBlob, SnapBlob]),
    publish_git1(Ctx, [mktree], In1, T1),
    format_to_atom(In2, '040000 tree ~w\t~w\n', [T1, L]),
    publish_git1(Ctx, [mktree], In2, T2),
    format_to_atom(In3, '040000 tree ~w\tobservations\n', [T2]),
    publish_git1(Ctx, [mktree], In3, T3),
    format_to_atom(Msg, 'sam-publish ~w seq ~w', [H, Seq]),
    (   publish_opt(Ctx, sign, false) -> Sign = [] ; Sign = ['-S'] ),
    append(PArgs, ['-m', Msg], A1), append(['commit-tree'|Sign], [T3|A1], CArgs),
    publish_git1(Ctx, CArgs, '', Commit),
    json_get(R, generated_at, G), json_get(R, snapshot_sha256, Sha),
    Pending = state(Seq, Commit, G, Sha),
    publish_git1(Ctx, ['update-ref', 'refs/sam/pending', Commit], '', _),   % survives the prune
    publish_write_state(Ctx, 'pending.json', Pending),
    publish_ref(Ctx, Ref),
    publish_push(Ctx, Commit, Ref, Push),
    (   Push == ok -> publish_promote(Ctx, Pending), Result = published(Seq, Commit)
    ;   Push = rejected(M) -> publish_drop_pending(Ctx), Result = rejected(M)    % not taken
    ;   Result = Push                                        % failed(M): outcome unknown
    ).

publish_ref(Ctx, Ref) :- publish_opt(Ctx, label, L), atom_concat('refs/heads/obs/', L, Ref).

publish_write_state(Ctx, Name, state(Seq, Commit, G, Sha)) :-
    publish_path(Ctx, Name, F),
    collector_spool_json(F, json([seq=Seq, commit=Commit, generated_at=G, snapshot_sha256=Sha])).

% the server has the commit: keep only it, record it as the parent of the next one
publish_promote(Ctx, Pushed) :-
    Pushed = state(_, Commit, _, _),
    publish_ref(Ctx, Ref),
    publish_git1(Ctx, ['update-ref', Ref, Commit], '', _),
    publish_path(Ctx, 'repo.git/shallow', Shallow),
    open(Shallow, write, S), write(S, Commit), nl(S), close(S),
    publish_git1(Ctx, ['update-ref', '-d', 'refs/sam/pending'], '', _),
    publish_git1(Ctx, [prune, '--expire=now'], '', _),
    publish_write_state(Ctx, 'state.json', Pushed),
    publish_drop_pending(Ctx).

publish_drop_pending(Ctx) :-
    publish_path(Ctx, 'pending.json', F),
    ( file_exists(F) -> delete_file(F) ; true ),
    publish_git1(Ctx, ['update-ref', '-d', 'refs/sam/pending'], '', _).

% publish_resume(+Ctx, -Outcome): settle the commit of a push with unknown outcome before
% anything new is built. ok: nothing pending, or the server has it now. A retry that fails
% or is refused keeps the record: the server may still be working on the first attempt.
publish_resume(Ctx, Outcome) :-
    publish_path(Ctx, 'pending.json', F),
    (   \+ file_exists(F) -> Outcome = ok
    ;   publish_state(Ctx, State),
        publish_repo(Ctx),
        (   publish_pending(Ctx, F, State, Pending)
        ->  Pending = state(Seq, Commit, _, _),
            publish_ref(Ctx, Ref),
            publish_push(Ctx, Commit, Ref, Push),
            (   Push == ok
            ->  publish_promote(Ctx, Pending), Outcome = ok,
                format(user_error, 'sam-publish: recovered seq ~w, commit ~w~n', [Seq, Commit])
            ;   Outcome = Push
            )
        ;   publish_drop_pending(Ctx), Outcome = ok
        )
    ).

% the record is valid only if it is the successor of state.json and its commit is here
publish_pending(Ctx, File, State, state(Seq, C, G, Sha)) :-
    publish_read_state(File, state(Seq, C, G, Sha)), atom(C),
    publish_env(Ctx, Env),
    publish_git(Ctx, Env, ['cat-file', '-p', C], '', 0, Lines),
    findall(P, ( member(L, Lines), atom_concat('parent ', P, L) ), Parents),
    (   State = state(Seq0, Parent, _, _) -> Seq =:= Seq0 + 1, Parents = [Parent]
    ;   Seq =:= 1, Parents = []
    ).

% the private TMPDIR of git and ssh-keygen (publish_env/2) and of every other program
publish_private(Dir) :-
    (   collector_private_dir(Dir) -> g_assign(collector_tmpdir, Dir)
    ;   format_to_atom(M, '~w cannot be a private temporary directory (not ours, or a link)', [Dir]),
        throw(publish(M))
    ).

% the bare repository, and the CA bundle as the file http.sslCAInfo names
publish_repo(Ctx) :-
    publish_opt(Ctx, state, State), collector_make_dirs(State),     % git init needs the parent
    publish_path(Ctx, tmp, TmpDir), publish_private(TmpDir),
    publish_path(Ctx, 'repo.git', Repo),
    (   file_exists(Repo) -> true
    ;   publish_git1(Ctx, [init, '--bare', '--quiet', '--template='], '', _)
    ),
    publish_path(Ctx, 'ca.pem', Ca), publish_opt(Ctx, ca, Lines),
    atom_concat(Ca, '.tmp', Tmp),
    open(Tmp, write, S), forall(member(X, Lines), ( write(S, X), nl(S) )), close(S),
    rename_file(Tmp, Ca).

% publish_push(+Ctx, +Commit, +Ref, -Outcome): ok, rejected(M) (the server did not take
% it; not a fast-forward: stop, never merge or force) or failed(M) (network, TLS, pin,
% authentication, lost reply: the outcome is unknown)
publish_push(Ctx, Commit, Ref, Outcome) :-
    publish_push_env(Ctx, Env), publish_opt(Ctx, url, U),
    format_to_atom(Spec, '~w:~w', [Commit, Ref]),
    publish_git(Ctx, Env, [push, '--porcelain', U, Spec], '', St, Lines),
    publish_push_outcome(Ref, U, St, Lines, Outcome).

% only [rejected] and [remote rejected] are refusals; [remote failure] is a lost reply
publish_push_outcome(Ref, U, St, Lines, Outcome) :-
    (   St == 0 -> Outcome = ok
    ;   member(L, Lines), atom_concat('!', _, L),
        ( sub_atom(L, _, _, _, '[rejected]') ; sub_atom(L, _, _, _, '[remote rejected]') )
    ->  (   ( sub_atom(L, _, _, _, 'non-fast-forward') ; sub_atom(L, _, _, _, 'fetch first') )
        ->  format_to_atom(M, 'push to ~w rejected, not a fast-forward of the remote branch: stopped (~w)', [Ref, L])
        ;   format_to_atom(M, 'push to ~w rejected: ~w', [Ref, L])
        ),
        Outcome = rejected(M)
    ;   format_to_atom(M, 'push to ~w failed: git status ~w (network, TLS, pin or token)', [U, St]),
        Outcome = failed(M)
    ).

% publish_record(+Ctx, +Observe, +Seq, -Record): the commit record
% (schemas/observation-commit.schema.json)
publish_record(Ctx, R, Seq, json([contract_version='1', host_id=H, seq=Seq, generated_at=G, published_at=Now,
                                  observer=json([name='sam-collect', version=V]), operations=Ops,
                                  snapshot=json([path=Path, sha256=Sha, bytes=B, schema_version=SV]),
                                  complete=C])) :-
    publish_opt(Ctx, host, H), publish_opt(Ctx, label, L),
    json_get(R, generated_at, G), json_get(R, observer_version, V), json_get(R, operations, Ops),
    json_get(R, snapshot_sha256, Sha), json_get(R, snapshot_bytes, B), json_get(R, schema_version, SV),
    json_get(R, complete, C),
    format_to_atom(Path, 'observations/~w/snapshot.json', [L]),
    publish_now(Ctx, Now).

publish_now(Ctx, Now) :-
    (   publish_opt(Ctx, now, Now) -> true
    ;   collector_common(real, date, Now)
    ).

% --- command line --------------------------------------------------------------------------

% publish_cli(+Args, -Code, -Message)
publish_cli(Args, Code, Msg) :-
    catch(publish_cli_(Args, Code, Msg), E, publish_cli_error(E, Code, Msg)).

publish_cli_error(error(collector_fatal(M), _), 2, Msg) :- !, format_to_atom(Msg, 'sam-publish: ~w~n', [M]).
publish_cli_error(publish(M), 2, Msg) :- !, format_to_atom(Msg, 'sam-publish: ~w~n', [M]).
publish_cli_error(E, 2, Msg) :- format_to_atom(Msg, 'sam-publish: internal error: ~w~n', [E]).

publish_cli_(['--version'], 0, Msg) :- !,
    collector_version(V), observer_config_text(C),
    format_to_atom(Msg, 'sam-publish ~w~n~w~n', [V, C]).
publish_cli_(Args, Code, Msg) :-
    (   publish_args(Args, [], Opts),
        forall(member(K, [spool, state, token, key]), memberchk(K=_, Opts))
    ->  true
    ;   throw(publish('usage: sam-publish --spool DIR --state DIR --token FILE --key FILE | --version'))
    ),
    (   observer_configured -> true
    ;   throw(publish('this binary has no observer configuration (build it with make collect OBSERVER_URL=...)'))
    ),
    publish_ctx(Opts, Ctx),
    publish_run(Ctx, Result),
    publish_result(Result, Code, Msg).

publish_args([], O, O).
publish_args([F, V|T], O0, O) :-
    memberchk(F-K, ['--spool'-spool, '--state'-state, '--token'-token, '--key'-key]),
    \+ memberchk(K=_, O0),
    publish_args(T, [K=V|O0], O).

publish_ctx(Opts, Ctx) :-
    observer_get(host_id, H), atom_concat('host:', L, H),
    observer_get(repository_url, U), observer_get(pinned_pubkey, P), observer_get(ca_bundle, Ca),
    memberchk(token=TF, Opts), publish_token(TF, T),
    memberchk(key=K, Opts),
    ( file_exists(K) -> true ; format_to_atom(M, 'no signing key ~w', [K]), throw(publish(M)) ),
    memberchk(state=S, Opts), memberchk(spool=Sp, Opts),
    collector_make_dirs(S),
    atom_concat(S, '/tmp', STmp), publish_private(STmp),       % also for date and uname below
    collector_common(real, platform, Uname),
    ( collector_platform(Uname, Pl) -> true ; throw(publish('unsupported platform')) ),
    Ctx = [host=H, label=L, url=U, pin=P, ca=Ca, token=T, key=K, state=S, spool=Sp, platform=Pl].

% the token file: one line of letters, digits and . _ - (it goes into an HTTP header)
publish_token(File, Token) :-
    (   collector_read_limited(File, codes(Cs)), collector_codes_lines(Cs, [Line|_]),
        collector_trim(Line, Token), atom_length(Token, N), N >= 1, N =< 256,
        atom_codes(Token, TCs), forall(member(C, TCs), observer_name_code(C))
    ->  true
    ;   format_to_atom(M, 'the token file ~w is unreadable or not one token', [File]), throw(publish(M))
    ).

publish_result(published(Seq, C), 0, M) :- format_to_atom(M, 'sam-publish: published seq ~w, commit ~w~n', [Seq, C]).
publish_result(nothing_new, 0, 'sam-publish: nothing new in the spool\n').
publish_result(rejected(R), 1, M) :- format_to_atom(M, 'sam-publish: ~w~n', [R]).
publish_result(failed(R), 1, M) :- format_to_atom(M, 'sam-publish: ~w~n', [R]).

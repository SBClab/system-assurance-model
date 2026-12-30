% Tests of sam-publish (collectors/common/collector_publish.pl) and the spool
% (collector_spool.pl), issue #18. Run from the repository root.
%
% The flow runs real git against a local bare repository standing in for Forgejo: the
% test context adds protocol.file.allow=always to the forced settings (production
% allows https only, publish_git_config/2). Signing needs ssh-keygen; without it the
% signed test is skipped with a message (the CI image has none).

t_pub_dir('build/test-publish').

t_pub_abs(Rel, Abs) :-
    working_directory(C),
    ( sub_atom(C, _, 1, 0, '/') -> C1 = C ; atom_concat(C, '/', C1) ),
    atom_concat(C1, Rel, Abs).

t_pub_platform(P) :- collector_common(real, platform, U), collector_platform(U, P).

t_pub_sh(Fmt, Args) :- format_to_atom(Cmd, Fmt, Args), shell(Cmd, 0).

% a fresh server repository, spool and state
t_pub_setup :-
    t_pub_dir(D),
    t_pub_sh('rm -rf ~w && mkdir -p ~w && git init -q --bare ~w/server.git', [D, D, D]).

% t_pub_spool(+Fixture, +Options): the spool entry of a fixture replay for host:node-01
t_pub_spool(Fixture, Options) :-
    t_pub_dir(D), atom_concat(D, '/spool', Spool),
    atom_concat('tests/fixtures/', Fixture, FD),
    collector_collect([host_id('host:node-01')|Options], fixture(FD), Snap, Errors, Names),
    collector_spool_write(Spool, Snap, Errors, Names).

t_pub_ctx(Extra, Ctx) :-
    t_pub_dir(D), atom_concat(D, '/server.git', S0), t_pub_abs(S0, S), atom_concat('file://', S, Url),
    atom_concat(D, '/state', State), atom_concat(D, '/spool', Spool),
    t_pub_platform(P),
    Base = [host='host:node-01', label='node-01', url=Url,
            pin='sha256//AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
            ca=['-----BEGIN CERTIFICATE-----', 'MIIB', '-----END CERTIFICATE-----'],
            token='tok-SECRET-123', key='/nonexistent/key', state=State, spool=Spool, platform=P],
    append(Extra, Base, Ctx).

% unsigned, for hosts without ssh-keygen; file:// for the local server
t_pub_unsigned(Ctx) :-
    t_pub_ctx([sign=false, extra=['protocol.file.allow=always', 'commit.gpgSign=false']], Ctx).

t_pub_has_git :- t_pub_platform(P), collector_binary_path(P, git, _).

% the output of a git command on the server repository
t_pub_server(Args, Lines) :-
    t_pub_dir(D), atom_concat(D, '/server.git', S), atom_concat('--git-dir=', S, GD),
    t_pub_platform(P), collector_env(Env),
    collector_spawn(P, git, [GD|Args], Env, '', 0, Lines).

t_pub_state(Ctx, State) :- publish_state(Ctx, State).

t_pub_loose(Ctx, N) :-
    publish_path(Ctx, 'repo.git/objects', O),
    format_to_atom(Cmd, 'test $(find ~w -type f | wc -l) -le ~w', [O, N]),
    shell(Cmd, 0).

% --- spool -------------------------------------------------------------------------------

test_pub_spool_entry_is_checked :-
    t_pub_setup, t_pub_spool('linux-minimal', []),
    t_pub_dir(D), atom_concat(D, '/spool', Spool),
    collector_spool_read(Spool, spool(R, _)),
    json_get(R, host_id, 'host:node-01'), json_get(R, generated_at, '2026-11-18T12:00:00Z'),
    json_get(R, complete, true),
    json_get(R, operations, Ops), memberchk(json([operation=get_os_information, status=not_found]), Ops),  % no os-release
    memberchk(json([operation=get_inventory, status=not_found]), Ops),         % no lspci in linux-minimal
    atom_concat(Spool, '/snapshot.json', Snap),
    open(Snap, append, S), write(S, ' '), close(S),                            % changed after the record
    collector_spool_read(Spool, error(M)), sub_atom(M, _, _, _, 'does not match'),
    t_pub_sh('rm -rf ~w/spool', [D]),
    collector_spool_read(Spool, none).

% every command of every allowlist belongs to an operation of the set
test_pub_every_command_has_an_operation :-
    collector_operation_order(Order),
    forall(( t_colp_spec(_, N, _), N \== smart_device ),
           ( collector_operation(N, Op), memberchk(Op, Order) -> true ; format("no operation: ~w~n", [N]), fail )),
    collector_operation(smart_sda, get_smart_health).

% --- git: the forced settings, the token --------------------------------------------------

test_pub_forced_git_settings :-
    t_pub_ctx([], Ctx), publish_git_config(Ctx, S),
    forall(member(X, ['http.sslVerify=true', 'http.pinnedPubkey=sha256//AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
                      'protocol.allow=never', 'protocol.https.allow=always', 'http.followRedirects=false',
                      'http.proxy=', 'credential.helper=', 'core.askPass=', 'core.hooksPath=/dev/null',
                      'core.fsmonitor=false', 'transfer.fsckObjects=true', 'gpg.format=ssh',
                      'user.signingKey=/nonexistent/key', 'commit.gpgSign=true']),
           ( memberchk(X, S) -> true ; format("missing setting ~w~n", [X]), fail )),
    member(CA, S), atom_concat('http.sslCAInfo=', CAF, CA), sub_atom(CAF, _, _, 0, '/state/ca.pem'),
    member(G, S), atom_concat('gpg.ssh.program=/', _, G),
    \+ ( member(X, S), sub_atom(X, _, _, _, 'protocol.file') ),
    publish_env(Ctx, Env),
    forall(member(E, ['HOME=/nonexistent', 'GIT_CONFIG_NOSYSTEM=1', 'GIT_CONFIG_GLOBAL=/dev/null',
                      'GIT_TERMINAL_PROMPT=0', 'LC_ALL=C']), memberchk(E, Env)),
    member(TD, Env), atom_concat('TMPDIR=', TDir, TD), sub_atom(TDir, _, _, 0, '/state/tmp'),
    length(Env, 8).

% the token is in the environment of the push only, never an argument
test_pub_token_never_on_the_command_line :-
    t_pub_ctx([], Ctx),
    publish_git_args(Ctx, [push, '--porcelain', 'https://x/r.git', 'c:refs/heads/obs/node-01'], Argv),
    \+ ( member(A, Argv), sub_atom(A, _, _, _, 'SECRET') ),
    publish_push_env(Ctx, PE), memberchk('GIT_CONFIG_VALUE_0=Authorization: token tok-SECRET-123', PE),
    memberchk('GIT_CONFIG_KEY_0=http.extraHeader', PE),
    publish_env(Ctx, E), \+ ( member(X, E), sub_atom(X, _, _, _, 'SECRET') ).

% --- the whole flow against a local server ---------------------------------------------------

test_pub_flow :-
    (   \+ t_pub_has_git -> format("skip test_pub_flow: no git~n", [])
    ;   t_pub_setup, t_pub_unsigned(Ctx),
        % nothing spooled yet
        publish_run(Ctx, nothing_new),
        % the first commit: exactly the two files of the host, a valid record
        t_pub_spool('linux-minimal', []),
        publish_run(Ctx, published(1, C1)),
        t_pub_server(['ls-tree', '-r', '--name-only', 'obs/node-01'],
                     ['observations/node-01/commit.json', 'observations/node-01/snapshot.json']),
        t_pub_server([show, 'obs/node-01:observations/node-01/commit.json'], RecLines),
        collector_parse_json(RecLines, Rec),
        json_load('schemas/observation-commit.schema.json', Schema), schema_validate(Schema, Rec, []),
        json_get(Rec, seq, 1), json_get(Rec, published_at, _),
        t_pub_dir(D), atom_concat(D, '/spool', Spool), collector_spool_read(Spool, spool(R1, _)),
        json_get(R1, snapshot_sha256, Sha1), json_get(Rec, snapshot, SR), json_get(SR, sha256, Sha1),
        json_get(SR, path, 'observations/node-01/snapshot.json'),
        t_pub_sh('git --git-dir=~w/server.git show obs/node-01:observations/node-01/snapshot.json > ~w/pushed.json',
                 [D, D]),
        atom_concat(D, '/pushed.json', Pushed), collector_sha256_file(Pushed, Sha1, _),
        t_pub_state(Ctx, state(1, C1, '2026-11-18T12:00:00Z', Sha1)),
        % the same spool again: nothing new
        publish_run(Ctx, nothing_new),
        % the next snapshot: seq 2 on the recorded parent, the local repository stays small
        t_pub_spool('linux-telemetry', [telemetry]),
        publish_run(Ctx, published(2, C2)),
        t_pub_server(['rev-list', 'obs/node-01'], [C2, C1]),
        t_pub_server(['log', '-1', '--format=%s', 'obs/node-01'], ['sam-publish host:node-01 seq 2']),
        t_pub_loose(Ctx, 6),
        % an older snapshot is refused
        t_pub_spool('freebsd-amd64-14.3', []),
        publish_run(Ctx, failed(Old)), sub_atom(Old, _, _, _, 'older'),
        % the server branch moved (a rewrite, another writer): stop, never merge or force
        t_pub_sh('cd ~w && t=$(git --git-dir=server.git rev-parse obs/node-01^{tree}) && c=$(git --git-dir=server.git -c user.name=x -c user.email=x@x commit-tree $t -m rogue) && git --git-dir=server.git update-ref refs/heads/obs/node-01 $c',
                 [D]),
        t_pub_spool('linux-arm64-debian13', []),
        publish_run(Ctx, rejected(Rej)), sub_atom(Rej, _, _, _, 'not a fast-forward'),
        t_pub_state(Ctx, state(2, C2, _, _)), t_pub_no_pending,
        % a spool of another host is refused
        t_pub_ctx([sign=false, host='host:other', label=other,
                   extra=['protocol.file.allow=always', 'commit.gpgSign=false']], Other),
        publish_run(Other, failed(Host)), sub_atom(Host, _, _, _, 'host:other'),
        % the private TMPDIR of git: mode 0700
        t_pub_sh('ls -ld ~w/state/tmp | grep -q "^drwx------"', [D]),
        g_assign(collector_tmpdir, 0)                      % the next tests start without one
    ).

% a server that cannot be reached: failed, nothing recorded, the next run tries again
test_pub_unreachable_server :-
    (   \+ t_pub_has_git -> format("skip test_pub_unreachable_server: no git~n", [])
    ;   t_pub_setup, t_pub_spool('linux-minimal', []),
        t_pub_ctx([sign=false, url='file:///nonexistent/server.git',
                   extra=['protocol.file.allow=always', 'commit.gpgSign=false']], Ctx),
        publish_run(Ctx, failed(M)), sub_atom(M, _, _, _, 'push to file:///nonexistent'),
        t_pub_state(Ctx, none),
        % production settings refuse anything but https
        t_pub_ctx([sign=false, extra=['commit.gpgSign=false']], NoFile),
        publish_run(NoFile, failed(_)),
        t_pub_server(['for-each-ref'], [])
    ).

% --- a push whose outcome is unknown -----------------------------------------------------------

% publish against a server that cannot be reached: the commit stays pending
t_pub_lost(Fixture, Options, Commit) :-
    t_pub_spool(Fixture, Options),
    t_pub_ctx([sign=false, url='file:///nonexistent/server.git',
               extra=['protocol.file.allow=always', 'commit.gpgSign=false']], Down),
    publish_run(Down, failed(_)),
    t_pub_dir(D), atom_concat(D, '/state/pending.json', F),
    publish_read_state(F, state(_, Commit, _, _)).

% the server took the commit, the publisher did not hear of it
t_pub_deliver(Commit) :-
    t_pub_dir(D),
    t_pub_sh('git --git-dir=~w/state/repo.git push -q ~w/server.git ~w:refs/heads/obs/node-01', [D, D, Commit]).

t_pub_no_pending :-
    t_pub_dir(D), atom_concat(D, '/state/pending.json', F), \+ file_exists(F).

test_pub_lost_reply :-
    (   \+ t_pub_has_git -> format("skip test_pub_lost_reply: no git~n", [])
    ;   t_pub_setup, t_pub_unsigned(Ctx),
        % the very first push
        t_pub_lost('linux-minimal', [], C1), t_pub_deliver(C1),
        publish_run(Ctx, nothing_new),
        t_pub_state(Ctx, state(1, C1, _, _)), t_pub_no_pending,
        % a later one, and a newer snapshot goes on top of it
        t_pub_lost('linux-telemetry', [telemetry], C2), t_pub_deliver(C2),
        t_pub_spool('linux-arm64-debian13', []),
        publish_run(Ctx, published(3, C3)),
        t_pub_server(['rev-list', 'obs/node-01'], [C3, C2, C1]),
        t_pub_no_pending, t_pub_loose(Ctx, 6),
        g_assign(collector_tmpdir, 0)
    ).

% the push never arrived: the same commit is sent again, no sequence number is lost
test_pub_push_never_arrived :-
    (   \+ t_pub_has_git -> format("skip test_pub_push_never_arrived: no git~n", [])
    ;   t_pub_setup, t_pub_unsigned(Ctx),
        t_pub_spool('linux-minimal', []), publish_run(Ctx, published(1, C1)),
        t_pub_lost('linux-telemetry', [telemetry], C2),
        % still unreachable: the pending commit stays, nothing new is built
        t_pub_lost('linux-arm64-debian13', [], C2),
        publish_run(Ctx, published(3, C3)),
        t_pub_server(['rev-list', 'obs/node-01'], [C3, C2, C1]),
        t_pub_no_pending, t_pub_loose(Ctx, 6),
        g_assign(collector_tmpdir, 0)
    ).

% a record that does not follow state.json (a manual repair, damage) is dropped
test_pub_stale_pending_is_dropped :-
    (   \+ t_pub_has_git -> format("skip test_pub_stale_pending_is_dropped: no git~n", [])
    ;   t_pub_setup, t_pub_unsigned(Ctx), t_pub_dir(D),
        t_pub_spool('linux-minimal', []), publish_run(Ctx, published(1, C1)),
        t_pub_sh('echo "{\\"seq\\":7,\\"commit\\":\\"~w\\",\\"generated_at\\":\\"x\\",\\"snapshot_sha256\\":\\"x\\"}" > ~w/state/pending.json', [C1, D]),
        publish_run(Ctx, nothing_new), t_pub_no_pending,
        t_pub_sh('echo garbage > ~w/state/pending.json', [D]),
        publish_run(Ctx, nothing_new), t_pub_no_pending,
        g_assign(collector_tmpdir, 0)
    ).

test_pub_push_outcome :-
    publish_push_outcome(r, u, 1, ['!\tc:r\t[remote failure] (remote failed to report status)'], failed(_)),
    publish_push_outcome(r, u, 128, [], failed(_)),
    publish_push_outcome(r, u, 1, ['!\tc:r\t[rejected] (fetch first)'], rejected(F)),
    sub_atom(F, _, _, _, 'not a fast-forward'),
    publish_push_outcome(r, u, 1, ['!\tc:r\t[remote rejected] (pre-receive hook declined)'], rejected(_)).

% signed with the host key, verified against allowed_signers as the engine will
test_pub_signed_commit_verifies :-
    t_pub_platform(P),
    (   \+ ( t_pub_has_git, collector_binary_path(P, 'ssh-keygen', _) )
    ->  format("skip test_pub_signed_commit_verifies: no ssh-keygen~n", [])
    ;   t_pub_setup, t_pub_dir(D), t_pub_spool('linux-minimal', []),
        format_to_atom(KG, 'ssh-keygen -q -t ed25519 -N "" -C host:node-01 -f ~w/key < /dev/null > /dev/null 2>&1 && chmod 400 ~w/key', [D, D]),
        \+ shell(KG, 0)
    ->  % Ubuntu-like systems confine ssh-keygen (AppArmor: writes only under ~/.ssh, /etc/ssh),
        % see docs/security/remote-observer.md#debian-and-nixos-systemd
        format("skip test_pub_signed_commit_verifies: ssh-keygen cannot write a key here (AppArmor profile?)~n", [])
    ;   t_pub_dir(D),
        atom_concat(D, '/key', K0), t_pub_abs(K0, Key),
        t_pub_ctx([key=Key, extra=['protocol.file.allow=always']], Ctx),
        publish_run(Ctx, published(1, _)),
        t_pub_sh('cd ~w && echo "host:node-01 $(cut -d\" \" -f1,2 key.pub)" > allowed_signers && git --git-dir=server.git -c gpg.ssh.allowedSignersFile=allowed_signers verify-commit obs/node-01 2>/dev/null',
                 [D]),
        t_pub_server(['cat-file', '-p', 'obs/node-01'], Lines),
        memberchk('gpgsig -----BEGIN SSH SIGNATURE-----', Lines)
    ).

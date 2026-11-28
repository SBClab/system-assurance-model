% alert_run.pl: sam-alert, alerting on the accepted observations (issue #33, docs/alerting.md).
%
%   sam-alert SYSTEM_DIR --repo GITDIR --verify-state FILE --alert-state FILE
%             [--now TIMESTAMP] [--dry-run] [--fetch-failed] [--format text|json] [--curl PATH]
%
% One run: validate the system (and with it the monitor file), verify the heads of the host
% branches as sam-verify does (collectors/common/verify_observations.pl, its own state file),
% load the declared model and the accepted snapshots into the knowledge base, evaluate the
% monitors (src/alert_rules.pl), decide the notifications against the alert state, send one
% message per channel (src/alert_message.pl) with curl, write the alert state. An alert is
% raised only on data the engine accepted.
%
% Like sam-verify this program never fetches: the observations are a local bare repository
% kept by `git fetch` (deploy/kubernetes/sam-alert/sam-alert-run.sh, which passes
% --fetch-failed when the fetch failed). git, ssh-keygen and curl run through the runner of
% the collectors: absolute paths, a fixed environment, a private TMPDIR, timeouts. The
% secrets (SMTP login, webhook URL) come from the environment named in the monitor file and
% reach curl on standard input, never in an argument.
%
% --dry-run sends nothing and writes nothing (not the alert state, not the verify state) and
% prints what it would send. --curl PATH names another sender (tests).
%
% Exit codes: 0 the run was made (also with alerts firing: alerts are output, and a failed
% send is a finding, which the next run makes again), 1 an invalid system or monitor file,
% 2 usage or an error that stops the run (repository, state files, clock).

% --- command line ------------------------------------------------------------------------------

alert_usage('usage: sam-alert SYSTEM_DIR --repo GITDIR --verify-state FILE --alert-state FILE [--now TIMESTAMP] [--dry-run] [--fetch-failed] [--format text|json]\n').

% alert_cli(+Args, -Code, -Out, -Err)
alert_cli(Args, Code, Out, Err) :-
    catch(alert_cli_(Args, Code, Out, Err), E, alert_cli_error(E, Code, Out, Err)).

alert_cli_error(vobs(M), 2, '', Err) :- !, format_to_atom(Err, 'sam-alert: ~w~n', [M]).
alert_cli_error(alert(M), 2, '', Err) :- !, format_to_atom(Err, 'sam-alert: ~w~n', [M]).
alert_cli_error(error(collector_fatal(M), _), 2, '', Err) :- !, format_to_atom(Err, 'sam-alert: ~w~n', [M]).
alert_cli_error(E, 2, '', Err) :- format_to_atom(Err, 'sam-alert: internal error: ~w~n', [E]).

alert_cli_(['--version'], 0, Out, '') :- !,
    collector_version(V), format_to_atom(Out, 'sam-alert ~w~n', [V]).
alert_cli_(Args, Code, Out, Err) :-
    (   alert_args(Args, [], Opts)
    ->  alert_run(Opts, Code, Out, Err)
    ;   Code = 2, Out = '', alert_usage(Err)
    ).

% options as Key=Value; the system directory is the one positional argument. The state of
% the verification is Key state, so that sam-verify's code reads it from the same options.
alert_args([], O, O) :-
    memberchk(dir=_, O), memberchk(repo=_, O), memberchk(state=_, O), memberchk(alert_state=_, O).
alert_args(['--dry-run'|T], O0, O) :- !, \+ memberchk(dry=_, O0), alert_args(T, [dry=true|O0], O).
alert_args(['--fetch-failed'|T], O0, O) :- !, \+ memberchk(fetch_failed=_, O0), alert_args(T, [fetch_failed=true|O0], O).
alert_args([F, V|T], O0, O) :-
    memberchk(F-K, ['--repo'-repo, '--verify-state'-state, '--alert-state'-alert_state, '--now'-now,
                    '--format'-format, '--curl'-curl]), !,
    \+ memberchk(K=_, O0),
    (   K == format -> memberchk(V, [text, json])
    ;   K == now -> obsv_timestamp(V)
    ;   K == curl -> sub_atom(V, 0, 1, _, '/')
    ;   true
    ),
    alert_args(T, [K=V|O0], O).
alert_args([A|T], O0, O) :-
    \+ sub_atom(A, 0, 1, _, '-'), \+ memberchk(dir=_, O0),
    alert_args(T, [dir=A|O0], O).

alert_cli_opt(Opts, K, Default, V) :- ( memberchk(K=V0, Opts) -> V = V0 ; V = Default ).

% --- one run --------------------------------------------------------------------------------------

alert_run(Opts, Code, Out, Err) :-
    memberchk(dir=Dir, Opts), alert_cli_opt(Opts, format, text, Format),
    sam_build(C, D),
    system_validate(Dir, build(C, D), opts(none, none, none), Result),
    (   Result = result([], _)
    ->  alert_run_system(Opts, Dir, Format, Code, Out, Err)
    ;   sam_system_result(Result, Dir, Format, Code, Out, Err)
    ).

alert_run_system(Opts, Dir, Format, Code, Out, Err) :-
    sam_manifest(Dir, Manifest),
    (   json_get(Manifest, alerting, A), json_get(A, monitors, Rel)
    ->  system_join(Dir, Rel, MonFile), json_load(MonFile, Config)
    ;   throw(alert('the manifest has no alerting.monitors: nothing to watch'))
    ),
    json_get(Manifest, system_id, SystemId),
    alert_monitors(Config, Monitors),
    alert_builtin_notify(Config, BNotify),
    ( json_get(Config, defaults, Def), json_get(Def, renotify_s, RN) -> true ; alert_default(renotify_s, RN) ),
    ( json_get(Config, ui_base_url, Ui) -> true ; Ui = none ),
    % verification, as sam-verify
    vobs_verify_system(Opts, Dir, Cfg, Results, State, NewState),
    Cfg = cfg(Platform, _, _, _, _, Now, _),
    kb_epoch(Now, NowE),
    memberchk(state=VerifyFile, Opts), memberchk(alert_state=AlertFile0, Opts),
    vobs_absolute(AlertFile0, AlertFile),
    alert_read_state(AlertFile, st(Prev, Samples0)),
    alert_cli_opt(Opts, dry, false, Dry),
    (   Dry == false, NewState \== State -> vobs_write_state(VerifyFile, NewState) ; true ),
    % the knowledge base: the declared model and what the accepted snapshots say
    findall(H-Cm, ( member(r(H, _, _, _, _, _), Results), memberchk(H-s(Cm, _, _, _), NewState) ), Held),
    alert_snapshots(Cfg, Held, Snaps, Unreadable),
    alert_load_system_kb(Manifest, Dir, Snaps, Now),
    % what this run saw
    alert_cli_opt(Opts, fetch_failed, false, FetchFailed),
    alert_all_items(Monitors, Results, BNotify, RN, FetchFailed, Prev, Samples0, Items, Samples),
    alert_entries(Items, Prev, NowE, Entries0),
    alert_notices(Entries0, NowE, Notices),
    findall(K-I, member(item(K, _, _, I), Items), Infos),
    findall(H-Cm, member(H-Cm, Held), Commits),
    Ctx = ctx(SystemId, Ui, NowE, Commits),
    % tell
    alert_channels(Config, Notices, ByChannel),
    alert_send_all(ByChannel, Dry, Opts, Platform, Ctx, Infos, Sends),
    findall(K, ( member(send(Ch, failed(_), _), Sends), member(n(_, e(K, cfg(_, Nf, _, _), _, _, _, _, _)), Notices),
                 memberchk(Ch, Nf) ), Failed),
    (   Dry == false
    ->  alert_settle(Entries0, Notices, Failed, NowE, Entries),
        alert_write_state(AlertFile, Entries, Samples)
    ;   Entries = Entries0
    ),
    kb_set_thresholds([]),
    alert_output(Format, Dir, Now, Dry, Results, Entries, Notices, Sends, Unreadable, Out),
    Code = 0, Err = ''.

% --- the knowledge base ---------------------------------------------------------------------------

% alert_snapshots(+Cfg, +Held, -Snapshots, -Unreadable): the accepted snapshot of each host
alert_snapshots(_, [], [], []).
alert_snapshots(Cfg, [H-Cm|T], Snaps, Unreadable) :-
    (   catch(vobs_accepted_snapshot(Cfg, H, Cm, S), _, fail)
    ->  Snaps = [S|Snaps1], Unreadable = U1
    ;   Snaps = Snaps1, Unreadable = [H|U1]
    ),
    alert_snapshots(Cfg, T, Snaps1, U1).

alert_load_system_kb(Manifest, Dir, Snaps, Now) :-
    json_get(Manifest, model, M), json_get(M, infrastructure, Rel),
    system_join(Dir, Rel, Path), json_load(Path, Declared),
    system_thresholds(Manifest, Dir, Ts), kb_set_thresholds(Ts),
    alert_load_kb(Declared, Snaps, Now).

% alert_all_items(+Monitors, +Results, +BuiltinNotify, +Renotify, +FetchFailed, +Prev, +Samples0, -Items, -Samples)
alert_all_items(Monitors, Results, BNotify, RN, FetchFailed, Prev, Samples0, Items, Samples) :-
    findall(Is-Ss, ( member(Mon, Monitors), alert_evaluate(Mon, BNotify, Prev, Samples0, Is, Ss) ), Parts),
    findall(I, ( member(Is-_, Parts), member(I, Is) ), MonItems),
    findall(S, ( member(_-Ss, Parts), member(S, Ss) ), Samples),
    alert_host_items(Results, BNotify, RN, HostItems),
    alert_fetch_item(FetchFailed, BNotify, RN, FetchItem),
    alert_append([MonItems, HostItems, [FetchItem]], Items).

% --- the alert state ---------------------------------------------------------------------------

alert_read_state(File, State) :-
    (   \+ file_exists(File) -> State = st([], [])
    ;   sam_load(File, Loaded),
        (   Loaded = ok(J), alert_state_parse(J, S), S = st(_, _) -> State = S
        ;   format_to_atom(M, 'the alert state ~w is not readable or not valid: stop (what was told is never guessed)', [File]),
            throw(alert(M))
        )
    ).

% written through a rename
alert_write_state(File, Entries, Samples) :-
    alert_state_json(Entries, Samples, Json),
    atom_concat(File, '.new', Tmp),
    (   catch(( open(Tmp, write, S), collector_write_json(S, Json), nl(S), close(S), rename_file(Tmp, File) ), _, fail)
    ->  true
    ;   format_to_atom(M, 'cannot write the alert state ~w: what was sent is not recorded', [File]),
        throw(alert(M))
    ).

% --- sending -----------------------------------------------------------------------------------------

% alert_channels(+Config, +Notices, -ByChannel): Name-Channel-Notices of every channel with news
alert_channels(Config, Notices, ByChannel) :-
    json_get(Config, channels, json(Cs)),
    findall(Name-Chan-Ns, ( member(Name=Chan, Cs),
                            findall(N, ( member(N, Notices), N = n(_, e(_, cfg(_, Nf, _, _), _, _, _, _, _)),
                                         memberchk(Name, Nf) ), Ns),
                            Ns \== [] ), ByChannel).

% alert_send_all(+ByChannel, +Dry, +Opts, +Platform, +Ctx, +Infos, -Sends): send(Channel, Status, Text)
% Status sent | failed(Reason) | dry
alert_send_all([], _, _, _, _, _, []).
alert_send_all([Name-Chan-Ns|T], Dry, Opts, Platform, Ctx, Infos, [send(Name, Status, Text)|Sends]) :-
    alert_render(Chan, Ctx, Ns, Infos, Text, Payload),
    (   Dry == true -> Status = dry
    ;   catch(alert_deliver(Chan, Name, Payload, Opts, Platform, Status), _, Status = failed('internal error')) ),
    alert_send_all(T, Dry, Opts, Platform, Ctx, Infos, Sends).

% alert_render(+Channel, +Ctx, +Notices, +Infos, -Text, -Payload): Text for the output,
% Payload what is put in the file for curl (the whole mail, the JSON body)
alert_render(Chan, Ctx, Ns, Infos, Text, Payload) :-
    json_get(Chan, type, Type),
    (   Type == email
    ->  alert_message(text, Ctx, Ns, Infos, Text),
        alert_email(Chan, Ctx, Ns, Text, Payload)
    ;   alert_message(markdown, Ctx, Ns, Infos, Text),
        alert_webhook_body(Text, Payload)
    ).

alert_deliver(Chan, Name, Payload, Opts, Platform, Status) :-
    json_get(Chan, type, Type),
    collector_tmpdir(Tmp), atom_concat(Tmp, '/alert-message', F0), atom_concat(F0, '.txt', File),
    (   catch(( open(File, write, S), write(S, Payload), close(S) ), _, fail)
    ->  alert_deliver_(Type, Chan, Name, File, Opts, Platform, Status),
        catch(delete_file(File), _, true)
    ;   Status = failed('cannot write the message into the private temporary directory')
    ).

alert_deliver_(email, Chan, _, File, Opts, Platform, Status) :-
    json_get(Chan, smtp, Smtp),
    (   alert_env_of(Smtp, user_env, User), alert_env_of(Smtp, password_env, Pass)
    ->  Cred = ok(User, Pass)
    ;   ( json_get(Smtp, user_env, _) ; json_get(Smtp, password_env, _) )
    ->  Cred = missing
    ;   Cred = ok(none, none)
    ),
    (   Cred == missing -> Status = failed('the SMTP user or password variable is not set')
    ;   Cred = ok(U, P),
        (   alert_curl_email(Chan, File, U, P, Args, Config)
        ->  alert_curl(Platform, Opts, Args, Config, Status)
        ;   Status = failed('the SMTP login cannot be given to curl')
        )
    ).
alert_deliver_(keybase_webhook, Chan, _, File, Opts, Platform, Status) :-
    json_get(Chan, url_env, Var),
    (   alert_env(Var, Url), sub_atom(Url, 0, _, _, 'https://')
    ->  (   alert_curl_webhook(File, Url, Args, Config)
        ->  alert_curl(Platform, Opts, Args, Config, Status)
        ;   Status = failed('the webhook URL cannot be given to curl')
        )
    ;   format_to_atom(M, '~w is not set to an https URL', [Var]), Status = failed(M)
    ).

alert_env_of(Obj, Key, Value) :- json_get(Obj, Key, Var), alert_env(Var, Value).

alert_env(Name, Value) :- environ(Name, Value), Value \== ''.

% alert_curl(+Platform, +Opts, +Args, +ConfigText, -Status): sent | failed(Reason)
alert_curl(Platform, Opts, Args, Config, Status) :-
    (   memberchk(curl=Path, Opts), file_exists(Path) -> true
    ;   \+ memberchk(curl=_, Opts), collector_binary_path(Platform, curl, Path) -> true
    ;   Path = none
    ),
    (   Path == none
    ->  Status = failed('curl is not available')
    ;   collector_env(E0), append(E0, ['HOME=/nonexistent', 'CURL_HOME=/nonexistent'], Env),
        collector_fields([Path|Args], A), collector_fields(Env, E),
        collector_limit(curl_timeout_s, T), collector_limit(grace_s, G),
        (   collector_spawn_c(A, E, Config, 4096, T, G, St, _)
        ->  (   St == 0 -> Status = sent
            ;   format_to_atom(M, 'curl ended with ~w', [St]), Status = failed(M)
            )
        ;   Status = failed('curl could not be started')
        )
    ).

% --- output -----------------------------------------------------------------------------------------------

alert_firing(Entries, Firing) :-
    findall(e(K, Cfg, firing, Si, C, NS, NA), member(e(K, Cfg, firing, Si, C, NS, NA), Entries), Firing).

alert_output(text, Dir, Now, Dry, Results, Entries, Notices, Sends, Unreadable, Out) :-
    length(Results, NH), alert_firing(Entries, Firing), length(Firing, NF), length(Notices, NN),
    ( Dry == true -> DT = ', dry run: nothing sent, nothing written' ; DT = '' ),
    format_to_atom(Head, '~w: ~w host(s), ~w alert(s) firing, ~w notice(s) (now ~w~w)~n', [Dir, NH, NF, NN, Now, DT]),
    findall(L, ( member(e(k(Id, Sub, En), cfg(Sev, _, _, _), _, Si, _, _, _), Firing),
                 alert_iso(Si, SI), format_to_atom(L, '  firing  ~w  ~w ~w ~w  since ~w~n', [Sev, Id, Sub, En, SI]) ), FLs),
    findall(L, ( member(n(Kind, e(k(Id, Sub, En), _, _, _, _, _, _)), Notices),
                 format_to_atom(L, '  notice  ~w  ~w ~w ~w~n', [Kind, Id, Sub, En]) ), NLs),
    findall(L, ( member(send(Ch, St, Text), Sends), alert_send_lines(Ch, St, Text, Ls), member(L, Ls) ), SLs),
    findall(L, ( member(H, Unreadable), format_to_atom(L, '  finding  the accepted snapshot of ~w cannot be read~n', [H]) ), ULs),
    sam_concat_all([Head|FLs], O1), sam_concat_all(NLs, O2), sam_concat_all(SLs, O3), sam_concat_all(ULs, O4),
    sam_concat_all([O1, O2, O3, O4], Out).
alert_output(json, Dir, Now, Dry, Results, Entries, Notices, Sends, Unreadable, Out) :-
    alert_firing(Entries, Firing),
    findall(json([host_id=H, status=St]), member(r(H, St, _, _, _, _), Results), Hosts),
    findall(json([alert=Id, sub=Sub, entity=En, severity=Sev, since=SI]),
            ( member(e(k(Id, Sub, En), cfg(Sev, _, _, _), _, Si, _, _, _), Firing), alert_iso(Si, SI) ), Fj),
    findall(json([kind=Kind, alert=Id, sub=Sub, entity=En, severity=Sev, channels=Nf]),
            member(n(Kind, e(k(Id, Sub, En), cfg(Sev, Nf, _, _), _, _, _, _, _)), Notices), Nj),
    findall(json([channel=Ch, status=S, message=M]),
            ( member(send(Ch, St, _), Sends), alert_send_json(St, S, M) ), Sj),
    findall(json([check=send, message=M]), ( member(send(Ch, failed(R), _), Sends),
                                             format_to_atom(M, 'channel ~w: ~w', [Ch, R]) ), F1),
    findall(json([check=snapshot, message=M]), ( member(H, Unreadable),
                                                 format_to_atom(M, 'the accepted snapshot of ~w cannot be read', [H]) ), F2),
    append(F1, F2, Findings),
    ( Dry == true -> DryJ = true ; DryJ = false ),
    to_json(json([command=alert, dir=Dir, now=Now, dry_run=DryJ, hosts=Hosts, firing=Fj, notices=Nj,
                  sends=Sj, findings=Findings]), J),
    format_to_atom(Out, '~w~n', [J]).

alert_send_lines(Ch, sent, _, [L]) :- format_to_atom(L, '  sent  ~w~n', [Ch]).
alert_send_lines(Ch, failed(R), _, [L]) :- format_to_atom(L, '  finding  sending to ~w failed: ~w (made again by the next run)~n', [Ch, R]).
alert_send_lines(Ch, dry, Text, [L1, L2]) :-
    format_to_atom(L1, '  would send to ~w:~n', [Ch]),
    alert_indent(Text, L2).

alert_indent(Text, Out) :-
    atom_codes(Text, Cs), alert_indent_codes(Cs, Ds0), append([32, 32, 32, 32], Ds0, Ds), atom_codes(Out, Ds).

alert_indent_codes([], []).
alert_indent_codes([10], [10]) :- !.
alert_indent_codes([10|T], [10, 32, 32, 32, 32|R]) :- !, alert_indent_codes(T, R).
alert_indent_codes([C|T], [C|R]) :- alert_indent_codes(T, R).

alert_send_json(sent, sent, '').
alert_send_json(dry, dry, '').
alert_send_json(failed(R), failed, R).

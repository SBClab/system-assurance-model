% alert_rules.pl: the rules of sam-alert (issue #33, docs/alerting.md): what a monitor
% says about the accepted observations, and when a notification goes out. No I/O: the
% rules take the knowledge base and the state and give items, entries and notices, so
% each rule is tested on crafted facts (tests/test_alert_rules.pl), like
% src/observation_rules.pl.
%
% One run:   items := what this run saw, one per (alert, entity)
%            entries := the state after this run, from the items and the entries before
%            notices := what to tell, from the entries
% A notice is settled (alert_settle/5) only for the keys the senders delivered: the state
% records a notification as done after it succeeded, so a failed send is made again.
%
%   Key     k(Id, Sub, Entity)   Id: the monitor or a built-in alert (host-verification,
%                                value-unknown, value-stale, monitor-error, fetch); Sub: the
%                                monitor id of a value-* alert, rejected|silent|stale of
%                                host-verification, else ''; Entity: an id or '-'
%   Cfg     cfg(Severity, Notify, ForRuns, Renotify)
%   Item    item(Key, Cfg, Verdict, Info)   Verdict breach | clear | band | none
%                                (band: between threshold and clear: the state holds;
%                                none: nothing to judge, e.g. the first sample of a rate)
%   Entry   e(Key, Cfg, Status, Since, Count, Notified, NotifiedAt)
%                                Status ok | firing; Count: consecutive breaching runs while
%                                still ok (for_runs); Notified none | firing | resolved
%   Notice  n(Kind, Entry)       Kind fire | renotify | resolve
%   Sample  s(MonitorId, Entity, T, V, Rate)  last counter value of a rate monitor

:- dynamic(alert_entity_name/2).

% --- the knowledge base -----------------------------------------------------------------

% alert_load_kb(+Declared, +HostSnapshots, +Now): the declared model, then what the hosts
% observed: their entities that the model lacks and every observation. Staleness is judged
% at Now, the time of the run, not at the time of a snapshot.
alert_load_kb(Declared, HostSnapshots, Now) :-
    kb_load_snapshot(Declared),
    kb_epoch(Now, Epoch),
    retractall(kb_snapshot_time(_)), assertz(kb_snapshot_time(Epoch)),
    retractall(alert_entity_name(_, _)),
    alert_names(Declared),
    forall(member(S, HostSnapshots), alert_load_observed(S)).

alert_load_observed(Snap) :-
    json_get(Snap, entities, Es),
    forall(member(E, Es),
           (   json_get(E, id, Id),
               ( kb_entity(Id, _) -> true ; kb_load_entity(E) ),
               alert_name(E) )),
    (   json_get(Snap, observations, Obs)
    ->  forall(member(O, Obs), kb_load_observation(O))
    ;   true
    ).

alert_names(Snap) :- json_get(Snap, entities, Es), forall(member(E, Es), alert_name(E)).

alert_name(E) :-
    json_get(E, id, Id),
    (   alert_entity_name(Id, _) -> true
    ;   json_get(E, name, N) -> assertz(alert_entity_name(Id, N))
    ;   assertz(alert_entity_name(Id, Id))
    ).

% --- time -------------------------------------------------------------------------------

% alert_iso(+Epoch, -Timestamp): "2026-11-28T12:00:00Z"
alert_iso(Epoch, Iso) :-
    alert_civil(Epoch, Y, M, D, H, Mi, S, _),
    alert_pad(M, M2), alert_pad(D, D2), alert_pad(H, H2), alert_pad(Mi, Mi2), alert_pad(S, S2),
    format_to_atom(Iso, '~w-~w-~wT~w:~w:~wZ', [Y, M2, D2, H2, Mi2, S2]).

alert_pad(N, P) :- ( N < 10 -> format_to_atom(P, '0~w', [N]) ; P = N ).

% alert_civil(+Epoch, -Y, -M, -D, -H, -Mi, -S, -Weekday): proleptic Gregorian, the inverse
% of kb_epoch/2 (Weekday 0 is Sunday)
alert_civil(Epoch, Y, M, D, H, Mi, S, Wd) :-
    Days is Epoch // 86400, Rem is Epoch - Days * 86400,
    H is Rem // 3600, Mi is (Rem mod 3600) // 60, S is Rem mod 60,
    Wd is (Days + 4) mod 7,
    Z is Days + 719468, Era is Z // 146097, Doe is Z - Era * 146097,
    Yoe is (Doe - Doe // 1460 + Doe // 36524 - Doe // 146096) // 365,
    Y0 is Yoe + Era * 400,
    Doy is Doe - (365 * Yoe + Yoe // 4 - Yoe // 100),
    Mp is (5 * Doy + 2) // 153,
    D is Doy - (153 * Mp + 2) // 5 + 1,
    (   Mp < 10 -> M is Mp + 3 ; M is Mp - 9 ),
    (   M =< 2 -> Y is Y0 + 1 ; Y = Y0 ).

% --- selecting what a monitor watches ---------------------------------------------------

% the host of a component: host:<label> of <type>:<label>.<name>, a host is its own
alert_entity_host(Id, Host) :-
    sub_atom(Id, B, 1, _, ':'), !,
    sub_atom(Id, 0, B, _, Type), B1 is B + 1,
    (   Type == host -> Host = Id
    ;   alert_label_end(Id, B1, Label), atom_concat('host:', Label, Host)
    ).

alert_label_end(Id, From, Label) :-
    atom_length(Id, N),
    (   once(( sub_atom(Id, B, 1, _, '.'), B >= From )) -> Len is B - From ; Len is N - From ),
    sub_atom(Id, From, Len, _, Label).

% alert_selected(+Sel, +Comp, +Host): the component passes select (all given keys hold)
alert_selected(sel(E, H, T, N), Comp, Host) :-
    ( E == any -> true ; E == Comp ),
    ( H == any -> true ; H == Host ),
    ( T == any -> true ; kb_entity(Comp, T) ),
    (   N == any -> true
    ;   alert_entity_name(Comp, Name), pl_regexp(Name, N, _)
    ).

% alert_targets(+Mon, -Targets): Comp-Host pairs, sorted
alert_targets(mon(_, metric(Metric), _, _, _, _, _, _, _, _, Sel), Targets) :-
    findall(C-H, ( ( kb_obs(H, C, Metric, _, _, _, _) ; kb_obs_unknown(H, C, Metric, _) ),
                   alert_selected(Sel, C, H) ), T0),
    sort(T0, Targets).
alert_targets(mon(_, health(_), _, _, _, _, _, _, _, _, Sel), Targets) :-
    findall(C-H, ( kb_entity(C, Type), kb_key_metric(Type, _), alert_entity_host(C, H),
                   alert_selected(Sel, C, H) ), T0),
    sort(T0, Targets).

% --- comparing --------------------------------------------------------------------------

alert_cond('>', V, T) :- number(V), V > T.
alert_cond('>=', V, T) :- number(V), V >= T.
alert_cond('<', V, T) :- number(V), V < T.
alert_cond('<=', V, T) :- number(V), V =< T.
alert_cond('==', V, T) :- ( number(V), number(T) -> V =:= T ; V == T ).
alert_cond('!=', V, T) :- \+ alert_cond('==', V, T).

% alert_judge(+Op, +Threshold, +Clear, +Value, +WasFiring, -Verdict): a firing alert with a
% clear level stays firing (band) until the value is beyond it
alert_judge(Op, Th, Clear, V, WasFiring, Verdict) :-
    (   \+ number(V), Op \== ('=='), Op \== ('!=') -> Verdict = none
    ;   alert_cond(Op, V, Th) -> Verdict = breach
    ;   WasFiring == true, Clear \== none, \+ alert_beyond(Op, V, Clear) -> Verdict = band
    ;   Verdict = clear
    ).

alert_beyond(Op, V, Clear) :- memberchk(Op, ['>', '>=']), V =< Clear.
alert_beyond(Op, V, Clear) :- memberchk(Op, ['<', '<=']), V >= Clear.

% --- evaluating one monitor ---------------------------------------------------------------

% alert_evaluate(+Mon, +BuiltinNotify, +PrevEntries, +Samples0, -Items, -Samples): the items of
% every selected component; Samples the rate samples of this monitor after the run. The
% built-in alerts about the monitor (unknown or stale values, an error) go to BuiltinNotify.
% A monitor that cannot be evaluated gives a monitor-error item instead.
alert_evaluate(Mon, BNotify, Prev, Samples0, Items, Samples) :-
    Mon = mon(Id, _, _, _, _, _, _, Renotify, _, _, _),
    Key = k('monitor-error', '', Id),
    (   catch(alert_evaluate_(Mon, BNotify, Prev, Samples0, Is, Ss), _, fail)
    ->  Items = [item(Key, cfg(critical, BNotify, 1, Renotify), clear, [])|Is], Samples = Ss
    ;   Items = [item(Key, cfg(critical, BNotify, 1, Renotify), breach, [detail='the monitor could not be evaluated'])],
        findall(S, ( member(S, Samples0), S = s(Id, _, _, _, _) ), Samples)
    ).

alert_evaluate_(Mon, BNotify, Prev, Samples0, Items, Samples) :-
    alert_targets(Mon, Targets),
    alert_eval_targets(Targets, Mon, BNotify, Prev, Samples0, Items, Samples).

alert_eval_targets([], _, _, _, _, [], []).
alert_eval_targets([C-H|T], Mon, BNotify, Prev, Samples0, Items, Samples) :-
    alert_eval_target(Mon, BNotify, C, H, Prev, Samples0, Is, S1),
    alert_eval_targets(T, Mon, BNotify, Prev, Samples0, Rest, S2),
    append(Is, Rest, Items), append(S1, S2, Samples).

% the three kinds of item of one component: the monitor's own, and the two built-in
% alerts about the value (unknown, stale) that are never off
alert_eval_target(Mon, BNotify, C, H, Prev, Samples0, Items, Samples) :-
    Mon = mon(Id, Target, Op, Th, Clear, Mode, ForRuns, Renotify, Sev, Notify, _),
    alert_state_of(Target, C, State),
    alert_builtin_cfg(BNotify, Renotify, BCfg),
    Own = k(Id, '', C),
    UKey = k('value-unknown', Id, C), SKey = k('value-stale', Id, C),
    (   State == absent -> Items = [], Samples = []
    ;   State == unknown
    ->  Items = [item(Own, cfg(warning, Notify, ForRuns, Renotify), none, []),
                 item(UKey, BCfg, breach, [host=H]), item(SKey, BCfg, clear, [])],
        Samples = []
    ;   State = stale(Age)
    ->  Items = [item(Own, cfg(warning, Notify, ForRuns, Renotify), none, []),
                 item(UKey, BCfg, clear, []), item(SKey, BCfg, breach, [host=H, age=Age])],
        alert_keep_sample(Id, C, Samples0, Samples)
    ;   State = current(Value, ObsAt)
    ->  alert_current(Target, Mode, Op, Th, Clear, Sev, Id, C, H, Value, ObsAt, Prev, Samples0,
                      Verdict, SevNow, Info, Samples),
        Items = [item(Own, cfg(SevNow, Notify, ForRuns, Renotify), Verdict, Info),
                 item(UKey, BCfg, clear, []), item(SKey, BCfg, clear, [])]
    ).

alert_builtin_cfg(Notify, Renotify, cfg(warning, Notify, 1, Renotify)).

% alert_state_of(+Target, +Comp, -State): absent, unknown, stale(Age), current(Value, ObservedAt)
alert_state_of(metric(Metric), C, State) :-
    kb_obs_state(C, Metric, S),
    (   S = current(V) -> alert_newest_at(C, Metric, E), State = current(V, E)
    ;   S = stale(_, Age) -> State = stale(Age)
    ;   State = S
    ).
alert_state_of(health(_), C, State) :-
    kb_health(C, H),
    (   H == stale -> State = stale(none)
    ;   H == unknown
    ->  (   kb_entity(C, Type), kb_key_metric(Type, Key), kb_obs_state(C, Key, unknown)
        ->  State = unknown
        ;   State = absent
        )
    ;   kb_snapshot_time(Now), State = current(H, Now)
    ).

alert_newest_at(C, Metric, E) :-
    findall(T, kb_obs(_, C, Metric, _, _, T, _), Ts), msort(Ts, S), last(S, E).

alert_keep_sample(Id, C, Samples0, Samples) :-
    (   memberchk(s(Id, C, T, V, R), Samples0) -> Samples = [s(Id, C, T, V, R)] ; Samples = [] ).

% the verdict of a current value: of the value, of its rate, or of the health state
alert_current(health(States), _, _, _, _, Sev, _, _, H, State, ObsAt, _, _, Verdict, SevNow, Info, []) :-
    (   memberchk(State, States) -> Verdict = breach ; Verdict = clear ),
    (   Sev \== from_health -> SevNow = Sev
    ;   alert_health_severity(State, S0) -> SevNow = S0
    ;   SevNow = warning
    ),
    Info = [host=H, value=State, threshold=States, observed_at=ObsAt].
alert_current(metric(Metric), value, Op, Th, Clear, Sev, Id, C, H, V, ObsAt, Prev, _, Verdict, Sev, Info, []) :-
    alert_was_firing(Prev, k(Id, '', C), W),
    alert_judge(Op, Th, Clear, V, W, Verdict),
    telemetry_metric(Metric, _, Unit, _, _),
    Info = [host=H, value=V, op=Op, threshold=Th, unit=Unit, observed_at=ObsAt].
alert_current(metric(Metric), rate, Op, Th, Clear, Sev, Id, C, H, V, ObsAt, Prev, Samples0, Verdict, Sev, Info, [S]) :-
    alert_rate_sample(Id, C, V, ObsAt, Samples0, S),
    S = s(_, _, _, _, Rate),
    alert_was_firing(Prev, k(Id, '', C), W),
    (   Rate == none -> Verdict = none, Info = []
    ;   alert_judge(Op, Th, Clear, Rate, W, Verdict),
        telemetry_metric(Metric, _, Unit, _, _),
        format_to_atom(RU, '~w/s', [Unit]),
        Info = [host=H, value=Rate, op=Op, threshold=Th, unit=RU, observed_at=ObsAt]
    ).

alert_health_severity(critical, critical).
alert_health_severity(degraded, warning).

alert_was_firing(Prev, Key, W) :- ( memberchk(e(Key, _, firing, _, _, _, _), Prev) -> W = true ; W = false ).

% alert_rate_sample(+MonitorId, +Comp, +V, +ObservedAt, +Samples0, -Sample): the rate between the
% last two different snapshots. A reset (the counter went down) is no value, not a
% negative rate. The same snapshot again keeps the rate of the sample.
alert_rate_sample(Id, C, V, E, Samples0, S) :-
    (   \+ number(V) -> S = s(Id, C, E, 0, none)
    ;   memberchk(s(Id, C, T0, V0, R0), Samples0)
    ->  (   E > T0
        ->  ( telemetry_rate(V0, T0, V, E, R) -> true ; R = none ),
            S = s(Id, C, E, V, R)
        ;   S = s(Id, C, T0, V0, R0)
        )
    ;   S = s(Id, C, E, V, none)
    ).

% --- the built-in alerts of the run -----------------------------------------------------

% alert_host_items(+VerifyResults, +Notify, +Renotify, -Items): rejected, silent and stale
% hosts of sam-verify. The finding checks are given, not their text.
alert_host_items(Results, Notify, Renotify, Items) :-
    findall(Item, ( member(r(H, Status, _, _, Fs, _), Results),
                    member(Sub-Sev, [rejected-critical, silent-critical, stale-warning]),
                    alert_host_item(Sub, Sev, H, Status, Fs, Notify, Renotify, Item) ), Items).

alert_host_item(Sub, Sev, H, Status, Fs, Notify, Renotify, item(k('host-verification', Sub, H), cfg(Sev, Notify, 1, Renotify), V, Info)) :-
    (   Sub == stale -> ( memberchk(finding(stale, _), Fs) -> V = breach ; V = clear )
    ;   Status == Sub -> V = breach
    ;   V = clear
    ),
    findall(C, member(finding(C, _), Fs), Cs0), sort(Cs0, Cs),
    Info = [host=H, checks=Cs].

% alert_fetch_item(+Failed, +Notify, +Renotify, -Item)
alert_fetch_item(Failed, Notify, Renotify, item(k(fetch, '', '-'), cfg(critical, Notify, 1, Renotify), V, [])) :-
    ( Failed == true -> V = breach ; V = clear ).

% --- state transitions ------------------------------------------------------------------

% alert_entries(+Items, +Prev, +Now, -Entries): the state after the run. What was not seen
% this run no longer exists: a firing alert resolves. An entry that has nothing to say any
% more (ok, no pending breach, nothing to resolve) is dropped.
alert_entries(Items, Prev, Now, Entries) :-
    findall(E, alert_item_entry(Items, Prev, Now, E), E0),
    findall(E, ( member(P, Prev), P = e(K, _, _, _, _, _, _),
                 \+ memberchk(item(K, _, _, _), Items), alert_gone(P, Now, E) ), E1),
    append(E0, E1, All), alert_prune(All, Entries).

alert_item_entry(Items, Prev, Now, E) :-
    member(item(K, Cfg, Verdict, _), Items),
    (   P0 = e(K, _, _, _, _, _, _), memberchk(P0, Prev) -> P = P0 ; P = none ),
    alert_step(Cfg, K, Verdict, P, Now, E).

% alert_step(+Cfg, +Key, +Verdict, +Prev|none, +Now, -Entry)
alert_step(Cfg0, K, Verdict, Prev, Now, e(K, Cfg, Status1, Since1, Count1, NS1, NAt)) :-
    (   Prev == none -> Prev1 = e(K, Cfg0, ok, Now, 0, none, 0) ; Prev1 = Prev ),
    Prev1 = e(_, OldCfg, Status, Since, Count, NS, NAt),
    Cfg0 = cfg(Sev0, Notify, ForRuns, Renotify),
    OldCfg = cfg(OldSev, _, _, _),
    % the severity of a firing alert is the one it fired with, until a breach says otherwise
    (   ( Verdict == breach ; Prev == none ) -> Sev = Sev0 ; Sev = OldSev ),
    Cfg = cfg(Sev, Notify, ForRuns, Renotify),
    alert_verdict(Verdict, Status, Count, ForRuns, Now, Since, Status1, Since1, Count1),
    (   Status == firing, Status1 == firing, alert_rank(Sev, R1), alert_rank(OldSev, R0), R1 > R0
    ->  NS1 = none                                     % escalated: tell again
    ;   NS1 = NS
    ).

alert_rank(warning, 1).
alert_rank(critical, 2).

alert_verdict(breach, ok, Count, ForRuns, Now, Since, Status, Since1, Count1) :- !,
    C is Count + 1,
    (   C >= ForRuns -> Status = firing, Since1 = Now, Count1 = 0
    ;   Status = ok, Since1 = Since, Count1 = C
    ).
alert_verdict(clear, ok, _, _, _, Since, ok, Since, 0) :- !.
alert_verdict(clear, firing, _, _, Now, _, ok, Now, 0) :- !.
alert_verdict(_, Status, Count, _, _, Since, Status, Since, Count).

alert_gone(e(K, Cfg, Status, Since, _, NS, NAt), Now, e(K, Cfg, ok, Since1, 0, NS, NAt)) :-
    ( Status == firing -> Since1 = Now ; Since1 = Since ).

alert_prune(Entries, Pruned) :-
    findall(E, ( member(E, Entries), E = e(_, _, Status, _, Count, NS, _),
                 once(( Status == firing ; Count > 0 ; NS == firing )) ), Pruned).

% --- notices ----------------------------------------------------------------------------

% alert_notices(+Entries, +Now, -Notices): fire for a firing alert not yet told, renotify
% after renotify_s, resolve for an alert told about that has cleared
alert_notices(Entries, Now, Notices) :-
    findall(n(Kind, E), ( member(E, Entries), alert_notice(E, Now, Kind) ), Notices).

alert_notice(e(_, _, firing, _, _, NS, _), _, fire) :- NS \== firing.
alert_notice(e(_, cfg(_, _, _, Renotify), firing, _, _, firing, NAt), Now, renotify) :- Now - NAt >= Renotify.
alert_notice(e(_, _, ok, _, _, firing, _), _, resolve).

% alert_settle(+Entries, +Notices, +FailedKeys, +Now, -Entries2): the notices that were
% delivered are done; the others stay as they are and are made again by the next run
alert_settle(Entries, Notices, Failed, Now, Settled) :-
    findall(E2, ( member(E, Entries), E = e(K, _, _, _, _, _, _),
                  (   memberchk(n(Kind, E), Notices), \+ memberchk(K, Failed)
                  ->  alert_done(Kind, E, Now, E2)
                  ;   E2 = E ) ), All),
    alert_prune(All, Settled).

alert_done(resolve, e(K, Cfg, S, Si, C, _, _), Now, e(K, Cfg, S, Si, C, resolved, Now)).
alert_done(fire, e(K, Cfg, S, Si, C, _, _), Now, e(K, Cfg, S, Si, C, firing, Now)).
alert_done(renotify, E, Now, E2) :- alert_done(fire, E, Now, E2).

% --- the state file ---------------------------------------------------------------------

% alert_state_json(+Entries, +Samples, -Json)
alert_state_json(Entries, Samples, json([schema_version='1', entries=Es, samples=Ss])) :-
    findall(json([id=Id, sub=Sub, entity=En, severity=Sev, notify=Notify, for_runs=FR, renotify_s=RN,
                  status=St, since=Si, count=C, notified=NS, notified_at=NAt]),
            member(e(k(Id, Sub, En), cfg(Sev, Notify, FR, RN), St, Si, C, NS, NAt), Entries), Es),
    findall(json([monitor=M, entity=En, t=T, v=V, rate=RJ]), ( member(s(M, En, T, V, R), Samples), ( R == none -> RJ = null ; RJ = R ) ), Ss).

% alert_state_parse(+Json, -Result): st(Entries, Samples), or error(Message)
alert_state_parse(Json, Result) :-
    (   Json = json(_), json_get(Json, schema_version, '1'),
        json_get(Json, entries, Es), json_get(Json, samples, Ss),
        is_list(Es), is_list(Ss),
        maplist(alert_entry_parse, Es, Entries), maplist(alert_sample_parse, Ss, Samples)
    ->  Result = st(Entries, Samples)
    ;   Result = error('the alert state is not {"schema_version":"1","entries":[...],"samples":[...]}')
    ).

alert_entry_parse(J, e(k(Id, Sub, En), cfg(Sev, Notify, FR, RN), St, Si, C, NS, NAt)) :-
    J = json(_),
    json_get(J, id, Id), alert_text(Id), json_get(J, sub, Sub0), alert_sub(Sub0, Sub), json_get(J, entity, En), alert_text(En),
    json_get(J, severity, Sev), memberchk(Sev, [warning, critical]),
    json_get(J, notify, Notify), is_list(Notify),
    json_get(J, for_runs, FR), integer(FR), json_get(J, renotify_s, RN), integer(RN),
    json_get(J, status, St), memberchk(St, [ok, firing]),
    json_get(J, since, Si), integer(Si), json_get(J, count, C), integer(C),
    json_get(J, notified, NS), memberchk(NS, [none, firing, resolved]),
    json_get(J, notified_at, NAt), integer(NAt).

alert_sample_parse(J, s(M, En, T, V, R)) :-
    J = json(_),
    json_get(J, monitor, M), alert_text(M), json_get(J, entity, En), alert_text(En),
    json_get(J, t, T), integer(T), json_get(J, v, V), number(V), json_get(J, rate, R0),
    (   R0 == null -> R = none ; number(R0), R = R0 ).

% an empty Sub is written as the empty array by the JSON reader: read it back as ''
alert_sub([], '') :- !.
alert_sub(S, S) :- atom(S).

alert_text(A) :- atom(A), A \== ''.

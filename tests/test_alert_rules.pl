% The rules of sam-alert (issue #33, src/alert_rules.pl) on crafted facts: each operator,
% crossing up and down, for_runs, hysteresis, renotify, escalation, a value that becomes
% unknown or stale, a host that is rejected or silent, rates with a counter reset, a failed
% send that is made again, and the state file. Run from the repository root.

% --- helpers --------------------------------------------------------------------------------------

% the knowledge base at Now (epoch): disks of host:h1 (and h2), no declared model
t_alr_reset(Now) :-
    kb_reset, retractall(alert_entity_name(_, _)), kb_set_thresholds([]),
    assertz(kb_snapshot_time(Now)).

t_alr_entity(Id, Type, Name) :- assertz(kb_entity(Id, Type)), assertz(alert_entity_name(Id, Name)).

% t_alr_obs(+Comp, +Metric, +Value, +ObservedAt): observed by the host of the component
t_alr_obs(Comp, Metric, V, At) :-
    alert_entity_host(Comp, Host),
    assertz(kb_obs(Host, Comp, Metric, V, observed, At, 300)).

t_alr_unknown(Comp, Metric, At) :-
    alert_entity_host(Comp, Host), assertz(kb_obs_unknown(Host, Comp, Metric, At)).

% a monitor from JSON text (the monitors array of a file with the defaults given here)
t_alr_mons(Text, Mons) :-
    format_to_atom(T, '{"defaults":{"for_runs":2,"renotify_s":3600,"notify":["k"]},"monitors":~w}', [Text]),
    from_json(T, J), alert_monitors(J, Mons).

t_alr_mon(Text, Mon) :- t_alr_mons(Text, [Mon]).

% one run of one monitor over Prev: Items, then the state after it
t_alr_run(Mon, Prev, Now, Items, Entries) :-
    alert_evaluate(Mon, [k], Prev, [], Items, _),
    alert_entries(Items, Prev, Now, Entries).

t_alr_verdict(Items, Id, Sub, Ent, V) :- memberchk(item(k(Id, Sub, Ent), _, V, _), Items).

t_alr_status(Entries, Key, Status, Count) :- memberchk(e(Key, _, Status, _, Count, _, _), Entries).

t_alr_kinds(Notices, Kinds) :- findall(K, member(n(K, _), Notices), Kinds).

% --- comparing ------------------------------------------------------------------------------------

test_alr_every_operator :-
    alert_cond('>', 5, 4), \+ alert_cond('>', 4, 4),
    alert_cond('>=', 4, 4), \+ alert_cond('>=', 3, 4),
    alert_cond('<', 3, 4), \+ alert_cond('<', 4, 4),
    alert_cond('<=', 4, 4), \+ alert_cond('<=', 5, 4),
    alert_cond('==', 4, 4.0), \+ alert_cond('==', 4, 5),
    alert_cond('==', false, false), \+ alert_cond('==', true, false),
    alert_cond('!=', true, false), \+ alert_cond('!=', false, false),
    \+ alert_cond('>', abc, 1).

test_alr_judge_with_and_without_clear :-
    alert_judge('>', 50, none, 51, false, breach),
    alert_judge('>', 50, none, 50, false, clear),
    alert_judge('>', 50, 47, 49, false, clear),          % not firing: the threshold alone decides
    alert_judge('>', 50, 47, 49, true, band),            % firing: between threshold and clear, it stays
    alert_judge('>', 50, 47, 47, true, clear),
    alert_judge('<', 20, 25, 22, true, band),
    alert_judge('<', 20, 25, 25, true, clear),
    alert_judge('<', 20, 25, 19, true, breach),
    alert_judge('>', 50, none, 'huge', false, none).      % a value that is no number, for a numeric operator

% --- selecting --------------------------------------------------------------------------------------

test_alr_entity_host_and_selection :-
    alert_entity_host('host:h1', 'host:h1'),
    alert_entity_host('disk:h1.sda', 'host:h1'),
    alert_entity_host('network_interface:base42.eth0.1', 'host:base42'),
    t_alr_reset(1000),
    t_alr_entity('disk:h1.sda', disk, sda), t_alr_entity('disk:h2.nvme0n1', disk, nvme0n1),
    t_alr_obs('disk:h1.sda', temperature, 60, 990), t_alr_obs('disk:h2.nvme0n1', temperature, 61, 990),
    t_alr_mon('[{"id":"t","metric":"temperature","op":">","threshold":50}]', M0),
    alert_targets(M0, T0), T0 == ['disk:h1.sda'-'host:h1', 'disk:h2.nvme0n1'-'host:h2'],
    t_alr_mon('[{"id":"t","metric":"temperature","op":">","threshold":50,"select":{"host":"host:h2"}}]', M1),
    alert_targets(M1, ['disk:h2.nvme0n1'-'host:h2']),
    t_alr_mon('[{"id":"t","metric":"temperature","op":">","threshold":50,"select":{"name":"^nvme"}}]', M2),
    alert_targets(M2, ['disk:h2.nvme0n1'-'host:h2']),
    t_alr_mon('[{"id":"t","metric":"temperature","op":">","threshold":50,"select":{"entity":"disk:h1.sda","type":"disk"}}]', M3),
    alert_targets(M3, ['disk:h1.sda'-'host:h1']),
    t_alr_mon('[{"id":"t","metric":"memory_available_bytes","op":"<","threshold":1}]', M4),
    alert_targets(M4, []),
    kb_reset.

% --- one monitor over the facts ---------------------------------------------------------------------

test_alr_crossing_up_and_down :-
    t_alr_reset(1000),
    t_alr_entity('disk:h1.sda', disk, sda), t_alr_entity('disk:h1.sdb', disk, sdb),
    t_alr_obs('disk:h1.sda', temperature, 55, 990), t_alr_obs('disk:h1.sdb', temperature, 40, 990),
    t_alr_mon('[{"id":"hot","metric":"temperature","op":">","threshold":50,"for_runs":1,"severity":"critical"}]', Mon),
    t_alr_run(Mon, [], 1000, Items, E1),
    t_alr_verdict(Items, hot, '', 'disk:h1.sda', breach), t_alr_verdict(Items, hot, '', 'disk:h1.sdb', clear),
    t_alr_status(E1, k(hot, '', 'disk:h1.sda'), firing, 0),
    \+ t_alr_status(E1, k(hot, '', 'disk:h1.sdb'), _, _),                % nothing to say about it: no entry
    alert_notices(E1, 1000, [n(fire, e(k(hot, '', 'disk:h1.sda'), cfg(critical, [k], 1, 3600), _, _, _, _, _))]),
    % the next run, told: nothing
    alert_notices(E1, 1000, N1), alert_settle(E1, N1, [], 1000, E1s),
    alert_notices(E1s, 1300, []),
    % the value goes down: resolved, once
    retractall(kb_obs(_, 'disk:h1.sda', temperature, _, _, _, _)),
    t_alr_obs('disk:h1.sda', temperature, 45, 1290),
    t_alr_run(Mon, E1s, 1300, _, E2),
    t_alr_status(E2, k(hot, '', 'disk:h1.sda'), ok, 0),
    alert_notices(E2, 1300, N2), t_alr_kinds(N2, [resolve]),
    alert_settle(E2, N2, [], 1300, E2s),
    E2s == [],
    kb_reset.

% for_runs: the condition must hold in N consecutive runs; a clear run starts again
test_alr_for_runs :-
    t_alr_reset(1000),
    t_alr_entity('disk:h1.sda', disk, sda),
    t_alr_obs('disk:h1.sda', temperature, 55, 990),
    t_alr_mon('[{"id":"hot","metric":"temperature","op":">","threshold":50}]', Mon),     % for_runs 2 from the defaults
    K = k(hot, '', 'disk:h1.sda'),
    t_alr_run(Mon, [], 1000, _, E1), t_alr_status(E1, K, ok, 1), alert_notices(E1, 1000, []),
    t_alr_run(Mon, E1, 1300, _, E2), t_alr_status(E2, K, firing, 0),
    alert_notices(E2, 1300, N2), t_alr_kinds(N2, [fire]),
    % a clear run in between
    t_alr_run(Mon, [], 1000, _, F1),
    retractall(kb_obs(_, _, temperature, _, _, _, _)), t_alr_obs('disk:h1.sda', temperature, 40, 1290),
    t_alr_run(Mon, F1, 1300, _, F2), F2 == [],                                            % pending breach forgotten
    retractall(kb_obs(_, _, temperature, _, _, _, _)), t_alr_obs('disk:h1.sda', temperature, 55, 1590),
    t_alr_run(Mon, F2, 1600, _, F3), t_alr_status(F3, K, ok, 1),
    kb_reset.

% hysteresis: after firing, the alert stays until the value is beyond clear
test_alr_hysteresis :-
    t_alr_reset(1000),
    t_alr_entity('disk:h1.sda', disk, sda),
    t_alr_mon('[{"id":"hot","metric":"temperature","op":">","threshold":50,"clear":47,"for_runs":1}]', Mon),
    K = k(hot, '', 'disk:h1.sda'),
    t_alr_obs('disk:h1.sda', temperature, 52, 990),
    t_alr_run(Mon, [], 1000, _, E1), t_alr_status(E1, K, firing, 0),
    alert_notices(E1, 1000, N1), alert_settle(E1, N1, [], 1000, E1s),
    retractall(kb_obs(_, _, temperature, _, _, _, _)), t_alr_obs('disk:h1.sda', temperature, 49, 1290),
    t_alr_run(Mon, E1s, 1300, Items, E2), t_alr_verdict(Items, hot, '', 'disk:h1.sda', band),
    t_alr_status(E2, K, firing, 0), alert_notices(E2, 1300, []),
    retractall(kb_obs(_, _, temperature, _, _, _, _)), t_alr_obs('disk:h1.sda', temperature, 46, 1590),
    t_alr_run(Mon, E2, 1600, _, E3), t_alr_status(E3, K, ok, 0),
    alert_notices(E3, 1600, N3), t_alr_kinds(N3, [resolve]),
    kb_reset.

test_alr_renotify_after_the_interval :-
    t_alr_reset(1000),
    t_alr_entity('disk:h1.sda', disk, sda),
    t_alr_obs('disk:h1.sda', temperature, 55, 990),
    t_alr_mon('[{"id":"hot","metric":"temperature","op":">","threshold":50,"for_runs":1}]', Mon),    % renotify_s 3600
    t_alr_run(Mon, [], 1000, _, E1),
    alert_notices(E1, 1000, N1), alert_settle(E1, N1, [], 1000, E1s),
    alert_notices(E1s, 4599, []),
    alert_notices(E1s, 4600, N2), t_alr_kinds(N2, [renotify]),
    alert_settle(E1s, N2, [], 4600, E2s),
    alert_notices(E2s, 8199, []), alert_notices(E2s, 8200, [n(renotify, _)]),
    kb_reset.

% a failed send is not recorded: the next run tells again, also a resolution
test_alr_failed_send_is_made_again :-
    K = k(hot, '', 'disk:h1.sda'),
    Cfg = cfg(warning, [k], 1, 3600),
    alert_step(Cfg, K, breach, none, 100, E1),
    alert_notices([E1], 100, N1), t_alr_kinds(N1, [fire]),
    alert_settle([E1], N1, [K], 100, S1), S1 = [e(K, _, firing, _, _, none, _)],        % failed: still to tell
    alert_notices(S1, 400, N2), t_alr_kinds(N2, [fire]),
    alert_settle(S1, N2, [], 400, S2), S2 = [e(K, _, firing, _, _, firing, 400)],
    alert_step(Cfg, K, clear, e(K, Cfg, firing, 100, 0, firing, 400), 700, R1),
    alert_notices([R1], 700, N3), t_alr_kinds(N3, [resolve]),
    alert_settle([R1], N3, [K], 700, S3), S3 = [e(K, _, ok, _, _, firing, 400)],          % the resolution is kept
    alert_notices(S3, 1000, N4), t_alr_kinds(N4, [resolve]),
    alert_settle(S3, N4, [], 1000, []).

% critical over warning: told again at once
test_alr_escalation_notifies_again :-
    K = k(health, '', 'disk:h1.sda'),
    alert_step(cfg(warning, [k], 1, 3600), K, breach, none, 100, E1),
    alert_notices([E1], 100, N1), alert_settle([E1], N1, [], 100, [S1]),
    alert_step(cfg(critical, [k], 1, 3600), K, breach, S1, 400, E2),
    alert_notices([E2], 400, N2), t_alr_kinds(N2, [fire]),
    % the way back is no news until it resolves
    alert_settle([E2], N2, [], 400, [S2]),
    alert_step(cfg(warning, [k], 1, 3600), K, breach, S2, 700, E3),
    alert_notices([E3], 700, []).

% nothing to judge keeps the state: a firing alert does not resolve because a rate has no value
test_alr_none_and_band_keep_the_state :-
    K = k(r, '', 'network_interface:h1.eth0'), Cfg = cfg(warning, [k], 1, 3600),
    alert_step(Cfg, K, breach, none, 100, E1),
    alert_step(Cfg, K, none, E1, 400, E2), E2 = e(K, _, firing, 100, _, _, _),
    alert_step(Cfg, K, band, E2, 700, E3), E3 = e(K, _, firing, 100, _, _, _).

% an alert whose subject is no longer seen resolves; it keeps its routing from the state
test_alr_entities_that_vanish_resolve :-
    K = k(hot, '', 'disk:h1.sda'), Cfg = cfg(critical, [k], 1, 3600),
    alert_step(Cfg, K, breach, none, 100, E1),
    alert_notices([E1], 100, N1), alert_settle([E1], N1, [], 100, S1),
    alert_entries([], S1, 400, E2),
    alert_notices(E2, 400, [n(resolve, e(K, cfg(critical, [k], _, _), ok, _, _, _, _))]),
    % a pending breach that vanishes is forgotten
    alert_step(cfg(warning, [k], 3, 3600), K, breach, none, 100, P1),
    alert_entries([], [P1], 400, []).

% --- unknown and stale values ------------------------------------------------------------------------

test_alr_unknown_and_stale_values :-
    t_alr_reset(10000),
    t_alr_entity('disk:h1.sda', disk, sda), t_alr_entity('disk:h1.sdb', disk, sdb), t_alr_entity('disk:h1.sdc', disk, sdc),
    t_alr_obs('disk:h1.sda', temperature, 40, 9900),          % current
    t_alr_unknown('disk:h1.sdb', temperature, 9900),          % unknown
    t_alr_obs('disk:h1.sdc', temperature, 90, 1000),          % 9000 s old: stale, whatever it said
    t_alr_mon('[{"id":"hot","metric":"temperature","op":">","threshold":50,"for_runs":1}]', Mon),
    alert_evaluate(Mon, [k], [], [], Items, _),
    t_alr_verdict(Items, hot, '', 'disk:h1.sda', clear),
    t_alr_verdict(Items, 'value-unknown', hot, 'disk:h1.sda', clear), t_alr_verdict(Items, 'value-stale', hot, 'disk:h1.sda', clear),
    t_alr_verdict(Items, hot, '', 'disk:h1.sdb', none), t_alr_verdict(Items, 'value-unknown', hot, 'disk:h1.sdb', breach),
    t_alr_verdict(Items, hot, '', 'disk:h1.sdc', none), t_alr_verdict(Items, 'value-stale', hot, 'disk:h1.sdc', breach),
    t_alr_verdict(Items, 'monitor-error', '', hot, clear),
    alert_entries(Items, [], 10000, Es),
    alert_notices(Es, 10000, Ns), t_alr_kinds(Ns, [fire, fire]),                            % built-in alerts need one run
    kb_reset.

% a firing alert whose value goes stale keeps firing, and the staleness is told on its own
test_alr_firing_alert_with_stale_value_stays :-
    t_alr_reset(10000),
    t_alr_entity('disk:h1.sda', disk, sda),
    t_alr_obs('disk:h1.sda', temperature, 90, 1000),
    t_alr_mon('[{"id":"hot","metric":"temperature","op":">","threshold":50,"for_runs":1}]', Mon),
    K = k(hot, '', 'disk:h1.sda'),
    Prev = [e(K, cfg(warning, [k], 1, 3600), firing, 900, 0, firing, 900)],
    t_alr_run(Mon, Prev, 10000, _, Es),
    t_alr_status(Es, K, firing, 0), t_alr_status(Es, k('value-stale', hot, 'disk:h1.sda'), firing, 0),
    kb_reset.

% a monitor that cannot be evaluated is an alert, not silence (the regular expression throws)
test_alr_monitor_error :-
    t_alr_reset(1000),
    t_alr_entity('disk:h1.sda', disk, sda), t_alr_obs('disk:h1.sda', temperature, 55, 990),
    t_alr_mon('[{"id":"bad","metric":"temperature","op":">","threshold":50,"select":{"name":"["}}]', Mon),
    alert_evaluate(Mon, [k], [], [], Items, _),
    Items = [item(k('monitor-error', '', bad), cfg(critical, [k], 1, 3600), breach, _)],
    kb_reset.

% --- health ---------------------------------------------------------------------------------------------

test_alr_health_monitor :-
    t_alr_reset(1000),
    t_alr_entity('disk:h1.ok', disk, ok), t_alr_entity('disk:h1.deg', disk, deg), t_alr_entity('disk:h1.crit', disk, crit),
    t_alr_entity('disk:h1.none', disk, none),
    t_alr_obs('disk:h1.ok', smart_passed, true, 990), t_alr_obs('disk:h1.ok', temperature, 40, 990),
    t_alr_obs('disk:h1.deg', smart_passed, true, 990), t_alr_obs('disk:h1.deg', temperature, 56, 990),
    t_alr_obs('disk:h1.crit', smart_passed, false, 990),
    t_alr_mon('[{"id":"health","health":["degraded","critical"],"select":{"type":"disk"},"severity_from":"health","for_runs":1}]', Mon),
    alert_evaluate(Mon, [k], [], [], Items, _),
    t_alr_verdict(Items, health, '', 'disk:h1.ok', clear),
    t_alr_verdict(Items, health, '', 'disk:h1.deg', breach),
    t_alr_verdict(Items, health, '', 'disk:h1.crit', breach),
    memberchk(item(k(health, '', 'disk:h1.deg'), cfg(warning, _, _, _), _, _), Items),
    memberchk(item(k(health, '', 'disk:h1.crit'), cfg(critical, _, _, _), _, _), Items),
    \+ t_alr_verdict(Items, health, '', 'disk:h1.none', _),                                % no observation at all: no verdict
    kb_reset.

% --- rates ---------------------------------------------------------------------------------------------

test_alr_rate_of_a_counter :-
    telemetry_rate(100, 1000, 400, 1300, R), R =:= 1.0,
    telemetry_rate(5, 0, 5, 10, R0), R0 =:= 0.0,
    \+ telemetry_rate(400, 1000, 100, 1300, _),             % a reset is no value
    \+ telemetry_rate(100, 1000, 400, 1000, _),             % no time passed
    \+ telemetry_rate(100, 1000, abc, 1300, _).

test_alr_rate_monitor_over_runs :-
    I = 'network_interface:h1.eth0', K = k(rx, '', I),
    t_alr_mon('[{"id":"rx","metric":"net_rx_errors","mode":"rate","op":">","threshold":0.5,"for_runs":1}]', Mon),
    t_alr_reset(1000), t_alr_entity(I, network_interface, eth0),
    % run 1: the first sample has no rate yet
    t_alr_obs(I, net_rx_errors, 100, 990),
    alert_evaluate(Mon, [k], [], [], Is1, S1), t_alr_verdict(Is1, rx, '', I, none), S1 = [s(rx, I, 990, 100, none)],
    alert_entries(Is1, [], 1000, E1), \+ t_alr_status(E1, K, _, _),
    % run 2: 300 errors in 300 s: 1/s
    t_alr_reset(1300), t_alr_entity(I, network_interface, eth0), t_alr_obs(I, net_rx_errors, 400, 1290),
    alert_evaluate(Mon, [k], [], S1, Is2, S2), t_alr_verdict(Is2, rx, '', I, breach), S2 = [s(rx, I, 1290, 400, R2)], R2 =:= 1.0,
    alert_entries(Is2, [], 1300, E2), t_alr_status(E2, K, firing, 0),
    % the same snapshot again: the rate stays, the sample too
    alert_evaluate(Mon, [k], E2, S2, Is3, S3), t_alr_verdict(Is3, rx, '', I, breach), S3 == S2,
    % run 3: the counter went down (a reboot): no value, the firing state holds
    t_alr_reset(1600), t_alr_entity(I, network_interface, eth0), t_alr_obs(I, net_rx_errors, 3, 1590),
    alert_evaluate(Mon, [k], E2, S2, Is4, S4), t_alr_verdict(Is4, rx, '', I, none), S4 = [s(rx, I, 1590, 3, none)],
    alert_entries(Is4, E2, 1600, E4), t_alr_status(E4, K, firing, 0),
    % run 4: counting again from 3 to 3: rate 0, resolved
    t_alr_reset(1900), t_alr_entity(I, network_interface, eth0), t_alr_obs(I, net_rx_errors, 3, 1890),
    alert_evaluate(Mon, [k], E4, S4, Is5, _), t_alr_verdict(Is5, rx, '', I, clear),
    kb_reset.

% a stale counter keeps its sample: the rate of the next fresh snapshot spans the gap
test_alr_rate_sample_survives_staleness :-
    I = 'network_interface:h1.eth0',
    t_alr_mon('[{"id":"rx","metric":"net_rx_errors","mode":"rate","op":">","threshold":0.5}]', Mon),
    t_alr_reset(100000), t_alr_entity(I, network_interface, eth0), t_alr_obs(I, net_rx_errors, 400, 1290),
    alert_evaluate(Mon, [k], [], [s(rx, I, 990, 100, none)], Is, S),
    t_alr_verdict(Is, 'value-stale', rx, I, breach), S = [s(rx, I, 990, 100, none)],
    kb_reset.

% --- the built-in alerts of the run ---------------------------------------------------------------------------

test_alr_host_items :-
    R = [r('host:a', accepted, c1, d(1, g, true), [], s(c1, 1, g, n)),
         r('host:b', rejected, c2, none, [finding(signature, 'x'), finding(digest, 'y')], none),
         r('host:c', silent, none, none, [finding(silent, 'z')], none),
         r('host:d', unchanged, c3, d(1, g, unknown), [finding(stale, 'old')], none)],
    alert_host_items(R, [k], 3600, Is),
    t_alr_verdict(Is, 'host-verification', rejected, 'host:b', breach),
    t_alr_verdict(Is, 'host-verification', rejected, 'host:a', clear),
    t_alr_verdict(Is, 'host-verification', silent, 'host:c', breach),
    t_alr_verdict(Is, 'host-verification', stale, 'host:d', breach),
    t_alr_verdict(Is, 'host-verification', stale, 'host:a', clear),
    memberchk(item(k('host-verification', rejected, 'host:b'), cfg(critical, [k], 1, 3600), _, [host='host:b', checks=[digest, signature]]), Is),
    memberchk(item(k('host-verification', stale, 'host:d'), cfg(warning, _, _, _), _, _), Is),
    alert_fetch_item(true, [k], 3600, item(k(fetch, '', '-'), _, breach, _)),
    alert_fetch_item(false, [k], 3600, item(_, _, clear, _)).

% --- time and the state file -----------------------------------------------------------------------------------

test_alr_iso_is_the_inverse_of_kb_epoch :-
    forall(member(T, ['1970-01-01T00:00:00Z', '2026-11-28T12:34:56Z', '2024-02-29T23:59:59Z', '2000-03-01T00:00:00Z', '2026-12-31T00:00:01Z']),
           ( kb_epoch(T, E), alert_iso(E, T) )),
    kb_epoch('2026-11-28T12:00:00Z', E1), alert_civil(E1, 2026, 11, 28, 12, 0, 0, 6).       % a Saturday

test_alr_state_roundtrip :-
    K1 = k(hot, '', 'disk:h1.sda'), K2 = k('value-stale', hot, 'disk:h1.sdb'),
    Es = [e(K1, cfg(critical, [a, b], 2, 3600), firing, 100, 0, firing, 250),
          e(K2, cfg(warning, [a], 1, 60), ok, 10, 1, resolved, 0)],
    Ss = [s(rx, 'network_interface:h1.eth0', 1290, 400, 1.5), s(rx, 'network_interface:h1.lo', 1290, 7, none)],
    alert_state_json(Es, Ss, J), to_json(J, Text), from_json(Text, J2),
    alert_state_parse(J2, st(Es2, Ss2)), Es2 == Es, Ss2 == Ss,
    alert_state_parse(json([schema_version='1', entries=[], samples=[]]), st([], [])),
    alert_state_parse(json([schema_version='2', entries=[], samples=[]]), error(_)),
    alert_state_parse(json([schema_version='1', entries=[json([id=x])], samples=[]]), error(_)),
    alert_state_parse(json([schema_version='1', entries=[], samples=[json([monitor=m, entity=e, t=1, v=abc, rate=null])]]), error(_)).

% the built-in alerts about a monitor go to builtin_notify, the monitor's own to its notify
test_alr_builtin_alerts_follow_builtin_notify :-
    t_alr_reset(1000),
    t_alr_entity('disk:h1.sda', disk, sda), t_alr_unknown('disk:h1.sda', temperature, 990),
    t_alr_mon('[{"id":"hot","metric":"temperature","op":">","threshold":50,"notify":["mail"]}]', Mon),
    alert_evaluate(Mon, [chat], [], [], Items, _),
    memberchk(item(k(hot, '', _), cfg(_, [mail], _, _), _, _), Items),
    memberchk(item(k('value-unknown', hot, _), cfg(_, [chat], _, _), breach, _), Items),
    memberchk(item(k('monitor-error', '', hot), cfg(_, [chat], _, _), clear, _), Items),
    kb_reset.

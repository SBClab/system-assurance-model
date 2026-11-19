% Tests of a system's own code and validation files (issue #20): the source check of
% src/system_prolog.pl, the profile and threshold files (src/system.pl), and the
% commands of src/sam_report.pl. The per-system binaries themselves are tested by
% `make system-test`. Run from the repository root.

% --- source check of system Prolog --------------------------------------------------

test_sysp_engine_predicate_is_refused :-
    t_sys_error('prolog-redefines-kb', 'prolog/load.pl', '', 'defines kb_host/1').

test_sysp_initialization_and_assert_are_refused :-
    t_sys_error('prolog-assert', 'prolog/load.pl', '', 'directive initialization('),
    t_sys_error('prolog-assert', 'prolog/load.pl', '', 'line 2: uses assertz/1'),
    t_sys_error('prolog-assert', 'prolog/load.pl', '', 'line 4: uses assertz:').

test_sysp_include_must_stay_below_the_file :-
    t_sys_error('prolog-include-escape', 'prolog/load.pl', '', 'include(\'../../escape.pl\')').

test_sysp_include_cycle_is_refused :-
    t_sys_error('prolog-include-cycle', 'prolog/load.pl', '', 'included more than once').

test_sysp_hook_with_wrong_arity_is_refused :-
    t_sys_error('prolog-hook-arity', 'prolog/load.pl', '', 'the hook sys_quorum_policy has arity 2').

% gamma's included policy files are read: an error in one names that file.
test_sysp_included_files_are_checked :-
    t_sys('examples/systems/gamma', [], _),
    sp_files(['prolog/load.pl'], 'examples/systems/gamma', [], []),
    sp_file('examples/systems/gamma', 'prolog/load.pl', Incs, []),
    Incs == ['prolog/policies/quorum.pl', 'prolog/policies/monitoring.pl'].

test_sysp_terms :-
    sp_term(sys_a(1), f, 1, [], []),
    sp_term((sys_a(X) :- kb_entity(X, host)), f, 1, [], []),
    sp_term((:- discontiguous(sys_a/1)), f, 1, [], []),
    sp_term((:- discontiguous([sys_a/1, kb_x/1])), f, 1, [], [_]),
    sp_term((:- dynamic(sys_a/1)), f, 1, [], [_]),
    sp_term((?- true), f, 1, [], [_]),
    sp_term((sys_a --> []), f, 1, [], [_]),
    sp_term(_, f, 1, [], [_]),
    sp_term((sys_a :- open(f, write, _)), f, 1, [], [_]),
    sp_term((sys_a :- shell(ls)), f, 1, [], [_]),
    sp_term(sys_state(open), f, 1, [], []),          % data, not a call
    sp_term((:- include('a/b.pl')), 'prolog/load.pl', 1, ['prolog/a/b.pl'], []),
    sp_term((:- include('/etc/x.pl')), f, 1, [], [_]),
    sp_term((:- include(noext)), f, 1, [], [_]).

% --- profiles and thresholds ------------------------------------------------------------

test_sysp_unknown_check_is_refused :-
    t_sys_error('unknown-check', 'validation/profiles.json', '/profiles/standard/checks/1', 'must be one of').

test_sysp_looser_thresholds_are_refused :-
    D = 'threshold-looser', F = 'validation/thresholds.json',
    t_sys_error(D, F, '/thresholds/temperature', 'degraded 60 is looser than the engine limit 55'),
    t_sys_error(D, F, '/thresholds/nvme_available_spare', 'critical 5 is looser than the engine limit 10'),
    t_sys_error(D, F, '/thresholds/cpu_temperature', 'must not be beyond critical 80'),
    t_sys_error(D, F, '/thresholds/load_average', 'has no engine limit').

test_sysp_checks_of_the_profile :-
    t_sysp_manifest('examples/systems/gamma', MG),
    system_checks(MG, 'examples/systems/gamma', [monitoring]),
    t_sysp_manifest('examples/systems/delta', MD),
    system_checks(MD, 'examples/systems/delta', All),       % no `checks`: every check
    kb_check_names(All),
    t_sysp_manifest('examples/systems/beta', MB),
    system_checks(MB, 'examples/systems/beta', All).        % no profile

test_sysp_thresholds_of_the_system :-
    t_sysp_manifest('examples/systems/delta', M),
    system_thresholds(M, 'examples/systems/delta', Ts),
    Ts == [t(temperature, 50, 60), t(nvme_available_spare, 30, default)],
    t_sysp_manifest('examples/systems/gamma', MG),
    system_thresholds(MG, 'examples/systems/gamma', []).

t_sysp_manifest(Dir, M) :- sam_manifest(Dir, M).

% --- commands ------------------------------------------------------------------------------

test_sysp_system_info :-
    sam_exec(['system-info', 'examples/systems/gamma'], 0, Out, ''),
    Out == 'system_id=gamma\nprolog=prolog/load.pl\ntla_specification=\ntla_configuration=\n',
    sam_exec(['system-info', 'examples/systems/alpha'], 0, OutA, ''),
    sub_atom(OutA, _, _, _, 'tla_configuration=tla/System.cfg'),
    sam_exec(['system-info', 'examples/invalid/systems/prolog-assert'], 1, '', E),
    sub_atom(E, _, _, _, 'invalid (system)'),
    sam_exec(['system-info'], 2, '', _).

% Without a linked system (plain sam, and these tests) report and query are refused.
test_sysp_report_needs_the_system_binary :-
    sam_exec([report, 'examples/systems/delta'], 2, '', E),
    sub_atom(E, _, _, _, 'make system'),
    sam_exec([query, 'examples/systems/delta', stale], 2, '', _),
    sam_exec([query, 'examples/systems/delta', bogus], 2, '', _),
    sam_exec([query, 'examples/systems/delta', health], 2, '', _).

test_sysp_report_of_delta :-
    sam_system_command(delta, 'examples/systems/delta', json, report, 1, Out, ''),
    sub_atom(Out, 0, _, _, '{"command":"report","dir":"examples/systems/delta","profile":"full",'),
    sub_atom(Out, _, _, _, '{"check":"unknown","entity":"disk:node-01.disk1","message":"attribute smart_health is unknown"}'),
    sam_system_command(delta, 'examples/systems/delta', text, report, 1, Text, ''),
    sub_atom(Text, 0, _, _, 'examples/systems/delta: 12 finding(s), profile full'),
    kb_severity(temperature, 52, ok).               % delta's limit 50 is gone again

test_sysp_report_refuses_another_system :-
    sam_system_command(delta, 'examples/systems/gamma', text, report, 2, '', E),
    sub_atom(E, _, _, _, 'is system gamma, this binary is sam-delta').

test_sysp_report_of_an_invalid_system :-
    sam_system_command(beta, 'examples/invalid/systems/prolog-assert', text, report, 1, Out, ''),
    sub_atom(Out, _, _, _, 'invalid (system)').

test_sysp_query :-
    sam_system_command(delta, 'examples/systems/delta', text, query(failure_domain, ['service:etcd-1']), 0, Out, ''),
    Out == 'rack:lab-r1\n',
    sam_system_command(delta, 'examples/systems/delta', json, query(health, ['disk:node-01.disk1']), 0, J, ''),
    sub_atom(J, _, _, _, '"query":"health","arguments":["disk:node-01.disk1"],"results":["unknown"]'),
    sam_system_command(delta, 'examples/systems/delta', text, query(health, ['host:nope']), 2, '', E),
    sub_atom(E, _, _, _, 'unknown entity host:nope').

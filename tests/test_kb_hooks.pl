% Extension points, thresholds, checks and queries of the generic rules (issue #20:
% prolog/generic/kb_hooks.pl, kb_checks.pl, kb_health.pl) on the reference fixture.
% A test defines a hook with assertz/1 and removes it with abolish/1, so that the next
% test sees the engine defaults again. Run from the repository root.

t_hk_ref :- kb_load_file('examples/reference-infrastructure.json', []).

% t_hk_with(+Clauses, +Goal): Goal with the hook clauses defined, then undefined again.
t_hk_with(Clauses, Goal) :-
    forall(member(C, Clauses), assertz(C)),
    (   catch(Goal, E, (t_hk_clear, throw(E))) -> t_hk_clear ; t_hk_clear, fail ).

t_hk_clear :-
    forall(( kb_hook(N, A), current_predicate(N/A) ), abolish(N/A)).

t_hk_affected(Failed, Sorted) :-
    findall(S, kb_affected_by_failure(Failed, S), L),
    sort(L, Sorted).

% --- quorum policy ---------------------------------------------------------------------

test_hk_quorum_default_is_majority :-
    t_hk_ref,
    kb_quorum_policy('cluster:etcd', majority),
    t_hk_affected('host:node-01', A),
    \+ memberchk('service:k8s-control-plane', A).

% Same model, same rules: a cluster that needs all members is lost with one.
test_hk_quorum_all_changes_the_impact :-
    t_hk_ref,
    t_hk_with([sys_quorum_policy('cluster:etcd', all)],
              (   t_hk_affected('host:node-01', A),
                  memberchk('service:k8s-control-plane', A)
              )).

test_hk_quorum_any_and_majority :-
    t_hk_ref,
    Lost2 = ['service:etcd-1', 'service:etcd-2'],
    kb_quorum_lost('cluster:etcd', Lost2),
    t_hk_with([sys_quorum_policy('cluster:etcd', any)],
              (   \+ kb_quorum_lost('cluster:etcd', Lost2),
                  kb_quorum_lost('cluster:etcd', ['service:etcd-3'|Lost2])
              )).

% A hook answers only for its own keys: the other cluster keeps the default.
test_hk_hook_without_answer_keeps_the_default :-
    t_hk_ref,
    t_hk_with([sys_quorum_policy('cluster:etcd', all)],
              kb_quorum_policy('cluster:k8s', majority)).

test_hk_conflicting_answers_are_a_finding :-
    t_hk_ref,
    t_hk_with([sys_quorum_policy('cluster:etcd', all), sys_quorum_policy('cluster:etcd', any)],
              (   kb_report([], Fs),
                  Fs = [finding(policy, 'cluster:etcd', M)],
                  sub_atom(M, _, _, _, conflicting),
                  catch(( kb_quorum_policy('cluster:etcd', _), fail ),
                        error(policy_conflict(sys_quorum_policy, ['cluster:etcd'], [all, any]), _), true)
              )).

test_hk_unknown_policy_is_a_finding :-
    t_hk_ref,
    t_hk_with([sys_quorum_policy('cluster:etcd', most)],
              (   kb_report([], [finding(policy, null, M)]),
                  sub_atom(M, _, _, _, 'answers most')
              )).

% A policy error is never answered with a default: a query throws it.
test_hk_policy_error_inside_a_query_is_thrown :-
    t_hk_ref,
    t_hk_with([sys_quorum_policy('cluster:etcd', most)],
              catch(( kb_query(affected_by_failure, ['host:node-01'], _), fail ),
                    error(domain_error(quorum_policy, most), _), true)).

% --- monitoring requirement --------------------------------------------------------------

test_hk_requires_monitoring :-
    t_hk_ref,
    kb_required_monitoring_missing('service:etcd-1'),
    t_hk_with([(sys_requires_monitoring(E) :- kb_entity(E, host))],
              \+ kb_required_monitoring_missing(_)),
    kb_required_monitoring_missing('service:etcd-1').

% --- thresholds ----------------------------------------------------------------------------

test_hk_threshold_replaces_the_engine_limit :-
    kb_set_thresholds([]),
    kb_severity(temperature, 52, ok),
    kb_set_thresholds([t(temperature, 50, default)]),
    kb_severity(temperature, 52, degraded),
    kb_severity(temperature, 66, critical),
    kb_set_thresholds([t(nvme_available_spare, 30, default)]),
    kb_severity(nvme_available_spare, 25, degraded),
    kb_set_thresholds([]),
    kb_severity(nvme_available_spare, 25, ok).

test_hk_threshold_errors :-
    kb_threshold_errors(temperature, 50, 60, []),
    kb_threshold_errors(temperature, default, default, []),
    kb_threshold_errors(temperature, 56, default, [_]),
    kb_threshold_errors(temperature, default, 50, [_]),        % below the engine's degraded 55
    kb_threshold_errors(reallocated_sectors, 1, 5, []),       % a critical level where the engine has none
    kb_threshold_errors(nvme_available_spare, 30, 15, []),
    kb_threshold_errors(nvme_available_spare, 15, default, [_]),
    kb_threshold_errors(uptime, 1, 2, [_]).

% --- checks and queries -------------------------------------------------------------------

test_hk_report_checks :-
    t_hk_ref,
    kb_report([stale, unknown], Fs),
    Fs == [finding(stale, 'disk:node-03.disk0', 'attribute smart_health is stale'),
           finding(unknown, 'disk:node-01.disk1', 'attribute smart_health is unknown')],
    kb_report([], []).

test_hk_queries :-
    t_hk_ref,
    kb_query(failure_domain, ['service:etcd-3'], ['rack:lab-r2']),
    kb_query(stale, [], ['disk:node-03.disk0 smart_health']),
    kb_query(depends_on, ['service:k8s-control-plane'], D),
    memberchk('cluster:etcd', D),
    catch(( kb_query(health, ['host:nope'], _), fail ),
          error(existence_error(kb_entity, 'host:nope'), _), true).

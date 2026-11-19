% kb_checks.pl: the checks of a validation profile and the named queries of
% sam-<system> (issue #20, docs/cli.md#report, docs/cli.md#query). Both run over the
% loaded model with the system's hooks (kb_hooks.pl) and thresholds.

% kb_check_names(-Names): every check, in report order (the enum of
% schemas/profiles.schema.json).
kb_check_names([monitoring, hardware_health, stale, unknown]).

% kb_finding(+Check, -Entity, -Message): one finding of Check.
kb_finding(monitoring, E, 'must be monitored, but has no monitored_by relationship') :-
    kb_required_monitoring_missing(E).
kb_finding(hardware_health, C, M) :-
    kb_health_reason(C, Metric, Severity),
    format_to_atom(M, '~w is ~w', [Metric, Severity]).
kb_finding(stale, Id, M) :-
    kb_stale(Id, A),
    format_to_atom(M, 'attribute ~w is stale', [A]).
kb_finding(stale, C, M) :-
    kb_stale_observation(C, Metric),
    format_to_atom(M, 'observation ~w is stale', [Metric]).
kb_finding(unknown, Id, M) :-
    kb_unknown(Id, A),
    format_to_atom(M, 'attribute ~w is unknown', [A]).
kb_finding(unknown, C, M) :-
    kb_obs_state(C, Metric, unknown),
    format_to_atom(M, 'observation ~w is unknown', [Metric]).

% kb_report(+Checks, -Findings): finding(Check, Entity, Message) of the policy check
% (always first, kb_policy_findings/1) and of each of Checks, in that order, each
% check's findings sorted. A policy error inside a check is a policy finding: no check
% is ever answered with a guessed policy.
kb_report(Checks, Findings) :-
    kb_policy_findings(P),
    findall(Fs, ( member(Ch, Checks), kb_check_findings(Ch, Fs) ), Fss),
    kb_append_all([P|Fss], Findings).

kb_append_all([], []).
kb_append_all([L|Ls], All) :- kb_append_all(Ls, R), append(L, R, All).

kb_check_findings(Ch, Fs) :-
    catch(( findall(finding(Ch, E, M), kb_finding(Ch, E, M), Fs0), sort(Fs0, Fs) ),
          Error,
          kb_policy_finding(Error, Fs)).

% kb_policy_findings(-Findings): the hooks' answers that are not usable, for every key
% the generic rules ask about (each cluster for sys_quorum_policy/2).
kb_policy_findings(Findings) :-
    findall(F, ( kb_entity(C, cluster),
                 catch(( kb_quorum_policy(C, _), fail ), Error,
                       ( kb_policy_finding(Error, Fs), member(F, Fs) )) ),
            Fs0),
    sort(Fs0, Findings).

% kb_policy_finding(+Error, -Findings): a policy error as a finding; any other error
% is not a finding and is thrown on.
kb_policy_finding(error(policy_conflict(Name, Args, Vs), _), [finding(policy, E, M)]) :- !,
    kb_args_entity(Args, E),
    format_to_atom(M, '~w gives conflicting answers ~w for ~w', [Name, Vs, Args]).
kb_policy_finding(error(domain_error(quorum_policy, P), _), [finding(policy, null, M)]) :- !,
    format_to_atom(M, 'sys_quorum_policy answers ~w: expected majority, all or any', [P]).
kb_policy_finding(Error, _) :-
    throw(Error).

kb_args_entity([E|_], E) :- !.
kb_args_entity([], null).

% kb_query_name(?Name, ?Arity): the queries of sam-<system> query; Arity is the
% number of entity ids it takes.
kb_query_name(affected_by_failure, 1).
kb_query_name(failure_domain, 1).
kb_query_name(depends_on, 1).
kb_query_name(health, 1).
kb_query_name(missing_monitoring, 0).
kb_query_name(stale, 0).

% kb_query(+Name, +Ids, -Results): the sorted answers. An id the KB does not know
% throws existence_error(kb_entity, Id): no answer must not read as "none".
kb_query(Name, Ids, Results) :-
    forall(member(Id, Ids),
           (   kb_entity(Id, _) -> true
           ;   throw(error(existence_error(kb_entity, Id), kb_query/3))
           )),
    findall(R, kb_query_answer(Name, Ids, R), Rs),
    sort(Rs, Results).

kb_query_answer(affected_by_failure, [Id], S) :- kb_affected_by_failure(Id, S).
kb_query_answer(failure_domain, [Id], R) :- kb_failure_domain(Id, R).
kb_query_answer(depends_on, [Id], B) :- kb_depends_transitively(Id, B).
kb_query_answer(health, [Id], S) :- kb_health(Id, S).
kb_query_answer(missing_monitoring, [], E) :- kb_required_monitoring_missing(E).
kb_query_answer(stale, [], R) :-
    (   kb_stale(Id, A) ; kb_stale_observation(Id, A) ),
    format_to_atom(R, '~w ~w', [Id, A]).

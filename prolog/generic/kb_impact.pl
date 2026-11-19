% kb_impact.pl: failure impact (issue #5, docs/architecture/prolog-model.md).
%
% A failure spreads to everything that is contained in, runs on or depends on a
% failed entity, and to a cluster that loses its quorum. The spread is computed
% as a least fixpoint over a visited set, so cyclic dependencies terminate.

% kb_affected_by_failure(+Failed, ?Service): Service (not Failed itself) is lost
% if entity Failed fails. Throws existence_error for an id the KB does not know:
% an unknown entity must not read as "nothing is affected".
kb_affected_by_failure(Failed, Service) :-
    (   kb_entity(Failed, _)
    ->  true
    ;   throw(error(existence_error(kb_entity, Failed), kb_affected_by_failure/2))
    ),
    kb_failure_closure([Failed], Closure),
    member(Service, Closure),
    Service \== Failed,
    kb_entity(Service, service).

% kb_observed_failed(?Host): the host's `reachable` fact is a current observation
% of false. Unknown, stale or absent reachability does not qualify.
kb_observed_failed(Host) :-
    kb_host(Host),
    kb_attribute_state(Host, reachable, current(false)).

% kb_affected_by_observed_failure(?Service): lost because of the hosts that are
% observed failed. Fails if no host is observed failed.
kb_affected_by_observed_failure(Service) :-
    findall(H, kb_observed_failed(H), Hosts),
    Hosts \== [],
    kb_failure_closure(Hosts, Closure),
    member(Service, Closure),
    kb_entity(Service, service).

% kb_failure_closure(+Seeds, -Closure): sorted list of Seeds and every entity
% they take down.
kb_failure_closure(Seeds, Closure) :-
    sort(Seeds, Set),
    kb_failure_expand(Set, Closure).

kb_failure_expand(Set, Closure) :-
    findall(N, kb_newly_failed(Set, N), Ns0),
    sort(Ns0, Ns),
    (   Ns == []
    ->  Closure = Set
    ;   append(Set, Ns, Set1),
        sort(Set1, Set2),
        kb_failure_expand(Set2, Closure)
    ).

kb_newly_failed(Set, N) :-
    kb_entity(N, _),
    \+ memberchk(N, Set),
    kb_impacted_by(N, Set).

% N is lost because its container, its compute or something it needs is in Set.
kb_impacted_by(N, Set) :-
    member(Type, [hosted_by, runs_on, depends_on]),
    kb_rel(Type, N, Y),
    memberchk(Y, Set).
kb_impacted_by(N, Set) :-
    kb_quorum_lost(N, Set).

% kb_quorum_lost(+Cluster, +Failed): Cluster has lost its quorum when the members in
% Failed are too many for its policy (kb_quorum_policy/2):
%   majority  at least half are lost, so no majority is left (etcd, a Kubernetes
%             control plane); the default
%   all       every member is needed: one lost member is enough
%   any       one member is enough: lost only when all members are
kb_quorum_lost(Cluster, Failed) :-
    kb_entity(Cluster, cluster),
    findall(M, kb_rel(member_of, M, Cluster), Members),
    length(Members, Total),
    Total > 0,
    findall(M, ( member(M, Members), memberchk(M, Failed) ), Lost),
    length(Lost, NLost),
    kb_quorum_policy(Cluster, Policy),
    kb_quorum_lost_by(Policy, NLost, Total).

kb_quorum_lost_by(majority, Lost, Total) :- 2 * Lost >= Total.
kb_quorum_lost_by(all, Lost, _) :- Lost >= 1.
kb_quorum_lost_by(any, Lost, Total) :- Lost >= Total.

% kb_quorum_policy(+Cluster, -Policy): the system's sys_quorum_policy/2, else majority.
% Throws domain_error(quorum_policy, P) for an answer that is not a policy.
kb_quorum_policy(Cluster, Policy) :-
    kb_policy(sys_quorum_policy, [Cluster], P),
    (   P == none -> Policy = majority
    ;   memberchk(P, [majority, all, any]) -> Policy = P
    ;   throw(error(domain_error(quorum_policy, P), kb_quorum_policy/2))
    ).

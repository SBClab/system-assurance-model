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

% kb_quorum_lost(+Cluster, +Failed): at least half of the members of Cluster are
% in Failed, so no majority is left. Assumes every cluster needs a majority
% (etcd, a Kubernetes control plane); a cluster with other semantics needs a
% policy attribute, which the schema (1.0) does not have.
kb_quorum_lost(Cluster, Failed) :-
    kb_entity(Cluster, cluster),
    findall(M, kb_rel(member_of, M, Cluster), Members),
    length(Members, Total),
    Total > 0,
    findall(M, ( member(M, Members), memberchk(M, Failed) ), Lost),
    length(Lost, NLost),
    2 * NLost >= Total.

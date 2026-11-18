% Reference infrastructure fixtures (examples/reference-infrastructure*.json):
% valid, small, stable ids, and the deliberate observation cases are
% distinguishable. Run from the repository root.

t_ref_load(Name, Snap) :-
    atom_concat('examples/', Name, P0),
    atom_concat(P0, '.json', P),
    json_load(P, Snap).

t_ref_entities(Snap, Es) :- json_get(Snap, entities, Es).
t_ref_relationships(Snap, Rs) :- json_get(Snap, relationships, Rs).

t_ref_ids(Snap, Sorted) :-
    t_ref_entities(Snap, Es),
    findall(Id, ( member(E, Es), json_get(E, id, Id) ), Ids),
    sort(Ids, Sorted).

t_ref_entity(Snap, Id, E) :-
    t_ref_entities(Snap, Es),
    member(E, Es),
    json_get(E, id, Id),
    !.

% t_ref_fact(+Snap, +EntityId, +Attr, -Fact)
t_ref_fact(Snap, Id, Attr, Fact) :-
    t_ref_entity(Snap, Id, E),
    json_get(E, attributes, As),
    json_get(As, Attr, Fact).

t_ref_has_rel(Snap, Type, From) :-
    t_ref_relationships(Snap, Rs),
    member(R, Rs),
    json_get(R, type, Type),
    json_get(R, from, From),
    !.

% Seconds of the day of an RFC 3339 timestamp; day = the date part.
t_ref_part(Ts, Start, Len, N) :-
    sub_atom(Ts, Start, Len, _, A),
    atom_codes(A, Cs),
    number_codes(N, Cs).
t_ref_secs(Ts, Day, Secs) :-
    sub_atom(Ts, 0, 10, _, Day),
    t_ref_part(Ts, 11, 2, H),
    t_ref_part(Ts, 14, 2, M),
    t_ref_part(Ts, 17, 2, S),
    Secs is H * 3600 + M * 60 + S.

% Age of a fact's timestamp at generated_at, in seconds (same day only).
t_ref_age(Snap, Fact, Age) :-
    json_get(Snap, generated_at, Gen),
    json_get(Fact, timestamp, Ts),
    t_ref_secs(Gen, Day, G),
    t_ref_secs(Ts, Day, T),
    Age is G - T.

t_ref_fresh(Snap, Fact) :-
    json_get(Fact, collection_interval_s, I),
    t_ref_age(Snap, Fact, Age),
    Age =< 2 * I.

t_ref_stale(Snap, Fact) :-
    json_get(Fact, status, observed),
    json_get(Fact, collection_interval_s, I),
    t_ref_age(Snap, Fact, Age),
    Age > 2 * I.

t_ref_valid(Name) :-
    atom_concat('examples/', Name, P0),
    atom_concat(P0, '.json', P),
    snapshot_validate_file('schemas/infrastructure.schema.json', P, []).

test_reference_baseline_valid :- t_ref_valid('reference-infrastructure').
test_reference_failure_valid :- t_ref_valid('reference-infrastructure-failure').

% Same entities in both fixtures: ids are stable across scenarios.
test_reference_same_entity_ids :-
    t_ref_load('reference-infrastructure', A),
    t_ref_load('reference-infrastructure-failure', B),
    t_ref_ids(A, Ids),
    t_ref_ids(B, Ids).

% Small enough for automated tests (budget in issue #3).
test_reference_size_budget :-
    forall(member(N, ['reference-infrastructure', 'reference-infrastructure-failure']),
           (   t_ref_load(N, S),
               t_ref_entities(S, Es), length(Es, NE), NE =< 40,
               t_ref_relationships(S, Rs), length(Rs, NR), NR =< 100
           )).

% Required topology: three hosts, two racks (failure domains), two clusters.
test_reference_topology :-
    t_ref_load('reference-infrastructure', S),
    t_ref_ids(S, Ids),
    forall(member(I, ['host:node-01', 'host:node-02', 'host:node-03',
                      'rack:lab-r1', 'rack:lab-r2', 'cluster:k8s', 'cluster:etcd',
                      'service:postgresql-primary', 'service:postgresql-replica',
                      'service:etcd-1', 'service:etcd-2', 'service:etcd-3']),
           memberchk(I, Ids)),
    forall(member(H, ['host:node-01', 'host:node-02', 'host:node-03']),
           (   t_ref_has_rel(S, hosted_by, H),
               t_ref_has_rel(S, member_of, H),
               t_ref_has_rel(S, monitored_by, H)
           )),
    t_ref_has_rel(S, replicates_to, 'service:postgresql-primary'),
    t_ref_has_rel(S, depends_on, 'service:k8s-control-plane').

% Healthy, degraded, stale and unknown observations are mutually distinguishable.
test_reference_observation_cases :-
    t_ref_load('reference-infrastructure', S),
    % healthy: observed, fresh, value healthy
    t_ref_fact(S, 'disk:node-01.disk0', smart_health, H),
    json_get(H, status, observed), json_get(H, value, healthy), t_ref_fresh(S, H),
    % degraded: observed, fresh, value degraded
    t_ref_fact(S, 'disk:node-02.disk0', smart_health, D),
    json_get(D, status, observed), json_get(D, value, degraded), t_ref_fresh(S, D),
    % stale: reads healthy but is too old to count
    t_ref_fact(S, 'disk:node-03.disk0', smart_health, St),
    json_get(St, value, healthy), t_ref_stale(S, St),
    \+ t_ref_stale(S, H), \+ t_ref_stale(S, D),
    % unknown: no value, never a placeholder
    t_ref_fact(S, 'disk:node-01.disk1', smart_health, U),
    json_get(U, status, unknown), \+ json_get(U, value, _).

% Absent is not healthy: the replica has no monitored_by relationship.
test_reference_absent_monitoring :-
    t_ref_load('reference-infrastructure', S),
    \+ t_ref_has_rel(S, monitored_by, 'service:postgresql-replica'),
    t_ref_has_rel(S, monitored_by, 'service:postgresql-primary').

% Failure scenario: rack r1 hosts unreachable, their services unknown (not "down").
test_reference_failure_scenario :-
    t_ref_load('reference-infrastructure-failure', S),
    forall(member(H, ['host:node-01', 'host:node-02']),
           (   t_ref_fact(S, H, reachable, F),
               json_get(F, value, false), json_get(F, status, observed)
           )),
    t_ref_fact(S, 'host:node-03', reachable, F3), json_get(F3, value, true),
    forall(member(V, ['service:etcd-1', 'service:etcd-2', 'service:postgresql-primary',
                      'service:monitoring', 'service:k8s-control-plane']),
           (   t_ref_fact(S, V, state, X),
               json_get(X, status, unknown), \+ json_get(X, value, _)
           )),
    forall(member(V, ['service:etcd-3', 'service:postgresql-replica']),
           (   t_ref_fact(S, V, state, Y),
               json_get(Y, value, running)
           )).

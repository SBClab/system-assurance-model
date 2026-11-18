% Failure impact (prolog/generic/kb_impact.pl). Expected results are those in
% docs/examples/reference-infrastructure.md. Run from the repository root.

t_kbi_ref(Name) :-
    atom_concat('examples/', Name, P0),
    atom_concat(P0, '.json', P),
    kb_load_file(P, []).

t_kbi_affected(Failed, Sorted) :-
    findall(S, kb_affected_by_failure(Failed, S), L),
    sort(L, Sorted).

t_kbi_rack1_impact(['service:etcd-1', 'service:etcd-2', 'service:k8s-control-plane',
                    'service:monitoring', 'service:postgresql-primary']).

% rack lab-r1 holds 2 of 3 etcd members: quorum lost, control plane lost, primary
% and monitoring lost; the replica and etcd-3 survive
test_kbi_rack_failure_impact :-
    t_kbi_ref('reference-infrastructure'),
    t_kbi_rack1_impact(Expected),
    t_kbi_affected('rack:lab-r1', Expected),
    \+ kb_affected_by_failure('rack:lab-r1', 'service:postgresql-replica'),
    \+ kb_affected_by_failure('rack:lab-r1', 'service:etcd-3').

test_kbi_rack_failure_impact_same_on_failure_fixture :-
    t_kbi_ref('reference-infrastructure-failure'),
    t_kbi_rack1_impact(Expected),
    t_kbi_affected('rack:lab-r1', Expected).

% the other rack keeps a quorum: only its own services go
test_kbi_minority_failure_keeps_quorum :-
    t_kbi_ref('reference-infrastructure'),
    t_kbi_affected('rack:lab-r2', ['service:etcd-3', 'service:postgresql-replica']),
    t_kbi_affected('host:node-03', ['service:etcd-3', 'service:postgresql-replica']),
    t_kbi_affected('service:etcd-1', []).

test_kbi_service_and_storage_failure :-
    t_kbi_ref('reference-infrastructure'),
    t_kbi_affected('service:postgresql-primary', []),
    t_kbi_affected('storage:node-01.tank', ['service:postgresql-primary']),
    t_kbi_affected('site:lab', Services),
    length(Services, 7).

test_kbi_quorum_lost :-
    t_kbi_ref('reference-infrastructure'),
    kb_quorum_lost('cluster:etcd', ['service:etcd-1', 'service:etcd-2']),
    \+ kb_quorum_lost('cluster:etcd', ['service:etcd-1']),
    \+ kb_quorum_lost('cluster:etcd', []),
    \+ kb_quorum_lost('service:etcd-1', ['service:etcd-1']).

test_kbi_failure_closure_includes_seeds_and_clusters :-
    t_kbi_ref('reference-infrastructure'),
    kb_failure_closure(['service:etcd-2', 'service:etcd-1'], C),
    memberchk('service:etcd-1', C), memberchk('cluster:etcd', C),
    memberchk('service:k8s-control-plane', C),
    \+ memberchk('service:etcd-3', C).

% an id the KB does not know is an error, never "nothing is affected"
test_kbi_unknown_entity_throws :-
    t_kbi_ref('reference-infrastructure'),
    catch(kb_affected_by_failure('host:no-such-host', _),
          error(existence_error(kb_entity, 'host:no-such-host'), _), true).

test_kbi_cyclic_dependencies_terminate :-
    kb_reset,
    forall(member(S, [a, b, c, d]), assertz(kb_entity(S, service))),
    forall(member(X-Y, [a-b, b-a, c-a]), assertz(kb_relationship(depends_on, X, Y, declared))),
    t_kbi_affected(b, [a, c]),
    t_kbi_affected(a, [b, c]),
    t_kbi_affected(c, []),
    t_kbi_affected(d, []).

% observed failure: the failure fixture reports node-01 and node-02 unreachable
test_kbi_observed_failure_impact :-
    t_kbi_ref('reference-infrastructure-failure'),
    findall(H, kb_observed_failed(H), Hs0), sort(Hs0, Hs),
    Hs == ['host:node-01', 'host:node-02'],
    findall(S, kb_affected_by_observed_failure(S), L), sort(L, Sorted),
    t_kbi_rack1_impact(Sorted).

% reachable = true, and stale or missing reachability, are not observed failures
test_kbi_observed_failure_needs_current_false :-
    t_kbi_ref('reference-infrastructure'),
    \+ kb_observed_failed(_),
    \+ kb_affected_by_observed_failure(_).

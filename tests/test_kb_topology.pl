% Topology and dependency rules (prolog/generic/kb_topology.pl) on the reference
% fixture, plus synthetic cycles. Run from the repository root.

t_kbt_ref :- kb_load_file('examples/reference-infrastructure.json', []).

t_kbt_all(Goal, Template, Sorted) :- findall(Template, Goal, L), sort(L, Sorted).

% facts of a tiny graph, bypassing the snapshot
t_kbt_graph(Services, Edges) :-
    kb_reset,
    forall(member(S, Services), assertz(kb_entity(S, service))),
    forall(member(A-B, Edges), assertz(kb_relationship(depends_on, A, B, declared))).

test_kbt_hosts :-
    t_kbt_ref,
    t_kbt_all(kb_host(H), H, ['host:node-01', 'host:node-02', 'host:node-03']).

test_kbt_host_inventory :-
    t_kbt_ref,
    t_kbt_all(kb_host_inventory('host:node-01', T, C), T-C,
              [cpu-'cpu:node-01.cpu0', disk-'disk:node-01.disk0', disk-'disk:node-01.disk1',
               memory-'memory:node-01.mem', network_interface-'network_interface:node-01.nic0',
               storage-'storage:node-01.tank']),
    % node-02 has one disk, and nothing of node-01
    t_kbt_all(kb_host_inventory('host:node-02', disk, D), D, ['disk:node-02.disk0']).

test_kbt_located_in_is_transitive :-
    t_kbt_ref,
    t_kbt_all(kb_located_in('disk:node-01.disk0', C), C, ['host:node-01', 'rack:lab-r1', 'site:lab']),
    \+ kb_located_in('disk:node-01.disk0', 'rack:lab-r2').

test_kbt_runs_on_host :-
    t_kbt_ref,
    t_kbt_all(kb_runs_on_host('service:etcd-1', H), H, ['host:node-01']),
    % on a cluster: its member hosts
    t_kbt_all(kb_runs_on_host('service:k8s-control-plane', H), H,
              ['host:node-01', 'host:node-02', 'host:node-03']),
    t_kbt_all(kb_runs_on_host(S, 'host:node-03'), S, ['service:etcd-3', 'service:k8s-control-plane',
                                                     'service:postgresql-replica']).

test_kbt_failure_domain :-
    t_kbt_ref,
    t_kbt_all(kb_failure_domain('service:etcd-1', R), R, ['rack:lab-r1']),
    t_kbt_all(kb_failure_domain('service:etcd-3', R), R, ['rack:lab-r2']),
    t_kbt_all(kb_failure_domain('disk:node-03.disk0', R), R, ['rack:lab-r2']),
    % spread over both racks
    t_kbt_all(kb_failure_domain('service:k8s-control-plane', R), R, ['rack:lab-r1', 'rack:lab-r2']).

test_kbt_failure_domain_members :-
    t_kbt_ref,
    t_kbt_all(( kb_failure_domain(S, 'rack:lab-r2'), kb_entity(S, service) ), S,
              ['service:etcd-3', 'service:k8s-control-plane', 'service:postgresql-replica']).

% no recorded rack means unknown, so no answer (not an empty "domain")
test_kbt_failure_domain_unknown_entity_has_no_answer :-
    t_kbt_ref,
    \+ kb_failure_domain('network:lab-lan', _),
    \+ kb_failure_domain('service:does-not-exist', _).

test_kbt_dependencies_direct_and_transitive :-
    t_kbt_ref,
    t_kbt_all(kb_depends_on('service:k8s-control-plane', B), B, ['cluster:etcd']),
    t_kbt_all(kb_depends_transitively('service:postgresql-primary', B), B, ['storage:node-01.tank']),
    \+ kb_depends_transitively('service:postgresql-replica', 'storage:node-01.tank').

test_kbt_transitive_chain :-
    t_kbt_graph([a, b, c, d], [a-b, b-c, c-d]),
    t_kbt_all(kb_depends_transitively(a, X), X, [b, c, d]),
    t_kbt_all(kb_depends_transitively(X, d), X, [a, b, c]),
    \+ kb_depends_transitively(d, _).

% cycles terminate; on a cycle a node depends on itself
test_kbt_cycle_terminates :-
    t_kbt_graph([a, b, c, e], [a-b, b-c, c-a, e-a]),
    t_kbt_all(kb_depends_transitively(a, X), X, [a, b, c]),
    t_kbt_all(kb_depends_transitively(e, X), X, [a, b, c]),
    \+ kb_depends_transitively(a, e).

test_kbt_self_dependency_terminates :-
    t_kbt_graph([a], [a-a]),
    t_kbt_all(kb_depends_transitively(a, X), X, [a]).

% a relationship recorded as unknown asserts nothing; absent is no evidence either
test_kbt_unknown_relationship_is_not_asserted :-
    t_kbt_graph([a, b], []),
    assertz(kb_relationship(depends_on, a, b, unknown)),
    \+ kb_depends_on(a, b),
    \+ kb_depends_transitively(a, b),
    kb_unknown_relationship(depends_on, a, b).

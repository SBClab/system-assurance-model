% Unknown, stale and missing information (prolog/generic/kb_observation.pl).
% Cases: docs/examples/reference-infrastructure.md. Run from the repository root.

t_kbo_ref(Name) :-
    atom_concat('examples/', Name, P0),
    atom_concat(P0, '.json', P),
    kb_load_file(P, []).

t_kbo_all(Goal, Template, Sorted) :- findall(Template, Goal, L), sort(L, Sorted).

test_kbo_healthy_degraded_stale_unknown_absent :-
    t_kbo_ref('reference-infrastructure'),
    kb_attribute_state('disk:node-01.disk0', smart_health, current(healthy)),
    kb_attribute_state('disk:node-02.disk0', smart_health, current(degraded)),
    kb_attribute_state('disk:node-03.disk0', smart_health, stale(healthy)),
    kb_attribute_state('disk:node-01.disk1', smart_health, unknown),
    kb_attribute_state('service:postgresql-replica', smart_health, absent),
    kb_attribute_state('disk:no-such-disk', smart_health, absent).

% only a current observation of the healthy value is healthy
test_kbo_only_current_healthy_counts :-
    t_kbo_ref('reference-infrastructure'),
    kb_healthy('disk:node-01.disk0', smart_health),
    \+ kb_healthy('disk:node-02.disk0', smart_health),
    \+ kb_healthy('disk:node-03.disk0', smart_health),
    \+ kb_healthy('disk:node-01.disk1', smart_health),
    \+ kb_healthy('service:postgresql-replica', smart_health),
    t_kbo_all(kb_healthy(Id, smart_health), Id, ['disk:node-01.disk0']).

test_kbo_stale_and_unknown_listings :-
    t_kbo_ref('reference-infrastructure'),
    t_kbo_all(kb_stale(Id, Attr), Id-Attr, ['disk:node-03.disk0'-smart_health]),
    t_kbo_all(kb_unknown(Id, Attr), Id-Attr, ['disk:node-01.disk1'-smart_health]).

% staleness is measured against the snapshot's generated_at (12:30 here): the
% disks collected at 12:29 are current, the one from 09:00 is stale
test_kbo_staleness_follows_snapshot_time :-
    t_kbo_ref('reference-infrastructure-failure'),
    t_kbo_all(kb_stale(Id, smart_health), Id, ['disk:node-03.disk0']),
    t_kbo_all(kb_healthy(Id, smart_health), Id, ['disk:node-01.disk0']).

% false is a value; unknown is not: they differ and neither is healthy
test_kbo_unknown_differs_from_false :-
    t_kbo_ref('reference-infrastructure-failure'),
    kb_attribute_state('host:node-01', reachable, current(false)),
    kb_attribute_state('host:node-03', reachable, current(true)),
    kb_attribute_state('service:etcd-1', state, unknown),
    kb_attribute_state('service:postgresql-primary', state, unknown),
    kb_attribute_state('service:etcd-3', state, current(running)),
    \+ kb_healthy('service:etcd-1', state).

% a fact with no collection interval has no staleness threshold
test_kbo_no_interval_is_never_stale :-
    t_kbo_ref('reference-infrastructure'),
    kb_attribute_state('cpu:node-01.cpu0', cores, current(8)),
    \+ kb_stale('cpu:node-01.cpu0', cores).

test_kbo_missing_monitoring :-
    t_kbo_ref('reference-infrastructure'),
    kb_missing_monitoring('service:postgresql-replica'),
    \+ kb_missing_monitoring('service:postgresql-primary'),
    \+ kb_missing_monitoring('host:node-01'),
    \+ kb_missing_monitoring('cluster:etcd'),
    % only entity types that can be monitored are reported
    \+ kb_missing_monitoring('disk:node-01.disk0'),
    \+ kb_missing_monitoring('rack:lab-r1').

% a monitored_by relationship recorded as unknown does not count as monitoring
test_kbo_unknown_monitoring_is_missing :-
    kb_reset,
    assertz(kb_entity('service:a', service)),
    assertz(kb_entity('service:m', service)),
    assertz(kb_relationship(monitored_by, 'service:a', 'service:m', unknown)),
    kb_missing_monitoring('service:a'),
    retractall(kb_relationship(_, _, _, _)),
    assertz(kb_relationship(monitored_by, 'service:a', 'service:m', declared)),
    \+ kb_missing_monitoring('service:a').

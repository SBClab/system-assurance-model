% Snapshot-to-Prolog adapter (src/kb_load.pl). Run from the repository root.

t_kb_ref(Name) :-
    atom_concat('examples/', Name, P0),
    atom_concat(P0, '.json', P),
    kb_load_file(P, []).

t_kb_count(Goal, N) :- findall(x, Goal, L), length(L, N).

test_kb_epoch_matches_unix_time :-
    kb_epoch('1970-01-01T00:00:00Z', 0),
    kb_epoch('2000-03-01T00:00:01Z', 951868801),
    kb_epoch('2024-02-29T23:59:59Z', 1709251199),
    kb_epoch('2026-11-17T12:00:00Z', 1794916800),
    kb_epoch('2026-11-17T12:00:00.250Z', 1794916800).

test_kb_load_reference_keeps_every_entity_and_relationship :-
    t_kb_ref('reference-infrastructure'),
    t_kb_count(kb_entity(_, _), 32),
    t_kb_count(kb_relationship(_, _, _, _), 47),
    kb_snapshot_time(1794916800).

% ids are kept verbatim as atoms; relationship direction and type are kept
test_kb_load_keeps_identity_and_relationship_semantics :-
    t_kb_ref('reference-infrastructure'),
    kb_entity('service:postgresql-primary', service),
    kb_entity('disk:node-01.disk0', disk),
    kb_relationship(runs_on, 'service:postgresql-primary', 'host:node-01', declared),
    \+ kb_relationship(runs_on, 'host:node-01', 'service:postgresql-primary', _),
    kb_relationship(replicates_to, 'service:postgresql-primary', 'service:postgresql-replica', _).

% a known fact keeps value, status, time and interval; an unknown fact has no value
test_kb_load_facts_known_and_unknown :-
    t_kb_ref('reference-infrastructure'),
    kb_attr('disk:node-02.disk0', smart_health, degraded, observed, _, 300),
    kb_attr('cpu:node-01.cpu0', cores, 8, declared, _, none),
    kb_attr_unknown('disk:node-01.disk1', smart_health, _),
    \+ kb_attr('disk:node-01.disk1', smart_health, _, _, _, _).

test_kb_load_replaces_previous_snapshot :-
    t_kb_ref('reference-infrastructure'),
    t_kb_ref('reference-infrastructure-failure'),
    t_kb_count(kb_entity(_, _), 32),
    kb_snapshot_time(1794918600),
    kb_attr('host:node-01', reachable, false, observed, _, 300).

% invalid input is reported and leaves nothing behind to reason over
test_kb_load_invalid_snapshot_loads_nothing :-
    t_kb_ref('reference-infrastructure'),
    kb_load_file('examples/invalid/duplicate-id.json', Errors),
    Errors \== [],
    \+ kb_entity(_, _),
    \+ kb_snapshot_time(_).

test_kb_load_not_json_throws :-
    catch(kb_load_file('examples/invalid/malformed.json', _), error(json_syntax_error(_), _), true),
    \+ kb_entity(_, _).

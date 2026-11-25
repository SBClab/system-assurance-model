% Semantic checks (snapshot.pl) on top of schema validation.

t_ent(Id, Type, Atom) :-
    format_to_atom(Atom,
        '{"id":"~w","type":"~w","status":"declared","source":"t","timestamp":"2026-11-17T10:00:00Z","provenance":"t"}',
        [Id, Type]).

t_relation(Type, From, To, Atom) :-
    format_to_atom(Atom,
        '{"type":"~w","from":"~w","to":"~w","status":"declared","source":"t","timestamp":"2026-11-17T10:00:00Z","provenance":"t"}',
        [Type, From, To]).

t_join([], '').
t_join([A], A) :- !.
t_join([A|T], R) :- t_join(T, R0), atom_concat(A, ',', A1), atom_concat(A1, R0, R).

% t_snapshot_errors(+Version, +Entities, +Relationships, -Errors)
t_snapshot_errors(Version, Ents, Rels, Errors) :-
    t_join(Ents, E), t_join(Rels, R),
    format_to_atom(Atom,
        '{"schema_version":"~w","snapshot_id":"t","generated_at":"2026-11-17T10:00:00Z","entities":[~w],"relationships":[~w]}',
        [Version, E, R]),
    json_load('schemas/infrastructure.schema.json', Schema),
    from_json(Atom, Snap),
    snapshot_validate(Schema, Snap, Errors).

t_ok(Ents, Rels) :- t_snapshot_errors('1.0', Ents, Rels, []).

t_error_at(Ents, Rels, Path) :-
    t_snapshot_errors('1.0', Ents, Rels, Es), memberchk(error(Path, _), Es).

test_snapshot_example_file_is_valid :-
    snapshot_validate_file('schemas/infrastructure.schema.json',
                           'examples/minimal-snapshot.json', []).

test_snapshot_accepts_valid_relationships :-
    t_ent('host:a', host, H), t_ent('rack:r', rack, R), t_ent('service:s', service, S),
    t_relation(hosted_by, 'host:a', 'rack:r', R1),
    t_relation(runs_on, 'service:s', 'host:a', R2),
    t_ok([H, R, S], [R1, R2]).

test_snapshot_accepts_empty :- t_ok([], []).

test_snapshot_rejects_dangling_reference :-
    t_ent('host:a', host, H),
    t_relation(depends_on, 'host:a', 'service:missing', R),
    t_error_at([H], [R], '/relationships/0/to').

test_snapshot_rejects_dangling_source :-
    t_ent('host:a', host, H),
    t_relation(monitored_by, 'service:missing', 'host:a', R),
    t_error_at([H], [R], '/relationships/0/from').

test_snapshot_rejects_duplicate_id :-
    t_ent('host:a', host, H1), t_ent('host:a', host, H2),
    t_error_at([H1, H2], [], '/entities/1/id').

test_snapshot_rejects_id_prefix_not_matching_type :-
    t_ent('host:a', disk, D),
    t_error_at([D], [], '/entities/0/id').

test_snapshot_rejects_relationship_endpoint_type :-
    t_ent('service:a', service, A), t_ent('service:b', service, B),
    t_relation(hosted_by, 'service:a', 'service:b', R),
    t_error_at([A, B], [R], '/relationships/0/from').

test_snapshot_rejects_relationship_target_type :-
    t_ent('service:a', service, A), t_ent('disk:d', disk, D),
    t_relation(runs_on, 'service:a', 'disk:d', R),
    t_error_at([A, D], [R], '/relationships/0/to').

test_snapshot_accepts_storage_mapping :-
    t_ent('disk:d', disk, D), t_ent('storage:pool', storage, P), t_ent('storage:ds', storage, S),
    t_ent('service:zfs', service, Z), t_ent('service:jail', service, J),
    t_relation(member_of, 'disk:d', 'storage:pool', R1),
    t_relation(hosted_by, 'storage:ds', 'storage:pool', R2),
    t_relation(depends_on, 'storage:pool', 'service:zfs', R3),
    t_relation(depends_on, 'service:jail', 'storage:ds', R4),
    t_ok([D, P, S, Z, J], [R1, R2, R3, R4]).

test_snapshot_rejects_service_in_pool :-
    t_ent('service:a', service, A), t_ent('storage:p', storage, P),
    t_relation(hosted_by, 'service:a', 'storage:p', R),
    t_error_at([A, P], [R], '/relationships/0/from').

test_snapshot_rejects_newer_minor_version :-
    t_snapshot_errors('1.2', [], [], Es), memberchk(error('/schema_version', _), Es).

test_snapshot_schema_errors_come_first :-
    t_snapshot_errors('2.0', [], [], Es), memberchk(error('/schema_version', _), Es).

test_snapshot_reports_all_errors :-
    t_ent('host:a', host, H1), t_ent('host:a', host, H2),
    t_relation(runs_on, 'service:x', 'host:a', R),
    t_snapshot_errors('1.0', [H1, H2], [R], Es),
    length(Es, N), N >= 2.

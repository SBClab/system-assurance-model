% snapshot.pl: validation of canonical infrastructure snapshots.
%
% Two layers (see docs/architecture/canonical-model.md):
%   1. structure: schemas/infrastructure.schema.json via jsonschema.pl
%   2. semantics: what a schema cannot express (identifier uniqueness and
%      prefix, references between entities, relationship endpoint types,
%      schema version compatibility)

% Newest schema version this engine understands (major, minor).
snapshot_supported_version(1, 1).

snapshot_entity_type(site).
snapshot_entity_type(rack).
snapshot_entity_type(host).
snapshot_entity_type(cpu).
snapshot_entity_type(memory).
snapshot_entity_type(disk).
snapshot_entity_type(network_interface).
snapshot_entity_type(network).
snapshot_entity_type(cluster).
snapshot_entity_type(service).
snapshot_entity_type(storage).

% snapshot_endpoints(+Relationship, -FromTypes, -ToTypes): allowed entity
% types at each end of a relationship.
snapshot_endpoints(runs_on, [service], [host, cluster]).
snapshot_endpoints(hosted_by, [host, rack, cpu, memory, disk, network_interface, storage],
                   [host, rack, site, storage]).
snapshot_endpoints(connected_to, [host, network_interface, network],
                   [host, network_interface, network]).
snapshot_endpoints(depends_on, [service, cluster, storage],
                   [service, cluster, storage, network, host]).
snapshot_endpoints(replicates_to, [service, storage], [service, storage]).
snapshot_endpoints(member_of, [host, service, disk, storage], [cluster, storage]).
snapshot_endpoints(monitored_by, [host, service, cluster, storage, network], [service]).

% snapshot_validate_file(+SchemaFile, +SnapshotFile, -Errors)
snapshot_validate_file(SchemaFile, SnapshotFile, Errors) :-
    json_load(SchemaFile, Schema),
    json_load(SnapshotFile, Snapshot),
    snapshot_validate(Schema, Snapshot, Errors).

% snapshot_validate(+Schema, +Snapshot, -Errors): structural errors, or, if
% the structure is valid, semantic errors. Errors == [] means valid.
snapshot_validate(Schema, Snapshot, Errors) :-
    schema_validate(Schema, Snapshot, SchemaErrors),
    (   SchemaErrors == []
    ->  snapshot_semantic_errors(Snapshot, Errors)
    ;   Errors = SchemaErrors
    ).

snapshot_semantic_errors(Snap, Errors) :-
    json_get(Snap, schema_version, Version),
    json_get(Snap, entities, Entities),
    json_get(Snap, relationships, Rels),
    snapshot_version_errors(Version, E0),
    snapshot_entity_errors(Entities, 0, [], E1),
    snapshot_index(Entities, Index),
    snapshot_rel_errors(Rels, 0, Index, E2),
    (   json_get(Snap, observations, Obs)
    ->  snapshot_observation_errors(Version, Obs, Index, E3)
    ;   E3 = []
    ),
    append(E0, E1, E01),
    append(E01, E2, E012),
    append(E012, E3, Errors).

snapshot_version_errors(Version, Errors) :-
    atom_codes(Version, Cs),
    append(MajorCs, [46|MinorCs], Cs), !,
    number_codes(Major, MajorCs),
    number_codes(Minor, MinorCs),
    snapshot_supported_version(SMajor, SMinor),
    (   Major =\= SMajor
    ->  format_to_atom(M, 'unsupported schema major version ~w; this engine supports ~w.x',
                       [Version, SMajor]),
        Errors = [error('/schema_version', M)]
    ;   Minor > SMinor
    ->  format_to_atom(M, 'snapshot uses newer schema version ~w; this engine supports up to ~w.~w',
                       [Version, SMajor, SMinor]),
        Errors = [error('/schema_version', M)]
    ;   Errors = []
    ).

% Entity ids must be unique and carry their type as prefix ("host:node-01").
snapshot_entity_errors([], _, _, []).
snapshot_entity_errors([E|T], N, Seen, Errors) :-
    json_get(E, id, Id),
    json_get(E, type, Type),
    format_to_atom(P, '/entities/~w/id', [N]),
    (   memberchk(Id, Seen)
    ->  format_to_atom(M1, 'entity id ~w is used more than once', [Id]),
        E1 = [error(P, M1)]
    ;   E1 = []
    ),
    (   atom_concat(Type, ':', Prefix), atom_concat(Prefix, _, Id)
    ->  E2 = []
    ;   format_to_atom(M2, 'entity id ~w must start with its type, expected ~w:', [Id, Type]),
        E2 = [error(P, M2)]
    ),
    N1 is N + 1,
    snapshot_entity_errors(T, N1, [Id|Seen], Rest),
    append(E1, E2, E12),
    append(E12, Rest, Errors).

snapshot_index([], []).
snapshot_index([E|T], [Id-Type|R]) :-
    json_get(E, id, Id),
    json_get(E, type, Type),
    snapshot_index(T, R).

% Relationship endpoints must exist and have an allowed type.
snapshot_rel_errors([], _, _, []).
snapshot_rel_errors([R|T], N, Index, Errors) :-
    json_get(R, type, Rel),
    json_get(R, from, From),
    json_get(R, to, To),
    format_to_atom(L, '~w ~w -> ~w', [Rel, From, To]),
    format_to_atom(Pf, '/relationships/~w/from', [N]),
    format_to_atom(Pt, '/relationships/~w/to', [N]),
    snapshot_end_errors(L, From, Pf, Index, FromType, E1),
    snapshot_end_errors(L, To, Pt, Index, ToType, E2),
    (   nonvar(FromType), nonvar(ToType)
    ->  snapshot_endpoints(Rel, FromTypes, ToTypes),
        snapshot_type_error(L, from, FromType, FromTypes, Pf, E3),
        snapshot_type_error(L, to, ToType, ToTypes, Pt, E4)
    ;   E3 = [], E4 = []
    ),
    N1 is N + 1,
    snapshot_rel_errors(T, N1, Index, Rest),
    append(E1, E2, E12),
    append(E12, E3, E123),
    append(E123, E4, E1234),
    append(E1234, Rest, Errors).

% FromType/ToType stay unbound when the entity does not exist.
snapshot_end_errors(L, Id, P, Index, Type, Errors) :-

    (   memberchk(Id-Type0, Index)
    ->  Type = Type0, Errors = []
    ;   format_to_atom(M, 'relationship ~w references unknown entity ~w', [L, Id]),
        Errors = [error(P, M)]
    ).

snapshot_type_error(L, End, Type, Allowed, P, Errors) :-

    (   memberchk(Type, Allowed)
    ->  Errors = []
    ;   format_to_atom(M, 'relationship ~w: ~w entity of type ~w is not allowed, expected one of ~w',
                       [L, End, Type, Allowed]),
        Errors = [error(P, M)]
    ).

% --- observations (schema 1.1, src/telemetry.pl) ------------------------------------

% An observation needs schema 1.1; its metric must be in the registry with the
% component type, unit and value type of the registry; host and component must exist.
snapshot_observation_errors(Version, Obs, Index, Errors) :-
    (   Obs == []
    ->  Errors = []
    ;   snapshot_version_minor(Version, Minor), Minor >= 1
    ->  snapshot_obs_errors(Obs, 0, Index, Errors)
    ;   format_to_atom(M, 'observations need schema version 1.1 or later, the snapshot declares ~w', [Version]),
        Errors = [error('/observations', M)]
    ).

snapshot_version_minor(Version, Minor) :-
    atom_codes(Version, Cs),
    append(_, [46|MinorCs], Cs), !,
    number_codes(Minor, MinorCs).

snapshot_obs_errors([], _, _, []).
snapshot_obs_errors([O|T], N, Index, Errors) :-
    format_to_atom(P, '/observations/~w', [N]),
    json_get(O, host_id, Host),
    json_get(O, component_id, Comp),
    json_get(O, metric, Metric),
    json_get(O, status, Status),
    snapshot_obs_target(Host, Comp, Metric, P, Index, E1),
    snapshot_obs_value(Metric, Status, O, P, E2),
    N1 is N + 1,
    snapshot_obs_errors(T, N1, Index, Rest),
    append(E1, E2, E12),
    append(E12, Rest, Errors).

snapshot_obs_target(Host, Comp, Metric, P, Index, Errors) :-
    (   memberchk(Host-host, Index) -> E1 = []
    ;   format_to_atom(M1, 'host_id ~w is not a host of the snapshot', [Host]),
        atom_concat(P, '/host_id', P1), E1 = [error(P1, M1)]
    ),
    (   telemetry_metric(Metric, Type, _, _, _)
    ->  (   memberchk(Comp-Type, Index) -> E2 = []
        ;   memberchk(Comp-Other, Index)
        ->  format_to_atom(M2, 'metric ~w is measured on a ~w, not on ~w (a ~w)', [Metric, Type, Comp, Other]),
            atom_concat(P, '/component_id', P2), E2 = [error(P2, M2)]
        ;   format_to_atom(M2, 'component_id ~w is not an entity of the snapshot', [Comp]),
            atom_concat(P, '/component_id', P2), E2 = [error(P2, M2)]
        )
    ;   format_to_atom(M2, 'unknown metric ~w (see src/telemetry.pl)', [Metric]),
        atom_concat(P, '/metric', P2), E2 = [error(P2, M2)]
    ),
    append(E1, E2, Errors).

% unit and value type of the registry; an unknown observation has no value
snapshot_obs_value(Metric, Status, O, P, Errors) :-
    (   telemetry_metric(Metric, _, Unit, Type, _)
    ->  (   json_get(O, unit, U), U \== Unit
        ->  format_to_atom(M1, 'metric ~w is measured in ~w, not ~w', [Metric, Unit, U]),
            atom_concat(P, '/unit', P1), E1 = [error(P1, M1)]
        ;   E1 = []
        ),
        (   Status \== unknown, json_get(O, value, V), \+ telemetry_value_ok(Type, V)
        ->  format_to_atom(M2, 'metric ~w has value type ~w', [Metric, Type]),
            atom_concat(P, '/value', P2), E2 = [error(P2, M2)]
        ;   E2 = []
        ),
        append(E1, E2, Errors)
    ;   Errors = []
    ).

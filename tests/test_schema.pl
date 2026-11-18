% Schema tests: schemas/infrastructure.schema.json against positive and
% negative documents. Run from the repository root.

t_schema(S) :- json_load('schemas/infrastructure.schema.json', S).

t_errors(Ref, Atom, Es) :-
    t_schema(S), from_json(Atom, J),
    schema_validate_ref(S, Ref, J, Es).

t_accepts(Ref, Atom) :- t_errors(Ref, Atom, []).
t_rejects(Ref, Atom) :- t_errors(Ref, Atom, Es), Es \== [].

t_rejects_at(Ref, Atom, Path) :-
    t_errors(Ref, Atom, Es), memberchk(error(Path, _), Es).

t_meta('"source":"t","timestamp":"2026-11-17T10:00:00Z","provenance":"t"').

t_fact(Status, Value, Atom) :-
    t_meta(M),
    format_to_atom(Atom, '{"status":"~w",~w~w}', [Status, Value, M]).

t_entity(Id, Type, Atom) :-
    t_meta(M),
    format_to_atom(Atom, '{"id":"~w","type":"~w","status":"declared",~w}', [Id, Type, M]).

t_rel(Type, From, To, Atom) :-
    t_meta(M),
    format_to_atom(Atom, '{"type":"~w","from":"~w","to":"~w","status":"declared",~w}',
                   [Type, From, To, M]).

% --- positive ---

test_schema_accepts_example_snapshot :-
    t_schema(S), json_load('examples/minimal-snapshot.json', J),
    schema_validate(S, J, []).

test_schema_accepts_known_fact :-
    t_fact(observed, '"value":42,', A), t_accepts('#/$defs/fact', A).

test_schema_accepts_unknown_fact_without_value :-
    t_fact(unknown, '', A), t_accepts('#/$defs/fact', A).

test_schema_accepts_every_entity_type :-
    forall(snapshot_entity_type(T),
           ( t_entity('x:y', T, A), t_accepts('#/$defs/entity', A) )).

test_schema_accepts_every_relationship_type :-
    forall(snapshot_endpoints(R, _, _),
           ( t_rel(R, 'host:a', 'host:b', A), t_accepts('#/$defs/relationship', A) )).

% --- negative: observations ---

test_schema_rejects_known_fact_without_value :-
    t_fact(observed, '', A), t_rejects('#/$defs/fact', A).

test_schema_rejects_unknown_fact_with_value :-
    t_fact(unknown, '"value":0,', A), t_rejects('#/$defs/fact', A).

test_schema_rejects_null_value :-
    t_fact(observed, '"value":null,', A), t_rejects('#/$defs/fact', A).

test_schema_rejects_fact_without_provenance :-
    t_rejects('#/$defs/fact',
              '{"status":"observed","value":1,"source":"t","timestamp":"2026-11-17T10:00:00Z"}').

test_schema_rejects_fact_without_timestamp :-
    t_rejects('#/$defs/fact',
              '{"status":"observed","value":1,"source":"t","provenance":"t"}').

test_schema_rejects_fact_without_source :-
    t_rejects('#/$defs/fact',
              '{"status":"observed","value":1,"timestamp":"2026-11-17T10:00:00Z","provenance":"t"}').

test_schema_rejects_bad_timestamp :-
    t_rejects('#/$defs/fact',
              '{"status":"observed","value":1,"source":"t","timestamp":"yesterday","provenance":"t"}'),
    t_rejects('#/$defs/fact',
              '{"status":"observed","value":1,"source":"t","timestamp":"2026-11-17 10:00:00","provenance":"t"}').

test_schema_rejects_unknown_status :-
    t_fact(healthy, '"value":1,', A), t_rejects('#/$defs/fact', A).

test_schema_rejects_extra_fact_property :-
    t_fact(observed, '"value":1,"note":"x",', A), t_rejects('#/$defs/fact', A).

test_schema_rejects_zero_collection_interval :-
    t_fact(observed, '"value":1,"collection_interval_s":0,', A), t_rejects('#/$defs/fact', A).

test_schema_rejects_invented_quality :-
    t_fact(observed, '"value":1,"quality":"perfect",', A), t_rejects('#/$defs/fact', A).

% --- negative: entities and relationships ---

test_schema_rejects_uppercase_entity_id :-
    t_entity('Host:a', host, A), t_rejects_at('#/$defs/entity', A, '/id').

test_schema_rejects_entity_id_without_prefix :-
    t_entity(node01, host, A), t_rejects_at('#/$defs/entity', A, '/id').

test_schema_rejects_unknown_entity_type :-
    t_entity('toaster:a', toaster, A), t_rejects_at('#/$defs/entity', A, '/type').

test_schema_rejects_entity_without_provenance :-
    t_rejects('#/$defs/entity',
              '{"id":"host:a","type":"host","status":"declared","source":"t","timestamp":"2026-11-17T10:00:00Z"}').

test_schema_rejects_unknown_relationship_type :-
    t_rel(likes, 'host:a', 'host:b', A), t_rejects_at('#/$defs/relationship', A, '/type').

test_schema_rejects_relationship_without_target :-
    t_rejects('#/$defs/relationship',
              '{"type":"runs_on","from":"service:a","status":"declared","source":"t","timestamp":"2026-11-17T10:00:00Z","provenance":"t"}').

test_schema_rejects_malformed_relationship_endpoint :-
    t_rel(runs_on, 'service:a', 'not an id', A), t_rejects_at('#/$defs/relationship', A, '/to').

% --- negative: snapshot ---

test_schema_rejects_missing_entities :-
    t_schema(S), json_load('examples/minimal-snapshot.json', J0),
    json_del(J0, entities, J),
    schema_validate(S, J, Es), memberchk(error('', _), Es).

test_schema_rejects_other_major_version :-
    t_schema(S), json_load('examples/minimal-snapshot.json', J0),
    json_put(J0, schema_version, '2.0', J),
    schema_validate(S, J, Es), memberchk(error('/schema_version', _), Es).

test_schema_rejects_unknown_top_level_property :-
    t_schema(S), json_load('examples/minimal-snapshot.json', J0),
    json_put(J0, extra, true, J),
    schema_validate(S, J, Es), memberchk(error('/extra', _), Es).

% --- validator ---

test_schema_unsupported_keyword_is_an_error :-
    from_json('{"uniqueItems": true}', Schema),
    catch(( schema_validate(Schema, [], _), fail ),
          error(unsupported_schema_keyword(uniqueItems), _), true).

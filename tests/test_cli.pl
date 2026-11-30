% CLI tests (src/sam.pl, docs/cli.md): sam_exec/4 on the example fixtures.
% Run from the repository root.

t_cli(Args, Code, Out, Err) :- sam_exec(Args, Code, Out, Err).

t_cli_validate(Sub, File, Code, Out) :-
    t_cli([validate, Sub, File], Code, Out, '').

t_cli_has(Out, Part) :- sub_atom(Out, _, _, _, Part), !.

t_cli_codes(File, Cs) :-
    open(File, read, S),
    t_cli_read(S, Cs),
    close(S).
t_cli_read(S, Cs) :-
    get_code(S, C),
    (   C == -1 -> Cs = [] ; Cs = [C|T], t_cli_read(S, T) ).

% --- valid input ---------------------------------------------------------

test_cli_valid_fixtures_pass :-
    forall(( member(F, ['examples/minimal-snapshot.json',
                        'examples/reference-infrastructure.json',
                        'examples/reference-infrastructure-failure.json']),
             member(Sub, [schema, model]) ),
           (   t_cli_validate(Sub, F, 0, Out),
               t_cli_has(Out, ': valid (')
           )).

% --- invalid input -------------------------------------------------------

test_cli_detects_duplicate_ids :-
    t_cli_validate(model, 'examples/invalid/duplicate-id.json', 1, Out),
    t_cli_has(Out, '/entities/1/id'),
    t_cli_has(Out, 'host:a is used more than once').

test_cli_detects_dangling_relationship :-
    t_cli_validate(model, 'examples/invalid/dangling-relationship.json', 1, Out),
    t_cli_has(Out, '/relationships/1/to'),
    t_cli_has(Out, 'unknown entity service:missing'),
    t_cli_has(Out, '[entity service:s]').

test_cli_detects_bad_endpoint_type :-
    t_cli_validate(model, 'examples/invalid/bad-endpoint-type.json', 1, Out),
    t_cli_has(Out, '/relationships/0/from'),
    t_cli_has(Out, 'not allowed').

test_cli_detects_newer_schema_version :-
    t_cli_validate(model, 'examples/invalid/newer-schema-version.json', 1, Out),
    t_cli_has(Out, 'newer schema version').

test_cli_reports_structural_errors_with_entity :-
    t_cli_validate(schema, 'examples/invalid/unknown-entity-type.json', 1, Out),
    t_cli_has(Out, '/entities/1/type'),
    t_cli_has(Out, '[entity toaster:a]').

% `schema` checks structure only; `model` adds the semantic layer.
test_cli_schema_is_structure_only :-
    t_cli_validate(schema, 'examples/invalid/duplicate-id.json', 0, _),
    t_cli_validate(schema, 'examples/invalid/dangling-relationship.json', 0, _),
    t_cli_validate(model, 'examples/invalid/duplicate-id.json', 1, _).

test_cli_malformed_json_is_invalid :-
    t_cli_validate(model, 'examples/invalid/malformed.json', 1, Out),
    t_cli_has(Out, '(document): file is not valid JSON').

% --- JSON output ---------------------------------------------------------

test_cli_json_output_is_stable :-
    t_cli([validate, model, 'examples/invalid/dangling-relationship.json', '--format', json],
          1, Out, ''),
    Out == '{"valid":false,"command":"model","file":"examples/invalid/dangling-relationship.json","errors":[{"path":"/relationships/1/to","message":"relationship depends_on service:s -> service:missing references unknown entity service:missing","entity":"service:s"}]}\n'.

test_cli_json_valid_output :-
    t_cli([validate, model, 'examples/minimal-snapshot.json', '--format', json], 0, Out, ''),
    Out == '{"valid":true,"command":"model","file":"examples/minimal-snapshot.json","errors":[]}\n'.

test_cli_json_output_is_parseable :-
    t_cli([validate, model, 'examples/invalid/malformed.json', '--format', json], 1, Out, ''),
    from_json(Out, J),
    json_get(J, valid, false),
    json_get(J, errors, [E]),
    json_get(E, path, ''),
    json_get(E, entity, null).

% --- usage and I/O errors: exit code 2 -----------------------------------

test_cli_usage_errors :-
    t_cli([], 2, '', U), t_cli_has(U, 'usage: sam'),
    t_cli([validate], 2, '', _),
    t_cli([validate, bogus, 'examples/minimal-snapshot.json'], 2, '', _),
    t_cli([validate, model], 2, '', _),
    t_cli([validate, model, a, b], 2, '', _),
    t_cli([validate, model, 'examples/minimal-snapshot.json', '--format', yaml], 2, '', _),
    t_cli([bogus], 2, '', _).

test_cli_missing_file_is_io_error :-
    t_cli([validate, model, 'examples/does-not-exist.json'], 2, '', Err),
    t_cli_has(Err, 'cannot read').

test_cli_version_and_help :-
    t_cli(['--version'], 0, V, ''), t_cli_has(V, 'sam '),
    t_cli(['--help'], 0, H, ''), t_cli_has(H, 'usage: sam').

% --- invariants ----------------------------------------------------------

% The CLI never modifies its input.
test_cli_does_not_modify_input :-
    forall(member(F, ['examples/minimal-snapshot.json',
                      'examples/invalid/duplicate-id.json',
                      'examples/invalid/malformed.json']),
           (   t_cli_codes(F, Before),
               t_cli_validate(model, F, _, _),
               t_cli_codes(F, Before)
           )).

% src/sam_schema_data.pl must hold the current schemas/infrastructure.schema.json
% (regenerate with scripts/embed_schema.pl).
test_cli_embedded_schema_is_current :-
    t_cli_codes('schemas/infrastructure.schema.json', Cs),
    atom_codes(Text, Cs),
    sam_schema_text(Text).

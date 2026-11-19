% Tests of the TLC result of a system's composition (src/system_tla.pl,
% `sam validate system --tla-result`, issue #20) on examples/tlc/ and
% examples/invalid/tlc/. Run from the repository root.

t_tla(Dir, File, Errors, Meta) :-
    t_sys_build(B),
    system_validate(Dir, B, opts(none, none, File), result(Errors, Meta)).

% t_tla_error(+Fixture, +Pointer, +Part): alpha with examples/invalid/tlc/Fixture.json is
% invalid with exactly one error, on the result file at Pointer, containing Part.
t_tla_error(Fixture, Ptr, Part) :-
    atom_concat('examples/invalid/tlc/', Fixture, F0), atom_concat(F0, '.json', F),
    t_tla('examples/systems/alpha', F, [error(F, Ptr, M)], _),
    sub_atom(M, _, _, _, Part).

test_tla_result_is_recorded :-
    t_tla('examples/systems/alpha', 'examples/tlc/alpha.json', [], M),
    t_sys_meta(M, tla, T),
    T == json([tlc_version='2.19',
               jar_sha256='7a081106cccc86a6f739bfc1f79c0240758b08fd863b3ee9cb5634f958da73f6',
               specification='tla/System.tla', configuration='tla/System.cfg', outcome=passed]).

test_tla_without_result_is_null :-
    t_sys('examples/systems/alpha', [], M),
    t_sys_meta(M, tla, null).

test_tla_violation_is_an_error :-
    t_tla_error(violation, '/outcome', 'outcome is violation').

test_tla_other_jar_is_an_error :-
    t_tla_error('other-jar', '/jar_sha256', 'this engine pins 7a081106').

test_tla_other_spec_is_an_error :-
    t_tla_error('other-spec', '/specification', 'TLC checked tla/Other.tla, the manifest names tla/System.tla').

test_tla_unknown_field_is_an_error :-
    t_tla('examples/systems/alpha', 'examples/invalid/tlc/unknown-field.json', [error(_, _, _)], M),
    t_sys_meta(M, tla, null).

test_tla_result_for_a_system_without_tla :-
    t_tla('examples/systems/beta', 'examples/tlc/alpha.json', [error(_, '', E)], _),
    sub_atom(E, _, _, _, 'no tla section').

test_tla_cli :-
    sam_exec([validate, system, 'examples/systems/alpha', '--tla-result', 'examples/tlc/alpha.json'],
             0, Out, ''),
    sub_atom(Out, _, _, _, ', TLC 2.19 passed\n'),
    sam_exec([validate, system, 'examples/systems/alpha', '--tla-result', 'examples/tlc/alpha.json',
              '--format', json], 0, J, ''),
    sub_atom(J, _, _, _, '"profile":"standard","tla":{"tlc_version":"2.19",'),
    sam_exec([validate, system, 'examples/systems/alpha', '--tla-result', 'examples/invalid/tlc/violation.json'],
             1, _, ''),
    sam_exec([validate, system, 'examples/systems/alpha', '--tla-result', 'build/no-such.json'], 2, '', E),
    sub_atom(E, _, _, _, 'cannot read build/no-such.json'),
    sam_exec([validate, system, 'examples/systems/alpha', '--tla-result'], 2, '', _).

% The embedded pin and schema are the files.
test_tla_embedded_pin_is_current :-
    t_cli_codes('ext/tla2tools.jar.sha256', P), atom_codes(PT, P), sam_tlc_pin_text(PT),
    t_cli_codes('schemas/tlc-result.schema.json', S), atom_codes(ST, S), sam_tlc_result_schema_text(ST),
    system_tlc_pin('7a081106cccc86a6f739bfc1f79c0240758b08fd863b3ee9cb5634f958da73f6').

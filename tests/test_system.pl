% Tests of system repository validation (src/system.pl, `sam validate system`,
% issue #9) on examples/systems/ and examples/invalid/systems/. Run from the
% repository root.

t_sys_build(build('1111111111111111111111111111111111111111', false)).

t_sys(Dir, Errors, Meta) :-
    t_sys_build(B),
    system_validate(Dir, B, opts(none, none, none), result(Errors, Meta)).

% t_sys_error(+Dir, +File, +Pointer, +Part): Dir is invalid with an error on
% File/Pointer whose message contains Part.
t_sys_error(Dir, File, Ptr, Part) :-
    atom_concat('examples/invalid/systems/', Dir, D),
    t_sys(D, Errors, _),
    member(error(File, Ptr, M), Errors),
    sub_atom(M, _, _, _, Part), !.

t_sys_meta(Meta, Key, V) :- Meta = json(Ps), memberchk(Key=V, Ps).

% --- valid systems ------------------------------------------------------------

test_system_valid_examples :-
    forall(member(D, ['examples/systems/alpha', 'examples/systems/beta', 'examples/systems/beta/',
                      'examples/systems/gamma', 'examples/systems/delta']),
           t_sys(D, [], _)).

% One engine, two systems: each result names its own system and model.
test_system_metadata_identifies_the_system :-
    t_sys('examples/systems/alpha', [], MA),
    t_sys('examples/systems/beta', [], MB),
    t_sys_meta(MA, system_id, alpha), t_sys_meta(MB, system_id, beta),
    t_sys_meta(MA, profile, standard), t_sys_meta(MB, profile, null),
    t_sys_meta(MA, model_schema_version, '1.0'),
    t_sys_meta(MA, manifest_schema_version, '1'),
    t_sys_meta(MA, engine_commit, '1111111111111111111111111111111111111111'),
    t_sys_meta(MA, engine_dirty, false),
    t_sys_meta(MA, system_revision, null),
    sam_version(V), t_sys_meta(MA, engine_version, V).

test_system_records_the_given_revisions :-
    t_sys_build(B), B = build(C, _),
    R = '2222222222222222222222222222222222222222',
    system_validate('examples/systems/beta', B, opts(R, C, none), result([], M)),
    t_sys_meta(M, system_revision, R), t_sys_meta(M, engine_pin, C).

% --- engine version and pin -------------------------------------------------------

test_system_rejects_other_engine_version :-
    t_sys_error('bad-engine-version', 'system.json', '/engine/version', 'system needs engine 9.9').

test_system_version_rule :-
    system_version_compatible(0, 1, 0, 1),
    \+ system_version_compatible(0, 1, 0, 2),
    \+ system_version_compatible(0, 2, 0, 1),
    system_version_compatible(1, 2, 1, 3),
    \+ system_version_compatible(1, 3, 1, 2),
    \+ system_version_compatible(1, 0, 2, 0),
    system_version_parts('0.1.0', 0, 1), system_version_parts('12.3', 12, 3),
    \+ system_version_parts('x.1', _, _).

test_system_rejects_pin_mismatch :-
    t_sys_build(B),
    system_validate('examples/systems/beta', B,
                    opts(none, '3333333333333333333333333333333333333333', none), result(Es, _)),
    member(error('system.json', '/engine', M), Es),
    sub_atom(M, _, _, _, 'the system pins engine 3333').

test_system_rejects_pin_with_modified_or_unknown_engine :-
    t_sys_build(build(C, _)),
    system_validate('examples/systems/beta', build(C, true), opts(none, C, none), result([error(_, '/engine', M1)], _)),
    sub_atom(M1, _, _, _, 'modified engine tree'),
    system_validate('examples/systems/beta', build(unknown, true), opts(none, C, none), result([error(_, '/engine', M2)], Meta)),
    sub_atom(M2, _, _, _, 'unknown'),
    t_sys_meta(Meta, engine_commit, null).

% Without a pin (ad hoc or acceptance runs) a modified engine is recorded, not rejected.
test_system_records_modified_engine_without_pin :-
    system_validate('examples/systems/beta', build(unknown, true), opts(none, none, none), result([], M)),
    t_sys_meta(M, engine_dirty, true).

% --- manifest, paths, model, profile -------------------------------------------------

test_system_rejects_unknown_field :-
    t_sys_error('unknown-field', 'system.json', '/scripts', 'unexpected property scripts').

test_system_rejects_malformed_manifest :-
    t_sys_error('not-json', 'system.json', '', 'not valid JSON').

test_system_rejects_path_outside_the_repository :-
    t_sys_error('path-escape', 'system.json', '/model/infrastructure', 'leaves the system repository'),
    \+ system_path_inside('/etc/passwd'),
    \+ system_path_inside('a//b'),
    \+ system_path_inside('a/./b'),
    \+ system_path_inside('model/..'),
    system_path_inside('model/infrastructure.json'),
    system_path_inside('model/..x.json').

test_system_rejects_missing_file :-
    t_sys_error('missing-model', 'system.json', '/model/infrastructure', 'does not exist').

test_system_reports_model_errors_with_file :-
    t_sys_error('invalid-model', 'model/infrastructure.json', '/relationships/0/to', 'rack:missing').

test_system_rejects_model_of_another_system :-
    t_sys_error('wrong-system-id', 'model/infrastructure.json', '/system_id', 'differs from the manifest').

test_system_rejects_undefined_profile :-
    t_sys_error('unknown-profile', 'system.json', '/validation/profile', 'profile strict is not defined').

test_system_missing_manifest_is_io :-
    t_sys_build(B),
    system_validate('examples/invalid/systems/no-manifest', B, opts(none, none, none), io(_)),
    system_validate('examples/does-not-exist', B, opts(none, none, none), io(_)).

% --- CLI ------------------------------------------------------------------------------

test_system_cli_exit_codes :-
    sam_exec([validate, system, 'examples/systems/alpha'], 0, O1, ''),
    sub_atom(O1, _, _, _, 'valid (system)'),
    sub_atom(O1, _, _, _, 'system alpha at unknown'),
    sam_exec([validate, system, 'examples/invalid/systems/bad-engine-version'], 1, O2, ''),
    sub_atom(O2, _, _, _, 'system.json/engine/version: system needs engine 9.9'),
    sam_exec([validate, system, 'examples/invalid/systems/no-manifest'], 2, '', E3),
    sub_atom(E3, _, _, _, 'cannot read'),
    sam_exec([validate, system], 2, '', _),
    sam_exec([validate, system, 'examples/systems/beta', '--engine-pin', 'abc'], 2, '', _),
    sam_exec([validate, system, 'examples/systems/beta', '--system-revision', 'HEAD'], 2, '', _).

test_system_cli_json :-
    R = '4444444444444444444444444444444444444444',
    sam_exec([validate, system, 'examples/systems/beta', '--system-revision', R, '--format', json],
             0, Out, ''),
    sub_atom(Out, 0, _, _, '{"valid":true,"command":"system","dir":"examples/systems/beta","metadata":{"system_id":"beta","system_revision":"4444'),
    sam_exec([validate, system, 'examples/invalid/systems/path-escape', '--format', json], 1, Out2, ''),
    sub_atom(Out2, _, _, _, '"errors":[{"file":"system.json","path":"/model/infrastructure","message":"path').

% src/sam_schema_data.pl must hold the current schemas/system.schema.json.
test_system_embedded_manifest_schema_is_current :-
    t_cli_codes('schemas/system.schema.json', Cs),
    atom_codes(Text, Cs),
    sam_manifest_schema_text(Text).

% ... and the current profile and threshold schemas (issue #20).
test_system_embedded_profile_schemas_are_current :-
    t_cli_codes('schemas/profiles.schema.json', P),
    atom_codes(PT, P), sam_profiles_schema_text(PT),
    t_cli_codes('schemas/thresholds.schema.json', T),
    atom_codes(TT, T), sam_thresholds_schema_text(TT).

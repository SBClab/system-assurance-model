% Tests of the canonical model layout (src/model_write.pl). Run from the repository root.

t_mw_codes(File, Cs) :-
    open(File, read, S),
    t_mw_read(S, Cs),
    close(S).
t_mw_read(S, Cs) :-
    get_code(S, C),
    (   C == -1 -> Cs = [] ; Cs = [C|T], t_mw_read(S, T) ).

t_mw_same(F1, F2) :-
    t_mw_codes(F1, C1), t_mw_codes(F2, C2), C1 == C2.

% a file in the canonical layout is written back byte for byte (the layout of sam-sbclab)
test_mw_roundtrip_is_byte_identical :-
    F = 'examples/systems/beta/model/infrastructure.json',
    json_load(F, J),
    mw_write_file('build/test-mw.json', J),
    t_mw_same(F, 'build/test-mw.json').

test_mw_layout :-
    mw_write_file('build/test-mw.json', json([a=1, b=[], c=json([]), d=[x, 2.5, true, null], e=json([f='q"\\\n'])])),
    t_mw_codes('build/test-mw.json', Cs),
    atom_codes(A, Cs),
    A == '{\n  "a": 1,\n  "b": [],\n  "c": {},\n  "d": [\n    "x",\n    2.5,\n    true,\n    null\n  ],\n  "e": {\n    "f": "q\\"\\\\\\n"\n  }\n}\n'.

% print, parse, print again: the same bytes and the same term, with escapes and non-ASCII text
test_mw_print_parse_print :-
    T = json([k=json([n=[1, 2, json([z='tab\there']), []], u='café']), v= -3, e=[]]),
    mw_write_file('build/test-mw.json', T),
    json_load('build/test-mw.json', T2),
    T2 == T,
    mw_write_file('build/test-mw2.json', T2),
    t_mw_same('build/test-mw.json', 'build/test-mw2.json').

% a model file in another layout (compact entity lines) is rewritten in the canonical one, same content
test_mw_other_layout_keeps_content :-
    F = 'examples/reference-infrastructure.json',
    json_load(F, J),
    mw_write_file('build/test-mw.json', J),
    json_load('build/test-mw.json', J2),
    J2 == J.

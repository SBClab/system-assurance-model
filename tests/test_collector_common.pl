% Collector text helpers, command runner and JSON writer (collectors/common).
% Run from the repository root.

t_colc_codes(Atom, Cs) :- atom_codes(Atom, Cs).

test_colc_lines_final_newline_is_no_line :-
    t_colc_codes('a\nb\n', Cs), collector_codes_lines(Cs, [a, b]),
    t_colc_codes('a\nb', Cs2), collector_codes_lines(Cs2, [a, b]),
    t_colc_codes('a\n\nb\n', Cs3), collector_codes_lines(Cs3, [a, '', b]),
    collector_codes_lines([], []).

% control characters become spaces, carriage returns go (output is untrusted)
test_colc_lines_clean_control_characters :-
    atom_codes(A, [97, 13, 10, 98, 1, 99, 9, 100, 10]),
    atom_codes(A, Cs),
    collector_codes_lines(Cs, [a, Line2]),
    atom_codes(Line2, [98, 32, 99, 9, 100]).

% atom_codes/2 hangs for about 16000 codes in GNU Prolog 1.5: output of any size
% must be handled line by line
test_colc_lines_large_output :-
    t_colc_big(30000, Cs),
    length(Cs, Len), Len > 100000,
    collector_codes_lines(Cs, Lines),
    length(Lines, 30000).

t_colc_big(0, []) :- !.
t_colc_big(N, [0'x, 0'y, 0'z, 10|T]) :- N1 is N - 1, t_colc_big(N1, T).

test_colc_trim_words_kv :-
    collector_trim('  a b \t', 'a b'),
    collector_words('  a   b\tc ', [a, b, c]),
    collector_words('', []),
    collector_kv('Model name:   Foo: Bar ', 58, 'Model name', 'Foo: Bar'),
    \+ collector_kv('no separator', 58, _, _).

test_colc_number_and_unquote :-
    collector_number('42', 42), collector_number('3.5', 3.5),
    \+ collector_number('abc', _), \+ collector_number('-', _), \+ collector_number('', _),
    collector_unquote('"x y"', 'x y'), collector_unquote('''q''', q), collector_unquote(plain, plain).

test_colc_label :-
    collector_label('Node-01.Lab', 'node-01.lab'),
    collector_label('eth0@if223', eth0),
    collector_label('/dev/sda', 'dev-sda'),
    collector_label('.hidden', hidden),
    collector_label('', x),
    collector_label('a b/c', 'a-b-c').

% --- runner ----------------------------------------------------------------------

test_colc_exec_status_and_output :-
    collector_exec('echo one; echo two', result(0, [one, two])),
    collector_exec('echo out; exit 3', result(3, [out])),
    collector_exec('printf partial', result(0, [partial])),
    collector_exec('no-such-command-sam', result(127, [])).

% standard error is discarded, standard input is closed
test_colc_exec_stderr_and_stdin :-
    collector_exec('echo err 1>&2; echo ok', result(0, [ok])),
    collector_exec('cat', result(0, [])).

% regression: output larger than 16000 characters (see collector_text.pl)
test_colc_exec_large_output :-
    collector_exec('seq 1 20000', result(0, Lines)),
    length(Lines, 20000).

test_colc_fixture_runner :-
    collector_run(fixture('tests/fixtures/linux-minimal'), hostname, _, result(0, [mini])),
    collector_run(fixture('tests/fixtures/linux-minimal'), pci, _, result(127, [])).

% --capture stores what --replay reads
test_colc_capture_then_replay :-
    shell('rm -rf build/test-capture', 0),
    collector_run(capture('build/test-capture'), t, 'printf "a\\nb\\n"; exit 4', result(4, [a, b])),
    collector_run(fixture('build/test-capture'), t, _, result(4, [a, b])),
    shell('rm -rf build/test-capture', 0).

% --- JSON writer ------------------------------------------------------------------

t_colc_json_roundtrip(Term) :-
    File = 'build/test-writer.json',
    shell('mkdir -p build', 0),
    open(File, write, S), collector_write_json(S, Term), close(S),
    json_load(File, Back),
    shell('rm -f build/test-writer.json', 0),
    Back == Term.

test_colc_json_writer_small :-
    t_colc_json_roundtrip(json([a=x, n=3, b=true, l=[1, y, json([k='q"uote\\back'])], e=[], o=json([])])).

% regression: to_json/2 hangs on text over roughly 16 KB
test_colc_json_writer_large :-
    t_colc_items(2000, Items),
    t_colc_json_roundtrip(json([items=Items])).

t_colc_items(0, []) :- !.
t_colc_items(N, [json([id=N, name='a rather long text for the size of the document'])|T]) :-
    N1 is N - 1, t_colc_items(N1, T).

% Byte counts exceed max_integer (2^28-1) of a 32-bit GNU Prolog: no literal above it here
% (it would not even load there). The values come out whole, as integer or as a float.
test_colc_big_numbers_stay_whole :-
    collector_number('500107862016', N), collector_whole(N), N =:= 500107862016.0,
    collector_mul(488386584, 1024, B), collector_whole(B), B =:= 500107862016.0,
    collector_add(268435455, 268435455, S), collector_whole(S), S =:= 536870910.0,
    collector_number('-7', M), M =:= -7,
    \+ collector_number('12x', _),
    \+ collector_whole(1.5).

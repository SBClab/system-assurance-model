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

% one line, i.e. one string in the snapshot, is at most 4096 bytes, never cut inside
% a UTF-8 sequence; DEL, NUL, U+2028 and U+2029 become spaces
test_colc_lines_string_limit :-
    length(Xs, 5000), maplist(=(0'x), Xs),
    collector_codes_lines(Xs, [L1]), atom_length(L1, 4096),
    length(Ys, 4095), maplist(=(0'y), Ys), append(Ys, [0xC3, 0xA9, 0'z], Cs2),
    collector_codes_lines(Cs2, [L2]), atom_length(L2, 4095),
    collector_codes_lines([0'a, 127, 0'b, 0, 0'c, 0xE2, 0x80, 0xA8, 0'd, 0xE2, 0x80, 0xA9], ['a b c d ']),
    collector_codes_lines([0xC3, 0xA9], [L3]), atom_codes(L3, [0xC3, 0xA9]).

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

% --- runner (no shell: collectors/native/collector_spawn.c) -------------------------

t_colc_do(Spec, Status, Lines) :- collector_do(linux, Spec, Status, Lines).

% a test binary table: programs of the image the tests run in
collector_test_binary(echo, '/bin/echo').
collector_test_binary(sh, '/bin/sh').
collector_test_binary(seq, '/usr/bin/seq').
collector_test_binary(sleep, '/bin/sleep').
collector_test_binary(env, '/usr/bin/env').
collector_test_binary(yes, '/usr/bin/yes').
collector_test_binary(cat, '/bin/cat').

test_colc_exec_status_and_output :-
    collector_do(test, run(echo, [one, 'two three']), 0, ['one two three']),
    collector_do(test, run(sh, ['-c', 'echo out; exit 3']), 3, [out]),
    collector_do(test, run(sh, ['-c', 'printf partial']), 0, [partial]),
    collector_do(test, run('no-such-command-sam', []), 127, []),
    collector_do(test, run(sh, ['-c', 'kill -9 $$']), 137, []).

% arguments are never shell syntax; the environment is collector_env/1 and nothing else
test_colc_exec_no_shell_fixed_environment :-
    collector_do(test, run(echo, ['$HOME', '`id`', ';', '|', '*']), 0, ['$HOME `id` ; | *']),
    collector_do(test, run(env, []), 0, Env),
    collector_env(Env).

% standard error is discarded, standard input is /dev/null
test_colc_exec_stderr_and_stdin :-
    collector_do(test, run(sh, ['-c', 'echo err 1>&2; echo ok']), 0, [ok]),
    collector_do(test, run(cat, []), 0, []).

% regression: output larger than 16000 characters (see collector_text.pl)
test_colc_exec_large_output :-
    collector_do(test, run(seq, ['1', '20000']), 0, Lines),
    length(Lines, 20000).

% a hung command is killed after the timeout, also if it ignores SIGTERM; an endless
% output is cut at the limit; neither gives data
test_colc_exec_timeout_and_oversize :-
    collector_fields(['/bin/sleep', '10'], A), collector_env(Env), collector_fields(Env, E),
    collector_spawn_c(A, E, '', 100, 1, 1, timeout, []),
    collector_fields(['/bin/sh', '-c', 'trap "" TERM; sleep 10'], A2),
    collector_spawn_c(A2, E, '', 100, 1, 1, timeout, []),
    collector_do(test, run(yes, []), oversize, []),
    collector_outcome(timeout, true, error(timeout, _)),
    collector_outcome(oversize, true, error(oversize, _)).

% TMPDIR is private: /nonexistent by default, else a directory with mode 0700 that is ours
% and not a link; an existing one loses group and other permissions
test_colc_private_tmpdir :-
    g_read(collector_tmpdir, Saved),
    g_assign(collector_tmpdir, 0),
    collector_env(E0), memberchk('TMPDIR=/nonexistent', E0),
    shell('rm -rf build/test-priv && mkdir -p build/test-priv/open && chmod 777 build/test-priv/open && ln -s /tmp build/test-priv/link', 0),
    collector_private_dir('build/test-priv/new'),
    shell('ls -ld build/test-priv/new | grep -q "^drwx------"', 0),
    collector_private_dir('build/test-priv/open'),
    shell('ls -ld build/test-priv/open | grep -q "^drwx------"', 0),
    \+ collector_private_dir('build/test-priv/link'),
    \+ collector_private_dir('build/no-such-dir/x'),
    catch(( collector_use_tmpdir('build/test-priv/link'), Ok = false ), error(collector_fatal(_), _), Ok = true),
    Ok == true,
    collector_use_tmpdir('build/test-priv/new'),
    collector_do(test, run(env, []), 0, Env), memberchk('TMPDIR=build/test-priv/new', Env),
    g_assign(collector_tmpdir, Saved),
    shell('rm -rf build/test-priv', 0).

% a field separator inside an argument is refused (it would split the argument)
test_colc_exec_refuses_separator :-
    atom_codes(Bad, [0'a, 31, 0'b]),
    \+ collector_fields(['/bin/echo', Bad], _),
    collector_do(test, run(echo, [Bad]), 127, []).

test_colc_seq_opt_prefix :-
    collector_do(test, seq([run(echo, [a]), run(sh, ['-c', 'echo b; exit 2']), run(echo, [c])]), 2, [a, b, c]),
    collector_do(test, opt(run(sh, ['-c', 'echo x; exit 1'])), 0, [x]),
    collector_do(test, prefix('smbios.', run(sh, ['-c', 'echo smbios.a=1; echo other=2'])), 0, ['smbios.a=1']).

% files are read directly, only those of the allowlist
test_colc_read_files_exists :-
    t_colc_do(read(['/proc/device-tree/model', '/proc/meminfo']), St, _),
    ( ( file_exists('/proc/meminfo') ; file_exists('/proc/device-tree/model') ) -> St == 0 ; St == 1 ),
    t_colc_do(read(['/no/such']), 126, []),
    t_colc_do(read(['/etc/shadow']), 126, []),
    t_colc_do(files(['/etc/passwd']), 126, []),
    t_colc_do(exists(['/home/*']), 126, []),
    t_colc_do(files(['/sys/class/net/*/speed']), 0, _),
    (   file_exists('/proc/loadavg')       % the grep -H format: path:line
    ->  t_colc_do(files(['/proc/loadavg']), 0, [L]), atom_concat('/proc/loadavg:', _, L)
    ;   true
    ).

% glob: one `*` per component, sorted, never a name starting with a dot (. or ..)
t_colc_abs(Rel, Abs) :-
    working_directory(C),
    ( sub_atom(C, _, 1, 0, '/') -> C1 = C ; atom_concat(C, '/', C1) ),
    atom_concat(C1, Rel, Abs).

test_colc_glob :-
    shell('rm -rf build/test-glob', 0),
    forall(member(D, [eth1, eth0, '.hidden']),
           ( atom_concat('build/test-glob/net/', D, Dir), collector_make_dirs(Dir),
             atom_concat(Dir, '/speed', F), open(F, write, S), write(S, '1000\n\n'), close(S) )),
    t_colc_abs('build/test-glob/net/*/speed', P),
    collector_glob(P, [F0, F1]),
    sub_atom(F0, _, _, 0, '/eth0/speed'), sub_atom(F1, _, _, 0, '/eth1/speed'),
    t_colc_abs('build/test-glob/net/*', P2), collector_glob(P2, [_, _]),
    t_colc_abs('build/test-glob/net/eth*/sp*d', P3), collector_glob(P3, [_, _]),
    t_colc_abs('build/test-glob/net/x*/speed', P4), collector_glob(P4, []),
    shell('rm -rf build/test-glob', 0).

test_colc_fixture_runner :-
    collector_run(fixture('tests/fixtures/linux-minimal'), linux, hostname, _, result(0, [mini])),
    collector_run(fixture('tests/fixtures/linux-minimal'), linux, pci, _, result(127, [])).

% --capture stores what --replay reads, the timeout and oversize status too
test_colc_capture_then_replay :-
    shell('rm -rf build/test-capture', 0),
    collector_run(capture('build/test-capture/a/b'), test, t, run(sh, ['-c', 'printf "a\\nb\\n"; exit 4']), result(4, [a, b])),
    collector_run(fixture('build/test-capture/a/b'), test, t, _, result(4, [a, b])),
    collector_store('build/test-capture/a/b', t2, result(timeout, [])),
    collector_run(fixture('build/test-capture/a/b'), test, t2, _, result(timeout, [])),
    shell('rm -rf build/test-capture', 0).

% --- SHA-256 (collectors/native/collector_sha256.c, docs/development.md#native-code) ------

% the FIPS 180-2 / NIST CAVS examples: empty, one block, the 448- and 896-bit messages
% (padding into a second block) and one million times "a" (many blocks)
t_colc_sha(Codes, Want) :-
    F = 'build/test-sha256.bin',
    open(F, write, S, [type(binary)]), forall(member(B, Codes), put_byte(S, B)), close(S),
    collector_sha256_file(F, Got, Bytes), delete_file(F),
    length(Codes, Bytes),
    ( Got == Want -> true ; format("sha256 of ~w bytes: ~w, want ~w~n", [Bytes, Got, Want]), fail ).

test_colc_sha256_nist_vectors :-
    t_colc_sha([], e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855),
    t_colc_sha("abc", ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad),
    t_colc_sha("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
               '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1'),
    t_colc_sha("abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu",
               cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1),
    length(A, 1000000), maplist(=(0'a), A),
    t_colc_sha(A, cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0),
    \+ collector_sha256_file('build/no-such-file', _, _).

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

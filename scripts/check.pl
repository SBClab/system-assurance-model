% Project check: lint (compile every source with gplc) then run all tests.
% Written in GNU Prolog and compiled; run from the repository root:
%
%   gplc -o build/check scripts/check.pl && build/check
%
% Tests: every zero-arity predicate named test_* in tests/test_*.pl is a test
% and passes if it succeeds. Sources under src/ and prolog/ are loaded first.

source_dirs([src, 'prolog/generic', 'prolog/libraries', 'collectors/common', 'collectors/linux',
             'collectors/freebsd', 'collectors/darwin']).

pl_files(Dir, Prefix, Path) :-
    directory_files(Dir, Fs),
    member(F, Fs),
    sub_atom(F, 0, _, _, Prefix),
    sub_atom(F, _, 3, 0, '.pl'),
    atom_concat(Dir, '/', D),
    atom_concat(D, F, Path).

sources(Files) :-
    source_dirs(Dirs),
    findall(P, ( member(D, Dirs), pl_files(D, '', P) ), Files).

lint([], _, true).
lint([F|T], N, Ok) :-
    format_to_atom(Cmd, 'gplc -c ~w -o build/lint~w.o', [F, N]),
    ( shell(Cmd, 0) -> Ok1 = true ; format("LINT FAIL ~w~n", [F]), Ok1 = false ),
    N1 is N + 1,
    lint(T, N1, Ok2),
    ( Ok1 == true, Ok2 == true -> Ok = true ; Ok = false ).

% run_tests(+Names, -Ok): failure-driven (forall), so the heap a test used is
% reclaimed before the next one; a deterministic loop keeps every test's garbage
% and the default stacks overflow once the suite is large.
:- dynamic(check_failed/0).

run_tests(Names, Ok) :-
    retractall(check_failed),
    forall(member(Name, Names), run_test(Name)),
    (   check_failed -> Ok = false ; Ok = true ).

run_test(Name) :-
    (   catch(call(Name), E, (format("ERROR ~w: ~w~n", [Name, E]), fail))
    ->  format("ok   ~w~n", [Name])
    ;   format("FAIL ~w~n", [Name]),
        assertz(check_failed)
    ).

run :-
    shell('mkdir -p build', 0),
    sources(Files),
    lint(Files, 0, LintOk),
    forall(member(F, Files), consult(F)),
    forall(pl_files(tests, 'test_', P), consult(P)),
    findall(N, ( current_predicate(N/0), sub_atom(N, 0, _, _, test_) ), Names),
    ( Names == [] -> format("no tests found~n", []), halt(1) ; true ),
    run_tests(Names, TestOk),
    ( LintOk == true, TestOk == true -> halt(0) ; halt(1) ).

% Never called. The sources are consulted at run time and call the pl_toolbox and
% pl_regexp libraries; a static reference makes gplc link those library objects.
link_libraries :- from_json(_, _), to_json(_, _), pl_regexp(_, _, _).

% An uncaught error or a failing step (a source or test file that does not load)
% must fail the run, never drop into the interactive toplevel.
main :-
    (   catch(run, E, (format("fatal: ~w~n", [E]), halt(1)))
    ->  true
    ;   format("fatal: could not load the sources or tests~n", []),
        halt(1)
    ).

:- initialization(main).

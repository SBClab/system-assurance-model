% system_prolog.pl: static check of a system's Prolog before it is linked (issue #20,
% docs/architecture/prolog-model.md#system-prolog).
%
%   system_prolog_errors(+Manifest, +Dir, -Errors)   Errors: error(File, '', Message),
%                                                    File relative to Dir
%
% `make system` links the system's prolog.entrypoint, and the files it includes, with
% the engine into build/sam-<system_id>. The linker already refuses a second
% definition of any engine predicate (duplicate symbol), dynamic ones included. This
% check refuses what links but could still change engine behaviour at run time:
%   - a clause of a predicate not named sys_*
%   - a clause of a hook (kb_hook/2) with another arity
%   - a directive other than include/1 and discontiguous/1 (no initialization/1)
%   - a builtin that changes the database, flags or files, or runs a program
% The files are read with read_term/3, never consulted.
%
% shortcut: a goal built at run time (=.., atom_concat/3 then call/1) evades the scan;
% add a run-time guard if system repositories stop being access-controlled and reviewed.

system_prolog_errors(Manifest, Dir, Errors) :-
    (   json_get(Manifest, prolog, P),
        json_get(P, entrypoint, Rel),
        system_path_inside(Rel),
        system_join(Dir, Rel, Path),
        system_is_file(Path)
    ->  sp_files([Rel], Dir, [], Errors)
    ;   Errors = []                      % reported by system_path_errors/4
    ).

% sp_files(+Queue, +Dir, +Seen, -Errors): check every file once. A file reached a
% second time is an error: gplc would compile its clauses twice, or loop on a cycle.
sp_files([], _, _, []).
sp_files([Rel|Queue], Dir, Seen, Errors) :-
    (   memberchk(Rel, Seen)
    ->  sp_files(Queue, Dir, Seen, E2),
        Errors = [error(Rel, '', 'the file is included more than once (or in a cycle)')|E2]
    ;   sp_file(Dir, Rel, Includes, E1),
        append(Queue, Includes, Queue1),
        sp_files(Queue1, Dir, [Rel|Seen], E2),
        append(E1, E2, Errors)
    ).

sp_file(Dir, Rel, Includes, Errors) :-
    system_join(Dir, Rel, Path),
    (   catch(open(Path, read, S), _, fail)
    ->  catch(sp_read(S, Rel, Includes, Errors), E, (close(S), throw(E))),
        close(S)
    ;   Includes = [],
        Errors = [error(Rel, '', 'cannot read the file')]
    ).

% sp_read(+Stream, +Rel, -Includes, -Errors): one term at a time. A syntax error is
% reported and reading goes on after it.
sp_read(S, Rel, Includes, Errors) :-
    catch(read_term(S, T, []), error(syntax_error(M), _), T = '$syntax_error'(M)),
    (   T == end_of_file
    ->  Includes = [], Errors = []
    ;   line_count(S, L0),
        L is L0 + 1,                     % the line the clause ends on
        sp_term(T, Rel, L, I1, E1),
        sp_read(S, Rel, I2, E2),
        append(I1, I2, Includes),
        append(E1, E2, Errors)
    ).

% sp_term(+Term, +Rel, +Line, -Includes, -Errors)
sp_term(T, Rel, L, [], [E]) :- var(T), !,
    sp_error(Rel, L, 'a clause must not be a variable', [], E).
sp_term('$syntax_error'(M), Rel, _, [], [error(Rel, '', Msg)]) :- !,
    format_to_atom(Msg, 'syntax error: ~w', [M]).
sp_term((:- D), Rel, L, Includes, Errors) :- !,
    sp_directive(D, Rel, L, Includes, E1),
    sp_builtin_errors((:- D), Rel, L, E2),
    append(E1, E2, Errors).
sp_term((?- _), Rel, L, [], [E]) :- !,
    sp_error(Rel, L, 'a query (?-) is not allowed', [], E).
sp_term((_ --> _), Rel, L, [], [E]) :- !,
    sp_error(Rel, L, 'grammar rules (-->) are not allowed: write sys_* clauses', [], E).
sp_term((H :- B), Rel, L, [], Errors) :- !,
    sp_head_errors(H, Rel, L, E1),
    sp_builtin_errors((H :- B), Rel, L, E2),
    append(E1, E2, Errors).
sp_term(H, Rel, L, [], Errors) :-
    sp_head_errors(H, Rel, L, E1),
    sp_builtin_errors(H, Rel, L, E2),
    append(E1, E2, Errors).

sp_head_errors(H, Rel, L, Errors) :-
    (   \+ callable(H)
    ->  sp_error(Rel, L, 'a clause head must be an atom or a compound term', [], E),
        Errors = [E]
    ;   functor(H, N, A),
        (   \+ sub_atom(N, 0, _, _, sys_)
        ->  sp_error(Rel, L, 'defines ~w/~w: system predicates must be named sys_* (engine predicates cannot be redefined)', [N, A], E),
            Errors = [E]
        ;   kb_hook(N, HA), HA =\= A
        ->  sp_error(Rel, L, 'defines ~w/~w, but the hook ~w has arity ~w', [N, A, N, HA], E),
            Errors = [E]
        ;   Errors = []
        )
    ).

% sp_directive(+Directive, +Rel, +Line, -Includes, -Errors)
sp_directive(include(F), Rel, L, Includes, Errors) :- !,
    (   atom(F), sub_atom(F, _, 3, 0, '.pl'), system_path_inside(F)
    ->  sp_dir_of(Rel, D),
        atom_concat(D, F, Inc),
        Includes = [Inc],
        Errors = []                      % a missing file is reported by sp_file/4
    ;   Includes = [],
        sp_error(Rel, L, 'include(~q): the file must be a relative path ending in .pl, without . or .. segments', [F], E),
        Errors = [E]
    ).
sp_directive(discontiguous(Spec), Rel, L, [], Errors) :- !,
    (   sp_specs(Spec, Ns), \+ ( member(N, Ns), \+ sub_atom(N, 0, _, _, sys_) )
    ->  Errors = []
    ;   sp_error(Rel, L, 'discontiguous/1 is allowed for sys_* predicates only', [], E),
        Errors = [E]
    ).
sp_directive(D, Rel, L, [], [E]) :-
    sp_error(Rel, L, 'directive ~q is not allowed (only include/1 and discontiguous/1)', [D], E).

% sp_specs(+Spec, -Names): the names of Name/Arity, (A, B) or a list of them.
sp_specs(V, _) :- var(V), !, fail.
sp_specs(N/A, [N]) :- !, atom(N), integer(A).
sp_specs((A, B), Ns) :- !, sp_specs(A, Na), sp_specs(B, Nb), append(Na, Nb, Ns).
sp_specs([], []) :- !.
sp_specs([S|T], Ns) :- sp_specs(S, Na), sp_specs(T, Nb), append(Na, Nb, Ns).

% sp_dir_of(+Rel, -Dir): the directory part of Rel with a trailing slash, or ''.
sp_dir_of(Rel, Dir) :-
    atom_codes(Rel, Cs),
    (   append(Pre, [0'/|Post], Cs), \+ memberchk(0'/, Post)
    ->  append(Pre, [0'/], D), atom_codes(Dir, D)
    ;   Dir = ''
    ).

% sp_builtin_errors(+Term, +Rel, +Line, -Errors): forbidden builtins anywhere in the
% clause, called (Name/Arity) or passed to a meta-call (a bare atom of an unambiguous
% name, for example call(assertz, X)).
sp_builtin_errors(T, Rel, L, Errors) :-
    findall(N/A, ( sp_subterm(T, X), compound(X), functor(X, N, A), sp_forbidden(N, A) ), C),
    findall(N, ( sp_subterm(T, X), atom(X), sp_forbidden_name(X), N = X ), B),
    append(C, B, Found0),
    sort(Found0, Found),
    findall(E, ( member(F, Found),
                 sp_error(Rel, L, 'uses ~w: system code must not change the database, flags or files, nor run programs', [F], E) ),
            Errors).

sp_subterm(T, T).
sp_subterm(T, X) :- compound(T), T =.. [_|Args], member(A, Args), sp_subterm(A, X).

sp_forbidden(N, A) :-
    member(N/A, [asserta/1, assertz/1, assert/1, retract/1, retractall/1, abolish/1,
                 g_assign/2, g_assignb/2, g_link/2, set_prolog_flag/2, op/3,
                 char_conversion/2, consult/1, load/1,
                 shell/0, shell/1, shell/2, system/1, system/2, spawn/2, spawn/3,
                 exec/4, exec/5, popen/3, fork_prolog/1, create_pipe/2,
                 open/3, open/4, delete_file/1, rename_file/2, make_directory/1,
                 delete_directory/1, change_directory/1, set_input/1, set_output/1,
                 halt/0, halt/1]), !.

sp_forbidden_name(N) :-
    memberchk(N, [asserta, assertz, assert, retract, retractall, abolish, g_assign,
                  g_assignb, g_link, set_prolog_flag, consult, shell, spawn, exec, popen,
                  fork_prolog, delete_file, rename_file, make_directory, delete_directory,
                  change_directory]).

sp_error(Rel, L, Fmt, Args, error(Rel, '', Msg)) :-
    format_to_atom(M, Fmt, Args),
    format_to_atom(Msg, 'line ~w: ~w', [L, M]).

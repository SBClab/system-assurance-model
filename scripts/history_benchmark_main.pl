% Bounded history-reader benchmark. Run only against a local observations mirror.
% Usage: sam-history-benchmark SYSTEM_DIR --repo GITDIR --host host:ID --commits N

link_libraries :- from_json(_, _), to_json(_, _), pl_regexp(_, _, _).

main :-
    argument_list(Args),
    (   Args = [Dir, '--repo', Repo, '--host', Host, '--commits', NAtom],
        atom_codes(NAtom, NCodes), number_codes(N, NCodes), integer(N), N > 0
    ->  catch(run_benchmark(Dir, Repo, Host, N), E,
              (format(user_error, 'history benchmark: ~w~n', [E]), halt(2)))
    ;   format(user_error, 'usage: sam-history-benchmark SYSTEM_DIR --repo GITDIR --host host:ID --commits N~n', []),
        halt(2)
    ).

run_benchmark(Dir, Repo, Host, N) :-
    collector_common(real, date, Now),
    StateFile = 'build/history-benchmark-state.json',
    vobs_verify_system([dir=Dir,repo=Repo,state=StateFile,now=Now], Dir,
                       Cfg, _Results, _, _),
    obsv_host_label(Host, Label),
    vobs_branches(Cfg, Branches),
    ( memberchk(b(Label,Head,commit),Branches) -> true
    ; throw(vobs('host branch has no commit tip')) ),
    assertz(vobs_history_trace),
    history_atom_count(A0), statistics(runtime,[T0|_]),
    vobs_history_fold(Cfg, Host, Head, none, N, history_benchmark_count, counts(0,0), counts(Verified,Skipped), Next),
    statistics(runtime,[T1|_]), history_atom_count(A1),
    Count is Verified + Skipped,
    Elapsed is T1-T0, AtomDelta is A1-A0,
    format('host: ~w~nhead: ~w~nrequested: ~w~nprocessed: ~w~nverified: ~w~nskipped: ~w~ncheckpoint: ~w~nruntime_ms: ~w~natoms_before: ~w~natoms_after: ~w~n',
           [Host,Head,N,Count,Verified,Skipped,Next,Elapsed,A0,A1]),
    write('atom_delta: '), write(AtomDelta), nl,
    halt(0).

history_benchmark_count(verified(Oid,_,_,_), counts(V0,S), counts(V,S)) :- V is V0 + 1, history_progress(V,S,Oid).
history_benchmark_count(skipped(Oid,_), counts(V,S0), counts(V,S)) :- S is S0 + 1, history_progress(V,S,Oid).
history_progress(V,S,Oid) :- statistics(global_stack,[G,_]), statistics(trail_stack,[T,_]),
    format('progress: commit=~w verified=~w skipped=~w global_used_bytes=~w trail_used_bytes=~w~n',[Oid,V,S,G,T]).

history_atom_count(N) :-
    findall(A, current_atom(A), Atoms), length(Atoms, N).

:- initialization(main).

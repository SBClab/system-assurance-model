% Static read-only export from the declared model, verified observation heads, and DuckDB.
link_libraries :- from_json(_, _), to_json(_, _), pl_regexp(_, _, _).

main :-
    argument_list(Args),
    (   export_args(Args, Opts)
    ->  catch((export_run(Opts) -> halt(0) ; throw(vobs('export failed'))), E,
              (format(user_error,'sam-export: ~w~n',[E]),halt(2)))
    ;   format(user_error,'usage: sam-export SYSTEM --repo GITDIR --db FILE --verify-state FILE --duckdb-home DIR --out DIR [--schema FILE] [--now TIMESTAMP]~n',[]),
        halt(2)
    ).

export_args([Dir|Args], [dir=Dir|Pairs]) :- export_options(Args, [], Pairs),
    memberchk(repo=_,Pairs), memberchk(db=_,Pairs), memberchk(verify_state=_,Pairs),
    memberchk(duckdb_home=_,Pairs), memberchk(out=_,Pairs).

export_options([], P, P).
export_options([Flag,V|T], P0, P) :-
    memberchk(Flag-Key, ['--repo'-repo,'--db'-db,'--history'-db,'--verify-state'-verify_state,
                         '--duckdb-home'-duckdb_home,'--out'-out,'--schema'-schema,
                         '--queries'-queries,'--parquet-dir'-parquet_dir,'--now'-now]), !,
    \+ memberchk(Key=_,P0), (Key==now -> obsv_timestamp(V) ; true),
    export_options(T,[Key=V|P0],P).
export_options(_,_,_) :- fail.

:- initialization(main).

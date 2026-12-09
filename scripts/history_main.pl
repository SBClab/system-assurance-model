% Incrementally verify historical commits and ingest their CSV through isolated workers.
% Usage: sam-history SYSTEM --repo GITDIR --db FILE --verify-state FILE
%        --duckdb-home DIR [--schema FILE] [--max-commits N] [--now TIMESTAMP]

link_libraries :- from_json(_, _), to_json(_, _), pl_regexp(_, _, _).

main :-
    argument_list(Args),
    (   history_args(Args, Opts)
    ->  catch((history_run(Opts),halt(0)), E,
              (format(user_error,'sam-history: ~w~n',[E]),halt(2)))
    ;   format(user_error,'usage: sam-history SYSTEM --repo GITDIR --db FILE --verify-state FILE --duckdb-home DIR [--schema FILE] [--max-commits N] [--now TIMESTAMP]~n',[]),
        halt(2)
    ).

history_args([Dir|Args], Opts) :-
    history_options(Args, [], Pairs),
    memberchk(repo=_,Pairs), memberchk(db=_,Pairs), memberchk(verify_state=_,Pairs),
    memberchk(duckdb_home=_,Pairs),
    history_option(Pairs,schema,'export/history-schema.sql',_Schema),
    history_option(Pairs,max_commits,500,Limit), integer(Limit), Limit > 0,
    Opts = [dir=Dir|Pairs].

history_options([], Opts, Opts).
history_options(['--repo',V|T], O0, O) :- !, history_add(repo,V,O0,O1), history_options(T,O1,O).
history_options(['--db',V|T], O0, O) :- !, history_add(db,V,O0,O1), history_options(T,O1,O).
history_options(['--verify-state',V|T], O0, O) :- !, history_add(verify_state,V,O0,O1), history_options(T,O1,O).
history_options(['--duckdb-home',V|T], O0, O) :- !, history_add(duckdb_home,V,O0,O1), history_options(T,O1,O).
history_options(['--schema',V|T], O0, O) :- !, history_add(schema,V,O0,O1), history_options(T,O1,O).
history_options(['--max-commits',V|T], O0, O) :- !,
    history_number(V,N), history_add(max_commits,N,O0,O1), history_options(T,O1,O).
history_options(['--now',V|T], O0, O) :- !,
    obsv_timestamp(V), history_add(now,V,O0,O1), history_options(T,O1,O).
history_options(_, _, _) :- fail.

history_add(K,V,O0,[K=V|O0]) :- \+ memberchk(K=_,O0).
history_option(Pairs,K,Default,V) :- (memberchk(K=V0,Pairs)->V=V0;V=Default).
history_number(A,N) :- atom_codes(A,Cs), number_codes(N,Cs), integer(N), N > 0.

history_run(Opts) :-
    memberchk(dir=Dir,Opts), memberchk(repo=Repo,Opts), memberchk(db=Db0,Opts),
    memberchk(verify_state=State0,Opts), memberchk(duckdb_home=DuckHome,Opts),
    history_option(Opts,schema,'export/history-schema.sql',Schema),
    history_option(Opts,max_commits,500,Limit),
    sam_build(C,D), system_validate(Dir,build(C,D),opts(none,none,none),Validation),
    (Validation=result([],_) -> true ; throw(vobs('system validation failed'))),
    g_assign(history_system_dir,Dir),
    (memberchk(now=Now,Opts) -> true ; collector_common(real,date,Now)),
    vobs_verify_system([repo=Repo,state=State0,now=Now],Dir,Cfg,Results,OldState,NewState),
    vobs_absolute(Db0,Db), vobs_absolute(DuckHome,Home),
    atom_concat(Db,'.sam-history-tmp',Tmp), collector_make_dirs(Tmp), collector_use_tmpdir(Tmp),
    collector_make_dirs(Home),
    collector_env(Env0), atom_concat('HOME=',Home,HomeEnv), append([HomeEnv],Env0,Env),
    history_duckdb(Db,['-bail','-no-stdin','-f',Schema],Env,SchemaStatus,_),
    (SchemaStatus==0 -> true ; throw(vobs('DuckDB could not create the history schema'))),
    vobs_branches(Cfg,Branches),
    history_hosts(Branches,Results,Cfg,Db,Home,Schema,Env,Limit,Reports),
    (NewState \== OldState -> vobs_write_state(State0,NewState) ; true),
    history_reports(Reports).

history_hosts([],_,_,_,_,_,_,_,[]).
% GNU Prolog frees the heap only on backtracking: findall/3 returns just the result, so a long
% backfill does not keep the commit list of every host and the terms of every commit.
history_hosts([b(Label,Head,commit)|T],Results,Cfg,Db,Home,Schema,Env,Limit,[Report|R]) :- !,
    findall(Rep,once(history_host(Label,Head,Results,Cfg,Db,Home,Schema,Env,Limit,Rep)),[Report]),
    history_hosts(T,Results,Cfg,Db,Home,Schema,Env,Limit,R).
history_hosts([_|T],Results,Cfg,Db,Home,Schema,Env,Limit,R) :-
    history_hosts(T,Results,Cfg,Db,Home,Schema,Env,Limit,R).

history_host(Label,Head,Results,Cfg,Db,Home,Schema,Env,Limit,Report) :-
    atom_concat('host:',Label,Host),
    ( memberchk(r(Host,Status,Head,_,Findings,_),Results) -> true
    ; Status=rejected, Findings=[finding(verification,'no verification result for branch head')] ),
    % a stale head is no reason to skip: age says nothing about the history, and the worker verifies
    % every commit. Any other finding (signature, tree, rewound branch) still blocks the host.
    (   forall(member(finding(Code,_),Findings), Code==stale)
    ->  history_db_checkpoint(Db,Env,Host,Checkpoint),
        vobs_history_oids(Cfg,Head,Checkpoint,Limit,Oids,Next),
        history_csv_file(Env,Csv),
        history_process_oids(Oids,Host,Cfg,Db,Home,Schema,Env,Csv,counts(0,0),counts(Accepted,Rejected)),
        length(Oids,Processed), Report=host(Host,Status,Head,Processed,Accepted,Rejected,Checkpoint,Next)
    ;   Report=host(Host,Status,Head,0,0,0,none,none)
    ).

history_csv_file(Env,Csv) :-
    member(TmpEnv,Env), atom_concat('TMPDIR=',Tmp,TmpEnv), !,
    atom_concat(Tmp,'/snapshot.csv',Csv).

history_process_oids([],_,_,_,_,_,_,_,Counts,Counts).
history_process_oids([Oid|T],Host,Cfg,Db,Home,Schema,Env,Csv,counts(A0,R0),Counts) :-
    findall(S,once(history_process_oid(Oid,Host,Cfg,Db,Home,Schema,Env,Csv,S)),[WorkerStatus]),
    (WorkerStatus==0 -> A1 is A0+1, R1=R0 ; A1=A0, R1 is R0+1),
    history_process_oids(T,Host,Cfg,Db,Home,Schema,Env,Csv,counts(A1,R1),Counts).

history_process_oid(Oid,Host,Cfg,Db,Home,Schema,Env,Csv,WorkerStatus) :-
    Cfg=cfg(_,GitDir,_,_,_,_,_),
    Worker='sam-history-snapshot',
    history_worker_args(Host,GitDir,Oid,WorkerArgs),
    history_spawn_file(Worker,WorkerArgs,Env,'',Csv,20971520,WorkerStatus,_),
    (memberchk(WorkerStatus,[0,1]) -> true ; throw(vobs('history worker failed before producing a complete CSV'))),
    collector_env(Env0), atom_concat('HOME=',Home,HomeEnv), append([HomeEnv],Env0,IngestEnv),
    history_spawn('sam-history-ingest',[Db,Csv,Home,Schema],IngestEnv,'',1048576,IngestStatus,IngestOut),
    (IngestStatus==0 -> true
    ; format_to_atom(Failed,'DuckDB history transaction failed (~w commit ~w, status ~w) ~s',[Host,Oid,IngestStatus,IngestOut]),
      throw(vobs(Failed))),
    (file_exists(Csv)->delete_file(Csv);true).

history_worker_args(Host,Repo,Oid,[System,'--repo',Repo,'--host',Host,'--commit',Oid]) :-
    % The system directory is passed by the supervisor in its worker context.
    g_read(history_system_dir,System).

history_db_checkpoint(Db,Env,Host,Checkpoint) :-
    format_to_atom(Sql,'SELECT commit_id FROM checkpoints WHERE host_id=''~w''',[Host]),
    history_duckdb(Db,['-csv','-noheader','-no-stdin','-c',Sql],Env,Status,Codes),
    (Status==0 -> true ; throw(vobs('DuckDB checkpoint query failed'))),
    obsv_split(Codes,10,Lines0), findall(Line,(member(Line,Lines0),Line\==[]),Lines),
    (Lines=[] -> Checkpoint=none
    ; Lines=[Line], atom_codes(Checkpoint,Line), obsv_hex_atom(Checkpoint)
    -> true
    ; throw(vobs('DuckDB returned an invalid history checkpoint'))).

history_duckdb(Db,Args,Env,Status,Codes) :-
    append([Db],Args,Argv), history_spawn(duckdb,Argv,Env,'',1048576,Status,Codes).

history_reports([]).
history_reports([host(H,Status,Head,N,A,R,Checkpoint,Next)|T]) :-
    format('host=~w status=~w head=~w processed=~w accepted=~w rejected=~w checkpoint=~w next=~w~n',
           [H,Status,Head,N,A,R,Checkpoint,Next]),
    history_reports(T).

:- initialization(main).

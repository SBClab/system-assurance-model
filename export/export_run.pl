% `sam-export` orchestration and JSON artifact writers.

export_run(Opts) :-
    memberchk(dir=Dir,Opts), memberchk(repo=Repo,Opts), memberchk(db=Db0,Opts),
    memberchk(verify_state=State0,Opts), memberchk(duckdb_home=Home0,Opts), memberchk(out=Out0,Opts),
    export_option(Opts, schema, 'export/history-schema.sql', Schema),
    export_option(Opts, queries, 'export/history-queries.sql', Queries),
    export_option(Opts, parquet_dir, none, ParquetDir),
    (memberchk(now=Now,Opts) -> true ; collector_common(real,date,Now)),
    sam_build(EngineRevision,Dirty),
    system_validate(Dir,build(EngineRevision,Dirty),opts(none,none,none),Validation),
    (Validation=result([],_) -> true ; throw(vobs('system validation failed'))),
    sam_manifest(Dir,Manifest), json_get(Manifest,system_id,SystemId),
    json_get(Manifest,model,ModelConfig), json_get(ModelConfig,infrastructure,ModelRel),
    system_join(Dir,ModelRel,ModelPath), json_load(ModelPath,Declared),
    vobs_verify_system([repo=Repo,state=State0,now=Now],Dir,Cfg,Results,_OldState,AcceptedState),
    vobs_absolute(Db0,Db), vobs_absolute(Home0,Home),
    collector_make_dirs(Home), export_duckdb_env(Home,Env),
    export_duckdb(Db,['-bail','-no-stdin','-f',Schema],Env,SchemaStatus,_),
    (SchemaStatus==0 -> true ; throw(vobs('cannot load history schema'))),
    export_duckdb(Db,['-bail','-no-stdin','-f',Queries],Env,QueryStatus,_),
    (QueryStatus==0 -> true ; throw(vobs('cannot create history query views'))),
    export_check_ancestry(Cfg,Results,Dir,Repo,State0,Db,Home,Schema,Now,Env),
    export_accepted_snapshots(Cfg,AcceptedState,Snaps),
    system_thresholds(Manifest,Dir,Thresholds), kb_set_thresholds(Thresholds),
    alert_load_kb(Declared,Snaps,Now), export_load_observed_relationships(Snaps),
    export_combined_snapshot(Declared,Snaps,Now,Combined),
    export_model(Declared,Snaps,Now,Model), export_derived(Combined,Derived),
    vobs_absolute(Out0,Out), collector_make_dirs(Out),
    export_series_view(Db,Env,ParquetDir),
    export_series(Db,Env,Out), export_changes(Db,Env,Out), export_raw(Snaps,Out),
    export_write_json(Out,'model.json',Model), export_write_json(Out,'derived.json',Derived),
    export_git_revision(Dir,Env,SystemRevision),
    export_manifest(SystemId,SystemRevision,EngineRevision,Now,Results,Db,Env,ManifestOut),
    export_write_manifest(Out,ManifestOut).

export_option(Opts,K,D,V) :- (memberchk(K=V0,Opts)->V=V0;V=D).

% alert_load_kb/3 loads observed entities but not observed relationships; derived facts need them
% (placement and dependencies of observed-only entities).
export_load_observed_relationships(Snaps) :-
    forall((member(S,Snaps), json_get(S,relationships,Rs), member(R,Rs),
            json_get(R,type,T), json_get(R,from,F), json_get(R,to,To), \+ kb_relationship(T,F,To,_)),
           kb_load_relationship(R)).

export_check_ancestry(Cfg,_Results,Dir,Repo,State,Db,Home,Schema,Now,Env) :-
    vobs_branches(Cfg,Branches),
    forall((member(b(Label,Head,commit),Branches),atom_concat('host:',Label,Host),
            memberchk(r(Host,Status,Head,_,Findings,_),_Results),
            memberchk(Status,[accepted,unchanged]),Findings==[]),
           export_check_host_ancestry(Cfg,Head,Host,Dir,Repo,State,Db,Home,Schema,Now,Env)).

export_check_host_ancestry(Cfg,Head,Host,Dir,Repo,State,Db,Home,Schema,Now,Env) :-
    export_checkpoint(Db,Env,Host,Checkpoint),
    (Checkpoint==none -> true
    ; catch(vobs_history_oids(Cfg,Head,Checkpoint,1,_,_),Error,
            export_ancestry_error(Error,Host,Dir,Repo,State,Db,Home,Schema,Now,Env))).
export_ancestry_error(vobs('history checkpoint is not an ancestor of the accepted head; rebuild required'),
                      Host,Dir,Repo,State,Db,Home,Schema,Now,Env) :- !,
    export_reset_host(Db,Env,Host), export_rebuild_history(Dir,Repo,State,Db,Home,Schema,Now,Env).
export_ancestry_error(vobs('history checkpoint is not on the first-parent chain; rebuild required'),
                      Host,Dir,Repo,State,Db,Home,Schema,Now,Env) :- !,
    export_reset_host(Db,Env,Host), export_rebuild_history(Dir,Repo,State,Db,Home,Schema,Now,Env).
export_ancestry_error(Error,_,_,_,_,_,_,_,_,_,_) :- throw(Error).

export_reset_host(Db,Env,Host) :-
    format_to_atom(Sql,'BEGIN TRANSACTION; DELETE FROM observations WHERE host_id=''~w''; DELETE FROM attributes WHERE host_id=''~w''; DELETE FROM commits WHERE host_id=''~w''; DELETE FROM checkpoints WHERE host_id=''~w''; COMMIT;',[Host,Host,Host,Host]),
    export_duckdb(Db,['-bail','-no-stdin','-c',Sql],Env,Status,_),
    (Status==0->true;throw(vobs('cannot reset the invalid host history checkpoint'))).

export_rebuild_history(Dir,Repo,State,Db,Home,Schema,Now,Env) :-
    export_rebuild_loop(1,100,Dir,Repo,State,Db,Home,Schema,Now,Env).
export_rebuild_loop(N,Max,_,_,_,_,_,_,_,_,_) :- N > Max, !,
    throw(vobs('history rebuild exceeded 100 batches; refusing a partial export')).
export_rebuild_loop(N,Max,Dir,Repo,State,Db,Home,Schema,Now,Env) :-
    history_spawn('sam-history',[Dir,'--repo',Repo,'--db',Db,'--verify-state',State,
                   '--duckdb-home',Home,'--schema',Schema,'--max-commits','500','--now',Now],
                  Env,'',1048576,Status,_),
    (Status==0->true;throw(vobs('sam-history failed while rebuilding invalid checkpoint history'))),
    (export_all_checkpoints_at_heads(Dir,Repo,State,Db,Now,Env)
    -> true
    ; N1 is N+1, export_rebuild_loop(N1,Max,Dir,Repo,State,Db,Home,Schema,Now,Env)).

export_all_checkpoints_at_heads(Dir,Repo,State,Db,Now,Env) :-
    vobs_verify_system([repo=Repo,state=State,now=Now],Dir,Cfg,Results,_,_),
    vobs_branches(Cfg,Branches),
    forall((member(b(Label,Head,commit),Branches),atom_concat('host:',Label,Host),
            memberchk(r(Host,Status,Head,_,Findings,_),Results),
            memberchk(Status,[accepted,unchanged]),Findings==[]),
           export_checkpoint(Db,Env,Host,Head)).

export_checkpoint(Db,Env,Host,Checkpoint) :-
    format_to_atom(Sql,'SELECT commit_id FROM checkpoints WHERE host_id=''~w''',[Host]),
    export_duckdb(Db,['-csv','-noheader','-no-stdin','-c',Sql],Env,Status,Codes),
    (Status==0 -> true ; throw(vobs('DuckDB checkpoint lookup failed'))),
    obsv_split(Codes,10,Lines), findall(L,(member(L,Lines),L\==[]),Rows),
    (Rows=[] -> Checkpoint=none
    ; Rows=[Line],atom_codes(Checkpoint,Line),obsv_hex_atom(Checkpoint) -> true
    ; throw(vobs('invalid DuckDB checkpoint value'))).

export_accepted_snapshots(_,[],[]).
export_accepted_snapshots(Cfg,[Host-s(Commit,_,_,_)|T],[Snap|R]) :-
    vobs_accepted_snapshot(Cfg,Host,Commit,Snap), export_accepted_snapshots(Cfg,T,R).

export_duckdb_env(Home,Env) :- collector_env(E0), atom_concat('HOME=',Home,H), append([H],E0,Env).

export_series_view(Db,Env,none) :- !,
    export_duckdb(Db,['-bail','-no-stdin','-c',
      'CREATE OR REPLACE VIEW history_series_export AS SELECT * FROM history_series_monthly'],Env,Status,_),
    (Status==0->true;throw(vobs('cannot create the DuckDB series view'))).
export_series_view(Db,Env,Dir) :-
    vobs_absolute(Dir,Abs), atom_concat(Abs,'/**/*.parquet',Glob), export_sql_quote(Glob,QGlob),
    format_to_atom(Sql,
      'CREATE OR REPLACE VIEW history_series_export AS SELECT p.host_id,p.component_id,p.metric,p.month,p.observed_at,p.commit_id,p.observation_index,p.status,p.value_type,p.value_integer,p.value_float,p.value_boolean,p.value_json,p.unit,p.rate_per_second,p.gap_reason FROM read_parquet(~w,hive_partitioning=true,union_by_name=true) p JOIN commits c USING(host_id,commit_id) UNION ALL SELECT d.* FROM history_series_monthly d WHERE NOT EXISTS (SELECT 1 FROM read_parquet(~w,hive_partitioning=true,union_by_name=true) p WHERE p.host_id=d.host_id AND p.commit_id=d.commit_id AND p.observation_index=d.observation_index);',
      [QGlob,QGlob]),
    export_duckdb(Db,['-bail','-no-stdin','-c',Sql],Env,Status,_),
    (Status==0->true;throw(vobs('cannot read the Parquet history cache'))).

export_git_revision(Dir,Env,Revision) :-
    history_spawn(git,['-C',Dir,'rev-parse','HEAD'],Env,'',128,Status,Codes),
    (Status==0 -> obsv_split(Codes,10,[Line|_]),atom_codes(Revision,Line);Revision=unknown).

export_combined_snapshot(Declared,Snaps,Now,json(Pairs)) :-
    json_get(Declared,entities,DE), json_get(Declared,relationships,DR),
    export_snapshot_rows(Snaps,entities,OE), export_snapshot_rows(Snaps,relationships,OR),
    export_snapshot_rows(Snaps,observations,Obs), append(OE,DE,Entities), append(OR,DR,Relationships),
    json_get(Declared,schema_version,Schema), json_get(Declared,snapshot_id,Sid),
    (json_get(Declared,system_id,System) -> true ; System=''),
    Pairs=[schema_version=Schema,snapshot_id=Sid,system_id=System,generated_at=Now,
           entities=Entities,relationships=Relationships,observations=Obs].

export_snapshot_rows([],_,[]).
export_snapshot_rows([S|T],Key,Rows) :-
    (json_get(S,Key,Here)->true;Here=[]), export_snapshot_rows(T,Key,Rest), append(Here,Rest,Rows).

export_model(Declared,Snaps,Now,json([schema_version=Schema,system_id=System,generated_at=Now,
                                     entities=Entities,relationships=Relationships,observations=Obs])) :-
    json_get(Declared,schema_version,Schema), json_get(Declared,system_id,System), json_get(Declared,entities,DE),
    json_get(Declared,relationships,DR),
    export_snapshot_rows(Snaps,entities,OE), export_snapshot_rows(Snaps,relationships,OR),
    export_snapshot_rows(Snaps,observations,Obs), export_model_entities(DE,OE,Entities),
    append(OR,DR,Rel0), sort(Rel0,Relationships).

export_model_entities(Declared,Observed,Entities) :-
    findall(Id,(member(E,Declared),json_get(E,id,Id)),DIds),
    findall(Id,(member(E,Observed),json_get(E,id,Id)),OIds), append(DIds,OIds,All0),sort(All0,Ids),
    findall(Entity,(member(Id,Ids),export_model_entity(Id,Declared,Observed,Entity)),Entities).

export_model_entity(Id,Declared,Observed,json(Pairs)) :-
    (member(D,Declared),json_get(D,id,Id)->true;D=none),
    (member(O,Observed),json_get(O,id,Id)->true;O=none),
    export_entity_attrs(D,DA), export_entity_attrs(O,OA),
    (D==none->Base=O;Base=D), json_get(Base,type,Type),
    (json_get(Base,name,Name)->true;Name=Id),
    (json_get(Base,status,Status)->true;Status=observed),
    (D==none->Origin='observed-only';O==none->Origin='declared-not-observed';Origin=declared),
    export_entity_metadata(Base,Meta),
    Pairs=[id=Id,type=Type,name=Name,status=Status,origin=Origin,
           attributes=json(OA),declared_attributes=json(DA),observed_attributes=json(OA)|Meta].

export_entity_attrs(none,[]) :- !.
export_entity_attrs(E,Attrs) :- (json_get(E,attributes,json(Attrs))->true;Attrs=[]).
export_entity_metadata(none,[]) :- !.
export_entity_metadata(E,Pairs) :-
    findall(K=V,(member(K,[source,timestamp,provenance]),json_get(E,K,V)),Pairs).

export_manifest(System,SystemRevision,Engine,Now,Results,Db,Env,
                json([system_id=System,system_revision=SystemRevision,
                      engine_revision=Engine,generated_at=Now,hosts=Hosts])) :-
    findall(json([host_id=H,status=State,head_commit=Head,seq=Seq,generated_at=Gen,
                  commits_exported=Accepted,commits_skipped=Rejected,findings=Fs]),
            (member(r(H,Status,Head0,Details,Findings,_),Results), export_host_status(Status,Findings,State),
             (Head0==none->Head='';Head=Head0), export_head_details(Details,Seq,Gen),
             export_findings(Findings,Fs),export_commit_counts(Db,Env,H,Accepted,Rejected)),Hosts).
export_host_status(unchanged,Fs,stale) :- member(finding(stale,_),Fs), !.
export_host_status(S,_,S).
export_head_details(d(Seq,Gen,_),Seq,Gen) :- !.
export_head_details(_,null,null).
export_findings(Fs,Items) :- findall(json([code=C,message=M]),member(finding(C,M),Fs),Items).

export_commit_counts(Db,Env,Host,Accepted,Rejected) :-
    format_to_atom(Sql,'SELECT count(*) FILTER (WHERE outcome=''accepted''), count(*) FILTER (WHERE outcome=''rejected'') FROM commits WHERE host_id=''~w''',[Host]),
    export_duckdb(Db,['-csv','-noheader','-no-stdin','-c',Sql],Env,Status,Codes),
    (Status==0 -> true ; throw(vobs('DuckDB commit count query failed'))),
    obsv_split(Codes,10,[Line|_]), obsv_split(Line,44,[AC,RC]),
    number_codes(Accepted,AC), number_codes(Rejected,RC).

export_write_json(Dir,Name,Json) :-
    atom_concat(Dir,'/',A),atom_concat(A,Name,File),export_write_json_path(File,Json).
export_write_manifest(Dir,Json) :- export_write_json(Dir,'manifest.json',Json).
export_write_json_path(File,Json) :-
    atom_concat(File,'.new',Tmp),open(Tmp,write,S),
    catch((collector_write_json(S,Json),nl(S),close(S),rename_file(Tmp,File)),E,(close(S),throw(E))).

export_series(Db,Env,Out) :-
    export_duckdb(Db,['-csv','-noheader','-no-stdin','-c',
      'LOAD json; SELECT DISTINCT host_id, component_id, metric, month FROM history_series_export ORDER BY host_id,component_id,metric,month'],Env,Status,Codes),
    (Status==0->true;throw(vobs('DuckDB series index query failed'))),
    obsv_split(Codes,10,Rows), export_series_rows(Rows,Db,Env,Out).
export_series_rows([],_,_,_).
export_series_rows([[]|T],Db,Env,Out) :- !, export_series_rows(T,Db,Env,Out).
export_series_rows([Line|T],Db,Env,Out) :-
    \+ \+ export_series_row(Line,Db,Env,Out),      % frees the heap of each file (no GC)
    export_series_rows(T,Db,Env,Out).
export_series_row(Line,Db,Env,Out) :-
    obsv_split(Line,44,[HostC,EntityC,MetricC,MonthC]),
    atom_codes(Host,HostC),atom_codes(Entity,EntityC),atom_codes(Metric,MetricC),atom_codes(Month,MonthC),
    export_series_file(Db,Env,Out,Host,Entity,Metric,Month).
export_series_file(Db,Env,Out,Host,Entity,Metric,Month) :-
    export_path_id(Entity,Encoded), format_to_atom(Rel,'series/~w/~w/~w.json',[Encoded,Metric,Month]),
    export_out_path(Out,Rel,File), export_parent(File), atom_concat(File,'.new',Tmp), export_sql_quote(Tmp,QPath),
    format_to_atom(Sql,
      'LOAD json; COPY (SELECT epoch(observed_at)::BIGINT AS time, status, value_type, value_integer, value_float, value_boolean, value_json, unit, rate_per_second, gap_reason FROM history_series_export WHERE host_id=''~w'' AND component_id=''~w'' AND metric=''~w'' AND month=''~w'' ORDER BY observed_at,commit_id,observation_index) TO ~w (FORMAT JSON, ARRAY true);',
      [Host,Entity,Metric,Month,QPath]),
    export_duckdb(Db,['-bail','-no-stdin','-c',Sql],Env,S,OutCodes),
    (S==0->rename_file(Tmp,File)
    ; format_to_atom(Message,'DuckDB could not export a metric series (exit ~w)',[S]),throw(vobs(Message))).

export_changes(Db,Env,Out) :-
    export_duckdb(Db,['-csv','-noheader','-no-stdin','-c',
      'LOAD json; SELECT DISTINCT host_id, entity_id FROM history_attribute_changes ORDER BY host_id,entity_id'],Env,Status,Codes),
    (Status==0->true;throw(vobs('DuckDB attribute change index query failed'))),
    obsv_split(Codes,10,Rows), export_change_rows(Rows,Db,Env,Out).
export_change_rows([],_,_,_).
export_change_rows([[]|T],Db,Env,Out) :- !, export_change_rows(T,Db,Env,Out).
export_change_rows([L|T],Db,Env,Out) :-
    \+ \+ export_change_row(L,Db,Env,Out),
    export_change_rows(T,Db,Env,Out).
export_change_row(L,Db,Env,Out) :-
    obsv_split(L,44,[HC,EC]),atom_codes(H,HC),atom_codes(E,EC), export_path_id(E,Enc),
    format_to_atom(Rel,'changes/~w.json',[Enc]),export_out_path(Out,Rel,File),
    export_parent(File),atom_concat(File,'.new',Tmp),export_sql_quote(Tmp,QPath),
    format_to_atom(Sql,'LOAD json; COPY (SELECT * FROM history_attribute_changes WHERE host_id=''~w'' AND entity_id=''~w'' ORDER BY to_at) TO ~w (FORMAT JSON, ARRAY true);',[H,E,QPath]),
    export_duckdb(Db,['-bail','-no-stdin','-c',Sql],Env,S,_),
    (S==0->rename_file(Tmp,File);throw(vobs('DuckDB could not export attribute changes'))).

export_raw([], _).
export_raw([Snap|T],Out) :-
    (json_get(Snap,observations,Obs)->forall((member(O,Obs),json_get(O,metric,smart_raw),
       json_get(O,component_id,Id),json_get(O,value,Raw)),export_raw_file(Out,Id,Raw));true),
    export_raw(T,Out).
export_raw_file(Out,Id,Raw) :-
    export_path_id(Id,Enc),format_to_atom(Rel,'raw/~w/smart_raw.json',[Enc]),
    export_out_path(Out,Rel,File),export_parent(File),export_write_json_path(File,Raw).

export_duckdb(Db,Args,Env,Status,Codes) :-
    append([Db],Args,Argv), history_spawn(duckdb,Argv,Env,'',20971520,Status,Codes).

export_out_path(Out,Rel,Path) :- atom_concat(Out,'/',A),atom_concat(A,Rel,Path).
export_parent(File) :- vobs_dirname(File,Dir), collector_make_dirs(Dir).
export_path_id(Id,Encoded) :- atom_codes(Id,Cs),export_percent(Cs,Out),atom_codes(Encoded,Out).
export_percent([],[]).
export_percent([58|T],[37,51,65|R]) :- !,export_percent(T,R).
export_percent([C|T],[C|R]) :- export_percent(T,R).
export_sql_quote(Path,Q) :- atom_codes(Path,Cs),export_sql_quote_codes(Cs,Esc),append([39|Esc],[39],QC),atom_codes(Q,QC).
export_sql_quote_codes([],[]).
export_sql_quote_codes([39|T],[39,39|R]) :- !,export_sql_quote_codes(T,R).
export_sql_quote_codes([C|T],[C|R]) :- export_sql_quote_codes(T,R).

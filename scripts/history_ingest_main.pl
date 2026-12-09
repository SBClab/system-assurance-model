% Atomically load one sam-history-snapshot CSV and advance its DuckDB checkpoint.
% Usage: sam-history-ingest DB CSV DUCKDB_HOME [SCHEMA_SQL]

link_libraries :- from_json(_, _), to_json(_, _), pl_regexp(_, _, _).

main :-
    argument_list(Args),
    (   Args = [Db,Csv,DuckHome,Schema]
    ->  true
    ;   Args = [Db,Csv,DuckHome]
    ->  Schema = 'export/history-schema.sql'
    ;   format(user_error,'usage: sam-history-ingest DB CSV DUCKDB_HOME [SCHEMA_SQL]~n',[]), halt(2)
    ),
    catch(history_ingest(Db,Csv,DuckHome,Schema), E,
          (format(user_error,'sam-history-ingest: ~w~n',[E]),halt(2))).

history_ingest(Db,Csv,DuckHome,Schema) :-
    ( file_exists(Csv) -> true ; throw(vobs('CSV input does not exist')) ),
    ( file_exists(Schema) -> true ; throw(vobs('DuckDB schema SQL does not exist')) ),
    atom_concat(Db,'.sam-history-tmp',Tmp), collector_make_dirs(Tmp), collector_use_tmpdir(Tmp),
    collector_make_dirs(DuckHome),
    collector_env(Env0), atom_concat('HOME=',DuckHome,Home), append([Home],Env0,Env),
    history_duckdb(Db,['-bail','-no-stdin','-f',Schema],Env,SchemaStatus),
    ( SchemaStatus == 0 -> true ; throw(vobs('DuckDB could not create the history schema')) ),
    history_ingest_sql(Csv,Sql),
    history_duckdb(Db,['-bail','-no-stdin','-c',Sql],Env,IngestStatus),
    ( IngestStatus == 0 -> halt(0)
    ; format('duckdb status ~w~n',[IngestStatus]),   % stdout: the supervisor discards stderr
      throw(vobs('DuckDB did not complete the snapshot import')) ).

history_duckdb(Db,Args,Env,Status) :-
    append([Db],Args,Argv),
    history_spawn(duckdb,Argv,Env,'',1048576,Status,_).

history_ingest_sql(Csv,Sql) :-
    history_sql_quote(Csv,QuotedCsv),
    format_to_atom(Sql,
      'LOAD json; BEGIN TRANSACTION; CREATE TEMP TABLE history_input AS SELECT * FROM read_csv(~w, header=true, columns={''row_type'': ''VARCHAR'', ''host_id'': ''VARCHAR'', ''commit_id'': ''VARCHAR'', ''seq'': ''BIGINT'', ''generated_at'': ''TIMESTAMPTZ'', ''outcome'': ''VARCHAR'', ''findings'': ''JSON'', ''observation_index'': ''INTEGER'', ''component_id'': ''VARCHAR'', ''metric'': ''VARCHAR'', ''observed_at'': ''TIMESTAMPTZ'', ''status'': ''VARCHAR'', ''value_type'': ''VARCHAR'', ''value_integer'': ''HUGEINT'', ''value_float'': ''DOUBLE'', ''value_boolean'': ''BOOLEAN'', ''value_json'': ''JSON'', ''unit'': ''VARCHAR'', ''collection_interval_s'': ''INTEGER'', ''unknown_reason'': ''VARCHAR'', ''entity_id'': ''VARCHAR'', ''attribute'': ''VARCHAR'', ''attribute_value_json'': ''JSON'', ''source'': ''VARCHAR'', ''provenance'': ''VARCHAR''}); INSERT INTO commits (host_id,commit_id,first_parent,seq,generated_at,outcome,findings) SELECT i.host_id,i.commit_id,c.commit_id,i.seq,i.generated_at,i.outcome,i.findings FROM history_input i LEFT JOIN checkpoints c USING(host_id) WHERE i.row_type=''commit'' ON CONFLICT DO NOTHING; INSERT INTO observations SELECT host_id,commit_id,observation_index,component_id,metric,observed_at,status,value_type,value_integer,value_float,value_boolean,value_json,NULLIF(unit,''''),collection_interval_s,NULLIF(unknown_reason,'''') FROM history_input WHERE row_type=''observation'' ON CONFLICT DO NOTHING; INSERT INTO attributes SELECT host_id,commit_id,entity_id,attribute,observed_at,status,attribute_value_json,NULLIF(source,''''),NULLIF(provenance,'''') FROM history_input WHERE row_type=''attribute'' ON CONFLICT DO NOTHING; INSERT INTO checkpoints (host_id,commit_id,seq) SELECT host_id,commit_id,seq FROM history_input WHERE row_type=''commit'' ON CONFLICT (host_id) DO UPDATE SET commit_id=excluded.commit_id,seq=COALESCE(excluded.seq,checkpoints.seq),updated_at=now(); COMMIT;',
      [QuotedCsv]).

history_sql_quote(Path,Quoted) :-
    atom_codes(Path,Codes), history_sql_quote_codes(Codes,Escaped),
    append([39|Escaped],[39],QuotedCodes), atom_codes(Quoted,QuotedCodes).
history_sql_quote_codes([], []).
history_sql_quote_codes([39|T],[39,39|R]) :- !, history_sql_quote_codes(T,R).
history_sql_quote_codes([C|T],[C|R]) :- history_sql_quote_codes(T,R).

:- initialization(main).

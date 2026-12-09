% One short-lived verifier worker for one historical observation commit.
% Output is CSV on stdout; diagnostics and failures go to stderr.

link_libraries :- from_json(_, _), to_json(_, _), pl_regexp(_, _, _).

main :-
    argument_list(Args),
    (   Args = [Dir, '--repo', Repo, '--host', Host, '--commit', Commit],
        obsv_host_label(Host, _), obsv_hex_atom(Commit)
    ->  catch(history_snapshot_run(Dir, Repo, Host, Commit), E,
              (format(user_error, 'sam-history-snapshot: ~w~n', [E]), halt(2)))
    ;   format(user_error, 'usage: sam-history-snapshot SYSTEM_DIR --repo GITDIR --host host:ID --commit OID~n', []),
        halt(2)
    ).

history_snapshot_run(Dir, Repo, Host, Commit) :-
    collector_common(real, date, Now),
    obsv_host_label(Host, Label), atom_concat(Label, '-', Prefix), atom_concat(Prefix, Commit, WorkerId),
    vobs_history_config(Dir, Repo, Now, WorkerId, Cfg),
    collector_tmpdir(WorkerTmp),
    catch((history_snapshot_emit(Cfg, Host, Label, Commit, WorkerStatus)
          -> true
          ; throw(vobs('historical verification worker failed'))),
          E, (history_snapshot_cleanup(WorkerTmp), throw(E))),
    history_snapshot_cleanup(WorkerTmp),
    halt(WorkerStatus).

history_snapshot_emit(Cfg, Host, Label, Commit, Exit) :-
    ( once(vobs_judge(Cfg, Host, Label, Commit, history, [], Findings, Details, Seq, Gen, Snapshot))
    -> true
    ; throw(vobs('historical verification failed internally')) ),
    history_csv_row([row_type,host_id,commit_id,seq,generated_at,outcome,findings,
                     observation_index,component_id,metric,observed_at,status,value_type,
                     value_integer,value_float,value_boolean,value_json,unit,
                     collection_interval_s,unknown_reason,entity_id,attribute,
                     attribute_value_json,source,provenance]),
    (   Findings == []
    -> history_snapshot_csv(Host, Commit, Seq, Gen, Details, Snapshot)
    ;   history_rejected_csv(Host, Commit, Seq, Gen, Findings)
    ),
    ( Findings == [] -> Exit=0 ; Exit=1 ).

history_snapshot_cleanup(Dir) :-
    ( catch(delete_directory(Dir), _, fail) -> true ; true ).

history_rejected_csv(Host, Commit, Seq0, Gen0, Findings) :-
    history_optional(Seq0, Seq), history_optional(Gen0, Gen),
    history_findings_json(Findings, FindingText),
    history_csv_row([commit,Host,Commit,Seq,Gen,rejected,FindingText,'','','','','','','','','','','','','','','','','','']).

history_findings_json(Findings, Text) :-
    findall(json([code=Code,message=Message]), member(finding(Code,Message), Findings), Items),
    to_json(json([items=Items]), Text).

history_optional(V, V) :- nonvar(V), !.
history_optional(_, '').

history_snapshot_csv(Host, Commit, Seq, Gen, _Details, Snapshot) :-
    history_csv_row([commit,Host,Commit,Seq,Gen,accepted,'','','','','','','','','','','','','','','','','','','']),
    (   json_get(Snapshot, observations, Observations)
    ->  history_observation_rows(Observations, Host, Commit, 0)
    ;   true
    ),
    ( json_get(Snapshot, entities, Entities) -> history_attribute_entities(Entities, Host, Commit) ; true ).

history_observation_rows([], _, _, _).
% Raw SMART documents are exported only for the latest accepted snapshot.
history_observation_rows([json(Pairs)|T], Host, Commit, I) :-
    json_get(json(Pairs), metric, Metric), telemetry_metric(Metric, _, _, _, raw), !,
    I1 is I + 1,
    history_observation_rows(T, Host, Commit, I1).
history_observation_rows([json(Pairs)|T], Host, Commit, I) :-
    json_get(json(Pairs), component_id, Component), json_get(json(Pairs), metric, Metric),
    json_get(json(Pairs), observed_at, At), json_get(json(Pairs), status, Status),
    telemetry_metric(Metric, _, Unit, Type, _),
    history_value_columns(Type, json(Pairs), Integer, Float, Boolean, Json),
    ( json_get(json(Pairs), collection_interval_s, Interval) -> true ; Interval = '' ),
    ( json_get(json(Pairs), provenance, Reason), Status == unknown -> true ; Reason = '' ),
    ( Unit == none -> UnitCell = '' ; UnitCell = Unit ),
    history_csv_row([observation,Host,Commit,'','','','',I,Component,Metric,At,Status,Type,
                     Integer,Float,Boolean,Json,UnitCell,Interval,Reason,'','','','','']),
    I1 is I + 1,
    history_observation_rows(T, Host, Commit, I1).

history_attribute_entities([], _, _).
history_attribute_entities([json(Pairs)|T], Host, Commit) :-
    (   memberchk(id=Entity, Pairs), memberchk(attributes=json(Attrs), Pairs)
    ->  history_attribute_rows(Attrs, Host, Commit, Entity)
    ;   true
    ),
    history_attribute_entities(T, Host, Commit).

history_attribute_rows([], _, _, _).
history_attribute_rows([Name=json(Pairs)|T], Host, Commit, Entity) :-
    ( memberchk(status=Status, Pairs) -> true ; Status = '' ),
    ( memberchk(source=Source, Pairs) -> true ; Source = '' ),
    ( memberchk(timestamp=At, Pairs) -> true ; At = '' ),
    ( memberchk(provenance=Provenance, Pairs) -> true ; Provenance = '' ),
    ( memberchk(value=Value, Pairs) -> history_json_text(Value, Json) ; Json = '' ),
    history_csv_row([attribute,Host,Commit,'','',accepted,'','','','',At,Status,'','','','','','','','',Entity,Name,Json,Source,Provenance]),
    history_attribute_rows(T, Host, Commit, Entity).

history_value_columns(_, Pairs, '', '', '', '') :- json_get(Pairs, status, unknown), !.
history_value_columns(integer, Pairs, V, '', '', '') :- json_get(Pairs, value, V), !.
history_value_columns(number, Pairs, '', V, '', '') :- json_get(Pairs, value, V), !.
history_value_columns(boolean, Pairs, '', '', V, '') :- json_get(Pairs, value, V), !.
history_value_columns(object, Pairs, '', '', '', V) :- json_get(Pairs, value, Value), history_json_text(Value, V).

history_json_text(Term, Text) :- to_json(Term, Text).

history_csv_row(Values) :-
    history_csv_fields(Values), nl.

history_csv_fields([]).
history_csv_fields([V|T]) :-
    history_csv_field(V),
    ( T == [] -> true ; write(','), history_csv_fields(T) ).

history_csv_field('') :- !.
history_csv_field(V) :-
    ( atom(V) -> atom_codes(V, Cs)
    ; number(V) -> number_codes(V, Cs)
    ; format_to_atom(A, '~w', [V]), atom_codes(A, Cs)
    ),
    write('"'), history_csv_quoted(Cs), write('"').

history_csv_quoted([]).
history_csv_quoted([34|T]) :- !, write('""'), history_csv_quoted(T).
history_csv_quoted([C|T]) :- put_code(C), history_csv_quoted(T).

:- initialization(main).

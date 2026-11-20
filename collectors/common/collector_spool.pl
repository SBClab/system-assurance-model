% collector_spool.pl: the spool between sam-observe and sam-publish (issue #18,
% docs/security/remote-observer.md#two-units).
%
% `sam-collect --telemetry --spool DIR` writes one entry, replacing the previous one (the
% spool holds one snapshot: an unreachable server costs history, never disk space):
%
%   DIR/snapshot.json   the snapshot, exactly the bytes sam-publish commits
%   DIR/observe.json    the observer's record of the run: host_id, generated_at,
%                       schema_version, observer_version, complete, operations, and
%                       snapshot_sha256, snapshot_bytes of snapshot.json
%
% observe.json is removed first and written last, both files through a rename: a reader
% sees either no entry or one whose digest it can check (a run in progress is a mismatch).

collector_spool_file(Dir, Name, Path) :-
    atom_concat(Dir, '/', D), atom_concat(D, Name, Path).

% collector_spool_write(+Dir, +Snapshot, +Errors, +Names)
collector_spool_write(Dir, Snapshot, Errors, Names) :-
    collector_make_dirs(Dir),
    collector_spool_file(Dir, 'observe.json', Obs),
    collector_spool_file(Dir, 'snapshot.json', Snap),
    ( file_exists(Obs) -> delete_file(Obs) ; true ),
    collector_spool_json(Snap, Snapshot),
    collector_sha256_file(Snap, Sha, Bytes),
    json_get(Snapshot, generated_at, Gen),
    json_get(Snapshot, schema_version, SV),
    json_get(Snapshot, entities, Es), member(H, Es), json_get(H, type, host), json_get(H, id, HostId), !,
    collector_version(V),
    collector_operations(Names, Errors, Ops),
    (   member(error(_, _, required, _, _), Errors) -> Complete = false ; Complete = true ),
    collector_spool_json(Obs, json([host_id=HostId, generated_at=Gen, schema_version=SV,
                                    observer_version=V, complete=Complete, operations=Ops,
                                    snapshot_sha256=Sha, snapshot_bytes=Bytes])).

% write through Path.tmp and a rename
collector_spool_json(Path, Json) :-
    atom_concat(Path, '.tmp', Tmp),
    open(Tmp, write, S),
    collector_write_json(S, Json), nl(S),
    close(S),
    rename_file(Tmp, Path).

% collector_spool_read(+Dir, -Entry): spool(Record, SnapshotPath) of the entry, after
% checking the record and the digest of the snapshot; none if the spool is empty;
% error(Message) otherwise.
collector_spool_read(Dir, Entry) :-
    collector_spool_file(Dir, 'observe.json', Obs),
    collector_spool_file(Dir, 'snapshot.json', Snap),
    (   \+ file_exists(Obs) -> Entry = none
    ;   collector_read_limited(Obs, codes(Cs)), collector_codes_lines(Cs, Lines),
        catch(collector_parse_json(Lines, R0), _, fail)
    ->  collector_spool_check(R0, Snap, Entry)
    ;   Entry = error('observe.json is not readable JSON')
    ).

collector_spool_check(R, Snap, Entry) :-
    (   collector_spool_record_error(R, M) -> Entry = error(M)
    ;   \+ collector_sha256_file(Snap, _, _) -> Entry = error('snapshot.json is missing')
    ;   collector_sha256_file(Snap, Sha, Bytes),
        ( \+ json_get(R, snapshot_sha256, Sha) ; \+ json_get(R, snapshot_bytes, Bytes) )
    ->  Entry = error('snapshot.json does not match observe.json (the observer is writing, or the spool was changed)')
    ;   Entry = spool(R, Snap)
    ).

% the record must be what collector_spool_write writes: it becomes the commit record
collector_spool_record_error(R, M) :-
    (   \+ R = json(_) -> M = 'observe.json is not an object'
    ;   member(K, [host_id, generated_at, schema_version, observer_version, complete, operations,
                   snapshot_sha256, snapshot_bytes]), \+ json_get(R, K, _)
    ->  format_to_atom(M, 'observe.json has no ~w', [K])
    ;   json_get(R, generated_at, G), \+ collector_timestamp(G) -> M = 'observe.json: generated_at is not a UTC timestamp'
    ;   json_get(R, complete, C), \+ memberchk(C, [true, false]) -> M = 'observe.json: complete is not a boolean'
    ;   json_get(R, snapshot_bytes, B), \+ ( integer(B), B >= 1 ) -> M = 'observe.json: snapshot_bytes is not a positive integer'
    ;   json_get(R, operations, Ops), \+ ( is_list(Ops), Ops \== [],
                                          forall(member(O, Ops), collector_spool_operation_ok(O)) )
    ->  M = 'observe.json: operations are not operations of the set with a status'
    ).

collector_spool_operation_ok(O) :-
    json_get(O, operation, Op), collector_operation_order(Order), memberchk(Op, Order),
    json_get(O, status, S), memberchk(S, [ok, failed, not_found, unparsable, timeout, oversize]).

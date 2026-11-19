% kb_load.pl: snapshot-to-Prolog adapter (issue #5, docs/architecture/prolog-model.md).
%
% Translates a validated canonical snapshot into dynamic facts that the generic
% rules in prolog/generic/ query. Entity ids are kept verbatim as atoms
% ('service:postgresql-primary'). The KB holds one snapshot at a time.
%
%   kb_snapshot_time(Epoch)                      generated_at, the evaluation time
%   kb_entity(Id, Type)
%   kb_relationship(Type, From, To, Status)      Status is the assertion status
%   kb_attr(Id, Attr, Value, Status, Epoch, Interval)
%                                                known fact; Interval is
%                                                collection_interval_s or none
%   kb_attr_unknown(Id, Attr, Epoch)             fact with status unknown (no value)
%   kb_obs(Host, Comp, Metric, Value, Status, Epoch, Interval)
%                                                telemetry observation (schema 1.1); Epoch is observed_at
%   kb_obs_unknown(Host, Comp, Metric, Epoch)    observation with status unknown (no value)
%   kb_obs_raw(Host, Comp, Metric)               an object-valued observation (raw source data):
%                                                only its existence is loaded, not the object
%
% Epoch values are seconds since 1970-01-01T00:00:00Z. Source, provenance and
% quality stay in the snapshot; the KB does not carry them.

:- dynamic(kb_snapshot_time/1).
:- dynamic(kb_entity/2).
:- dynamic(kb_relationship/4).
:- dynamic(kb_attr/6).
:- dynamic(kb_attr_unknown/3).
:- dynamic(kb_obs/7).
:- dynamic(kb_obs_unknown/4).
:- dynamic(kb_obs_raw/3).

% kb_reset: remove every fact of the loaded snapshot.
kb_reset :-
    retractall(kb_snapshot_time(_)),
    retractall(kb_entity(_, _)),
    retractall(kb_relationship(_, _, _, _)),
    retractall(kb_attr(_, _, _, _, _, _)),
    retractall(kb_attr_unknown(_, _, _)),
    retractall(kb_obs(_, _, _, _, _, _, _)),
    retractall(kb_obs_unknown(_, _, _, _)),
    retractall(kb_obs_raw(_, _, _)).

% kb_load_file(+File, -Errors): parse, validate (structure and semantics) and
% load. Errors == [] means the KB now holds the snapshot; otherwise the KB is
% empty. Throws error(json_syntax_error(File), _) for a file that is not JSON.
kb_load_file(File, Errors) :-
    kb_reset,
    json_load(File, Snap),
    sam_schema(Schema),
    snapshot_validate(Schema, Snap, Errors),
    (   Errors == []
    ->  kb_load_snapshot(Snap)
    ;   true
    ).

% kb_load_snapshot(+Snapshot): replace the KB content. The snapshot must have
% passed snapshot_validate/3; an invalid one gives undefined results.
kb_load_snapshot(Snap) :-
    kb_reset,
    json_get(Snap, generated_at, Generated),
    kb_epoch(Generated, Now),
    assertz(kb_snapshot_time(Now)),
    json_get(Snap, entities, Entities),
    forall(member(E, Entities), kb_load_entity(E)),
    json_get(Snap, relationships, Rels),
    forall(member(R, Rels), kb_load_relationship(R)),
    (   json_get(Snap, observations, Obs)
    ->  forall(member(O, Obs), kb_load_observation(O))
    ;   true
    ).

kb_load_entity(E) :-
    json_get(E, id, Id),
    json_get(E, type, Type),
    assertz(kb_entity(Id, Type)),
    (   json_get(E, attributes, json(Attrs))
    ->  forall(member(Attr=Fact, Attrs), kb_load_fact(Id, Attr, Fact))
    ;   true
    ).

kb_load_fact(Id, Attr, Fact) :-
    json_get(Fact, status, Status),
    json_get(Fact, timestamp, Ts),
    kb_epoch(Ts, Epoch),
    (   Status == unknown
    ->  assertz(kb_attr_unknown(Id, Attr, Epoch))
    ;   json_get(Fact, value, Value),
        (   json_get(Fact, collection_interval_s, Interval)
        ->  true
        ;   Interval = none
        ),
        assertz(kb_attr(Id, Attr, Value, Status, Epoch, Interval))
    ).

kb_load_relationship(R) :-
    json_get(R, type, Type),
    json_get(R, from, From),
    json_get(R, to, To),
    json_get(R, status, Status),
    assertz(kb_relationship(Type, From, To, Status)).

% kb_epoch(+Timestamp, -Seconds): RFC 3339 UTC timestamp, "2026-11-17T12:00:00Z",
% to seconds since the Unix epoch. A fractional part is ignored (shortcut:
% whole seconds are enough for freshness thresholds in minutes).
kb_epoch(Ts, Seconds) :-
    atom_codes(Ts, Cs),
    kb_digits(Cs, 0, 4, Y), kb_digits(Cs, 5, 2, M), kb_digits(Cs, 8, 2, D),
    kb_digits(Cs, 11, 2, H), kb_digits(Cs, 14, 2, Mi), kb_digits(Cs, 17, 2, S),
    % days from civil (proleptic Gregorian), years counted from 1 March
    (   M =< 2 -> Y1 is Y - 1, Mp is M + 9 ; Y1 = Y, Mp is M - 3 ),
    Era is Y1 // 400,
    Yoe is Y1 - Era * 400,
    Doy is (153 * Mp + 2) // 5 + D - 1,
    Doe is Yoe * 365 + Yoe // 4 - Yoe // 100 + Doy,
    Days is Era * 146097 + Doe - 719468,
    Seconds is Days * 86400 + H * 3600 + Mi * 60 + S.

kb_digits(Cs, Start, Len, N) :-
    length(Pre, Start),
    append(Pre, Rest, Cs),
    length(Sub, Len),
    append(Sub, _, Rest),
    number_codes(N, Sub).

kb_load_observation(O) :-
    json_get(O, host_id, Host),
    json_get(O, component_id, Comp),
    json_get(O, metric, Metric),
    json_get(O, status, Status),
    json_get(O, observed_at, Ts),
    kb_epoch(Ts, Epoch),
    (   Status == unknown
    ->  assertz(kb_obs_unknown(Host, Comp, Metric, Epoch))
    ;   json_get(O, value, Value),
        (   Value = json(_)
        ->  assertz(kb_obs_raw(Host, Comp, Metric))
        ;   (   json_get(O, collection_interval_s, Interval) -> true ; Interval = none ),
            assertz(kb_obs(Host, Comp, Metric, Value, Status, Epoch, Interval))
        )
    ).

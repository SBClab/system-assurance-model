% collector_observe.pl: telemetry items to snapshot observations (issue #7,
% docs/architecture/telemetry-model.md).
%
% The parsers return src(Command, obs(Target, Metric, Value)) and
% src(Command, obs_note(Target, Text)). Target is host, cpu, memory,
% disk(Dev) or nic(Name); this module resolves it to the entities of the inventory of the same snapshot (a
% device without an inventory entity is not reported). Every expected metric of an
% entity that was not observed becomes an `unknown` observation whose provenance says
% why. Absent is never healthy.

% collector_add_observations(+Ctx, +Items, +Results, +Options, +Snapshot0, -Snapshot)
collector_add_observations(Ctx, Items, Results, Options, json(Pairs0), json(Pairs)) :-
    memberchk(entities=Entities, Pairs0),
    Ctx = ctx(Platform, HostId, _, _),
    atom_concat('host:', HL, HostId),
    collector_components(Entities, HL, Comps),
    collector_known_observations(Ctx, Items, Options, Comps, Known),
    collector_unknown_observations(Ctx, Items, Results, Options, Comps, Known, Unknown),
    append(Known, Unknown, Obs),
    collector_replace_version(Pairs0, Pairs1),
    append(Pairs1, [observations=Obs], Pairs),
    Platform = Platform.

collector_replace_version([], []).
collector_replace_version([schema_version=_|T], [schema_version='1.1'|T]) :- !.
collector_replace_version([P|T], [P|R]) :- collector_replace_version(T, R).

% comp(Type, DeviceName, Id): the entity name is "<host label> <device>"
collector_components(Entities, HL, Comps) :-
    atom_concat(HL, ' ', Prefix),
    findall(comp(Type, Dev, Id),
            ( member(json(Ps), Entities), memberchk(id=Id, Ps), memberchk(type=Type, Ps),
              ( Type == host -> Dev = HL
              ; memberchk(name=Name, Ps), atom_concat(Prefix, Dev, Name) ) ),
            Comps).

% collector_resolve(+Platform, +Target, +Comps, -Ids)
collector_resolve(_, host, Comps, Ids) :- findall(Id, member(comp(host, _, Id), Comps), Ids).
collector_resolve(_, cpu, Comps, Ids) :- findall(Id, member(comp(cpu, _, Id), Comps), Ids).
collector_resolve(_, memory, Comps, Ids) :- findall(Id, member(comp(memory, _, Id), Comps), Ids).
collector_resolve(P, disk(Dev), Comps, Ids) :-
    findall(Id, ( member(comp(disk, Name, Id), Comps), collector_call(P, smart_alias, [Dev, Name]) ), Ids0),
    collector_dedupe(Ids0, Ids).
collector_resolve(_, nic(Name), Comps, Ids) :- findall(Id, member(comp(network_interface, Name, Id), Comps), Ids).

collector_obs_base(Ctx, Id, Metric, Pairs) :-
    Ctx = ctx(Platform, HostId, Now, _),
    collector_source(Platform, Source),
    Pairs = [host_id=HostId, component_id=Id, metric=Metric, source=Source, observed_at=Now].

collector_interval_pairs(Options, Pairs) :-
    (   memberchk(interval(S), Options) -> Pairs = [collection_interval_s=S] ; Pairs = [] ).

% known observations; the first value of a component and metric wins
collector_known_observations(Ctx, Items, Options, Comps, Known) :-
    Ctx = ctx(Platform, _, _, Cmds),
    collector_interval_pairs(Options, IP),
    findall(Id-Metric-Rec,
            ( member(src(Cmd, obs(Target, Metric, Value)), Items),
              telemetry_metric(Metric, _, Unit, VType, _), telemetry_value_ok(VType, Value),
              collector_resolve(Platform, Target, Comps, Ids), member(Id, Ids),
              collector_obs_base(Ctx, Id, Metric, Base),
              collector_lines_of([Cmd], Cmds, Prov),
              append(Base, [value=Value, unit=Unit, status=observed, provenance=Prov], Ps0),
              append(Ps0, IP, Ps), Rec = json(Ps) ),
            Triples),
    collector_first_obs(Triples, Known).

collector_first_obs(Triples, Recs) :- collector_first_obs(Triples, [], Recs).
collector_first_obs([], _, []).
collector_first_obs([Id-M-R|T], Seen, Out) :-
    (   memberchk(Id-M, Seen) -> Out = Out1 ; Out = [R|Out1] ),
    collector_first_obs(T, [Id-M|Seen], Out1).

collector_expected(host, [load_average_1m, load_average_5m, load_average_15m, uptime_seconds,
                          board_temperature]).
collector_expected(cpu, [cpu_temperature]).
collector_expected(memory, [memory_available_bytes, swap_used_bytes]).
collector_expected(disk, [smart_passed, temperature, power_on_hours]).
collector_expected(network_interface, [net_rx_bytes, net_tx_bytes]).

collector_unknown_observations(Ctx, Items, Results, Options, Comps, Known, Unknown) :-
    collector_interval_pairs(Options, IP),
    findall(Rec,
            ( member(comp(Type, Dev, Id), Comps), collector_expected(Type, Metrics),
              member(Metric, Metrics),
              \+ ( member(json(Ps), Known), memberchk(component_id=Id, Ps), memberchk(metric=Metric, Ps) ),
              collector_unknown_reason(Ctx, Items, Results, Type, Dev, Metric, Reason),
              telemetry_metric(Metric, _, Unit, _, _),
              collector_obs_base(Ctx, Id, Metric, Base),
              append(Base, [unit=Unit, status=unknown, provenance=Reason], Ps0),
              append(Ps0, IP, Ps), Rec = json(Ps) ),
            Unknown).

% why a metric of a component is missing
collector_unknown_reason(Ctx, Items, Results, disk, Name, _, Reason) :- !,
    Ctx = ctx(Platform, _, _, Cmds),
    (   member(src(smart_scan, smart_device(Dev, _)), Items),
        collector_call(Platform, smart_alias, [Dev, Name]),
        atom_concat(smart_, Dev, Cmd), memberchk(res(Cmd, _, _), Results)
    ->  (   member(src(Cmd, obs_note(disk(Dev), Text)), Items) -> Reason = Text
        ;   collector_reason(Ctx, Results, Cmd, Reason)
        )
    ;   memberchk(res(smart_scan, _, error(_, _)), Results)
    ->  collector_reason(Ctx, Results, smart_scan, Reason)
    ;   memberchk(smart_scan-Line, Cmds)
    ->  format_to_atom(Reason, 'not listed by ~w', [Line])
    ;   Reason = 'smartctl was not run'
    ).
collector_unknown_reason(Ctx, _, Results, _, _, Metric, Reason) :-
    Ctx = ctx(Platform, _, _, _),
    (   collector_call(Platform, metric_source, [Metric, Cmd])
    ->  collector_reason(Ctx, Results, Cmd, Reason)
    ;   format_to_atom(Reason, 'not collected on ~w', [Platform])
    ).

% collector_normalize.pl: parser items to a canonical snapshot (issue #6).
%
% The platform parsers return `src(CommandName, Item)` terms:
%
%   host(Key, Value)            attribute of the host
%   cpu(Props)                  one processor package (or all of them)
%   memory(Props)
%   disk(Name, Props)           nic(Name, Props)        pool(Name, Props)
%   filesystem(Mount, Props)    filesystem_usage(Mount, Props)    container(Name, Props)
%
% Props is a list Key=Value; values are JSON values. Items for the same entity
% (same kind and name) are merged; the first value of a key wins. The key
% `platform_data` holds the original platform-specific data. A network interface
% carries `hints` (kernel-reported type words) and `wireless`, from which the common
% `kind` is derived. This module knows nothing about a platform: it uses the
% platform's collector_key_source/4 and collector_category/3 only to word
% provenance.
%
% Missing information is an `unknown` fact (no value) whose provenance says why:
% the command failed, or it did not report the key. Absent is never healthy.

% collector_snapshot(+Ctx, +Items, +Results, -Snapshot)
%   Ctx = ctx(Platform, HostId, Now, Commands)   Commands: Name-Line list
%   Results: res(Name, Required, Outcome) list; Outcome is ok or error(Kind, Detail)
collector_snapshot(Ctx, Items, Results, Snapshot) :-
    Ctx = ctx(_, HostId, Now, _),
    atom_concat('host:', HL, HostId),
    collector_cpu_groups(Items, CpuGs),
    collector_groups(memory, Items, MemGs),
    collector_groups(disk, Items, DiskGs),
    collector_groups(network_interface, Items, NicGs),
    collector_groups(storage, Items, PoolGs),
    collector_groups(filesystem, Items, Fs0),
    collector_with_prop(device, Fs0, FsGs),
    collector_groups(service, Items, ContGs),
    collector_entities(Ctx, HL, cpu, CpuGs, E1, R1),
    collector_entities(Ctx, HL, memory, MemGs, E2, R2),
    collector_entities(Ctx, HL, disk, DiskGs, E3, R3),
    collector_entities(Ctx, HL, network_interface, NicGs, E4, R4),
    collector_entities(Ctx, HL, pool, PoolGs, E5, R5),
    collector_entities(Ctx, HL, filesystem, FsGs, E6, R6),
    collector_entities(Ctx, HL, service, ContGs, E7, R7),
    length(DiskGs, ND), length(NicGs, NN), length(PoolGs, NP), length(FsGs, NF), length(ContGs, NC),
    Counts = [disk-ND, network_interface-NN, zfs_pool-NP, filesystem-NF, container-NC],
    collector_host_entity(Ctx, Items, Results, Counts, HostEntity),
    collector_join_lists([E1, E2, E3, E4, E5, E6, E7], Entities),
    collector_join_lists([R1, R2, R3, R4, R5, R6, R7], Rels),
    collector_compact_time(Now, Compact),
    format_to_atom(SnapId, 'inventory-~w-~w', [HL, Compact]),
    Snapshot = json([schema_version='1.0', snapshot_id=SnapId, generated_at=Now,
                     entities=[HostEntity|Entities], relationships=Rels]).

collector_join_lists([], []).
collector_join_lists([L|T], R) :- collector_join_lists(T, R0), append(L, R0, R).

collector_compact_time(Now, Compact) :-
    atom_codes(Now, Cs),
    findall(C, ( member(C, Cs), C \== 45, C \== 58 ), Ds),
    atom_codes(Compact, Ds).

% --- facts ------------------------------------------------------------------

collector_source(Platform, Source) :- atom_concat('collector:', Platform, Source).

% collector_observed(+Ctx, +Value, +CommandNames, -Fact)
collector_observed(ctx(Platform, _, Now, Cmds), Value, Names,
                   json([value=Value, status=observed, source=Source, timestamp=Now,
                         provenance=Prov])) :-
    collector_source(Platform, Source),
    collector_lines_of(Names, Cmds, Prov).

% collector_unknown(+Ctx, +Reason, -Fact)
collector_unknown(ctx(Platform, _, Now, _), Reason,
                  json([status=unknown, source=Source, timestamp=Now, provenance=Reason])) :-
    collector_source(Platform, Source).

% provenance: the command lines, joined
collector_lines_of(Names, Cmds, Prov) :-
    findall(L, ( member(N, Names), memberchk(N-L, Cmds) ), Ls),
    (   Ls == [] -> Prov = 'sam-collect' ; collector_join(Ls, '; ', Prov) ).

collector_join([X], _, X) :- !.
collector_join([X|T], Sep, Out) :-
    collector_join(T, Sep, R),
    atom_concat(X, Sep, X1),
    atom_concat(X1, R, Out).

% collector_reason(+Ctx, +Results, +Name, -Reason): why the command did not provide a value
collector_reason(ctx(_, _, _, Cmds), Results, Name, Reason) :-
    (   memberchk(Name-Line, Cmds) -> true ; Line = Name ),
    (   memberchk(res(Name, _, error(Kind, Detail)), Results)
    ->  format_to_atom(Reason, '~w: ~w, ~w', [Line, Kind, Detail])
    ;   format_to_atom(Reason, 'not reported by ~w', [Line])
    ).

% --- host ---------------------------------------------------------------------

collector_host_expected([os_name, os_version, kernel_name, kernel_release, kernel_version,
                         architecture, board_vendor, board_name, board_serial, kernel_modules,
                         pci_devices, gpu_present, gpus, gpu_vram_bytes]).

collector_host_entity(Ctx, Items, Results, Counts, Entity) :-
    Ctx = ctx(Platform, HostId, Now, Cmds),
    findall(K-(V-N), member(src(N, host(K, V)), Items), Pairs0),
    collector_first_pairs(Pairs0, Pairs),
    collector_host_expected(Expected),
    collector_host_facts(Expected, Pairs, Ctx, Results, Facts1),
    findall(K=F, ( member(K-(V-N), Pairs), \+ memberchk(K, Expected),
                   collector_observed(Ctx, V, [N], F) ), Extra),
    collector_count_facts(Counts, Ctx, Results, Facts2),
    collector_errors_fact(Ctx, Results, Facts3),
    append(Facts1, Extra, F12),
    append(F12, Facts2, F123),
    append(F123, Facts3, Facts),
    collector_source(Platform, Source),
    atom_concat('host:', Label, HostId),
    (   memberchk(hostname-Line, Cmds) -> true ; Line = 'uname -n' ),
    Entity = json([id=HostId, type=host, name=Label, attributes=json(Facts), status=observed,
                   source=Source, timestamp=Now, provenance=Line]).

% keep the first value of each key
collector_first_pairs([], []).
collector_first_pairs([K-V|T], [K-V|R]) :-
    findall(K2-V2, ( member(K2-V2, T), K2 \== K ), T2),
    collector_first_pairs(T2, R).

collector_host_facts([], _, _, _, []).
collector_host_facts([K|Ks], Pairs, Ctx, Results, [K=F|Fs]) :-
    (   memberchk(K-(V-N), Pairs)
    ->  collector_observed(Ctx, V, [N], F)
    ;   Ctx = ctx(Platform, _, _, _),
        (   collector_key_source(Platform, K, Name)
        ->  collector_reason(Ctx, Results, Name, Reason)
        ;   format_to_atom(Reason, 'not collected on ~w', [Platform])
        ),
        collector_unknown(Ctx, Reason, F)
    ),
    collector_host_facts(Ks, Pairs, Ctx, Results, Fs).

% collection errors are data: an observed list, empty if there were none
collector_errors_fact(Ctx, Results, [collection_errors=F]) :-
    Ctx = ctx(Platform, _, Now, Cmds),
    findall(json([command=Line, kind=Kind, detail=Detail]),
            ( member(res(Name, _, error(Kind, Detail)), Results), memberchk(Name-Line, Cmds) ),
            Errs),
    collector_source(Platform, Source),
    F = json([value=Errs, status=observed, source=Source, timestamp=Now,
              provenance='sam-collect command results']).

% category counts: observed if at least one command of the category ran, else unknown
collector_count_facts([], _, _, []).
collector_count_facts([Cat-N|T], Ctx, Results, [Key=F|Fs]) :-
    Ctx = ctx(Platform, _, _, _),
    atom_concat(Cat, '_count', Key),
    (   collector_category(Platform, Cat, Names)
    ->  findall(Nm, ( member(Nm, Names), memberchk(res(Nm, _, ok), Results) ), Oks),
        (   Oks \== []
        ->  collector_observed(Ctx, N, Oks, F)
        ;   Names = [First|_],
            collector_reason(Ctx, Results, First, Reason),
            collector_unknown(Ctx, Reason, F)
        )
    ;   format_to_atom(Reason, 'not collected on ~w', [Platform]),
        collector_unknown(Ctx, Reason, F)
    ),
    collector_count_facts(T, Ctx, Results, Fs).

% --- groups: items merged into one record per entity ---------------------------

% grp(Name, Props, Sources): Props are prop(Key, Value, SourceCommand), first value wins
collector_cpu_groups(Items, Groups) :-
    findall(Src-Props, member(src(Src, cpu(Props)), Items), L),
    collector_cpu_number(L, 0, Groups).

collector_cpu_number([], _, []).
collector_cpu_number([Src-Props|T], N, [grp(Name, Ps, [Src])|R]) :-
    format_to_atom(Name, 'cpu~w', [N]),
    collector_props(Props, Src, Ps0),
    collector_first_props(Ps0, Ps),
    N1 is N + 1,
    collector_cpu_number(T, N1, R).

collector_props([], _, []).
collector_props([K=V|T], Src, [prop(K, V, Src)|R]) :- collector_props(T, Src, R).

collector_first_props([], []).
collector_first_props([prop(K, V, S)|T], [prop(K, V, S)|R]) :-
    findall(prop(K2, V2, S2), ( member(prop(K2, V2, S2), T), K2 \== K ), T2),
    collector_first_props(T2, R).

% collector_item(+Kind, +Item, -Name, -Props)
collector_item(memory, memory(P), mem, P).
collector_item(disk, disk(N, P), N, P).
collector_item(network_interface, nic(N, P), N, P).
collector_item(storage, pool(N, P), N, P).
collector_item(filesystem, filesystem(N, P), N, P).
collector_item(filesystem, filesystem_usage(N, P), N, P).
collector_item(service, container(N, P), N, P).

collector_groups(Kind, Items, Groups) :-
    findall(Name-(Src-Props), ( member(src(Src, It), Items), collector_item(Kind, It, Name, Props) ),
            Triples),
    findall(Name, member(Name-_, Triples), Names0),
    collector_dedupe(Names0, Names),
    findall(grp(Name, Ps, Srcs),
            ( member(Name, Names),
              findall(prop(K, V, S), ( member(Name-(S-Props), Triples), member(K=V, Props) ), Ps0),
              collector_first_props(Ps0, Ps),
              findall(S, member(Name-(S-_), Triples), Srcs0),
              collector_dedupe(Srcs0, Srcs) ),
            Groups).

% collector_with_prop(+Key, +Groups, -Kept): groups that have the property
collector_with_prop(Key, Groups, Kept) :-
    findall(G, ( member(G, Groups), G = grp(_, Ps, _), memberchk(prop(Key, _, _), Ps) ), Kept).

% --- entities -------------------------------------------------------------------

collector_kind_expected(cpu, [model, architecture, cores, threads]).
collector_kind_expected(memory, [size_bytes, swap_bytes]).
collector_kind_expected(disk, [capacity_bytes, model, serial, media]).
collector_kind_expected(network_interface, [kind, mac, state]).
collector_kind_expected(pool, []).
collector_kind_expected(filesystem, []).
collector_kind_expected(service, [runtime, state]).

% collector_kind_spec(+Kind, -Type, -IdPrefix, -Relationship)
collector_kind_spec(cpu, cpu, '', hosted_by).
collector_kind_spec(memory, memory, '', hosted_by).
collector_kind_spec(disk, disk, '', hosted_by).
collector_kind_spec(network_interface, network_interface, '', hosted_by).
collector_kind_spec(pool, storage, '', hosted_by).
collector_kind_spec(filesystem, storage, 'fs-', hosted_by).
collector_kind_spec(service, service, '', runs_on).

% collector_entities(+Ctx, +HostLabel, +Kind, +Groups, -Entities, -Relationships)
collector_entities(Ctx, HL, Kind, Groups, Entities, Rels) :-
    Ctx = ctx(_, HostId, Now, Cmds),
    Ctx = ctx(Platform, _, _, _),
    collector_kind_spec(Kind, Type, IdPrefix, RelType),
    collector_source(Platform, Source),
    collector_labels(Kind, IdPrefix, Groups, Labels0),
    collector_unique(Labels0, [], Labels),
    collector_build(Groups, Labels, Ctx, Kind, Type, HL, Now, Source, Cmds, HostId, RelType,
                    Entities, Rels).

collector_labels(_, _, [], []).
collector_labels(Kind, Prefix, [grp(Name, _, _)|T], [L|R]) :-
    (   Kind == filesystem -> collector_mount_label(Name, L0) ; collector_label(Name, L0) ),
    atom_concat(Prefix, L0, L),
    collector_labels(Kind, Prefix, T, R).

% '/' is "root", "/var/log" is "var-log"
collector_mount_label('/', root) :- !.
collector_mount_label(Mount, Label) :- collector_label(Mount, Label).

% a repeated label gets -2, -3, ...
collector_unique([], _, []).
collector_unique([L|T], Seen, [U|R]) :-
    collector_unique_label(L, Seen, 1, U),
    collector_unique(T, [U|Seen], R).

collector_unique_label(L, Seen, N, U) :-
    (   N =:= 1 -> C = L ; format_to_atom(C, '~w-~w', [L, N]) ),
    (   memberchk(C, Seen) -> N1 is N + 1, collector_unique_label(L, Seen, N1, U) ; U = C ).

collector_build([], [], _, _, _, _, _, _, _, _, _, [], []).
collector_build([G|Gs], [Label|Ls], Ctx, Kind, Type, HL, Now, Source, Cmds, HostId, RelType,
                [Entity|Es], [Rel|Rs]) :-
    G = grp(Name, Ps0, Srcs),
    collector_prepare(Kind, Ps0, Ps),
    atom_concat(Type, ':', P1), atom_concat(P1, HL, P2), atom_concat(P2, '.', P3),
    atom_concat(P3, Label, Id),
    format_to_atom(DisplayName, '~w ~w', [HL, Name]),
    collector_lines_of(Srcs, Cmds, Prov),
    collector_kind_expected(Kind, Expected),
    collector_entity_facts(Expected, Ps, Srcs, Ctx, Facts),
    Entity = json([id=Id, type=Type, name=DisplayName, attributes=json(Facts), status=observed,
                   source=Source, timestamp=Now, provenance=Prov]),
    Rel = json([type=RelType, from=Id, to=HostId, status=observed, source=Source, timestamp=Now,
                provenance=Prov]),
    collector_build(Gs, Ls, Ctx, Kind, Type, HL, Now, Source, Cmds, HostId, RelType, Es, Rs).

% network interfaces: derive the common kind from the platform's hints
collector_prepare(network_interface, Ps0, [prop(kind, Kind, Src)|Ps]) :- !,
    (   memberchk(prop(hints, Hints, Src0), Ps0) -> true ; Hints = [], Src0 = none ),
    (   memberchk(prop(wireless, true, _), Ps0) -> W = true ; W = false ),
    collector_nic_kind(Hints, W, Kind),
    (   Ps0 = [prop(_, _, S1)|_] -> Src = S1 ; Src = Src0 ),
    findall(P, ( member(P, Ps0), P \= prop(hints, _, _), P \= prop(wireless, _, _) ), Ps).
collector_prepare(_, Ps, Ps).

collector_nic_kind(Hints, Wireless, Kind) :-
    (   memberchk(loopback, Hints) -> Kind = loopback
    ;   ( Wireless == true ; memberchk(wlan, Hints) ) -> Kind = wifi
    ;   collector_any(Hints, [tun, wireguard, wg, ppp, ipsec, utun]) -> Kind = vpn
    ;   memberchk(bridge, Hints) -> Kind = bridge
    ;   collector_any(Hints, [ipip, gre, sit, tunnel6, gre6, gif, stf, ip6tnl, ip6gre, vti, vti6]) -> Kind = tunnel
    ;   collector_any(Hints, [veth, vlan, macvlan, macvtap, ipvlan, vxlan, bond, team, dummy, lagg,
                              epair, tap, vrf]) -> Kind = virtual
    ;   collector_any(Hints, [ether, ethernet]) -> Kind = ethernet
    ;   Kind = other
    ).

collector_any(List, Candidates) :- member(X, Candidates), memberchk(X, List), !.

% expected keys first (observed or unknown), then every other reported property
collector_entity_facts(Expected, Ps, Srcs, Ctx, Facts) :-
    Ctx = ctx(_, _, _, Cmds),
    findall(K=F, ( member(K, Expected),
                   (   memberchk(prop(K, V, S), Ps)
                   ->  collector_observed(Ctx, V, [S], F)
                   ;   Srcs = [First|_],
                       (   memberchk(First-Line, Cmds) -> true ; Line = First ),
                       format_to_atom(Reason, 'not reported by ~w', [Line]),
                       collector_unknown(Ctx, Reason, F)
                   ) ), Known),
    findall(K=F, ( member(prop(K, V, S), Ps), \+ memberchk(K, Expected),
                   collector_observed(Ctx, V, [S], F) ), Extra),
    append(Known, Extra, Facts).

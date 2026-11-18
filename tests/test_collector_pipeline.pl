% The whole collector (collector_collect/4) replayed on fixtures: command results to a
% schema-valid canonical snapshot, with unknown and failed information explicit.
% Also the allowlist and the common interface. Run from the repository root.

t_colp_collect(Fixture, Options, Snapshot, Errors) :-
    atom_concat('tests/fixtures/', Fixture, Dir),
    collector_collect(Options, fixture(Dir), Snapshot, Errors).

t_colp_entities(Snap, Type, Es) :-
    json_get(Snap, entities, All),
    findall(E, ( member(E, All), json_get(E, type, Type) ), Es).

t_colp_ids(Es, Ids) :- findall(Id, ( member(E, Es), json_get(E, id, Id) ), Ids).

t_colp_host(Snap, Host) :- t_colp_entities(Snap, host, [Host]).

% a fact of an entity: Fact has status, value (if known), provenance
t_colp_fact(Entity, Key, Fact) :- json_get(Entity, attributes, As), json_get(As, Key, Fact).

t_colp_observed(Entity, Key, Value) :-
    t_colp_fact(Entity, Key, F), json_get(F, status, observed), json_get(F, value, Value).

t_colp_unknown(Entity, Key, Reason) :-
    t_colp_fact(Entity, Key, F), json_get(F, status, unknown),
    \+ json_get(F, value, _), json_get(F, provenance, Reason).

% --- Linux (captured in a container) -------------------------------------------------

test_colp_linux_snapshot :-
    t_colp_collect('linux-arm64-debian13', [], Snap, Errors),
    json_get(Snap, schema_version, '1.0'),
    json_get(Snap, generated_at, Now), atom_length(Now, 20),
    t_colp_host(Snap, H),
    json_get(H, id, 'host:78d2d4e0e979'),
    t_colp_observed(H, os_name, 'Debian GNU/Linux 13 (trixie)'),
    t_colp_observed(H, kernel_name, 'Linux'),
    t_colp_observed(H, architecture, aarch64),
    t_colp_observed(H, gpu_present, false),
    t_colp_observed(H, disk_count, 2),                       % vda, vdb; the nbd placeholders are skipped
    t_colp_entities(Snap, cpu, [Cpu]), t_colp_observed(Cpu, cores, 4),
    t_colp_entities(Snap, memory, [Mem]), t_colp_observed(Mem, size_bytes, Bytes), Bytes > 1000000000,
    % what is not available on this host is reported as errors, none of them required
    \+ member(error(_, _, required, _, _), Errors),
    member(error(zpool, _, optional, not_found, _), Errors).

% missing information is unknown, with the reason; absent is never "none"
test_colp_linux_unknown_is_explicit :-
    t_colp_collect('linux-arm64-debian13', [], Snap, _),
    t_colp_host(Snap, H),
    t_colp_unknown(H, board_vendor, R1), collector_has(R1, 'not reported by'),
    t_colp_unknown(H, zfs_pool_count, R2), collector_has(R2, 'zpool'), collector_has(R2, not_found),
    t_colp_unknown(H, container_count, R3), collector_has(R3, docker),
    t_colp_unknown(H, gpu_vram_bytes, _),
    t_colp_observed(H, collection_errors, Errs), is_list(Errs), Errs \== [].

% a command that failed gives unknown facts, never an observation of "nothing"
test_colp_failed_command_is_not_an_observation :-
    t_colp_collect('linux-minimal', [], Snap, Errors),
    t_colp_host(Snap, H),
    t_colp_unknown(H, pci_devices, R), collector_has(R, 'lspci'), collector_has(R, not_found),
    t_colp_unknown(H, gpu_present, _), t_colp_unknown(H, gpus, _),
    t_colp_unknown(H, kernel_modules, _), t_colp_unknown(H, disk_count, _),
    t_colp_observed(H, architecture, x86_64),
    t_colp_entities(Snap, disk, []), t_colp_entities(Snap, network_interface, []),
    \+ member(error(_, _, required, _, _), Errors).

test_colp_unknown_entity_attributes :-
    t_colp_collect('linux-minimal', [], Snap, _),
    t_colp_entities(Snap, cpu, [Cpu]),
    t_colp_observed(Cpu, cores, 2), t_colp_observed(Cpu, threads, 2),
    t_colp_observed(Cpu, model, 'Test CPU'),
    t_colp_entities(Snap, memory, [Mem]),
    t_colp_observed(Mem, size_bytes, 1073741824), t_colp_observed(Mem, swap_bytes, 0).

% a declared host id replaces the one derived from the host name; components follow it
test_colp_host_id_option :-
    t_colp_collect('linux-minimal', [host_id('host:node-07')], Snap, _),
    t_colp_host(Snap, H), json_get(H, id, 'host:node-07'),
    t_colp_entities(Snap, cpu, [Cpu]), json_get(Cpu, id, 'cpu:node-07.cpu0').

test_colp_components_are_hosted_by_the_host :-
    t_colp_collect('linux-arm64-debian13', [], Snap, _),
    json_get(Snap, relationships, Rels),
    t_colp_host(Snap, H), json_get(H, id, HostId),
    json_get(Snap, entities, Es),
    forall(( member(E, Es), json_get(E, id, Id), json_get(E, type, T), T \== host ),
           ( member(R, Rels), json_get(R, from, Id), json_get(R, to, HostId),
             json_get(R, type, RT), memberchk(RT, [hosted_by, runs_on]),
             json_get(R, status, observed) )).

% --- FreeBSD (sanitized capture) ------------------------------------------------------

test_colp_freebsd_snapshot :-
    t_colp_collect('freebsd-amd64-14.3', [], Snap, Errors),
    t_colp_host(Snap, H),
    json_get(H, id, 'host:bsd-test'),
    t_colp_observed(H, os_name, 'FreeBSD'), t_colp_observed(H, architecture, amd64),
    t_colp_observed(H, board_name, 'PRIME B450M-A'),
    t_colp_observed(H, gpu_present, true),
    t_colp_observed(H, zfs_pool_count, 2), t_colp_observed(H, disk_count, 2),
    t_colp_observed(H, container_count, 2), t_colp_observed(H, network_interface_count, 7),
    t_colp_unknown(H, gpu_vram_bytes, R), collector_has(R, 'not collected'),
    t_colp_entities(Snap, storage, Ss), t_colp_ids(Ss, Ids),
    memberchk('storage:bsd-test.tank', Ids), memberchk('storage:bsd-test.fs-root', Ids),
    t_colp_entities(Snap, service, Cs), t_colp_ids(Cs, ['service:bsd-test.jail-web', 'service:bsd-test.jail-db']),
    % podman: not set up here, an optional failure
    member(error(podman, _, optional, failed, _), Errors).

test_colp_freebsd_common_nic_kinds :-
    t_colp_collect('freebsd-amd64-14.3', [], Snap, _),
    t_colp_entities(Snap, network_interface, Nics),
    findall(N-K, ( member(E, Nics), json_get(E, id, Id), atom_concat('network_interface:bsd-test.', N, Id),
                   t_colp_observed(E, kind, K) ), Kinds),
    memberchk(re0-ethernet, Kinds), memberchk(ue0-ethernet, Kinds), memberchk(lo0-loopback, Kinds),
    memberchk(bridge0-bridge, Kinds), memberchk(e0a_web-virtual, Kinds), memberchk(tap0-virtual, Kinds),
    memberchk(wlan0-wifi, Kinds).

test_colp_freebsd_pool_facts :-
    t_colp_collect('freebsd-amd64-14.3', [], Snap, _),
    t_colp_entities(Snap, storage, Ss),
    member(S, Ss), json_get(S, id, 'storage:bsd-test.scratch'),
    t_colp_observed(S, kind, 'zfs-pool'), t_colp_observed(S, pool_state, 'DEGRADED'),
    t_colp_observed(S, size_bytes, 5978594476032).

% --- errors that stop the run -----------------------------------------------------------

% no platform.out: the platform cannot be determined, which stops the run with a message
test_colp_unknown_platform_is_fatal :-
    catch(collector_collect([], fixture('tests/fixtures/does-not-exist'), _, _),
          error(collector_fatal(Message), _), true),
    nonvar(Message).

test_colp_unsupported_platform_is_fatal :-
    shell('rm -rf build/test-plan9 && mkdir -p build/test-plan9 && echo Plan9 > build/test-plan9/platform.out', 0),
    catch(collector_collect([], fixture('build/test-plan9'), _, _),
          error(collector_fatal(Message), _), true),
    collector_has(Message, 'unsupported platform'),
    shell('rm -rf build/test-plan9', 0).

% --- the allowlist: read-only commands only --------------------------------------------------

t_colp_all_commands(Platform, Name-Line) :- collector_command(Platform, Name, Line, _).

% the programs the collectors may run; none of them changes configuration
t_colp_allowed(P) :-
    memberchk(P, [uname, date, cat, grep, tr, ls, lscpu, lspci, lsblk, ip, lsmod, df, zpool, docker,
                  podman, 'nixos-container', 'freebsd-version', sysctl, kenv, pciconf, geom, ifconfig,
                  kldstat, mount, jls, sw_vers, networksetup, 'true']).

% programs of a shell line: the first word after ; | && || and at the start
t_colp_programs(Line, Programs) :-
    atom_codes(Line, Cs0),
    t_colp_unquote(Cs0, Cs),
    t_colp_segments(Cs, Segs),
    findall(P, ( member(S, Segs), atom_codes(A, S), collector_words(A, [P|_]) ), Programs).

% single-quoted strings (a docker format with "|") are data, not shell syntax
t_colp_unquote([], []).
t_colp_unquote([39|T], R) :- !, append(_, [39|T1], T), !, t_colp_unquote(T1, R).
t_colp_unquote([C|T], [C|R]) :- t_colp_unquote(T, R).

t_colp_segments(Cs, [Seg|Segs]) :-
    (   append(Seg, [C|Rest], Cs), memberchk(C, [59, 124, 38]) % ; | &
    ->  t_colp_drop_seps(Rest, Rest1), t_colp_segments(Rest1, Segs)
    ;   Seg = Cs, Segs = []
    ).

t_colp_drop_seps([C|T], R) :- memberchk(C, [59, 124, 38]), !, t_colp_drop_seps(T, R).
t_colp_drop_seps(R, R).

test_colp_allowlist_runs_only_read_only_programs :-
    forall(( member(P, [linux, freebsd, darwin]), t_colp_all_commands(P, Name-Line) ),
           ( t_colp_programs(Line, Progs),
             forall(member(Prog, Progs),
                    ( t_colp_allowed(Prog) -> true ; format("not allowed in ~w: ~w~n", [Name, Prog]), fail )) )),
    forall(collector_common_command(_, Line),
           ( t_colp_programs(Line, Progs), forall(member(Prog, Progs), t_colp_allowed(Prog)) )).

% no redirection that writes, no command substitution, no sudo
test_colp_allowlist_has_no_writes_or_privilege_changes :-
    forall(( member(P, [linux, freebsd, darwin]), t_colp_all_commands(P, Name-Line) ),
           ( \+ collector_has(Line, ' > '), \+ collector_has(Line, '>>'), \+ collector_has(Line, '$('),
             \+ collector_has(Line, '`'), \+ collector_has(Line, sudo),
             ( collector_has(Line, '>') -> format("redirection in ~w~n", [Name]), fail ; true ) )).

test_colp_every_platform_implements_the_interface :-
    forall(member(P, [linux, freebsd, darwin]),
           ( collector_command(P, uname, _, required),
             findall(N, collector_command(P, N, _, _), Names),
             forall(member(N, Names), ( atom(N) )),
             collector_key_source(P, kernel_name, uname),
             collector_category(P, network_interface, _) )),
    collector_platform('Linux', linux), collector_platform('FreeBSD', freebsd),
    collector_platform('Darwin', darwin), \+ collector_platform('Plan9', _).

% --- the snapshot is canonical: the knowledge base (#5) reads it ---------------------------

test_colp_knowledge_base_reads_a_collected_snapshot :-
    t_colp_collect('freebsd-amd64-14.3', [], Snap, _),
    kb_load_snapshot(Snap),
    kb_host(Host), Host == 'host:bsd-test',
    findall(T-C, kb_host_inventory(Host, T, C), Inv),
    memberchk(cpu-'cpu:bsd-test.cpu0', Inv), memberchk(disk-'disk:bsd-test.nda0', Inv),
    memberchk(memory-'memory:bsd-test.mem', Inv),
    kb_attribute_state(Host, gpu_vram_bytes, unknown),       % unknown stays unknown
    kb_attribute_state(Host, os_name, current('FreeBSD')),
    kb_reset.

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
    t_colp_unknown(H, container_count, R3), collector_has(R3, 'nixos-container'),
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
    \+ member(error(podman, _, _, _, _), Errors).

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

% --- the allowlist: read-only commands only (#18) ---------------------------------------------

% every spec of every allowlist: the common commands, the inventory and telemetry
% commands of each platform, the smartctl templates
t_colp_spec(posix, Name, Spec) :- collector_common_command(Name, Spec).
t_colp_spec(P, Name, Spec) :-
    member(P, [linux, freebsd, darwin]),
    ( collector_command(P, Name, Spec, _) ; collector_call(P, telemetry_command, [Name, Spec]) ).
t_colp_spec(any, smart_scan, Spec) :- collector_smart_spec(scan, Spec).
t_colp_spec(any, smart_device, Spec) :- collector_smart_spec(device('TYPE', '/dev/DEVICE'), Spec).

% the programs and the file patterns of a spec
t_colp_part(run(B, A), run(B, A)).
t_colp_part(seq(Ss), X) :- member(S, Ss), t_colp_part(S, X).
t_colp_part(opt(S), X) :- t_colp_part(S, X).
t_colp_part(prefix(_, S), X) :- t_colp_part(S, X).
t_colp_part(read(Ps), file(P)) :- member(P, Ps).
t_colp_part(files(Ps), file(P)) :- member(P, Ps).
t_colp_part(exists(Ps), file(P)) :- member(P, Ps).

% The golden allowlist: every spec the observer can execute or read. A change of
% the allowlist changes this list, and needs a security review
% (docs/security/remote-observer.md#operation-set).
test_colp_allowlist_golden :-
    findall(P-N-S, t_colp_spec(P, N, S), Got),
    t_colp_golden(Want),
    (   Got == Want -> true
    ;   forall(( member(X, Got), \+ memberchk(X, Want) ), format("not in the golden list: ~q~n", [X])),
        forall(( member(X, Want), \+ memberchk(X, Got) ), format("missing: ~q~n", [X])),
        fail
    ).

t_colp_golden([
    posix-platform-run(uname, ['-s']),
    posix-date-run(date, ['-u', '+%Y-%m-%dT%H:%M:%SZ']),
    posix-hostname-run(uname, ['-n']),
    linux-uname-seq([run(uname, ['-s']), run(uname, ['-r']), run(uname, ['-m']), run(uname, ['-v'])]),
    linux-os_release-read(['/etc/os-release', '/usr/lib/os-release']),
    linux-cpu-run(lscpu, []),
    linux-memory-read(['/proc/meminfo']),
    linux-board-files(['/sys/class/dmi/id/board_vendor', '/sys/class/dmi/id/board_name', '/sys/class/dmi/id/board_serial', '/sys/class/dmi/id/board_version', '/sys/class/dmi/id/sys_vendor', '/sys/class/dmi/id/product_name']),
    linux-devicetree-opt(read(['/proc/device-tree/model'])),
    linux-pci-run(lspci, ['-mm', '-nn']),
    linux-vram-files(['/sys/class/drm/card*/device/mem_info_vram_total']),
    linux-disks-run(lsblk, ['-b', '-d', '-n', '-P', '-o', 'NAME,SIZE,ROTA,TYPE,MODEL,SERIAL,WWN,TRAN']),
    linux-nics-run(ip, ['-d', '-o', link, show]),
    linux-addrs-run(ip, ['-o', addr, show]),
    linux-nic_speed-files(['/sys/class/net/*/speed']),
    linux-nic_wireless-exists(['/sys/class/net/*/wireless']),
    linux-modules-run(lsmod, []),
    linux-mounts-read(['/proc/mounts']),
    linux-df-run(df, ['-k', '-P', '-l']),
    linux-zpool-run(zpool, [list, '-H', '-p', '-o', 'name,size,allocated,free,health']),
    linux-nixos_container-run('nixos-container', [list]),
    linux-loadavg-read(['/proc/loadavg']),
    linux-uptime-read(['/proc/uptime']),
    linux-temps-files(['/sys/class/thermal/thermal_zone*/type', '/sys/class/thermal/thermal_zone*/temp', '/sys/class/hwmon/hwmon*/name', '/sys/class/hwmon/hwmon*/temp*_input']),
    linux-netdev-read(['/proc/net/dev']),
    linux-diskstats-read(['/proc/diskstats']),
    linux-meminfo-read(['/proc/meminfo']),
    freebsd-uname-seq([run(uname, ['-s']), run(uname, ['-r']), run(uname, ['-m']), run(uname, ['-v'])]),
    freebsd-os_version-run('freebsd-version', ['-ku']),
    freebsd-sysctl-run(sysctl, ['-i', 'hw.model', 'hw.machine', 'hw.machine_arch', 'hw.ncpu', 'hw.clockrate', 'hw.physmem', 'hw.realmem', 'kern.smp.cores', 'kern.smp.threads_per_core', 'vm.swap_total']),
    freebsd-board-opt(prefix('smbios.', run(kenv, []))),
    freebsd-pci-run(pciconf, ['-lv']),
    freebsd-disks-run(geom, [disk, list]),
    freebsd-nics-run(ifconfig, ['-a']),
    freebsd-modules-run(kldstat, []),
    freebsd-mounts-run(mount, ['-p']),
    freebsd-df-run(df, ['-k', '-P', '-l']),
    freebsd-zpool-run(zpool, [list, '-H', '-p', '-o', 'name,size,allocated,free,health']),
    freebsd-jails-run(jls, ['-n', jid, name, path]),
    freebsd-uptime_load-seq([run(sysctl, ['vm.loadavg', 'kern.boottime']), run(date, ['-u', '+%s'])]),
    freebsd-temps-opt(run(sysctl, ['-i', 'dev.cpu', 'hw.acpi.thermal'])),
    freebsd-netstat-run(netstat, ['-ibn']),
    freebsd-iostat-run(iostat, ['-x', '-I']),
    freebsd-meminfo-run(sysctl, ['-i', 'hw.pagesize', 'vm.stats.vm.v_free_count', 'vm.stats.vm.v_inactive_count']),
    darwin-uname-seq([run(uname, ['-s']), run(uname, ['-r']), run(uname, ['-m']), run(uname, ['-v'])]),
    darwin-sw_vers-run(sw_vers, []),
    darwin-sysctl-run(sysctl, ['-i', 'hw.model', 'hw.machine', 'machdep.cpu.brand_string', 'hw.physicalcpu', 'hw.logicalcpu', 'hw.memsize']),
    darwin-nics-run(ifconfig, ['-a']),
    darwin-ports-run(networksetup, ['-listallhardwareports']),
    darwin-uptime_load-seq([run(sysctl, ['vm.loadavg', 'kern.boottime']), run(date, ['-u', '+%s'])]),
    any-smart_scan-run(smartctl, ['--scan', '--json']),
    any-smart_device-run(smartctl, ['--json', '-a', '-d', 'TYPE', '/dev/DEVICE'])
]).


% Arguments that change state: SMART tests and settings, pool maintenance, link and
% sysctl settings, mounts. None may occur in a spec.
t_colp_forbidden(run(smartctl, A)) :-
    member(X, A),
    (   memberchk(X, ['-t', '-s', '-o', '-S', '-X'])
    ;   member(L, ['--set', '--test', '--smart', '--offlineauto', '--saveauto', '--abort']),
        atom_concat(L, _, X)
    ), !.
t_colp_forbidden(run(zpool, [Sub|_])) :- Sub \== list.
t_colp_forbidden(run(ip, A)) :- member(X, A), memberchk(X, [set, add, del, delete, change, replace, flush]).
t_colp_forbidden(run(ifconfig, A)) :- A \== ['-a'].
t_colp_forbidden(run(sysctl, A)) :- member(X, A), sub_atom(X, _, _, _, '=').
t_colp_forbidden(run(mount, A)) :- A \== ['-p'].
t_colp_forbidden(run(B, _)) :- memberchk(B, [sh, bash, env, sudo, doas, su, cat, grep, tr, ls, docker, podman,
                                             dmidecode, python3, perl]).

test_colp_allowlist_has_no_state_changing_arguments :-
    forall(( t_colp_spec(P, N, S), t_colp_part(S, R) ),
           ( t_colp_forbidden(R) -> format("forbidden in ~w ~w: ~q~n", [P, N, R]), fail ; true )).

% the check is not vacuous: it catches what the threat model excludes
test_colp_forbidden_arguments_are_caught :-
    forall(member(R, [run(smartctl, ['-t', long, '/dev/sda']), run(smartctl, ['-s', off, '/dev/sda']),
                      run(smartctl, ['--set=standby,now', '/dev/sda']), run(smartctl, ['-X', '/dev/sda']),
                      run(zpool, [scrub, tank]), run(zpool, [clear, tank]),
                      run(ip, [link, set, eth0, down]), run(sysctl, ['kern.securelevel=0']),
                      run(ifconfig, [re0, down]), run(docker, [ps]), run(sh, ['-c', x])]),
           t_colp_forbidden(R)).

% every file read is in the path allowlist, every program in the platform's binary table
% with absolute paths only
test_colp_allowlist_files_and_binaries :-
    forall(( t_colp_spec(_, _, S), t_colp_part(S, file(F)) ), collector_file_allowed(F)),
    forall(( t_colp_spec(P, _, S), memberchk(P, [linux, freebsd, darwin]), t_colp_part(S, run(B, _)) ),
           ( collector_call(P, binary, [B, _]) -> true ; format("no binary ~w on ~w~n", [B, P]), fail )),
    forall(( t_colp_spec(posix, _, S), t_colp_part(S, run(B, _)) ), collector_posix_binary(B, _)),
    forall(( t_colp_spec(any, _, S), t_colp_part(S, run(B, _)) ),
           forall(member(P, [linux, freebsd, darwin]), collector_call(P, binary, [B, _]))),
    forall(( member(P, [posix, linux, freebsd, darwin]), collector_call(P, binary, [_, Path]) ),
           atom_concat('/', _, Path)).

% smartctl gets a device that exists and a type of the fixed set only
test_colp_smart_device_checks :-
    collector_smart_scan(['{"devices": [{"name": "/dev/sda", "type": "sat"},',
                          '{"name": "/dev/sdb", "type": "megaraid,0"},',
                          '{"name": "/dev/-t", "type": "sat"},',
                          '{"name": "/dev/../etc/x", "type": "sat"},',
                          '{"name": "/dev/ada0", "type": "atacam"}]}'],
                         [smart_device(sda, sat), smart_device(ada0, atacam)]).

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

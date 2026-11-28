% collector_freebsd.pl: FreeBSD hardware inventory (issue #6, docs/collectors/freebsd.md).
%
% Implements the collector interface of collectors/common/collector.pl. Every
% command is read-only. FreeBSD reports cores as a system total and has no socket
% count, so there is one cpu entity for all processors.

% collector_freebsd_command(?Name, ?Spec, ?Required)
collector_freebsd_command(uname, seq([run(uname, ['-s']), run(uname, ['-r']), run(uname, ['-m']), run(uname, ['-v'])]), required).
collector_freebsd_command(os_version, run('freebsd-version', ['-ku']), optional).
collector_freebsd_command(sysctl, run(sysctl, ['-i', 'hw.model', 'hw.machine', 'hw.machine_arch', 'hw.ncpu', 'hw.clockrate', 'hw.physmem', 'hw.realmem', 'kern.smp.cores', 'kern.smp.threads_per_core', 'vm.swap_total']), required).
collector_freebsd_command(board, opt(prefix('smbios.', run(kenv, []))), optional).
collector_freebsd_command(pci, run(pciconf, ['-lv']), optional).
collector_freebsd_command(disks, run(geom, [disk, list]), optional).
collector_freebsd_command(nics, run(ifconfig, ['-a']), optional).
collector_freebsd_command(modules, run(kldstat, []), optional).
collector_freebsd_command(mounts, run(mount, ['-p']), optional).
collector_freebsd_command(df, run(df, ['-k', '-P', '-l']), optional).
collector_freebsd_command(zpool, run(zpool, [list, '-H', '-p', '-o', 'name,size,allocated,free,health']), optional).
collector_freebsd_command(jails, run(jls, ['-n', jid, name, path]), optional).

% collector_freebsd_binary(?Bin, ?Path): the base system, smartctl from packages
collector_freebsd_binary(uname, '/usr/bin/uname').
collector_freebsd_binary(date, '/bin/date').
collector_freebsd_binary('freebsd-version', '/bin/freebsd-version').
collector_freebsd_binary(sysctl, '/sbin/sysctl').
collector_freebsd_binary(kenv, '/bin/kenv').
collector_freebsd_binary(pciconf, '/usr/sbin/pciconf').
collector_freebsd_binary(geom, '/sbin/geom').
collector_freebsd_binary(ifconfig, '/sbin/ifconfig').
collector_freebsd_binary(kldstat, '/sbin/kldstat').
collector_freebsd_binary(mount, '/sbin/mount').
collector_freebsd_binary(df, '/bin/df').
collector_freebsd_binary(zpool, '/sbin/zpool').
collector_freebsd_binary(jls, '/usr/sbin/jls').
collector_freebsd_binary(netstat, '/usr/bin/netstat').
collector_freebsd_binary(iostat, '/usr/sbin/iostat').
collector_freebsd_binary(smartctl, '/usr/local/sbin/smartctl').
collector_freebsd_binary(git, '/usr/local/bin/git').    % sam-publish
collector_freebsd_binary('ssh-keygen', '/usr/bin/ssh-keygen').
collector_freebsd_binary(curl, '/usr/local/bin/curl').   % sam-alert

collector_freebsd_key_source(os_name, os_version).
collector_freebsd_key_source(os_version, os_version).
collector_freebsd_key_source(kernel_name, uname).
collector_freebsd_key_source(kernel_release, uname).
collector_freebsd_key_source(kernel_version, uname).
collector_freebsd_key_source(architecture, uname).
collector_freebsd_key_source(board_vendor, board).
collector_freebsd_key_source(board_name, board).
collector_freebsd_key_source(board_serial, board).
collector_freebsd_key_source(kernel_modules, modules).
collector_freebsd_key_source(pci_devices, pci).
collector_freebsd_key_source(gpu_present, pci).
collector_freebsd_key_source(gpus, pci).

collector_freebsd_category(disk, [disks]).
collector_freebsd_category(network_interface, [nics]).
collector_freebsd_category(zfs_pool, [zpool]).
collector_freebsd_category(filesystem, [mounts]).
collector_freebsd_category(container, [jails]).

collector_freebsd_parse(uname, T, I) :- collector_posix_uname(T, I).
collector_freebsd_parse(os_version, T, I) :- collector_freebsd_os_version(T, I).
collector_freebsd_parse(sysctl, T, I) :- collector_freebsd_sysctl(T, I).
collector_freebsd_parse(board, T, I) :- collector_freebsd_board(T, I).
collector_freebsd_parse(pci, T, I) :- collector_freebsd_pci(T, I).
collector_freebsd_parse(disks, T, I) :- collector_freebsd_disks(T, I).
collector_freebsd_parse(nics, T, I) :- collector_bsd_ifconfig(T, I).
collector_freebsd_parse(modules, T, I) :- collector_freebsd_modules(T, I).
collector_freebsd_parse(mounts, T, I) :- collector_posix_mounts(T, I).
collector_freebsd_parse(df, T, I) :- collector_posix_df(T, I).
collector_freebsd_parse(zpool, T, I) :- collector_posix_zpool(T, I).
collector_freebsd_parse(jails, T, I) :- collector_freebsd_jails(T, I).
collector_freebsd_parse(uptime_load, T, I) :- collector_bsd_uptime_load(T, I).
collector_freebsd_parse(temps, T, I) :- collector_freebsd_temps(T, I).
collector_freebsd_parse(netstat, T, I) :- collector_freebsd_netstat(T, I).
collector_freebsd_parse(iostat, T, I) :- collector_freebsd_iostat(T, I).
collector_freebsd_parse(meminfo, T, I) :- collector_freebsd_meminfo(T, I).

% freebsd-version -ku: the installed kernel, then the userland version
collector_freebsd_os_version([Kernel, User|_], [host(os_name, 'FreeBSD'), host(os_version, User),
                                                host(kernel_installed, Kernel)]).

% hw.model, hw.ncpu, kern.smp.cores ... as one cpu and one memory item.
% hw.physmem (usable) is the memory size; hw.realmem is kept as platform data.
collector_freebsd_sysctl(Text, [cpu(CpuProps), memory(MemProps)]) :-
    collector_bsd_sysctl(Text, Pairs),
    Pairs \== [],
    findall(P, collector_freebsd_cpu_prop(Pairs, P), CpuProps),
    findall(P, collector_freebsd_mem_prop(Pairs, P), MemProps).

collector_freebsd_cpu_prop(Pairs, model=M) :- memberchk('hw.model'-M, Pairs).
collector_freebsd_cpu_prop(Pairs, architecture=A) :- memberchk('hw.machine_arch'-A, Pairs).
collector_freebsd_cpu_prop(Pairs, cores=C) :- memberchk('kern.smp.cores'-C, Pairs), integer(C).
collector_freebsd_cpu_prop(Pairs, threads=T) :- memberchk('hw.ncpu'-T, Pairs), integer(T).
collector_freebsd_cpu_prop(Pairs, max_mhz=M) :- memberchk('hw.clockrate'-M, Pairs), integer(M).
collector_freebsd_cpu_prop(Pairs, platform_data=json(Obj)) :-
    findall(K=V, ( member(K-V, Pairs), \+ memberchk(K, ['hw.physmem', 'hw.realmem', 'vm.swap_total']) ),
            Obj).

collector_freebsd_mem_prop(Pairs, size_bytes=B) :- memberchk('hw.physmem'-B, Pairs), collector_whole(B).
collector_freebsd_mem_prop(Pairs, swap_bytes=B) :- memberchk('vm.swap_total'-B, Pairs), collector_whole(B).
collector_freebsd_mem_prop(Pairs, platform_data=json(['hw.realmem'=B])) :-
    memberchk('hw.realmem'-B, Pairs).

% kenv | grep '^smbios\.': smbios.planar.maker="ASUSTeK COMPUTER INC."
collector_freebsd_board(Lines, Items) :-
    findall(host(Key, V),
            ( member(L, Lines), collector_kv(L, 61, K, V0), collector_unquote(V0, V), V \== '',
              collector_freebsd_board_key(K, Key) ),
            Items).

collector_freebsd_board_key('smbios.planar.maker', board_vendor).
collector_freebsd_board_key('smbios.planar.product', board_name).
collector_freebsd_board_key('smbios.planar.serial', board_serial).
collector_freebsd_board_key('smbios.planar.version', board_version).
collector_freebsd_board_key('smbios.system.maker', system_vendor).
collector_freebsd_board_key('smbios.system.product', system_product).

% pciconf -lv:
%   hostb0@pci0:0:0:0:	class=0x060000 rev=0x00 hdr=0x00 vendor=0x8086 device=0x1237 ...
%       vendor     = 'Intel Corporation'
%       device     = '440FX - 82441FX PMC [Natoma]'
%       class      = bridge
%       subclass   = HOST-PCI
collector_freebsd_pci(Lines, Items) :-
    collector_pci_blocks(Lines, Blocks),
    findall(Dev, ( member(block(Head, Body), Blocks), collector_freebsd_pci_device(Head, Body, Dev) ),
            Devices),
    collector_pci_items(Devices, Items).

collector_pci_blocks([], []).
collector_pci_blocks([L|T], [block(L, Body)|R]) :-
    atom_codes(L, [C|_]), \+ collector_space(C), collector_has(L, '@pci'), !,
    collector_pci_body(T, Body, Rest),
    collector_pci_blocks(Rest, R).
collector_pci_blocks([_|T], R) :- collector_pci_blocks(T, R).

collector_pci_body([L|T], [L|B], Rest) :-
    atom_codes(L, [C|_]), collector_space(C), !,
    collector_pci_body(T, B, Rest).
collector_pci_body(Rest, [], Rest).

collector_freebsd_pci_device(Head, Body, json(Props)) :-
    collector_words(Head, [Sel|Words]),
    atom_codes(Sel, SelCs),
    append(Inst, [64|AddrCs0], SelCs),
    (   append(AddrCs, [58], AddrCs0) -> true ; AddrCs = AddrCs0 ),
    atom_codes(Instance, Inst), atom_codes(Addr, AddrCs),
    findall(K-V, ( member(W, Words), collector_kv(W, 61, K, V) ), Hex),
    memberchk(class-Class0, Hex),
    collector_hex_strip(Class0, ClassHex),
    atom_codes(ClassHex, CCs), length(CIdCs, 4), append(CIdCs, _, CCs), atom_codes(ClassId, CIdCs),
    (   memberchk(vendor-V0, Hex) -> collector_hex_strip(V0, VendorId) ; VendorId = '' ),
    (   memberchk(device-D0, Hex) -> collector_hex_strip(D0, DeviceId) ; DeviceId = '' ),
    findall(K=V, ( member(L, Body), collector_kv(L, 61, K, V1), collector_unquote(V1, V) ), Details),
    (   memberchk(subclass=SC, Details) -> ClassName = SC
    ;   memberchk(class=CN, Details) -> ClassName = CN
    ;   ClassName = ''
    ),
    (   memberchk(vendor=Vendor, Details) -> true ; Vendor = '' ),
    (   memberchk(device=Device, Details) -> true ; Device = '' ),
    Props = [address=Addr, class=ClassName, class_id=ClassId, vendor=Vendor, vendor_id=VendorId,
             device=Device, device_id=DeviceId, instance=Instance].

% geom disk list:
%   Geom name: ada0
%   Providers:
%   1. Name: ada0
%      Mediasize: 500107862016 (466G)
%      descr: Samsung SSD 860 EVO 500GB
%      lunid: 5002538e...      ident: S3Z...      rotationrate: 0
collector_freebsd_disks(Lines, Items) :-
    collector_geom_blocks(Lines, Blocks),
    findall(disk(Name, Props), ( member(block(Name, Body), Blocks),
                                 collector_geom_props(Name, Body, Props) ), Items).

collector_geom_blocks([], []).
collector_geom_blocks([L|T], [block(Name, Body)|R]) :-
    collector_prefix('Geom name:', L, N0), !,
    collector_trim(N0, Name),
    collector_geom_body(T, Body, Rest),
    collector_geom_blocks(Rest, R).
collector_geom_blocks([_|T], R) :- collector_geom_blocks(T, R).

collector_geom_body([L|T], B, Rest) :-
    (   collector_prefix('Geom name:', L, _) -> B = [], Rest = [L|T]
    ;   collector_geom_body(T, B1, Rest), B = [L|B1]
    ).
collector_geom_body([], [], []).

collector_geom_props(Name, Body, Props) :-
    findall(K-V, ( member(L, Body), collector_kv(L, 58, K, V) ), Pairs),
    memberchk('Mediasize'-MS, Pairs),
    collector_words(MS, [SizeA|_]), collector_number(SizeA, Size), Size > 0,
    findall(P, collector_geom_prop(Name, Pairs, Size, P), Props).

collector_geom_prop(_, _, Size, capacity_bytes=Size).
collector_geom_prop(_, Pairs, _, model=M) :- memberchk(descr-M, Pairs), M \== ''.
collector_geom_prop(_, Pairs, _, serial=S) :- memberchk(ident-S, Pairs), S \== ''.
collector_geom_prop(_, Pairs, _, wwn=W) :- memberchk(lunid-W, Pairs), W \== ''.
collector_geom_prop(_, Pairs, _, rotational=B) :-
    memberchk(rotationrate-R, Pairs),
    collector_number(R, N), ( N =:= 0 -> B = false ; B = true ).
collector_geom_prop(Name, Pairs, _, media=M) :-
    (   memberchk(rotationrate-R, Pairs), collector_number(R, N)
    ->  ( N =:= 0 -> M = ssd ; M = hdd )
    ;   ( atom_concat(nda, _, Name) ; atom_concat(nvd, _, Name) ), M = ssd
    ).
collector_geom_prop(Name, _, _, transport=nvme) :-
    ( atom_concat(nda, _, Name) ; atom_concat(nvd, _, Name) ).
collector_geom_prop(_, Pairs, _, platform_data=json(Obj)) :-
    findall(K=V, member(K-V, Pairs), Obj).

% kldstat: "Id Refs Address Size Name" and one row per module, name with ".ko"
collector_freebsd_modules([Header|Rows], [host(kernel_modules, Sorted)]) :-
    collector_words(Header, ['Id'|_]),
    findall(N, ( member(R, Rows), collector_words(R, [_, _, _, _, F|_]),
                 ( atom_concat(N0, '.ko', F) -> N = N0 ; N = F ) ), Names),
    msort(Names, Sorted).

% jls -n jid name path: "jid=1 name=web path=/usr/local/jails/web"
collector_freebsd_jails(Lines, Items) :-
    findall(container(Key, [runtime=jail, container_id=Jid, container_name=Name, state=running,
                            path=Path]),
            ( member(L, Lines), collector_words(L, Ws),
              findall(K-V, ( member(W, Ws), collector_kv(W, 61, K, V) ), Pairs),
              memberchk(jid-Jid, Pairs), memberchk(name-Name, Pairs), memberchk(path-Path, Pairs),
              atom_concat('jail-', Name, Key) ),
            Items).

% --- telemetry (issue #7), only with --telemetry ----------------------------------------

collector_freebsd_telemetry_command(uptime_load, seq([run(sysctl, ['vm.loadavg', 'kern.boottime']), run(date, ['-u', '+%s'])])).
collector_freebsd_telemetry_command(temps, opt(run(sysctl, ['-i', 'dev.cpu', 'hw.acpi.thermal']))).
collector_freebsd_telemetry_command(netstat, run(netstat, ['-ibn'])).
collector_freebsd_telemetry_command(iostat, run(iostat, ['-x', '-I'])).
collector_freebsd_telemetry_command(meminfo, run(sysctl, ['-i', 'hw.pagesize', 'vm.stats.vm.v_free_count', 'vm.stats.vm.v_inactive_count'])).

collector_freebsd_metric_source(load_average_1m, uptime_load).
collector_freebsd_metric_source(load_average_5m, uptime_load).
collector_freebsd_metric_source(load_average_15m, uptime_load).
collector_freebsd_metric_source(uptime_seconds, uptime_load).
collector_freebsd_metric_source(cpu_temperature, temps).
collector_freebsd_metric_source(board_temperature, temps).
collector_freebsd_metric_source(net_rx_bytes, netstat).
collector_freebsd_metric_source(net_tx_bytes, netstat).
collector_freebsd_metric_source(memory_available_bytes, meminfo).

% an NVMe controller (nvme0) reports on its disks nda0 or nvd0
collector_freebsd_smart_alias(Dev, Dev).
collector_freebsd_smart_alias(Dev, Disk) :-
    collector_prefix(nvme, Dev, N), collector_all_digits_atom(N),
    ( atom_concat(nda, N, Disk) ; atom_concat(nvd, N, Disk) ).

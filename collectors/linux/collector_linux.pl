% collector_linux.pl: Linux hardware inventory (issue #6, docs/collectors/linux.md).
%
% Implements the collector interface of collectors/common/collector.pl. Every
% command is read-only. Commands whose absence is normal (no ZFS, no container
% runtime, no PCI bus on a small ARM board) are optional; a missing command
% becomes unknown facts and an entry in `collection_errors`, never a guess. Files of
% /proc and /sys are read directly (collector_run.pl), not through cat, grep, tr or ls.

% collector_linux_command(?Name, ?Spec, ?Required)
collector_linux_command(uname, seq([run(uname, ['-s']), run(uname, ['-r']), run(uname, ['-m']), run(uname, ['-v'])]), required).
collector_linux_command(os_release, read(['/etc/os-release', '/usr/lib/os-release']), optional).
collector_linux_command(cpu, run(lscpu, []), required).
collector_linux_command(memory, read(['/proc/meminfo']), required).
collector_linux_command(board, files(['/sys/class/dmi/id/board_vendor', '/sys/class/dmi/id/board_name', '/sys/class/dmi/id/board_serial', '/sys/class/dmi/id/board_version', '/sys/class/dmi/id/sys_vendor', '/sys/class/dmi/id/product_name']), optional).
collector_linux_command(devicetree, opt(read(['/proc/device-tree/model'])), optional).
collector_linux_command(pci, run(lspci, ['-mm', '-nn']), optional).
collector_linux_command(vram, files(['/sys/class/drm/card*/device/mem_info_vram_total']), optional).
collector_linux_command(disks, run(lsblk, ['-b', '-d', '-n', '-P', '-o', 'NAME,SIZE,ROTA,TYPE,MODEL,SERIAL,WWN,TRAN']), optional).
collector_linux_command(nics, run(ip, ['-d', '-o', link, show]), optional).
collector_linux_command(addrs, run(ip, ['-o', addr, show]), optional).
collector_linux_command(nic_speed, files(['/sys/class/net/*/speed']), optional).
collector_linux_command(nic_wireless, exists(['/sys/class/net/*/wireless']), optional).
collector_linux_command(modules, run(lsmod, []), optional).
collector_linux_command(mounts, read(['/proc/mounts']), optional).
collector_linux_command(df, run(df, ['-k', '-P', '-l']), optional).
collector_linux_command(zpool, run(zpool, [list, '-H', '-p', '-o', 'name,size,allocated,free,health']), optional).
collector_linux_command(nixos_container, run('nixos-container', [list]), optional).

% collector_linux_binary(?Bin, ?Path): candidates in order. The historic locations
% (/bin, /sbin) also exist on merged-/usr systems, where they are links into /usr.
collector_linux_binary(uname, '/bin/uname').
collector_linux_binary(lscpu, '/usr/bin/lscpu').
collector_linux_binary(lspci, '/usr/bin/lspci').
collector_linux_binary(lsblk, '/bin/lsblk').
collector_linux_binary(ip, '/bin/ip').
collector_linux_binary(ip, '/sbin/ip').
collector_linux_binary(lsmod, '/bin/lsmod').
collector_linux_binary(lsmod, '/sbin/lsmod').
collector_linux_binary(df, '/bin/df').
collector_linux_binary(zpool, '/sbin/zpool').
collector_linux_binary('nixos-container', '/run/current-system/sw/bin/nixos-container').
collector_linux_binary(smartctl, '/usr/sbin/smartctl').
collector_linux_binary(git, '/usr/bin/git').            % sam-publish
collector_linux_binary('ssh-keygen', '/usr/bin/ssh-keygen').
collector_linux_binary(curl, '/usr/bin/curl').              % sam-alert

% collector_linux_key_source(?Key, ?Name): the command that provides a host attribute
collector_linux_key_source(os_name, os_release).
collector_linux_key_source(os_version, os_release).
collector_linux_key_source(kernel_name, uname).
collector_linux_key_source(kernel_release, uname).
collector_linux_key_source(kernel_version, uname).
collector_linux_key_source(architecture, uname).
collector_linux_key_source(board_vendor, board).
collector_linux_key_source(board_name, board).
collector_linux_key_source(board_serial, board).
collector_linux_key_source(kernel_modules, modules).
collector_linux_key_source(pci_devices, pci).
collector_linux_key_source(gpu_present, pci).
collector_linux_key_source(gpus, pci).
collector_linux_key_source(gpu_vram_bytes, vram).

% collector_linux_category(?Category, ?Names): commands that enumerate a category
collector_linux_category(disk, [disks]).
collector_linux_category(network_interface, [nics]).
collector_linux_category(zfs_pool, [zpool]).
collector_linux_category(filesystem, [mounts]).
collector_linux_category(container, [nixos_container]).

% collector_linux_parse(+Name, +Text, -Items): pure
collector_linux_parse(uname, T, I) :- collector_posix_uname(T, I).
collector_linux_parse(os_release, T, I) :- collector_linux_os_release(T, I).
collector_linux_parse(cpu, T, I) :- collector_linux_cpu(T, I).
collector_linux_parse(memory, T, I) :- collector_linux_memory(T, I).
collector_linux_parse(board, T, I) :- collector_linux_board(T, I).
collector_linux_parse(devicetree, T, I) :- collector_linux_devicetree(T, I).
collector_linux_parse(pci, T, I) :- collector_linux_pci(T, I).
collector_linux_parse(vram, T, I) :- collector_linux_vram(T, I).
collector_linux_parse(disks, T, I) :- collector_linux_disks(T, I).
collector_linux_parse(nics, T, I) :- collector_linux_nics(T, I).
collector_linux_parse(addrs, T, I) :- collector_linux_addrs(T, I).
collector_linux_parse(nic_speed, T, I) :- collector_linux_nic_speed(T, I).
collector_linux_parse(nic_wireless, T, I) :- collector_linux_nic_wireless(T, I).
collector_linux_parse(modules, T, I) :- collector_linux_modules(T, I).
collector_linux_parse(mounts, T, I) :- collector_posix_mounts(T, I).
collector_linux_parse(df, T, I) :- collector_posix_df(T, I).
collector_linux_parse(zpool, T, I) :- collector_posix_zpool(T, I).
collector_linux_parse(nixos_container, T, I) :- collector_posix_nixos_containers(T, I).
collector_linux_parse(loadavg, T, I) :- collector_linux_loadavg(T, I).
collector_linux_parse(uptime, T, I) :- collector_linux_uptime(T, I).
collector_linux_parse(temps, T, I) :- collector_linux_temps(T, I).
collector_linux_parse(netdev, T, I) :- collector_linux_netdev(T, I).
collector_linux_parse(diskstats, T, I) :- collector_linux_diskstats(T, I).
collector_linux_parse(meminfo, T, I) :- collector_linux_meminfo(T, I).

% --- OS -------------------------------------------------------------------------

% /etc/os-release: KEY=value, values possibly quoted
collector_linux_os_release(Lines, Items) :-
    findall(K-V, ( member(L, Lines), collector_kv(L, 61, K, V0), collector_unquote(V0, V) ), Pairs),
    findall(host(Key, V),
            ( ( Key = os_name, ( memberchk('PRETTY_NAME'-V, Pairs) ; memberchk('NAME'-V, Pairs) )
              ; Key = os_version, memberchk('VERSION_ID'-V, Pairs)
              ; Key = os_id, memberchk('ID'-V, Pairs) ),
              V \== '' ),
            Items0),
    collector_first_keys(Items0, Items),
    Items \== [].

% keep the first host(Key, _) of each key
collector_first_keys([], []).
collector_first_keys([host(K, V)|T], [host(K, V)|R]) :-
    findall(host(K2, V2), ( member(host(K2, V2), T), K2 \== K ), T2),
    collector_first_keys(T2, R).

% --- CPU and memory ----------------------------------------------------------------

% lscpu: "Key: value" lines. One cpu item per socket if lscpu reports sockets,
% otherwise one for all processors (arm and riscv kernels often report "-").
collector_linux_cpu(Lines, Items) :-
    findall(K-V, ( member(L, Lines), collector_kv(L, 58, K, V) ), Pairs),
    Pairs \== [],
    collector_pair_int(Pairs, 'Socket(s)', Sockets),
    Sockets >= 1, !,
    (   collector_pair_int(Pairs, 'Core(s) per socket', Cores) -> true ; true ),
    (   nonvar(Cores), collector_pair_int(Pairs, 'Thread(s) per core', Tpc)
    ->  Threads is Cores * Tpc
    ;   collector_pair_int(Pairs, 'CPU(s)', Total), Total mod Sockets =:= 0
    ->  Threads is Total // Sockets
    ;   true
    ),
    collector_cpu_props(Pairs, Cores, Threads, Props),
    collector_repeat(Sockets, cpu(Props), Items).
collector_linux_cpu(Lines, [cpu(Props)]) :-
    findall(K-V, ( member(L, Lines), collector_kv(L, 58, K, V) ), Pairs),
    Pairs \== [],
    (   collector_pair_int(Pairs, 'Core(s) per socket', Cores) -> true
    ;   collector_pair_int(Pairs, 'Core(s) per cluster', Cpc),
        collector_pair_int(Pairs, 'Cluster(s)', Clusters)
    ->  Cores is Cpc * Clusters
    ;   true
    ),
    (   collector_pair_int(Pairs, 'CPU(s)', Threads) -> true ; true ),
    collector_cpu_props(Pairs, Cores, Threads, Props).

collector_repeat(0, _, []) :- !.
collector_repeat(N, X, [X|R]) :- N1 is N - 1, collector_repeat(N1, X, R).

% lscpu prints a lone - for a field that does not apply
collector_dash('-').

% Cores and Threads may be unbound (not reported).
collector_cpu_props(Pairs, Cores, Threads, Props) :-
    findall(P, collector_cpu_prop(Pairs, Cores, Threads, P), Props).

collector_cpu_prop(Pairs, _, _, model=M) :-
    memberchk('Model name'-M, Pairs), \+ collector_dash(M), M \== ''.
collector_cpu_prop(Pairs, _, _, architecture=A) :- memberchk('Architecture'-A, Pairs).
collector_cpu_prop(_, Cores, _, cores=Cores) :- nonvar(Cores), Cores > 0.  % riscv lscpu reports 0
collector_cpu_prop(_, _, Threads, threads=Threads) :- nonvar(Threads), Threads > 0.
collector_cpu_prop(Pairs, _, _, max_mhz=Mhz) :- collector_pair_int(Pairs, 'CPU max MHz', Mhz).
collector_cpu_prop(Pairs, _, _, platform_data=json(Obj)) :-
    findall(K=V, member(K-V, Pairs), Obj).

% a numeric value of a key (a decimal like 3600.0000 is truncated)
collector_pair_int(Pairs, Key, Int) :-
    memberchk(Key-V, Pairs),
    collector_number(V, N),
    (   integer(N) -> Int = N ; catch(Int is truncate(N), _, Int is float_integer_part(N)) ).

% /proc/meminfo: "MemTotal:  16384000 kB"
collector_linux_memory(Lines, [memory(Props)]) :-
    findall(K-V, ( member(L, Lines), collector_kv(L, 58, K, V) ), Pairs),
    memberchk('MemTotal'-Total, Pairs),
    collector_kb_bytes(Total, Bytes),
    findall(P, ( P = (size_bytes=Bytes)
               ; memberchk('SwapTotal'-S, Pairs), collector_kb_bytes(S, SB), P = (swap_bytes=SB) ),
            Props).

collector_kb_bytes(Atom, Bytes) :-
    collector_words(Atom, [N, kB]),
    collector_number(N, K),
    collector_mul(K, 1024, Bytes).

% --- mainboard ---------------------------------------------------------------------

% grep -H output: "/sys/class/dmi/id/board_vendor:ASUSTeK COMPUTER INC."
collector_linux_board(Lines, Items) :-
    findall(host(Key, V),
            ( member(L, Lines), collector_kv(L, 58, Path, V), V \== '',
              collector_basename(Path, Base),
              collector_board_key(Base, Key) ),
            Items).

collector_board_key(board_vendor, board_vendor).
collector_board_key(board_name, board_name).
collector_board_key(board_serial, board_serial).
collector_board_key(board_version, board_version).
collector_board_key(sys_vendor, system_vendor).
collector_board_key(product_name, system_product).

% collector_basename(+Path, -Base): the part after the last '/'
collector_basename(Path, Base) :-
    atom_codes(Path, Cs),
    collector_split(Cs, 47, Parts),
    last(Parts, B),
    atom_codes(Base, B).

% boards without DMI (ARM, RISC-V) name themselves in the device tree
collector_linux_devicetree(Lines, [host(board_name, Name)]) :-
    Lines = [First|_], collector_trim(First, Name), Name \== ''.
collector_linux_devicetree(Lines, []) :- \+ ( member(L, Lines), collector_trim(L, T), T \== '' ).

% --- PCI ----------------------------------------------------------------------------

% lspci -mm -nn: 00:01.0 "Ethernet controller [0200]" "Red Hat, Inc. [1af4]" "Virtio 1.0 network device [1041]" -r01 ...
collector_linux_pci(Lines, Items) :-
    findall(Dev, ( member(L, Lines), collector_pci_line(L, Dev) ), Devices),
    collector_pci_items(Devices, Items).

collector_pci_line(Line, json(Props)) :-
    atom_codes(Line, Cs),
    collector_qtokens(Cs, [w(Addr), q(C), q(V), q(D)|Rest]),
    collector_name_id(C, Class, ClassId),
    collector_name_id(V, Vendor, VendorId),
    collector_name_id(D, Device, DeviceId),
    findall(P, collector_pci_extra_prop(Rest, P), Extra),
    append([address=Addr, class=Class, class_id=ClassId, vendor=Vendor, vendor_id=VendorId,
            device=Device, device_id=DeviceId], Extra, Props).

% "-r01" is the revision; the last two quoted fields are the subsystem vendor and device
collector_pci_extra_prop(Rest, revision=Rev) :-
    member(w(R), Rest), atom_concat('-r', Rev, R).
collector_pci_extra_prop(Rest, subsystem_vendor=N) :-
    findall(Q, member(q(Q), Rest), [SV, _]), collector_name_id(SV, N, _), N \== ''.
collector_pci_extra_prop(Rest, subsystem_device=N) :-
    findall(Q, member(q(Q), Rest), [_, SD]), collector_name_id(SD, N, _), N \== ''.

% "Ethernet controller [0200]" to Name and Id; without a trailing [id], Id is ''
collector_name_id(Text, Name, Id) :-
    atom_codes(Text, Cs),
    (   append(NameCs, [32, 91|After], Cs), \+ memberchk(91, After), append(IdCs, [93], After)
    ->  atom_codes(Name, NameCs), atom_codes(Id, IdCs)
    ;   Name = Text, Id = ''
    ).

% collector_qtokens(+Codes, -Tokens): w(Word) and q(Quoted text) tokens
collector_qtokens(Cs, Tokens) :-
    collector_drop_space(Cs, Cs1),
    (   Cs1 == [] -> Tokens = []
    ;   Cs1 = [34|R]
    ->  (   append(Q, [34|Rest], R) -> true ; Q = R, Rest = [] ),
        atom_codes(A, Q),
        Tokens = [q(A)|More],
        collector_qtokens(Rest, More)
    ;   collector_take_word(Cs1, W, Rest),
        atom_codes(A, W),
        Tokens = [w(A)|More],
        collector_qtokens(Rest, More)
    ).

% grep -H output of the VRAM size of the (AMD) cards: path:bytes. Total over cards.
collector_linux_vram(Lines, [host(gpu_vram_bytes, Total)]) :-
    findall(B, ( member(L, Lines), collector_kv(L, 58, _, V), collector_number(V, B), B > 0 ), Bs),
    Bs \== [],
    collector_sum(Bs, Total).
collector_linux_vram(Lines, []) :- \+ ( member(L, Lines), collector_trim(L, T), T \== '' ).

% --- disks ----------------------------------------------------------------------------

% lsblk -b -d -n -P: NAME="vda" SIZE="63999836160" ROTA="1" TYPE="disk" MODEL="" ...
% Only TYPE disk with a size: loop, rom and empty placeholder devices (nbd) are skipped.
collector_linux_disks(Lines, Items) :-
    findall(disk(Name, Props),
            ( member(L, Lines),
              atom_codes(L, Cs), collector_quoted_pairs(Cs, Pairs),
              memberchk('TYPE'-disk, Pairs), memberchk('NAME'-Name, Pairs),
              \+ collector_pseudo_disk(Name),
              memberchk('SIZE'-SizeA, Pairs), collector_number(SizeA, Size), Size > 0,
              findall(P, collector_disk_prop(Pairs, Size, P), Props) ),
            Items).

collector_disk_prop(_, Size, capacity_bytes=Size).
collector_disk_prop(Pairs, _, model=M) :- memberchk('MODEL'-M0, Pairs), collector_trim(M0, M), M \== ''.
collector_disk_prop(Pairs, _, serial=S) :- memberchk('SERIAL'-S0, Pairs), collector_trim(S0, S), S \== ''.
collector_disk_prop(Pairs, _, wwn=W) :- memberchk('WWN'-W0, Pairs), collector_trim(W0, W), W \== ''.
collector_disk_prop(Pairs, _, transport=T) :- memberchk('TRAN'-T, Pairs), T \== ''.
collector_disk_prop(Pairs, _, rotational=B) :-
    memberchk('ROTA'-R, Pairs), ( R == '1' -> B = true ; R == '0' -> B = false ).
collector_disk_prop(Pairs, _, media=M) :-
    memberchk('ROTA'-R, Pairs),
    (   memberchk('TRAN'-virtio, Pairs) -> M = virtual
    ;   memberchk('TRAN'-nvme, Pairs) -> M = ssd
    ;   memberchk('TRAN'-usb, Pairs) -> fail   % the rotational flag of USB bridges is unreliable
    ;   R == '0' -> M = ssd
    ;   R == '1' -> M = hdd
    ).
collector_disk_prop(Pairs, _, platform_data=json(Pairs2)) :-
    findall(K=V, member(K-V, Pairs), Pairs2).

% memory-backed and loop devices are not hardware
collector_pseudo_disk(Name) :- member(P, [zram, ram, loop]), atom_concat(P, _, Name), !.

% KEY="value" KEY2="value 2" ...; \xHH escapes in values are decoded
collector_quoted_pairs(Cs, Pairs) :-
    collector_drop_space(Cs, Cs1),
    (   Cs1 == [] -> Pairs = []
    ;   append(K, [61, 34|R], Cs1), \+ memberchk(61, K), !,
        collector_until_quote(R, V0, Rest),
        collector_hex_escapes(V0, V),
        atom_codes(KA, K), atom_codes(VA, V),
        Pairs = [KA-VA|More],
        collector_quoted_pairs(Rest, More)
    ;   Pairs = []
    ).

collector_until_quote([34|Rest], [], Rest) :- !.
collector_until_quote([92, 34|T], [34|V], Rest) :- !, collector_until_quote(T, V, Rest).
collector_until_quote([C|T], [C|V], Rest) :- collector_until_quote(T, V, Rest).
collector_until_quote([], [], []).

collector_hex_escapes([], []).
collector_hex_escapes([92, 120, A, B|T], [V|R]) :-
    collector_hexval(A, HA), collector_hexval(B, HB), !,
    V is HA * 16 + HB,
    collector_hex_escapes(T, R).
collector_hex_escapes([C|T], [C|R]) :- collector_hex_escapes(T, R).

collector_hexval(C, V) :- C >= 48, C =< 57, !, V is C - 48.
collector_hexval(C, V) :- C >= 97, C =< 102, !, V is C - 87.
collector_hexval(C, V) :- C >= 65, C =< 70, V is C - 55.

% --- network ----------------------------------------------------------------------------

% ip -d -o link show: one line per link, the original line breaks shown as "\":
%   11: eth0@if223: <FLAGS> mtu 65535 ... state UP ...\    link/ether 1e:10:01:a1:a7:a5 brd ...\    veth addrgenmode ...
collector_linux_nics(Lines, Items) :-
    findall(nic(Name, Props), ( member(L, Lines), collector_ip_link(L, Name, Props) ), Items).

collector_ip_link(Line, Name, Props) :-
    atom_codes(Line, Cs),
    collector_split(Cs, 92, [HeadCs, LinkCs|Extra]),
    atom_codes(Head, HeadCs), atom_codes(Link, LinkCs),
    collector_words(Head, [_Idx, NameW|HeadWords]),
    collector_link_name(NameW, Name),
    collector_words(Link, [LinkType|LinkWords]),
    atom_concat('link/', Type0, LinkType),
    collector_lower(Type0, Type),
    findall(W, ( member(S, Extra), atom_codes(A, S), collector_words(A, [W|_]),
                 W \== altname, W \== alias ), KindWords),
    (   KindWords = [Kind|_] -> Hints = [Type, Kind] ; Hints = [Type] ),
    collector_lower_list(Hints, Hints1),
    findall(P, collector_ip_link_prop(Head, HeadWords, Type, LinkWords, Hints1, P), Props).

% "eth0@if223:" to eth0
collector_link_name(W, Name) :-
    atom_codes(W, Cs),
    (   append(N, [64|_], Cs) -> true
    ;   append(N, [58], Cs) -> true
    ;   N = Cs
    ),
    atom_codes(Name, N).

collector_ip_link_prop(_, HeadWords, _, _, _, mtu=Mtu) :-
    append(_, [mtu, M|_], HeadWords), collector_number(M, Mtu).
collector_ip_link_prop(_, HeadWords, _, _, _, state=S) :-
    append(_, [state, S0|_], HeadWords), collector_lower(S0, S).
collector_ip_link_prop(_, _, ether, [Mac|_], _, mac=Mac).
collector_ip_link_prop(_, _, _, _, Hints, hints=Hints).
collector_ip_link_prop(Head, _, Type, _, Hints, platform_data=json([link_type=Type, hints=Hints,
                                                                    line=Head])).

% ip -o addr show: "11: eth0    inet 172.17.0.2/16 brd ... scope global eth0\ ..."
collector_linux_addrs(Lines, Items) :-
    findall(Name-Addr, ( member(L, Lines), collector_words(L, [_, Name, Fam, Addr|_]),
                         memberchk(Fam, [inet, inet6]) ), Pairs),
    findall(Name, member(Name-_, Pairs), Names0),
    collector_dedupe(Names0, Names),
    findall(nic(Name, [addresses=Addrs]),
            ( member(Name, Names), findall(A, member(Name-A, Pairs), Addrs) ),
            Items).

% grep -H output: /sys/class/net/eth0/speed:1000
collector_linux_nic_speed(Lines, Items) :-
    findall(nic(Name, [speed_mbps=Speed]),
            ( member(L, Lines), collector_kv(L, 58, Path, V), collector_number(V, Speed), Speed > 0,
              collector_net_name(Path, Name) ),
            Items).

% ls -d output: /sys/class/net/wlan0/wireless
collector_linux_nic_wireless(Lines, Items) :-
    findall(nic(Name, [wireless=true]),
            ( member(L, Lines), collector_net_name(L, Name) ), Items).

% /sys/class/net/<name>/...
collector_net_name(Path, Name) :-
    atom_codes(Path, Cs),
    collector_split(Cs, 47, [[], Sys, Class, Net, N|_]),
    atom_codes(sys, Sys), atom_codes(class, Class), atom_codes(net, Net),
    atom_codes(Name, N).

% --- kernel -------------------------------------------------------------------------------

% lsmod: "Module  Size  Used by" and one row per module
collector_linux_modules([Header|Rows], [host(kernel_modules, Sorted)]) :-
    collector_words(Header, [Module|_]), Module == 'Module',
    findall(N, ( member(R, Rows), collector_words(R, [N|_]) ), Names),
    msort(Names, Sorted).

% --- telemetry (issue #7), only with --telemetry ----------------------------------------

% collector_linux_telemetry_command(?Name, ?Spec)
collector_linux_telemetry_command(loadavg, read(['/proc/loadavg'])).
collector_linux_telemetry_command(uptime, read(['/proc/uptime'])).
collector_linux_telemetry_command(temps, files(['/sys/class/thermal/thermal_zone*/type', '/sys/class/thermal/thermal_zone*/temp', '/sys/class/hwmon/hwmon*/name', '/sys/class/hwmon/hwmon*/temp*_input'])).
collector_linux_telemetry_command(netdev, read(['/proc/net/dev'])).
collector_linux_telemetry_command(diskstats, read(['/proc/diskstats'])).
collector_linux_telemetry_command(meminfo, read(['/proc/meminfo'])).


% metric to the command that provides it (for the reason of an unknown observation)
collector_linux_metric_source(load_average_1m, loadavg).
collector_linux_metric_source(load_average_5m, loadavg).
collector_linux_metric_source(load_average_15m, loadavg).
collector_linux_metric_source(uptime_seconds, uptime).
collector_linux_metric_source(cpu_temperature, temps).
collector_linux_metric_source(board_temperature, temps).
collector_linux_metric_source(net_rx_bytes, netdev).
collector_linux_metric_source(net_tx_bytes, netdev).
collector_linux_metric_source(memory_available_bytes, meminfo).
collector_linux_metric_source(swap_used_bytes, meminfo).

% collector_linux_smart_alias(+Dev, +Disk): smartctl device Dev reports on inventory disk Disk.
% An NVMe controller (nvme0) reports on all its namespaces (nvme0n1, nvme0n2).
collector_linux_smart_alias(Dev, Dev).
collector_linux_smart_alias(Dev, Disk) :-
    collector_prefix(nvme, Dev, N), collector_all_digits_atom(N),
    atom_concat(Dev, n, P), collector_prefix(P, Disk, Ns), collector_all_digits_atom(Ns).

collector_all_digits_atom(A) :- atom_codes(A, [C|Cs]), collector_all_digits([C|Cs]).

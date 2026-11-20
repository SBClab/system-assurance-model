% collector_linux_telemetry.pl: Linux telemetry parsers (issue #7,
% docs/collectors/linux.md). The commands are in collector_linux.pl.
% Items: obs(Target, Metric, Value); Target is host, cpu, disk(Name) or nic(Name).

% /proc/loadavg: "2.06 2.65 2.83 1/1065 2819397"
collector_linux_loadavg([L|_], [obs(host, load_average_1m, A), obs(host, load_average_5m, B),
                                obs(host, load_average_15m, C)]) :-
    collector_words(L, [WA, WB, WC|_]),
    collector_number(WA, A), collector_number(WB, B), collector_number(WC, C).

% /proc/uptime: "1034653.95 3042124.95" (seconds up, seconds idle)
collector_linux_uptime([L|_], [obs(host, uptime_seconds, S)]) :-
    collector_words(L, [W|_]),
    collector_number(W, N),
    collector_to_int(N, S).

% grep -H . of thermal_zone*/type, temp and hwmon*/name, temp*_input, temp*_label:
% lines "path:content". The temperature (millidegrees) is attributed to the cpu or to
% the mainboard by the name of the sensor chip; other chips (nvme, wifi, gpu, battery)
% are not reported here. The maximum of each class is the observation.
collector_linux_temps(Lines, Items) :-
    findall(Dir-(File-V), ( member(L, Lines), collector_kv(L, 58, Path, V),
                            collector_split_path(Path, Dir, File) ), Rows),
    findall(Class-C, ( member(Dir-(File-TV), Rows), collector_temp_input(File),
                       collector_chip_name(Dir, Rows, Name), collector_chip_class(Name, Class),
                       collector_number(TV, Milli),
                       Milli > -100000, Milli < 250000, C is Milli / 1000.0 ),
            Temps),
    findall(obs(Target, Metric, Max),
            ( member(Class-Target-Metric, [cpu-cpu-cpu_temperature, board-host-board_temperature]),
              findall(C, member(Class-C, Temps), Cs), collector_max(Cs, Max) ),
            Items).

% "/sys/class/hwmon/hwmon2/temp1_input" to dir and file
collector_split_path(Path, Dir, File) :-
    atom_codes(Path, Cs),
    append(DirCs, [47|FileCs], Cs), \+ memberchk(47, FileCs), !,
    atom_codes(Dir, DirCs), atom_codes(File, FileCs).

collector_temp_input(File) :- ( File == temp ; collector_prefix(temp, File, R), collector_has(R, '_input') ), !.

% the chip name: hwmon "name" file, or the thermal zone "type" file, of the same directory
collector_chip_name(Dir, Rows, Name) :-
    (   memberchk(Dir-(name-N0), Rows) -> true ; memberchk(Dir-(type-N0), Rows) ),
    collector_lower(N0, Name).

collector_chip_class(Name, cpu) :-
    member(P, [coretemp, k10temp, zenpower, cpu, x86_pkg_temp, soc_thermal, 'soc-thermal', bcm2835]),
    collector_has(Name, P), !.
collector_chip_class(Name, board) :-
    member(P, [acpitz, pch_, nct, it87, it86, w83, f71, board, 'thermal-fan-est']),
    collector_has(Name, P), !.

% /proc/net/dev after the two header lines: "  eth0: rxbytes packets errs drop ... txbytes packets errs drop ..."
collector_linux_netdev(Lines, Items) :-
    findall(I, ( member(L, Lines), collector_kv(L, 58, Name, Rest), Name \== '',
                 \+ collector_has(Name, ' '),
                 collector_words(Rest, Ws), length(Ws, N), N >= 16,
                 collector_netdev_item(Name, Ws, I) ),
            Items).

collector_netdev_item(Name, Ws, obs(nic(Name), Metric, V)) :-
    member(Idx-Metric, [1-net_rx_bytes, 3-net_rx_errors, 4-net_rx_dropped,
                        9-net_tx_bytes, 11-net_tx_errors, 12-net_tx_dropped]),
    nth(Idx, Ws, W), collector_number(W, V0), collector_to_int(V0, V).

% /proc/diskstats: major minor name reads reads_merged sectors_read ms_read writes
% writes_merged sectors_written ms_write in_flight ms_io ...; a sector is 512 bytes
collector_linux_diskstats(Lines, Items) :-
    findall(I, ( member(L, Lines), collector_words(L, Ws), length(Ws, N), N >= 14,
                 nth(3, Ws, Name),
                 collector_diskstat_item(Name, Ws, I) ),
            Items).

collector_diskstat_item(Name, Ws, obs(disk(Name), disk_read_bytes, B)) :-
    nth(6, Ws, W), collector_number(W, S), collector_mul(S, 512, B).
collector_diskstat_item(Name, Ws, obs(disk(Name), disk_write_bytes, B)) :-
    nth(10, Ws, W), collector_number(W, S), collector_mul(S, 512, B).
collector_diskstat_item(Name, Ws, obs(disk(Name), disk_io_busy_ms, V)) :-
    nth(13, Ws, W), collector_number(W, V0), collector_to_int(V0, V).

% /proc/meminfo: MemAvailable (the kernel's estimate of memory available without
% swapping) and swap in use, SwapTotal - SwapFree
collector_linux_meminfo(Lines, Items) :-
    findall(K-V, ( member(L, Lines), collector_kv(L, 58, K, V) ), Pairs),
    findall(obs(memory, Metric, B),
            ( Metric = memory_available_bytes, memberchk('MemAvailable'-A, Pairs), collector_kb_bytes(A, B)
            ; Metric = swap_used_bytes, memberchk('SwapTotal'-T, Pairs), memberchk('SwapFree'-F, Pairs),
              collector_kb_bytes(T, TB), collector_kb_bytes(F, FB), B0 is TB - FB, collector_to_int(B0, B) ),
            Items),
    Items \== [].

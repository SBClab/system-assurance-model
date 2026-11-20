% collector_freebsd_telemetry.pl: FreeBSD telemetry parsers (issue #7,
% docs/collectors/freebsd.md). The commands are in collector_freebsd.pl.

% sysctl dev.cpu hw.acpi.thermal | grep temperature: "dev.cpu.0.temperature: 40.1C",
% "hw.acpi.thermal.tz0.temperature: 27.9C"; the maximum of each class
collector_freebsd_temps(Lines, Items) :-
    findall(Class-C, ( member(L, Lines), collector_kv(L, 58, Key, V0),
                       collector_temp_class(Key, Class),
                       atom_concat(Num, 'C', V0), collector_number(Num, C) ),
            Temps),
    findall(obs(Target, Metric, Max),
            ( member(Class-Target-Metric, [cpu-cpu-cpu_temperature, board-host-board_temperature]),
              findall(C, member(Class-C, Temps), Cs), collector_max(Cs, Max) ),
            Items).

collector_temp_class(Key, cpu) :- collector_prefix('dev.cpu.', Key, R), collector_has(R, '.temperature').
collector_temp_class(Key, board) :- collector_prefix('hw.acpi.thermal.', Key, R), collector_has(R, '.temperature').

% netstat -ibn: the Link rows, "re0* 1500 <Link#1> [address] Ipkts Ierrs Idrop Ibytes
% Opkts Oerrs Obytes Coll". The address is missing on some interfaces, so the
% counters are read from the end of the row.
collector_freebsd_netstat(Lines, Items) :-
    findall(I, ( member(L, Lines), collector_words(L, [Name0, _, Net|Rest]),
                 collector_prefix('<Link#', Net, _),
                 length(Rest, N), N >= 8,
                 collector_strip_star(Name0, Name),
                 collector_last_n(8, Rest, [_, IErr, IDrop, IBytes, _, OErr, OBytes, _]),
                 member(Metric-W, [net_rx_bytes-IBytes, net_tx_bytes-OBytes, net_rx_errors-IErr,
                                   net_tx_errors-OErr, net_rx_dropped-IDrop]),
                 collector_number(W, V0), collector_to_int(V0, V),
                 I = obs(nic(Name), Metric, V) ),
            Items).

collector_strip_star(Name0, Name) :- ( atom_concat(Name, '*', Name0) -> true ; Name = Name0 ).

collector_last_n(N, List, Last) :- length(List, Len), Skip is Len - N, length(Pre, Skip), append(Pre, Last, List).

% iostat -x -I: totals since boot: "device r/i w/i kr/i kw/i qlen tsvc_t/i sb/i"
% (kilobytes read and written, seconds busy)
collector_freebsd_iostat(Lines, Items) :-
    findall(I, ( member(L, Lines), collector_words(L, [Name, _, _, KR, KW, _, _, SB]),
                 collector_number(KR, R), collector_number(KW, W), collector_number(SB, S),
                 collector_kb_bytes_n(R, RB), collector_kb_bytes_n(W, WB),
                 SMs is S * 1000.0, collector_to_int(SMs, Ms),
                 member(I, [obs(disk(Name), disk_read_bytes, RB), obs(disk(Name), disk_write_bytes, WB),
                            obs(disk(Name), disk_io_busy_ms, Ms)]) ),
            Items).

collector_kb_bytes_n(KB, Bytes) :- B is float(KB) * 1024.0, collector_to_int(B, Bytes).

% sysctl -i hw.pagesize vm.stats.vm.v_free_count vm.stats.vm.v_inactive_count: free and
% inactive pages are available without paging (the counterpart of Linux MemAvailable)
collector_freebsd_meminfo(Lines, [obs(memory, memory_available_bytes, B)]) :-
    collector_bsd_sysctl(Lines, Pairs),
    memberchk('hw.pagesize'-P, Pairs), memberchk('vm.stats.vm.v_free_count'-F, Pairs),
    memberchk('vm.stats.vm.v_inactive_count'-I, Pairs),
    integer(P), integer(F), integer(I),
    B0 is (float(F) + float(I)) * float(P), collector_to_int(B0, B).

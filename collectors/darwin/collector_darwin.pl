% collector_darwin.pl: macOS inventory, minimal (issue #6, docs/collectors/macos.md).
%
% macOS is not a target of the ticket; this exists so the collector runs where the
% engine is developed. It reports the OS, kernel, processor, memory and network
% interfaces. Everything else is `unknown` ("not collected on darwin"), never absent.

collector_darwin_command(uname, seq([run(uname, ['-s']), run(uname, ['-r']), run(uname, ['-m']), run(uname, ['-v'])]), required).
collector_darwin_command(sw_vers, run(sw_vers, []), optional).
collector_darwin_command(sysctl, run(sysctl, ['-i', 'hw.model', 'hw.machine', 'machdep.cpu.brand_string', 'hw.physicalcpu', 'hw.logicalcpu', 'hw.memsize']), required).
collector_darwin_command(nics, run(ifconfig, ['-a']), optional).
collector_darwin_command(ports, run(networksetup, ['-listallhardwareports']), optional).

collector_darwin_binary(uname, '/usr/bin/uname').
collector_darwin_binary(date, '/bin/date').
collector_darwin_binary(sw_vers, '/usr/bin/sw_vers').
collector_darwin_binary(sysctl, '/usr/sbin/sysctl').
collector_darwin_binary(ifconfig, '/sbin/ifconfig').
collector_darwin_binary(networksetup, '/usr/sbin/networksetup').
collector_darwin_binary(smartctl, '/opt/homebrew/sbin/smartctl').
collector_darwin_binary(smartctl, '/usr/local/sbin/smartctl').
collector_darwin_binary(git, '/usr/bin/git').
collector_darwin_binary('ssh-keygen', '/usr/bin/ssh-keygen').
collector_darwin_binary(curl, '/usr/bin/curl').

collector_darwin_key_source(os_name, sw_vers).
collector_darwin_key_source(os_version, sw_vers).
collector_darwin_key_source(kernel_name, uname).
collector_darwin_key_source(kernel_release, uname).
collector_darwin_key_source(kernel_version, uname).
collector_darwin_key_source(architecture, uname).

collector_darwin_category(network_interface, [nics]).

collector_darwin_parse(uname, T, I) :- collector_posix_uname(T, I).
collector_darwin_parse(sw_vers, T, I) :- collector_darwin_sw_vers(T, I).
collector_darwin_parse(sysctl, T, I) :- collector_darwin_sysctl(T, I).
collector_darwin_parse(nics, T, I) :- collector_bsd_ifconfig(T, I).
collector_darwin_parse(ports, T, I) :- collector_darwin_ports(T, I).
collector_darwin_parse(uptime_load, T, I) :- collector_bsd_uptime_load(T, I).

% sw_vers: "ProductName:  macOS", "ProductVersion:  26.1", "BuildVersion:  25B78"
collector_darwin_sw_vers(Lines, Items) :-
    findall(K-V, ( member(L, Lines), collector_kv(L, 58, K, V) ), Pairs),
    memberchk('ProductName'-_, Pairs),
    memberchk('ProductVersion'-_, Pairs),
    findall(host(Key, V), ( member(Key-K, [os_name-'ProductName', os_version-'ProductVersion',
                                           os_build-'BuildVersion']), memberchk(K-V, Pairs) ), Items).

collector_darwin_sysctl(Text, [cpu(CpuProps), memory(MemProps)|Host]) :-
    collector_bsd_sysctl(Text, Pairs),
    Pairs \== [],
    findall(P, collector_darwin_cpu_prop(Pairs, P), CpuProps),
    findall(size_bytes=B, ( memberchk('hw.memsize'-B, Pairs), collector_whole(B) ), MemProps),
    findall(host(system_product, M), memberchk('hw.model'-M, Pairs), Host).

collector_darwin_cpu_prop(Pairs, model=M) :- memberchk('machdep.cpu.brand_string'-M, Pairs).
collector_darwin_cpu_prop(Pairs, architecture=A) :- memberchk('hw.machine'-A, Pairs).
collector_darwin_cpu_prop(Pairs, cores=C) :- memberchk('hw.physicalcpu'-C, Pairs), integer(C).
collector_darwin_cpu_prop(Pairs, threads=T) :- memberchk('hw.logicalcpu'-T, Pairs), integer(T).
collector_darwin_cpu_prop(Pairs, platform_data=json(Obj)) :-
    findall(K=V, member(K-V, Pairs), Obj).

% networksetup -listallhardwareports: "Hardware Port: Wi-Fi" then "Device: en0"
collector_darwin_ports(Lines, Items) :-
    collector_darwin_port_lines(Lines, none, Items).

collector_darwin_port_lines([], _, []).
collector_darwin_port_lines([L|T], Port, Items) :-
    (   collector_kv(L, 58, 'Hardware Port', P) -> collector_darwin_port_lines(T, P, Items)
    ;   collector_kv(L, 58, 'Device', Dev), Port \== none, collector_has(Port, 'Wi-Fi')
    ->  Items = [nic(Dev, [wireless=true])|Rest], collector_darwin_port_lines(T, none, Rest)
    ;   collector_darwin_port_lines(T, Port, Items)
    ).

% telemetry (issue #7): load and uptime only; see docs/collectors/macos.md
collector_darwin_telemetry_command(uptime_load, seq([run(sysctl, ['vm.loadavg', 'kern.boottime']), run(date, ['-u', '+%s'])])).

collector_darwin_metric_source(load_average_1m, uptime_load).
collector_darwin_metric_source(load_average_5m, uptime_load).
collector_darwin_metric_source(load_average_15m, uptime_load).
collector_darwin_metric_source(uptime_seconds, uptime_load).

collector_darwin_smart_alias(Dev, Dev).

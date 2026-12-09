% Telemetry (issue #7): metric registry, schema 1.1 observations, smartctl and system
% parsers, the collector with --telemetry, and the KB health rules.
% Run from the repository root.

% --- helpers ----------------------------------------------------------------------------

t_tel_json(Text, Lines) :- atom_codes(Text, Cs), collector_codes_lines(Cs, Lines).

t_tel_obs(Items, Target, Metric, Value) :- memberchk(obs(Target, Metric, Value), Items).

t_tel_collect(Fixture, Options, Snap, Errors) :-
    atom_concat('tests/fixtures/', Fixture, Dir),
    collector_collect(Options, fixture(Dir), Snap, Errors).

% observation of a component and metric: Obs is the json term
t_tel_observation(Snap, Comp, Metric, Obs) :-
    json_get(Snap, observations, All),
    member(Obs, All),
    json_get(Obs, component_id, CompId), atom_concat(_, Comp, CompId),
    json_get(Obs, metric, Metric), !.

t_tel_kb(Name) :-
    atom_concat('examples/', Name, P0), atom_concat(P0, '.json', P),
    kb_load_file(P, []).

% --- registry --------------------------------------------------------------------------

test_tel_registry_is_consistent :-
    forall(telemetry_metric(M, T, U, V, K),
           ( snapshot_entity_type(T), atom(U), memberchk(V, [integer, number, boolean, object]),
             memberchk(K, [gauge, counter, state, raw]), atom(M) )),
    % one definition per metric
    findall(M, telemetry_metric(M, _, _, _, _), Ms), sort(Ms, Sorted), length(Ms, N), length(Sorted, N).

test_tel_value_types :-
    telemetry_value_ok(integer, 5), \+ telemetry_value_ok(integer, 5.5), \+ telemetry_value_ok(integer, true),
    telemetry_value_ok(number, 5.5), telemetry_value_ok(boolean, false), \+ telemetry_value_ok(boolean, 1),
    telemetry_value_ok(object, json([a=1])).

test_tel_counter_rate_and_reset_edges :-
    telemetry_rate(100, 1000, 160, 1006, R), R =:= 10.0,
    telemetry_rate(7, 10, 7, 11, Zero), Zero =:= 0.0,
    \+ telemetry_rate(160, 1006, 20, 1012, _),
    \+ telemetry_rate(1, 10, 2, 10, _).

% --- smartctl parsing --------------------------------------------------------------------

t_tel_ata('{"smartctl":{"exit_status":0},"smart_status":{"passed":true},"temperature":{"current":41},"power_on_time":{"hours":100},"ata_smart_attributes":{"table":[{"id":5,"raw":{"value":8}},{"id":197,"raw":{"value":2}},{"id":198,"raw":{"value":0}},{"id":1,"raw":{"value":999}}]}}').

test_tel_smart_ata_values_and_raw :-
    t_tel_ata(T), t_tel_json(T, L),
    collector_smart_parse(sda, L, Items),
    t_tel_obs(Items, disk(sda), smart_passed, true),
    t_tel_obs(Items, disk(sda), temperature, 41),
    t_tel_obs(Items, disk(sda), power_on_hours, 100),
    t_tel_obs(Items, disk(sda), reallocated_sectors, 8),
    t_tel_obs(Items, disk(sda), pending_sectors, 2),
    t_tel_obs(Items, disk(sda), uncorrectable_sectors, 0),
    \+ t_tel_obs(Items, _, raw_read_error_rate, _),
    % the whole output is kept as the raw metric
    t_tel_obs(Items, disk(sda), smart_raw, json(Raw)), memberchk(smart_status=json([passed=true]), Raw).

test_tel_smart_nvme_values :-
    t_tel_json('{"smart_status":{"passed":true},"nvme_smart_health_information_log":{"critical_warning":0,"available_spare":100,"percentage_used":3,"media_errors":5}}', L),
    collector_smart_parse(nvme0, L, Items),
    t_tel_obs(Items, disk(nvme0), nvme_critical_warning, 0),
    t_tel_obs(Items, disk(nvme0), nvme_available_spare, 100),
    t_tel_obs(Items, disk(nvme0), nvme_percentage_used, 3),
    t_tel_obs(Items, disk(nvme0), nvme_media_errors, 5).

% a device without SMART (card reader, RAID volume): valid JSON, no health information
test_tel_smart_missing_health_data :-
    t_tel_json('{"smartctl":{"exit_status":0},"device":{"name":"/dev/sda","type":"scsi"}}', L),
    collector_smart_parse(sda, L, Items),
    \+ t_tel_obs(Items, _, smart_passed, _),
    \+ t_tel_obs(Items, _, temperature, _).

test_tel_smart_messages_are_notes :-
    t_tel_json('{"smartctl":{"messages":[{"string":"Smartctl open device: /dev/sda failed: Permission denied","severity":"error"}],"exit_status":2}}', L),
    collector_smart_parse(sda, L, Items),
    memberchk(obs_note(disk(sda), 'Smartctl open device: /dev/sda failed: Permission denied'), Items),
    \+ t_tel_obs(Items, _, smart_passed, _).

% malformed output: not JSON at all, truncated, trailing garbage
test_tel_smart_malformed_output_is_rejected :-
    forall(member(Text, ['smartctl: command not found', '{"smart_status":{"passed":tr', '{"a":1} garbage', '', '[1,2]']),
           ( t_tel_json(Text, L), \+ collector_smart_parse(sda, L, _) )).

% a value of the wrong type is dropped, never converted
test_tel_smart_wrongly_typed_values_are_dropped :-
    t_tel_json('{"smart_status":{"passed":"yes"},"temperature":{"current":"hot"},"power_on_time":{"hours":1.5},"ata_smart_attributes":{"table":[{"id":5,"raw":{"value":"many"}}]}}', L),
    collector_smart_parse(sda, L, Items),
    findall(M, member(obs(_, M, _), Items), Ms),
    Ms == [smart_raw].

test_tel_smart_scan :-
    t_tel_json('{"devices":[{"name":"/dev/sda","type":"sat"},{"name":"/dev/nvme0","type":"nvme"},{"name":"/dev/sda;reboot","type":"sat"},{"name":"/etc/passwd","type":"sat"},{"name":"/dev/sdb","type":"sat -x"}]}', L),
    collector_smart_scan(L, Items),
    Items == [smart_device(sda, sat), smart_device(nvme0, nvme)].   % unsafe names never reach a shell

% --- system parsers ----------------------------------------------------------------------

test_tel_linux_loadavg_uptime :-
    collector_linux_loadavg(['2.06 2.65 2.83 1/1065 2819397'], I1),
    t_tel_obs(I1, host, load_average_1m, 2.06), t_tel_obs(I1, host, load_average_15m, 2.83),
    collector_linux_uptime(['1034653.95 3042124.95'], [obs(host, uptime_seconds, 1034653)]),
    \+ collector_linux_loadavg(['garbage'], _),
    \+ collector_linux_uptime([], _).

test_tel_linux_temperatures_by_chip_class :-
    collector_linux_temps(['/sys/class/thermal/thermal_zone0/type:acpitz', '/sys/class/thermal/thermal_zone0/temp:27800',
                           '/sys/class/hwmon/hwmon1/name:nvme', '/sys/class/hwmon/hwmon1/temp1_input:39850',
                           '/sys/class/hwmon/hwmon2/name:coretemp', '/sys/class/hwmon/hwmon2/temp1_input:47000',
                           '/sys/class/hwmon/hwmon2/temp2_input:44000'], Items),
    t_tel_obs(Items, cpu, cpu_temperature, 47.0),
    t_tel_obs(Items, host, board_temperature, 27.8),
    length(Items, 2).                                         % the nvme chip is not a cpu or board sensor

test_tel_linux_temperatures_implausible_values_are_dropped :-
    collector_linux_temps(['/sys/class/hwmon/hwmon2/name:coretemp', '/sys/class/hwmon/hwmon2/temp1_input:-274000',
                           '/sys/class/hwmon/hwmon2/temp2_input:9999999'], []).

test_tel_linux_netdev_and_diskstats :-
    collector_linux_netdev(['Inter-|   Receive  |  Transmit', ' face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed',
                            '  eth0: 1005426763716 872180843    2 3790742    0     0          0   1211837 135943859865 535725197    0   19    0     0       0          0'], N),
    t_tel_obs(N, nic(eth0), net_rx_bytes, 1005426763716), t_tel_obs(N, nic(eth0), net_tx_bytes, 135943859865),
    t_tel_obs(N, nic(eth0), net_rx_errors, 2), t_tel_obs(N, nic(eth0), net_tx_dropped, 19),
    collector_linux_diskstats(['   8       0 sda 2450372 245884 879824247 2975699 47985954 11934097 2222557986 71743439 0 17279604 74719229 1 0 23664 90 0 0',
                               'too short'], D),
    t_tel_obs(D, disk(sda), disk_read_bytes, 450470014464),   % 879824247 sectors of 512 bytes
    t_tel_obs(D, disk(sda), disk_io_busy_ms, 17279604),
    length(D, 3).

% FreeBSD 14.3 output
test_tel_freebsd_parsers :-
    collector_bsd_uptime_load(['vm.loadavg: { 1.49 1.96 2.17 }',
                               'kern.boottime: { sec = 1781895996, usec = 896061 } Fri Jun 19 21:06:36 2026',
                               '1795043487'], U),
    t_tel_obs(U, host, load_average_5m, 1.96), t_tel_obs(U, host, uptime_seconds, 13147491),
    collector_freebsd_temps(['dev.cpu.15.temperature: 38.5C', 'dev.cpu.12.temperature: 40.1C',
                             'hw.acpi.thermal.tz0.temperature: 27.9C'], T),
    t_tel_obs(T, cpu, cpu_temperature, 40.1), t_tel_obs(T, host, board_temperature, 27.9),
    collector_freebsd_netstat(['Name Mtu Network Address Ipkts Ierrs Idrop Ibytes Opkts Oerrs Obytes Coll',
                               're0*    1500 <Link#1>   00:00:5e:00:53:01   10     1     2   5000   20   3   9000     0',
                               'lo0    16384 <Link#2>   lo0   729692329     0     0    462357271445    729692329     0    462357271445     0',
                               'lo0       - ::1/128      ::1  1650312   -   -   161735700  1650748  -  1791012  -'], N),
    t_tel_obs(N, nic(re0), net_rx_bytes, 5000), t_tel_obs(N, nic(re0), net_tx_errors, 3),
    t_tel_obs(N, nic(lo0), net_rx_bytes, 462357271445),       % no address column: counters are read from the end
    \+ t_tel_obs(N, nic('re0*'), _, _),
    collector_freebsd_iostat(['                        extended device statistics',
                              'device           r/i         w/i         kr/i         kw/i qlen   tsvc_t/i      sb/i',
                              'ada0       1555636.0 280035203.0  415510473.0 8668865380.0    0  1557177.0 1317700.3'], Io),
    t_tel_obs(Io, disk(ada0), disk_read_bytes, 425482724352),
    t_tel_obs(Io, disk(ada0), disk_io_busy_ms, 1317700300),
    collector_freebsd_meminfo(['hw.pagesize: 4096', 'vm.stats.vm.v_free_count: 1000',
                               'vm.stats.vm.v_inactive_count: 24'], M),
    t_tel_obs(M, memory, memory_available_bytes, 4194304),
    \+ collector_freebsd_meminfo(['hw.pagesize: 4096'], _).

% /proc/meminfo: available memory and swap in use (get_memory_telemetry, #18)
test_tel_linux_meminfo :-
    collector_linux_meminfo(['MemTotal:  8000 kB', 'MemAvailable:  5000 kB', 'SwapTotal:  2000 kB',
                             'SwapFree:  1500 kB'], M),
    t_tel_obs(M, memory, memory_available_bytes, 5120000), t_tel_obs(M, memory, swap_used_bytes, 512000),
    collector_linux_meminfo(['MemAvailable:  1 kB'], [obs(memory, memory_available_bytes, 1024)]),
    \+ collector_linux_meminfo(['MemTotal: 8 kB'], _).

% --- the collector with --telemetry -----------------------------------------------------------

test_tel_without_option_there_are_no_observations :-
    t_tel_collect('linux-telemetry', [], Snap, _),
    json_get(Snap, schema_version, '1.0'),
    \+ json_get(Snap, observations, _).

test_tel_collect_linux_observations :-
    t_tel_collect('linux-telemetry', [telemetry, interval(300)], Snap, Errors),
    json_get(Snap, schema_version, '1.1'),
    sam_schema(Schema), snapshot_validate(Schema, Snap, []),
    \+ member(error(_, _, required, _, _), Errors),
    t_tel_observation(Snap, '.sdb', reallocated_sectors, O1),
    json_get(O1, value, 8), json_get(O1, unit, count), json_get(O1, status, observed),
    json_get(O1, source, 'collector:linux'), json_get(O1, collection_interval_s, 300),
    json_get(O1, observed_at, At), atom_length(At, 20),
    json_get(O1, provenance, 'smartctl --json -a -d sat /dev/sdb'),
    t_tel_observation(Snap, '.nvme0n1', nvme_percentage_used, O2), json_get(O2, value, 3),   % controller nvme0 to namespace nvme0n1
    t_tel_observation(Snap, '.sda', disk_read_bytes, O3), json_get(O3, value, 450470014464),
    t_tel_observation(Snap, '.cpu0', cpu_temperature, O4), json_get(O4, value, 47.0),
    t_tel_observation(Snap, '.mem', memory_available_bytes, O5), json_get(O5, value, 5091971072),
    json_get(O5, provenance, 'read /proc/meminfo').

% raw source data is kept next to the normalized values
test_tel_collect_keeps_raw_smart_data :-
    t_tel_collect('linux-telemetry', [telemetry], Snap, _),
    t_tel_observation(Snap, '.sda', smart_raw, O),
    json_get(O, value, Raw), json_get(Raw, ata_smart_attributes, A), json_get(A, table, Table),
    length(Table, 6),
    json_get(O, unit, json), json_get(O, status, observed).

% a device smartctl does not list is unknown, with the reason, never healthy
test_tel_collect_unlisted_disk_is_unknown :-
    t_tel_collect('linux-telemetry', [telemetry], Snap, _),
    t_tel_observation(Snap, '.sdc', smart_passed, O),
    json_get(O, status, unknown), \+ json_get(O, value, _),
    json_get(O, provenance, 'not listed by smartctl --scan --json').

% smartctl missing: one error, every disk unknown
test_tel_collect_without_smartctl :-
    t_tel_collect('linux-telemetry-nosmart', [telemetry], Snap, Errors),
    sam_schema(Schema), snapshot_validate(Schema, Snap, []),
    member(error(smart_scan, _, optional, not_found, _), Errors),
    t_tel_observation(Snap, '.sda', smart_passed, O),
    json_get(O, status, unknown), \+ json_get(O, value, _),
    json_get(O, provenance, P), collector_has(P, not_found),
    t_tel_observation(Snap, '.sda', temperature, O2), json_get(O2, status, unknown),
    t_tel_observation(Snap, '.sda', disk_read_bytes, O3), json_get(O3, status, observed),  % /proc still works
    t_tel_observation(Snap, '.mem', swap_used_bytes, O4), json_get(O4, status, unknown),       % no meminfo.out
    json_get(O4, provenance, P4), collector_has(P4, 'read /proc/meminfo: not_found').

test_tel_collect_no_sensors_is_unknown_not_zero :-
    t_tel_collect('linux-minimal', [telemetry], Snap, _),
    sam_schema(Schema), snapshot_validate(Schema, Snap, []),
    json_get(Snap, observations, Obs),
    member(O, Obs), json_get(O, metric, board_temperature), !,
    json_get(O, status, unknown), \+ json_get(O, value, _),
    json_get(O, provenance, P), collector_has(P, not_found).

% smartctl exit status bits are not a failure; "command not found" is
test_tel_smart_exit_status :-
    collector_status_ok(smart_sda, 0), collector_status_ok(smart_sda, 64), collector_status_ok(smart_sda, 4),
    \+ collector_status_ok(smart_sda, 127), \+ collector_status_ok(smart_scan, 1),
    \+ collector_status_ok(cpu, 1).

% --- KB: freshness and health ------------------------------------------------------------------

test_tel_kb_loads_observations :-
    t_tel_kb('telemetry-storage-health'),
    kb_obs(_, 'disk:node-01.degraded', reallocated_sectors, 8, observed, _, 300),
    kb_obs_unknown(_, 'disk:node-01.unknown', smart_passed, _),
    \+ kb_obs(_, 'disk:node-01.unknown', smart_passed, _, _, _, _).

test_tel_kb_observation_states :-
    t_tel_kb('telemetry-storage-health'),
    kb_obs_state('disk:node-01.ok', smart_passed, current(true)),
    kb_obs_state('disk:node-01.stale', smart_passed, stale(true, Age)), Age > 86400,
    kb_obs_state('disk:node-01.unknown', smart_passed, unknown),
    kb_obs_state('disk:node-01.absent', smart_passed, absent),
    kb_obs_state('disk:node-01.unknown', temperature, current(36)),
    kb_stale_observation('disk:node-01.stale', temperature),
    \+ kb_stale_observation('disk:node-01.ok', temperature).

test_tel_kb_health_states :-
    t_tel_kb('telemetry-storage-health'),
    kb_health('disk:node-01.ok', healthy),
    kb_health('disk:node-01.degraded', degraded),
    kb_health('disk:node-01.critical', critical),
    kb_health('disk:node-01.stale', stale),
    kb_health('disk:node-01.unknown', unknown),             % temperature is fine, the verdict is missing
    kb_health('disk:node-01.absent', unknown),              % no observation: never healthy
    kb_health('cpu:node-01.cpu0', healthy),
    kb_health('host:node-01', unknown).                     % no board temperature

% the storage scenario: which disks are degraded, and why
test_tel_kb_degraded_storage :-
    t_tel_kb('telemetry-storage-health'),
    findall(D-S, kb_degraded_storage(D, S), L), sort(L, Sorted),
    Sorted == ['disk:node-01.critical'-critical, 'disk:node-01.degraded'-degraded],
    kb_health_reason('disk:node-01.degraded', reallocated_sectors, degraded),
    kb_health_reason('disk:node-01.critical', smart_passed, critical),
    \+ kb_health_reason('disk:node-01.ok', _, _).

test_tel_kb_thresholds :-
    kb_severity(temperature, 54, ok), kb_severity(temperature, 55, degraded), kb_severity(temperature, 65, critical),
    kb_severity(reallocated_sectors, 0, ok), kb_severity(reallocated_sectors, 1, degraded),
    kb_severity(nvme_available_spare, 50, ok), kb_severity(nvme_available_spare, 15, degraded),
    kb_severity(nvme_available_spare, 5, critical),
    kb_severity(nvme_critical_warning, 4, critical),
    \+ kb_severity(load_average_1m, 100, _).

test_tel_kb_freshness_thresholds :-
    kb_max_age(temperature, 300, 600),                       % two intervals
    kb_max_age(temperature, none, 900),                      % default of the fast class
    kb_max_age(smart_passed, none, 86400),
    kb_max_age(smart_passed, 60, 120).

% a newer unknown observation replaces an older value: the old value is not current any more
test_tel_kb_newer_unknown_wins :-
    kb_reset,
    assertz(kb_snapshot_time(1000)), assertz(kb_entity(d, disk)),
    assertz(kb_obs(h, d, smart_passed, true, observed, 900, 300)),
    assertz(kb_obs_unknown(h, d, smart_passed, 950)),
    kb_obs_state(d, smart_passed, unknown),
    kb_health(d, unknown),
    kb_reset.

% a critical current observation outranks a stale one
test_tel_kb_critical_outranks_stale :-
    kb_reset,
    assertz(kb_snapshot_time(100000)), assertz(kb_entity(d, disk)),
    assertz(kb_obs(h, d, smart_passed, true, observed, 1000, none)),
    assertz(kb_obs(h, d, temperature, 70, observed, 99990, none)),
    kb_health(d, critical),
    kb_reset.

test_tel_big_integer_atom :-
    telemetry_value_ok(integer, '99999999999999999999'),
    \+ telemetry_value_ok(integer, abc),
    \+ telemetry_value_ok(integer, 'x1').

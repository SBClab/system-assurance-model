% telemetry.pl: the registry of telemetry metrics (issue #7,
% docs/architecture/telemetry-model.md).
%
% Every observation names a metric of this registry. The registry fixes what the
% metric is measured on (the entity type of the component), its unit and its value
% type, so that two collectors cannot report the same thing in different units.
% A new metric is added here and in docs/architecture/telemetry-model.md.
%
% telemetry_metric(?Metric, ?ComponentType, ?Unit, ?ValueType, ?Kind)
%   ValueType: integer, number, boolean, object
%   Kind:      gauge    value at the observation time
%              counter  monotonic count since boot or since the device was reset
%              state    a verdict reported by the device (SMART overall health)
%              raw      the unparsed source data (an object), kept next to the normalized values

% storage (smartctl, collectors/common/collector_smart.pl)
telemetry_metric(smart_passed, disk, none, boolean, state).
telemetry_metric(smart_raw, disk, json, object, raw).
telemetry_metric(temperature, disk, celsius, number, gauge).
telemetry_metric(power_on_hours, disk, hours, integer, gauge).
telemetry_metric(reallocated_sectors, disk, count, integer, gauge).
telemetry_metric(pending_sectors, disk, count, integer, gauge).
telemetry_metric(uncorrectable_sectors, disk, count, integer, gauge).
telemetry_metric(nvme_critical_warning, disk, bitmask, integer, state).
telemetry_metric(nvme_available_spare, disk, percent, integer, gauge).
telemetry_metric(nvme_percentage_used, disk, percent, integer, gauge).
telemetry_metric(nvme_media_errors, disk, count, integer, counter).

% I/O load of a disk
telemetry_metric(disk_read_bytes, disk, bytes, integer, counter).
telemetry_metric(disk_write_bytes, disk, bytes, integer, counter).
telemetry_metric(disk_io_busy_ms, disk, milliseconds, integer, counter).

% host
telemetry_metric(cpu_temperature, cpu, celsius, number, gauge).
telemetry_metric(board_temperature, host, celsius, number, gauge).
telemetry_metric(load_average_1m, host, load, number, gauge).
telemetry_metric(load_average_5m, host, load, number, gauge).
telemetry_metric(load_average_15m, host, load, number, gauge).
telemetry_metric(uptime_seconds, host, seconds, integer, gauge).

% memory (/proc/meminfo, FreeBSD vm.stats)
telemetry_metric(memory_available_bytes, memory, bytes, integer, gauge).
telemetry_metric(swap_used_bytes, memory, bytes, integer, gauge).

% network interface counters
telemetry_metric(net_rx_bytes, network_interface, bytes, integer, counter).
telemetry_metric(net_tx_bytes, network_interface, bytes, integer, counter).
telemetry_metric(net_rx_errors, network_interface, count, integer, counter).
telemetry_metric(net_tx_errors, network_interface, count, integer, counter).
telemetry_metric(net_rx_dropped, network_interface, count, integer, counter).
telemetry_metric(net_tx_dropped, network_interface, count, integer, counter).

% telemetry_value_ok(+ValueType, +Value): the value has the type of the metric. An integer
% beyond max_integer of a 32-bit GNU Prolog is a float without fraction (collector_text.pl).
% The JSON reader returns an integer beyond max_integer as an atom of its digits.
telemetry_value_ok(integer, V) :- ( integer(V) ; float(V), V =:= float_integer_part(V) ; telemetry_digits(V) ), !.
telemetry_value_ok(number, V) :- ( number(V) ; telemetry_digits(V) ), !.
telemetry_value_ok(boolean, true) :- !.
telemetry_value_ok(boolean, false) :- !.
telemetry_value_ok(object, json(_)).

% an atom of digits that number_codes cannot read, i.e. an integer beyond max_integer
telemetry_digits(A) :-
    atom(A), atom_codes(A, [C|Cs]), ( C = 0'- -> Ds = Cs ; Ds = [C|Cs] ),
    Ds = [_|_], \+ ( member(D, Ds), \+ ( D >= 0'0, D =< 0'9 ) ),
    catch(( number_codes(_, [C|Cs]), fail ), error(_, _), true).

% telemetry_rate(+V0, +T0, +V1, +T1, -Rate): the rate of a counter per second between two
% samples (T in seconds). Fails when it is no value: the counter went down (a reset after a
% reboot or a device reset, never a negative rate), no time has passed, or a value is not a
% number. Shared by the alerting (src/alert_rules.pl) and the planned export (plan_ui_001).
telemetry_rate(V0, T0, V1, T1, Rate) :-
    number(V0), number(V1), T1 > T0, V1 >= V0,
    Rate is float(V1 - V0) / (T1 - T0).

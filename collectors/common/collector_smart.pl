% collector_smart.pl: smartctl JSON to telemetry items (issue #7,
% docs/collectors/smartmontools.md). The same for every platform.
%
% Items (the platform-independent kind of collector_telemetry.pl):
%   obs(disk(Dev), Metric, Value)    a normalized value, Metric from src/telemetry.pl
%   obs_note(disk(Dev), Text)        a message of smartctl, the reason for missing values
%   smart_device(Dev, Type)          a device of `smartctl --scan --json`
% The whole parsed output is also kept, as the value of the metric smart_raw.
% A value of the wrong type (a malformed output) is dropped, never converted.

% collector_smart_scan(+Lines, -Items): devices that smartctl knows
collector_smart_scan(Lines, Items) :-
    collector_parse_json(Lines, Json),
    (   collector_jpath(Json, [devices], Devs), is_list(Devs) -> true ; Devs = [] ),
    findall(smart_device(Dev, Type),
            ( member(D, Devs),
              collector_jpath(D, [name], Name), collector_jpath(D, [type], Type),
              atom_concat('/dev/', Dev, Name),
              collector_safe_word(Dev), collector_smart_type(Type) ),
            Items).

% the device types smartctl -d may get: those `smartctl --scan` reports for directly
% attached ATA, SCSI, NVMe and USB-bridged disks (FreeBSD: atacam). RAID controller
% types (megaraid,N, cciss,N, areca,N, 3ware,N) are not read.
collector_smart_type(T) :-
    memberchk(T, [ata, atacam, scsi, sat, 'sat,auto', 'sat,12', 'sat,16', nvme,
                  usbcypress, usbjmicron, usbprolific, usbsunplus,
                  sntasmedia, sntjmicron, sntrealtek]).

% device names: letters, digits, _ and , (no path, no option)
collector_safe_word(Atom) :-
    atom(Atom), atom_codes(Atom, [C|Cs]), C \== 45,
    forall(member(X, [C|Cs]), collector_safe_code(X)).

collector_safe_code(C) :- C >= 97, C =< 122.
collector_safe_code(C) :- C >= 65, C =< 90.
collector_safe_code(C) :- C >= 48, C =< 57.
collector_safe_code(95).
collector_safe_code(44).

% collector_smart_parse(+Dev, +Lines, -Items): fails if the output is not JSON
collector_smart_parse(Dev, Lines, Items) :-
    collector_parse_json(Lines, Json),
    Json = json(_),
    T = disk(Dev),
    findall(obs(T, M, V), collector_smart_metric(Json, M, V), Obs),
    collector_smart_notes(T, Json, Notes),
    append([obs(T, smart_raw, Json)|Obs], Notes, Items).

% the metrics of the registry that smartctl reports, each only if it has the right type
collector_smart_metric(J, smart_passed, V) :-
    collector_jpath(J, [smart_status, passed], V), ( V == true ; V == false ).
collector_smart_metric(J, temperature, V) :-
    collector_jpath(J, [temperature, current], V), number(V).
collector_smart_metric(J, power_on_hours, V) :-
    collector_jpath(J, [power_on_time, hours], V), integer(V).
collector_smart_metric(J, M, V) :-
    collector_jpath(J, [ata_smart_attributes, table], Table), is_list(Table),
    collector_ata_attribute(Id, M),
    member(A, Table), collector_jpath(A, [id], Id),
    collector_jpath(A, [raw, value], V), integer(V).
collector_smart_metric(J, M, V) :-
    collector_jpath(J, [nvme_smart_health_information_log], Log),
    collector_nvme_field(Key, M),
    collector_jpath(Log, [Key], V), integer(V).

% ATA attribute ids (the raw value of the vendor-independent ones)
collector_ata_attribute(5, reallocated_sectors).
collector_ata_attribute(197, pending_sectors).
collector_ata_attribute(198, uncorrectable_sectors).

collector_nvme_field(critical_warning, nvme_critical_warning).
collector_nvme_field(available_spare, nvme_available_spare).
collector_nvme_field(percentage_used, nvme_percentage_used).
collector_nvme_field(media_errors, nvme_media_errors).

collector_smart_notes(T, J, Notes) :-
    (   collector_jpath(J, [smartctl, messages], Ms), is_list(Ms) -> true ; Ms = [] ),
    findall(obs_note(T, S), ( member(M, Ms), collector_jpath(M, [string], S), atom(S) ), Notes).

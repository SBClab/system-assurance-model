% collector.pl: the common collector interface (issue #6,
% docs/architecture/collector-interface.md).
%
% A platform collector (collectors/linux, collectors/freebsd, collectors/darwin)
% implements, with its own prefix (collector_linux_, collector_freebsd_, ...):
%
%   collector_<p>_command(?Name, ?Spec, ?Required)  the allowlist: a read-only command spec
%                                                    (collector_run.pl); Required is required or optional
%   collector_<p>_binary(?Bin, ?Path)                the binaries of the specs by absolute path,
%                                                    candidates in order (no PATH lookup)
%   collector_<p>_parse(+Name, +Text, -Items)        pure: output text to src-less items
%   collector_<p>_key_source(?Key, ?Name)            host attribute to the command that fills it
%   collector_<p>_category(?Category, ?Names)        commands that enumerate a category
%
% This file runs them, with the same logic for every platform: detect the platform,
% run the allowlist, parse, record failures, and hand the items to
% collector_normalize.pl.

% collector_platform(+UnameS, -Platform)
collector_platform('Linux', linux).
collector_platform('FreeBSD', freebsd).
collector_platform('Darwin', darwin).

collector_version('0.0.0').

% Commands every platform runs first, before the platform is known (binaries of
% collector_posix_binary/2).
collector_common_command(platform, run(uname, ['-s'])).
collector_common_command(date, run(date, ['-u', '+%Y-%m-%dT%H:%M:%SZ'])).
collector_common_command(hostname, run(uname, ['-n'])).

% collector_spec_text(+Spec, -Text): a spec as text, for provenance and error messages
collector_spec_text(run(Bin, Args), T) :- !, collector_join([Bin|Args], ' ', T).
collector_spec_text(seq(Specs), T) :- !,
    findall(X, ( member(S, Specs), collector_spec_text(S, X) ), Xs), collector_join(Xs, '; ', T).
collector_spec_text(opt(S), T) :- !, collector_spec_text(S, T).
collector_spec_text(prefix(P, S), T) :- !, collector_spec_text(S, T0), format_to_atom(T, '~w, lines ~w*', [T0, P]).
collector_spec_text(read(Ps), T) :- !, collector_join(Ps, ' or ', T0), atom_concat('read ', T0, T).
collector_spec_text(files(Ps), T) :- !, collector_join(Ps, ' ', T0), atom_concat('read ', T0, T).
collector_spec_text(exists(Ps), T) :- collector_join(Ps, ' ', T0), atom_concat('list ', T0, T).

% platform dispatch to collector_<p>_<suffix>
collector_call(Platform, Suffix, Args) :-
    atom_concat('collector_', Platform, A),
    atom_concat(A, '_', B),
    atom_concat(B, Suffix, Pred),
    Goal =.. [Pred|Args],
    call(Goal).

collector_command(Platform, Name, Line, Required) :-
    collector_call(Platform, command, [Name, Line, Required]).

collector_key_source(Platform, Key, Name) :-
    collector_call(Platform, key_source, [Key, Name]).

collector_category(Platform, Category, Names) :-
    collector_call(Platform, category, [Category, Names]).

% collector_collect(+Options, +Runner, -Snapshot, -Errors)
%   Options: host_id(Id) to use a declared host id instead of the embedded one
%   (collectors/common/observer_config.pl) or one derived from the host name.
%   Errors: error(Name, Line, Required, Kind, Detail) for every command that failed.
% Throws error(collector_fatal(Message), _) if the platform, the time or the host
% identity cannot be established, or if the snapshot is not valid.
collector_collect(Options, Runner, Snapshot, Errors) :-
    collector_collect(Options, Runner, Snapshot, Errors, _).

% collector_collect(+Options, +Runner, -Snapshot, -Errors, -Names): also the names of the
% commands that ran, in order (for the operations of the commit record, --spool).
collector_collect(Options, Runner, Snapshot, Errors, Names) :-
    collector_common(Runner, platform, UnameS),
    (   collector_platform(UnameS, Platform) -> true
    ;   collector_fatal('unsupported platform ~w (supported: Linux, FreeBSD, Darwin)', [UnameS])
    ),
    collector_common(Runner, date, Now),
    (   collector_timestamp(Now) -> true
    ;   collector_fatal('cannot determine the time: date printed ~w', [Now])
    ),
    (   memberchk(host_id(HostId), Options) -> true
    ;   observer_get(host_id, HostId) -> true      % the binary is configured for one host
    ;   collector_common(Runner, hostname, HostName),
        collector_label(HostName, HL),
        atom_concat('host:', HL, HostId)
    ),
    findall(Name-Spec, collector_command(Platform, Name, Spec, _), Cmds0),
    findall(N-S, collector_common_command(N, S), Common),
    collector_run_all(Platform, Runner, Cmds0, Results1, Items1, Errors1),
    (   memberchk(telemetry, Options)
    ->  collector_telemetry(Platform, Runner, TCmds, Results2, Items2, Errors2)
    ;   TCmds = [], Results2 = [], Items2 = [], Errors2 = []
    ),
    append(Results1, Results2, Results),
    append(Items1, Items2, Items),
    append(Errors1, Errors2, Errors),
    append(Common, Cmds0, Cmds1),
    append(Cmds1, TCmds, Specs),
    findall(N-T, ( member(N-S, Specs), collector_spec_text(S, T) ), Cmds),
    findall(N, member(N-_, Specs), Names),
    Ctx = ctx(Platform, HostId, Now, Cmds),
    collector_snapshot(Ctx, Items, Results, Snapshot0),
    (   memberchk(telemetry, Options)
    ->  collector_add_observations(Ctx, Items, Results, Options, Snapshot0, Snapshot)
    ;   Snapshot = Snapshot0
    ),
    sam_schema(Schema),
    snapshot_validate(Schema, Snapshot, Problems),
    (   Problems == [] -> true
    ;   Problems = [error(Path, Msg)|_],
        collector_fatal('internal error: the snapshot is invalid: ~w: ~w', [Path, Msg])
    ).

collector_fatal(Format, Args) :-
    format_to_atom(Message, Format, Args),
    throw(error(collector_fatal(Message), collector_collect/4)).

% one line of output of a common command, trimmed
collector_common(Runner, Name, Value) :-
    collector_common_command(Name, Spec),
    collector_run(Runner, posix, Name, Spec, result(Status, Lines)),
    Status =:= 0,
    member(First, Lines),
    collector_trim(First, Value),
    Value \== '', !.
collector_common(_, Name, _) :-
    collector_fatal('the command for ~w failed', [Name]).

collector_timestamp(Now) :-
    atom_length(Now, 20),
    sub_atom(Now, 19, 1, 0, 'Z'),
    sub_atom(Now, 10, 1, _, 'T').

% collector_run_all(+Platform, +Runner, +Cmds, -Results, -Items, -Errors)
collector_run_all(_, _, [], [], [], []).
collector_run_all(Platform, Runner, [Name-Spec|T], [res(Name, Required, Outcome)|Rs], Items, Errors) :-
    (   collector_command(Platform, Name, Spec, Required0) -> Required = Required0 ; Required = optional ),
    collector_run(Runner, Platform, Name, Spec, result(Status, Lines)),
    % a failed command provides nothing: its partial output must not read as an observation
    (   collector_status_ok(Name, Status) -> St = 0 ; St = Status ),
    (   St \== 0
    ->  Parsed = [], ParseOk = true
    ;   catch(collector_parse(Platform, Name, Lines, Parsed), _, fail)
    ->  ParseOk = true
    ;   Parsed = [], ParseOk = false
    ),
    collector_outcome(St, ParseOk, Outcome),
    collector_tag(Parsed, Name, Tagged),
    (   Outcome = error(Kind, Detail)
    ->  collector_spec_text(Spec, Line),
        Errors = [error(Name, Line, Required, Kind, Detail)|ErrT]
    ;   Errors = ErrT
    ),
    collector_run_all(Platform, Runner, T, Rs, ItemsT, ErrT),
    append(Tagged, ItemsT, Items).

collector_outcome(127, _, error(not_found, 'command not found (exit status 127)')) :- !.
collector_outcome(timeout, _, error(timeout, Detail)) :- !,
    collector_limit(timeout_s, T), collector_limit(smartctl_timeout_s, TS),
    format_to_atom(Detail, 'no end within ~w s (smartctl ~w s), killed', [T, TS]).
collector_outcome(oversize, _, error(oversize, Detail)) :- !,
    collector_limit(output_bytes, M),
    format_to_atom(Detail, 'more than ~w bytes of output, discarded', [M]).
collector_outcome(S, _, error(failed, Detail)) :-
    S \== 0, !,
    format_to_atom(Detail, 'exit status ~w', [S]).
collector_outcome(_, false, error(unparsable, 'output could not be parsed')) :- !.
collector_outcome(_, _, ok).

collector_tag([], _, []).
collector_tag([I|T], Name, [src(Name, I)|R]) :- collector_tag(T, Name, R).

% --- telemetry (issue #7) -----------------------------------------------------------

% smartctl prints its JSON, with the reason in smartctl.messages, also when it exits
% with a bit set (exit status 1 to 255: command line, device open, health, error logs).
% Only "not found" (127) and "cannot execute" (126) mean no data.
collector_status_ok(_, 0) :- !.
collector_status_ok(Name, S) :- atom_concat(smart_, Dev, Name), Dev \== scan, integer(S), S > 0, S < 126.

% the parser of a command: smartctl output for smart_<device>, else the platform's
collector_parse(_, smart_scan, Lines, Items) :- !, collector_smart_scan(Lines, Items).
collector_parse(_, Name, Lines, Items) :- atom_concat(smart_, Dev, Name), !,
    collector_smart_parse(Dev, Lines, Items).
collector_parse(Platform, Name, Lines, Items) :- collector_call(Platform, parse, [Name, Lines, Items]).

% the smartctl commands: the scan, and one read of a device it listed
collector_smart_spec(scan, run(smartctl, ['--scan', '--json'])).
collector_smart_spec(device(Type, Path), run(smartctl, ['--json', '-a', '-d', Type, Path])).

% collector_telemetry(+Platform, +Runner, -Cmds, -Results, -Items, -Errors): the platform's
% telemetry commands, then smartctl on every device that `smartctl --scan` lists and that
% exists under /dev (not checked on replay: the devices are those of the captured host).
collector_telemetry(Platform, Runner, Cmds, Results, Items, Errors) :-
    findall(N-S, collector_call(Platform, telemetry_command, [N, S]), T0),
    collector_smart_spec(scan, Scan),
    Cmds1 = [smart_scan-Scan|T0],
    collector_run_all(Platform, Runner, Cmds1, R1, I1, E1),
    findall(Dev-Type, member(src(smart_scan, smart_device(Dev, Type)), I1), Devs0),
    collector_dedupe(Devs0, Devs),
    findall(Name-Spec,
            ( member(Dev-Type, Devs), atom_concat(smart_, Dev, Name), atom_concat('/dev/', Dev, Path),
              collector_smart_spec(device(Type, Path), Spec),
              ( Runner = fixture(_) -> true ; file_exists(Path) ) ),
            Cmds2),
    collector_run_all(Platform, Runner, Cmds2, R2, I2, E2),
    append(Cmds1, Cmds2, Cmds),
    append(R1, R2, Results),
    append(I1, I2, Items),
    append(E1, E2, Errors).

% --- operations (issue #18, docs/security/remote-observer.md#operation-set) --------------

% collector_operation(?Name, ?Operation): the operation a command belongs to. Every
% command of every allowlist belongs to exactly one (tests/test_collector_pipeline.pl).
collector_operation(N, get_os_information) :- memberchk(N, [platform, date, hostname, uname, os_release, os_version, sw_vers]), !.
collector_operation(N, get_inventory) :-
    memberchk(N, [cpu, memory, board, devicetree, pci, vram, modules, nics, addrs, nic_speed, nic_wireless,
                  nixos_container, sysctl, jails, ports]), !.
collector_operation(N, get_disk_inventory) :- memberchk(N, [disks, mounts, df]), !.
collector_operation(zpool, get_zfs_status) :- !.
collector_operation(N, get_cpu_telemetry) :- memberchk(N, [loadavg, uptime, temps, uptime_load]), !.
collector_operation(meminfo, get_memory_telemetry) :- !.
collector_operation(N, get_disk_statistics) :- memberchk(N, [diskstats, iostat]), !.
collector_operation(N, get_network_statistics) :- memberchk(N, [netdev, netstat]), !.
collector_operation(N, get_smart_health) :- atom(N), atom_concat(smart_, _, N).

collector_operation_order([get_os_information, get_inventory, get_disk_inventory, get_zfs_status,
                           get_cpu_telemetry, get_memory_telemetry, get_disk_statistics,
                           get_network_statistics, get_smart_health]).

% collector_operations(+Names, +Errors, -Ops): json([operation=Op, status=S]) for every
% operation of which a command ran; S is ok, or the kind of the first failed command
% of the operation (not_found, failed, unparsable, timeout, oversize).
collector_operations(Names, Errors, Ops) :-
    collector_operation_order(Order),
    findall(json([operation=Op, status=S]),
            ( member(Op, Order),
              findall(N, ( member(N, Names), collector_operation(N, Op) ), Ns), Ns \== [],
              (   member(N, Ns), member(error(N, _, _, Kind, _), Errors) -> S = Kind ; S = ok ) ),
            Ops).

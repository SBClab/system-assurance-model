% collector.pl: the common collector interface (issue #6,
% docs/architecture/collector-interface.md).
%
% A platform collector (collectors/linux, collectors/freebsd, collectors/darwin)
% implements, with its own prefix (collector_linux_, collector_freebsd_, ...):
%
%   collector_<p>_command(?Name, ?Line, ?Required)  the allowlist: a read-only command
%                                                    line; Required is required or optional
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

% Commands every platform runs first, with the same line (POSIX).
collector_common_command(platform, 'uname -s').
collector_common_command(date, 'date -u +%Y-%m-%dT%H:%M:%SZ').
collector_common_command(hostname, 'uname -n').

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
%   Options: host_id(Id) to use a declared host id instead of one derived from the host name.
%   Errors: error(Name, Line, Required, Kind, Detail) for every command that failed.
% Throws error(collector_fatal(Message), _) if the platform, the time or the host
% identity cannot be established, or if the snapshot is not valid.
collector_collect(Options, Runner, Snapshot, Errors) :-
    collector_common(Runner, platform, UnameS),
    (   collector_platform(UnameS, Platform) -> true
    ;   collector_fatal('unsupported platform ~w (supported: Linux, FreeBSD, Darwin)', [UnameS])
    ),
    collector_common(Runner, date, Now),
    (   collector_timestamp(Now) -> true
    ;   collector_fatal('cannot determine the time: date printed ~w', [Now])
    ),
    (   memberchk(host_id(HostId), Options) -> true
    ;   collector_common(Runner, hostname, HostName),
        collector_label(HostName, HL),
        atom_concat('host:', HL, HostId)
    ),
    findall(Name-Line, collector_command(Platform, Name, Line, _), Cmds0),
    findall(N-L, collector_common_command(N, L), Common),
    collector_run_all(Platform, Runner, Cmds0, Results1, Items1, Errors1),
    (   memberchk(telemetry, Options)
    ->  collector_telemetry(Platform, Runner, TCmds, Results2, Items2, Errors2)
    ;   TCmds = [], Results2 = [], Items2 = [], Errors2 = []
    ),
    append(Results1, Results2, Results),
    append(Items1, Items2, Items),
    append(Errors1, Errors2, Errors),
    append(Common, Cmds0, Cmds1),
    append(Cmds1, TCmds, Cmds),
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
    collector_common_command(Name, Line),
    collector_run(Runner, Name, Line, result(Status, Lines)),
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
collector_run_all(Platform, Runner, [Name-Line|T], [res(Name, Required, Outcome)|Rs], Items, Errors) :-
    (   collector_command(Platform, Name, Line, Required0) -> Required = Required0 ; Required = optional ),
    collector_run(Runner, Name, Line, result(Status, Lines)),
    % a failed command provides nothing: its partial output must not read as an observation
    (   collector_status_ok(Name, Status) -> St = 0 ; St = Status ),
    (   St =\= 0
    ->  Parsed = [], ParseOk = true
    ;   catch(collector_parse(Platform, Name, Lines, Parsed), _, fail)
    ->  ParseOk = true
    ;   Parsed = [], ParseOk = false
    ),
    collector_outcome(St, ParseOk, Outcome),
    collector_tag(Parsed, Name, Tagged),
    (   Outcome = error(Kind, Detail)
    ->  Errors = [error(Name, Line, Required, Kind, Detail)|ErrT]
    ;   Errors = ErrT
    ),
    collector_run_all(Platform, Runner, T, Rs, ItemsT, ErrT),
    append(Tagged, ItemsT, Items).

collector_outcome(127, _, error(not_found, 'command not found (exit status 127)')) :- !.
collector_outcome(S, _, error(failed, Detail)) :-
    S =\= 0, !,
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
collector_status_ok(Name, S) :- atom_concat(smart_, Dev, Name), Dev \== scan, S > 0, S < 126.

% the parser of a command: smartctl output for smart_<device>, else the platform's
collector_parse(_, smart_scan, Lines, Items) :- !, collector_smart_scan(Lines, Items).
collector_parse(_, Name, Lines, Items) :- atom_concat(smart_, Dev, Name), !,
    collector_smart_parse(Dev, Lines, Items).
collector_parse(Platform, Name, Lines, Items) :- collector_call(Platform, parse, [Name, Lines, Items]).

% collector_telemetry(+Platform, +Runner, -Cmds, -Results, -Items, -Errors): the platform's
% telemetry commands, then smartctl on every device that `smartctl --scan` lists.
collector_telemetry(Platform, Runner, Cmds, Results, Items, Errors) :-
    findall(N-L, collector_call(Platform, telemetry_command, [N, L]), T0),
    Cmds1 = [smart_scan-'smartctl --scan --json'|T0],
    collector_run_all(Platform, Runner, Cmds1, R1, I1, E1),
    findall(Dev-Type, member(src(smart_scan, smart_device(Dev, Type)), I1), Devs0),
    collector_dedupe(Devs0, Devs),
    findall(Name-Line, ( member(Dev-Type, Devs), atom_concat(smart_, Dev, Name),
                         format_to_atom(Line, 'smartctl --json -a -d ~w /dev/~w', [Type, Dev]) ),
            Cmds2),
    collector_run_all(Platform, Runner, Cmds2, R2, I2, E2),
    append(Cmds1, Cmds2, Cmds),
    append(R1, R2, Results),
    append(I1, I2, Items),
    append(E1, E2, Errors).

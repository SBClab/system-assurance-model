% collector_run.pl: running the allowlisted read-only commands (issues #6, #18,
% docs/security/remote-observer.md#binaries-arguments-and-paths).
%
% A runner executes one command spec and returns result(Status, Lines): the exit
% status and the standard output as a list of line atoms. Standard error is discarded. Runners:
%
%   real              execute the spec: programs without a shell (collectors/native/collector_spawn.c)
%   fixture(Dir)      read Dir/Name.out and Dir/Name.status (default 0); no
%                     .out file means the command was not found (status 127)
%   capture(Dir)      run for real and also store Dir/Name.out and .status, the
%                     format of fixture(Dir); used to record test fixtures
%
% A spec is a compile-time constant of a platform's allowlist, never input:
%
%   run(Bin, Args)     the program Bin of the platform's binary table, by absolute path, with
%                      the argument atoms Args, environment collector_env/1, the
%                      timeout and output limit of collector_limit/2
%   seq(Specs)         each in turn; the output concatenated, the status the first non-zero one
%   opt(Spec)          a non-zero exit status counts as 0 (timeout and oversize stay)
%   prefix(P, Spec)    only the output lines that start with P
%   read(Paths)        the first of the files Paths that can be read; status 1 if none
%   files(Patterns)    "path:line" for every non-empty line of every file the patterns match
%                      (the output of `grep -H .`); status 0
%   exists(Patterns)   the paths the patterns match, one per line (`ls -d`); status 0
%
% Patterns: absolute paths whose components may contain one `*`. Every path or pattern
% must be in collector_file_allowed/1, otherwise nothing is read (status 126).
% Status is an integer, or timeout or oversize (the program was killed, no output).

% collector_run(+Runner, +Platform, +Name, +Spec, -Result)
collector_run(real, Platform, _, Spec, Result) :- !, collector_exec(Platform, Spec, Result).
collector_run(fixture(Dir), _, Name, _, Result) :- !, collector_fixture(Dir, Name, Result).
collector_run(capture(Dir), Platform, Name, Spec, Result) :-
    collector_exec(Platform, Spec, Result),
    collector_store(Dir, Name, Result).

% the limits of docs/security/remote-observer.md#limits-timeouts-and-errors
collector_limit(output_bytes, 4194304).   % of one command or file
collector_limit(string_bytes, 4096).      % of one line, i.e. of one string in the snapshot
collector_limit(timeout_s, 30).
collector_limit(smartctl_timeout_s, 60).
collector_limit(git_timeout_s, 120).      % sam-publish: a push over a slow link
collector_limit(curl_timeout_s, 45).     % sam-alert: one message (curl itself gives up after 30)
collector_limit(grace_s, 5).              % SIGTERM to SIGKILL

% The whole environment of every program: the parsers expect the C locale; PATH only
% serves programs the binaries themselves start; TMPDIR is a private directory of the
% observer (collector_use_tmpdir/1), never an inherited or shared /tmp: /nonexistent
% until one is set, so a program that wants temporary space fails visibly.
collector_env(['LC_ALL=C', 'PATH=/usr/bin:/bin:/usr/sbin:/sbin', T]) :-
    collector_tmpdir(D), atom_concat('TMPDIR=', D, T).

collector_tmpdir(D) :-
    g_read(collector_tmpdir, D0),
    (   atom(D0), D0 \== [] -> D = D0 ; D = '/nonexistent' ).

% collector_use_tmpdir(+Dir): make Dir private (mode 0700, ours, not a link:
% collectors/native/collector_spawn.c) and the TMPDIR of every program from now on.
collector_use_tmpdir(Dir) :-
    (   collector_private_dir(Dir) -> g_assign(collector_tmpdir, Dir)
    ;   collector_fatal('~w cannot be a private temporary directory (not ours, or a link)', [Dir])
    ).

% The files read directly, never through cat, grep, tr or ls (Linux; FreeBSD and macOS
% read no files).
collector_file_allowed('/etc/os-release').
collector_file_allowed('/usr/lib/os-release').
collector_file_allowed('/proc/meminfo').
collector_file_allowed('/proc/mounts').
collector_file_allowed('/proc/loadavg').
collector_file_allowed('/proc/uptime').
collector_file_allowed('/proc/net/dev').
collector_file_allowed('/proc/diskstats').
collector_file_allowed('/proc/device-tree/model').
collector_file_allowed('/sys/class/dmi/id/board_vendor').
collector_file_allowed('/sys/class/dmi/id/board_name').
collector_file_allowed('/sys/class/dmi/id/board_serial').
collector_file_allowed('/sys/class/dmi/id/board_version').
collector_file_allowed('/sys/class/dmi/id/sys_vendor').
collector_file_allowed('/sys/class/dmi/id/product_name').
collector_file_allowed('/sys/class/drm/card*/device/mem_info_vram_total').
collector_file_allowed('/sys/class/net/*/speed').
collector_file_allowed('/sys/class/net/*/wireless').
collector_file_allowed('/sys/class/thermal/thermal_zone*/type').
collector_file_allowed('/sys/class/thermal/thermal_zone*/temp').
collector_file_allowed('/sys/class/hwmon/hwmon*/name').
collector_file_allowed('/sys/class/hwmon/hwmon*/temp*_input').

collector_exec(Platform, Spec, result(Status, Lines)) :-
    collector_do(Platform, Spec, Status, Lines).

% collector_do(+Platform, +Spec, -Status, -Lines)
collector_do(Platform, run(Bin, Args), Status, Lines) :- !,
    collector_env(Env),
    collector_spawn(Platform, Bin, Args, Env, '', Status, Lines).

collector_do(Platform, seq(Specs), Status, Lines) :- !,
    findall(S-L, ( member(Spec, Specs), collector_do(Platform, Spec, S, L) ), Rs),
    (   member(S-_, Rs), S \== 0 -> Status = S ; Status = 0 ),
    findall(X, ( member(_-L, Rs), member(X, L) ), Lines).
collector_do(Platform, opt(Spec), Status, Lines) :- !,
    collector_do(Platform, Spec, S, Lines),
    (   integer(S) -> Status = 0 ; Status = S ).
collector_do(Platform, prefix(P, Spec), Status, Lines) :- !,
    collector_do(Platform, Spec, Status, All),
    findall(L, ( member(L, All), atom_concat(P, _, L) ), Lines).
collector_do(_, Spec, 126, []) :-
    Spec =.. [F, Patterns], memberchk(F, [read, files, exists]),
    \+ forall(member(P, Patterns), collector_file_allowed(P)), !.
collector_do(_, read(Paths), Status, Lines) :- !,
    (   member(P, Paths), collector_read_limited(P, R) -> collector_read_result(R, Status, Lines)
    ;   Status = 1, Lines = []
    ).
collector_do(_, files(Patterns), Status, Lines) :- !,
    findall(F-R, ( member(P, Patterns), collector_glob(P, Fs), member(F, Fs),
                   collector_read_limited(F, R) ), Rs),
    (   memberchk(_-oversize, Rs)
    ->  Status = oversize, Lines = []
    ;   Status = 0,
        findall(L, ( member(F-codes(Cs), Rs), collector_codes_lines(Cs, Ls), member(X, Ls), X \== '',
                     atom_concat(F, ':', F1), atom_concat(F1, X, L) ), Lines)
    ).
collector_do(_, exists(Patterns), 0, Lines) :-
    findall(F, ( member(P, Patterns), collector_glob(P, Fs), member(F, Fs) ), Lines).

% collector_spawn(+Platform, +Bin, +Args, +Env, +Input, -Status, -Lines): run the program
% Bin of the binary table with Args, exactly the environment Env (a list of NAME=value)
% and Input on standard input ('': /dev/null). The publisher passes its own environment.
collector_spawn(Platform, Bin, Args, Env, Input, Status, Lines) :-
    (   collector_binary_path(Platform, Bin, Path), collector_fields([Path|Args], A), collector_fields(Env, E)
    ->  collector_timeout(Bin, T),
        collector_limit(output_bytes, Max), collector_limit(grace_s, G),
        collector_spawn_c(A, E, Input, Max, T, G, Status, Codes),
        collector_codes_lines(Codes, Lines)
    ;   Status = 127, Lines = []
    ).

% collector_spawn_raw(+Platform, +Bin, +Args, +Env, +Input, +MaxBytes, -Status, -Codes): the
% same, the output as the codes of its bytes, unchanged (collector_spawn/7 cleans it into
% lines). Status 127: no such program (or an argument with the separator code, or an
% Input of more than 16 KiB). For output that must be exact, e.g. a commit signature.
collector_spawn_raw(Platform, Bin, Args, Env, Input, Max, Status, Codes) :-
    (   collector_binary_path(Platform, Bin, Path), collector_fields([Path|Args], A), collector_fields(Env, E),
        collector_timeout(Bin, T), collector_limit(grace_s, G),
        collector_spawn_c(A, E, Input, Max, T, G, Status0, Codes0)
    ->  Status = Status0, Codes = Codes0
    ;   Status = 127, Codes = []
    ).

% collector_spawn_to_file(+Platform, +Bin, +Args, +Env, +Input, +OutFile, +MaxBytes, -Status, -Bytes):
% the output into OutFile (mode 0600, never through a link), Bytes of it. Nothing is
% written beyond MaxBytes or when the program is killed: Status timeout or oversize and
% no file. Status 127 as above, also when OutFile cannot be created.
collector_spawn_to_file(Platform, Bin, Args, Env, Input, OutFile, Max, Status, Bytes) :-
    (   collector_binary_path(Platform, Bin, Path), collector_fields([Path|Args], A), collector_fields(Env, E),
        collector_timeout(Bin, T), collector_limit(grace_s, G),
        collector_spawn_file_c(A, E, Input, OutFile, Max, T, G, Status0, Bytes0)
    ->  Status = Status0, Bytes = Bytes0
    ;   Status = 127, Bytes = 0
    ).

collector_read_result(oversize, oversize, []).
collector_read_result(codes(Cs), 0, Lines) :- collector_codes_lines(Cs, Lines).

collector_timeout(smartctl, T) :- !, collector_limit(smartctl_timeout_s, T).
collector_timeout(git, T) :- !, collector_limit(git_timeout_s, T).
collector_timeout(curl, T) :- !, collector_limit(curl_timeout_s, T).
collector_timeout(_, T) :- collector_limit(timeout_s, T).

% collector_binary_path(+Platform, +Bin, -Path): the path embedded in the binary
% (observer_config.pl), else the first candidate of the platform's table
% collector_<p>_binary(Bin, Path) that exists. No PATH lookup.
collector_binary_path(Platform, Bin, Path) :-
    (   observer_get(binary(Bin), Path0) -> Path = Path0, file_exists(Path)   % embedded: no other candidate
    ;   collector_call(Platform, binary, [Bin, Path]), file_exists(Path) -> true
    ;   \+ observer_configured, collector_nixos_path(Platform, Bin, Path), file_exists(Path)
    ).

% shortcut: an unconfigured (development) build on NixOS falls back to the system
% profile, which root controls; a configured observer must embed its binary paths.
collector_nixos_path(linux, Bin, Path) :-
    collector_call(linux, binary, [Bin, _]), !,
    atom_concat('/run/current-system/sw/bin/', Bin, Path).

% the argument vector as one atom, fields separated by code 31 (collector_spawn.c)
collector_fields(Atoms, Joined) :-
    forall(member(A, Atoms), ( atom(A), \+ sub_atom(A, _, _, _, '\x1f\') )),
    atom_codes(Sep, [31]),
    collector_join(Atoms, Sep, Joined).

% collector_read_limited(+File, -Result): codes(Codes), or oversize beyond the output
% limit; fails if the file cannot be opened or read (missing, permission, EIO of sysfs).
collector_read_limited(File, Result) :-
    collector_limit(output_bytes, Max),
    catch(open(File, read, S, [type(binary)]), _, fail),
    catch(collector_read_bytes(S, Max, Cs0, Over), _, Over = error),
    close(S),
    (   Over == error -> fail
    ;   Over == true -> Result = oversize
    ;   Result = codes(Cs0)
    ).

collector_read_bytes(S, N, Cs, Over) :-
    get_byte(S, B),
    (   B =:= -1 -> Cs = [], Over = false
    ;   N =:= 0 -> Cs = [], Over = true
    ;   Cs = [B|T], N1 is N - 1, collector_read_bytes(S, N1, T, Over)
    ).

% collector_glob(+Pattern, -Paths): the existing paths a pattern matches, sorted. A `*`
% matches within one component and never a name starting with a dot (not . or ..).
collector_glob(Pattern, Paths) :-
    atom_codes(Pattern, [0'/|Cs]),
    collector_split(Cs, 0'/, Parts),
    findall(P, ( collector_glob_parts(Parts, '', P), file_exists(P) ), Ps),
    msort(Ps, Paths).

collector_glob_parts([], Path, Path).
collector_glob_parts([Part|T], Dir, Path) :-
    (   append(Pre, [42|Suf], Part)
    ->  ( Dir == '' -> D = ('/') ; D = Dir ),
        catch(directory_files(D, Es), _, fail),
        member(E, Es),
        atom_codes(E, ECs), ECs = [C0|_], C0 =\= 46,
        append(Pre, Rest, ECs), append(_, Suf, Rest),
        Name = E
    ;   atom_codes(Name, Part)
    ),
    atom_concat(Dir, '/', D1),
    atom_concat(D1, Name, Next),
    collector_glob_parts(T, Next, Path).

collector_fixture(Dir, Name, result(Status, Lines)) :-
    collector_fixture_file(Dir, Name, '.out', OutFile),
    (   collector_read_file_codes(OutFile, Codes)
    ->  collector_codes_lines(Codes, Lines),  collector_fixture_file(Dir, Name, '.status', StFile),
        (   collector_read_file(StFile, StText), collector_trim(StText, StTrim),
            ( collector_number(StTrim, St) -> true ; memberchk(StTrim, [timeout, oversize]), St = StTrim )
        ->  Status = St
        ;   Status = 0
        )
    ;   Lines = [], Status = 127
    ).

collector_fixture_file(Dir, Name, Ext, File) :-
    atom_concat(Dir, '/', D),
    atom_concat(D, Name, DN),
    atom_concat(DN, Ext, File).

% collector_store(+Dir, +Name, +Result): write the fixture files of one command.
collector_store(Dir, Name, result(Status, Lines)) :-
    collector_make_dirs(Dir),
    collector_fixture_file(Dir, Name, '.out', OutFile),
    collector_fixture_file(Dir, Name, '.status', StFile),
    open(OutFile, write, S),
    forall(member(L, Lines), ( write(S, L), nl(S) )),
    close(S),
    format_to_atom(StText, '~w~n', [Status]),
    open(StFile, write, S2),
    write(S2, StText),
    close(S2).

% collector_make_dirs(+Dir): mkdir -p, without a shell
collector_make_dirs(Dir) :-
    atom_codes(Dir, Cs),
    (   Cs = [0'/|Rel] -> Start = '' ; Rel = Cs, Start = '.' ),
    collector_split(Rel, 0'/, Parts),
    collector_make_dirs(Parts, Start).

collector_make_dirs([], _).
collector_make_dirs([P|T], Base) :-
    (   P == [] -> Next = Base
    ;   atom_codes(N, P), atom_concat(Base, '/', B1), atom_concat(B1, N, Next),
        (   file_exists(Next) -> true ; make_directory(Next) )
    ),
    collector_make_dirs(T, Next).

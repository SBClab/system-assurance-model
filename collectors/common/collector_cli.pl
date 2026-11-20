% collector_cli.pl: the `sam-collect` command line (issue #6, docs/architecture/collector-interface.md).
%
%   sam-collect [--host-id host:NAME] [--telemetry [--interval SECONDS]] [--capture DIR | --replay DIR] [--spool DIR]
%   sam-collect --version | --help
%
% Prints one canonical snapshot (JSON, schema 1.0) of this machine's hardware
% inventory on standard output. With --telemetry the snapshot (schema 1.1) also has
% observations: SMART data, temperatures, load, counters (docs/architecture/telemetry-model.md);
% --interval declares the collection interval of the observations in seconds. The collector only runs the read-only commands of
% its allowlist. Exit codes: 0 complete, 1 snapshot printed but a required
% command failed (see standard error), 2 usage error or no snapshot possible.
% --capture DIR additionally stores the raw output of every command in DIR (the
% format of the parser test fixtures); DIR is the only thing the collector writes.
% --replay DIR runs no command: it reads the output stored by --capture and produces
% the snapshot of the host it was captured on (offline analysis, parser tests).
% --spool DIR writes the snapshot and the observer's record of the run into the spool of
% sam-publish instead of standard output (collector_spool.pl), replacing the previous entry.
% A binary built with an observer configuration (make collect OBSERVER_URL=...,
% collectors/common/observer_config.pl) uses its embedded host id and refuses another
% --host-id; --version shows the configuration.

% collector_cli(+Args, -ExitCode, -Stderr): the snapshot or help text goes to standard output,
% written as it is produced (see collector_json.pl).
collector_cli(Args, Code, Err) :-
    catch(once(collector_cli_(Args, Code, Err)), E, collector_cli_error(E, Code, Err)).

collector_cli_error(error(collector_fatal(Msg), _), 2, Err) :- !,
    format_to_atom(Err, 'sam-collect: ~w~n', [Msg]).
collector_cli_error(E, 2, Err) :-
    format_to_atom(Err, 'sam-collect: internal error: ~w~n', [E]).

collector_cli_(['--help'], 0, '') :- !, collector_usage(Usage), write(Usage).
collector_cli_(['--version'], 0, '') :- !,
    collector_version(V),
    observer_config_text(C),
    format('sam-collect ~w~n~w~n', [V, C]).
collector_cli_(Args, Code, Err) :-
    collector_options(Args, Options, Runner), !,
    (   memberchk(spool(Dir), Options)                  % a private TMPDIR in the spool
    ->  collector_make_dirs(Dir), collector_spool_file(Dir, tmp, Tmp), collector_use_tmpdir(Tmp)
    ;   true
    ),
    collector_collect(Options, Runner, Snapshot, Errors, Names),
    (   memberchk(spool(Dir), Options)
    ->  collector_spool_write(Dir, Snapshot, Errors, Names)
    ;   collector_write_json(user_output, Snapshot), nl(user_output)
    ),
    collector_error_lines(Errors, Err),
    (   member(error(_, _, required, _, _), Errors) -> Code = 1 ; Code = 0 ).
collector_cli_(_, 2, Usage) :- collector_usage(Usage).

collector_usage('usage: sam-collect [--host-id host:NAME] [--telemetry [--interval SECONDS]] [--capture DIR | --replay DIR] [--spool DIR]\n       sam-collect --version | --help\n').

% collector_options(+Args, -Options, -Runner)
collector_options(Args, Options, Runner) :- collector_options_(Args, [], Options, real, Runner).

collector_options_([], O, O, R, R).
collector_options_(['--host-id', Id|T], O0, O, R0, R) :- !,
    atom_concat('host:', _, Id),
    (   observer_get(host_id, Embedded), Embedded \== Id
    ->  collector_fatal('this binary observes ~w (embedded configuration), not ~w', [Embedded, Id])
    ;   true
    ),
    collector_options_(T, [host_id(Id)|O0], O, R0, R).
collector_options_(['--telemetry'|T], O0, O, R0, R) :- !,
    collector_options_(T, [telemetry|O0], O, R0, R).
collector_options_(['--interval', S|T], O0, O, R0, R) :- !,
    collector_number(S, N), integer(N), N >= 1,
    collector_options_(T, [interval(N)|O0], O, R0, R).
collector_options_(['--capture', Dir|T], O0, O, _, R) :- !,
    collector_options_(T, O0, O, capture(Dir), R).
collector_options_(['--replay', Dir|T], O0, O, _, R) :- !,
    collector_options_(T, O0, O, fixture(Dir), R).
collector_options_(['--spool', Dir|T], O0, O, R0, R) :- !,
    collector_options_(T, [spool(Dir)|O0], O, R0, R).

collector_error_lines([], '').
collector_error_lines([error(_, Line, Required, Kind, Detail)|T], Err) :-
    format_to_atom(L, 'sam-collect: ~w: ~w: ~w, ~w~n', [Required, Line, Kind, Detail]),
    collector_error_lines(T, Rest),
    atom_concat(L, Rest, Err).

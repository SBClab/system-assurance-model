% collector_run.pl: running the allowlisted read-only commands (issue #6).
%
% A runner executes one command line and returns result(Status, Lines): the exit
% status and the standard output as a list of line atoms. Standard error is discarded. Runners:
%
%   real              run the line with popen/3 (/bin/sh -c)
%   fixture(Dir)      read Dir/Name.out and Dir/Name.status (default 0); no
%                     .out file means the command was not found (status 127)
%   capture(Dir)      run for real and also store Dir/Name.out and .status, the
%                     format of fixture(Dir); used to record test fixtures
%
% The command lines come from the platform collectors' allowlists, never from
% input, so nothing a user or a monitored system supplies is ever executed.

% collector_run(+Runner, +Name, +Line, -Result)
collector_run(real, _, Line, Result) :- !, collector_exec(Line, Result).
collector_run(fixture(Dir), Name, _, Result) :- !, collector_fixture(Dir, Name, Result).
collector_run(capture(Dir), Name, Line, Result) :-
    collector_exec(Line, Result),
    collector_store(Dir, Name, Result).

% collector_exec(+Line, -Result): run in a subshell with standard input closed and
% standard error discarded; the exit status is appended to the output and split
% off again, so that no temporary files are needed.
collector_exec(Line, result(Status, Lines)) :-
    atom_concat('( ', Line, C1),
    atom_concat(C1, ' ) 2>/dev/null </dev/null; st=$?; printf ''\\nSAM_STATUS=%s\\n'' $st', Cmd),
    popen(Cmd, read, Stream),
    collector_read_codes(Stream, Codes),
    close(Stream),
    collector_split_status(Codes, Out, Status),
    collector_codes_lines(Out, Lines).

% The output ends with "\nSAM_STATUS=<n>\n"; without it the status is -1.
collector_split_status(Codes, Out, Status) :-
    reverse(Codes, [10|R1]),
    collector_digits(R1, RevDigits, R2),
    RevDigits \== [],
    atom_codes('\nSAM_STATUS=', Marker),
    reverse(Marker, RevMarker),
    append(RevMarker, RevOut, R2), !,
    reverse(RevDigits, Digits),
    number_codes(Status, Digits),
    reverse(RevOut, Out).
collector_split_status(Codes, Codes, -1).

collector_digits([C|T], [C|D], Rest) :- C >= 48, C =< 57, !, collector_digits(T, D, Rest).
collector_digits(Rest, [], Rest).

collector_fixture(Dir, Name, result(Status, Lines)) :-
    collector_fixture_file(Dir, Name, '.out', OutFile),
    (   collector_read_file_codes(OutFile, Codes)
    ->  collector_codes_lines(Codes, Lines),  collector_fixture_file(Dir, Name, '.status', StFile),
        (   collector_read_file(StFile, StText), collector_trim(StText, StTrim),
            collector_number(StTrim, St)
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
    format_to_atom(Mk, 'mkdir -p ''~w''', [Dir]),
    shell(Mk, 0),
    collector_fixture_file(Dir, Name, '.out', OutFile),
    collector_fixture_file(Dir, Name, '.status', StFile),
    open(OutFile, write, S),
    forall(member(L, Lines), ( write(S, L), nl(S) )),
    close(S),
    format_to_atom(StText, '~w~n', [Status]),
    open(StFile, write, S2),
    write(S2, StText),
    close(S2).

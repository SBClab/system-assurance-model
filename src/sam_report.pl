% sam_report.pl: the commands over a system repository's code (issue #20, docs/cli.md).
%
%   sam system-info DIR                               what `make system` needs to link
%   sam-<system> report DIR [--format text|json]      the selected profile's checks
%   sam-<system> query DIR NAME [ID] [--format ...]   one of kb_query_name/2
%
% report and query need the system's Prolog, so they run in the per-system binary
% build/sam-<system_id> only (`make system`), which carries sam_system_id/1
% (build/sam_system_<id>.pl). In the plain sam binary they are usage errors.
% Exit codes: report 0 no findings, 1 findings or an invalid system; query 0 answered,
% 1 invalid system or policy error; 2 usage, I/O, unknown entity or another system.

% sam_linked_system(-Id): the system linked into this binary; fails in plain sam.
% Called indirectly: plain sam does not define sam_system_id/1, so a direct call
% would not link.
sam_linked_system(Id) :-
    current_predicate(sam_system_id/1),
    call(sam_system_id, Id).

% sam_positional(+Args, +Pos0, +Format0, -Pos, -Format): the positional arguments in
% order and an optional --format.
sam_positional([], P, F, P, F).
sam_positional(['--format', V|T], P0, _, P, F) :-
    memberchk(V, [text, json]), !,
    sam_positional(T, P0, V, P, F).
sam_positional([A|T], P0, F0, P, F) :-
    \+ sub_atom(A, 0, 2, _, '--'), !,
    append(P0, [A], P1),
    sam_positional(T, P1, F0, P, F).

% --- system-info ---------------------------------------------------------------------

% Lines key=value: system_id, prolog (the entrypoint), tla_specification,
% tla_configuration; empty when the manifest has none. Only for a valid system: an
% invalid one prints its validation report to stderr and exits 1.
sam_exec_system_info(Args, Code, Out, Err) :-
    (   sam_positional(Args, [], text, [Dir], text)
    ->  sam_build(C, D),
        system_validate(Dir, build(C, D), opts(none, none, none), Result),
        sam_system_info(Result, Dir, Code, Out, Err)
    ;   Code = 2, Out = '', sam_usage(Err)
    ).

sam_system_info(io(M), _, 2, '', Err) :- !,
    format_to_atom(Err, 'sam: ~w~n', [M]).
sam_system_info(result([], _), Dir, 0, Out, '') :- !,
    sam_manifest(Dir, Manifest),
    findall(L, ( member(K-Path, [system_id-[system_id], prolog-[prolog, entrypoint],
                                  tla_specification-[tla, specification],
                                  tla_configuration-[tla, configuration]]),
                 system_field(Manifest, Path, V0),
                 ( V0 == null -> V = '' ; V = V0 ),
                 format_to_atom(L, '~w=~w~n', [K, V]) ), Ls),
    sam_concat_all(Ls, Out).
sam_system_info(Result, Dir, 1, '', Err) :-
    sam_system_result(Result, Dir, text, _, Err, _).

sam_manifest(Dir, Manifest) :-
    system_join(Dir, 'system.json', F),
    json_load(F, Manifest).

% --- report and query ------------------------------------------------------------------

sam_exec_report(Args, Code, Out, Err) :-
    (   sam_positional(Args, [], text, [Dir], Format)
    ->  sam_in_system(Dir, Format, report, Code, Out, Err)
    ;   Code = 2, Out = '', sam_usage(Err)
    ).

sam_exec_query(Args, Code, Out, Err) :-
    (   sam_positional(Args, [], text, [Dir, Name|Ids], Format),
        kb_query_name(Name, N),
        length(Ids, N)
    ->  sam_in_system(Dir, Format, query(Name, Ids), Code, Out, Err)
    ;   Code = 2, Out = '', sam_usage(Err)
    ).

sam_in_system(Dir, Format, Cmd, Code, Out, Err) :-
    (   sam_linked_system(Id)
    ->  sam_system_command(Id, Dir, Format, Cmd, Code, Out, Err)
    ;   Code = 2, Out = '',
        Err = 'sam: report and query need the per-system binary: make system SYSTEM=DIR builds build/sam-<system_id>\n'
    ).

% sam_system_command(+Id, +Dir, +Format, +Cmd, -Code, -Out, -Err): Cmd over the system
% in Dir with the code of system Id linked (what the tests call). The system is
% validated first; an invalid one prints its validation report.
sam_system_command(Id, Dir, Format, Cmd, Code, Out, Err) :-
    sam_build(C, D),
    system_validate(Dir, build(C, D), opts(none, none, none), Result),
    (   Result = result([], Meta)
    ->  json_get(Meta, system_id, SysId),
        (   SysId == Id
        ->  sam_load_system(Dir, Manifest),
            sam_run_command(Cmd, Manifest, Dir, Meta, Format, Code, Out, Err),
            kb_set_thresholds([])               % the system's limits do not outlive the command
        ;   Code = 2, Out = '',
            format_to_atom(Err, 'sam: ~w is system ~w, this binary is sam-~w~n', [Dir, SysId, Id])
        )
    ;   sam_system_result(Result, Dir, Format, Code, Out, Err)
    ).

% sam_load_system(+Dir, -Manifest): the model into the KB, the thresholds into
% kb_threshold/3. For a system that passed system_validate/4.
sam_load_system(Dir, Manifest) :-
    sam_manifest(Dir, Manifest),
    json_get(Manifest, model, M),
    json_get(M, infrastructure, Rel),
    system_join(Dir, Rel, Path),
    json_load(Path, Snap),
    kb_load_snapshot(Snap),
    system_thresholds(Manifest, Dir, Ts),
    kb_set_thresholds(Ts).

sam_run_command(report, Manifest, Dir, Meta, Format, Code, Out, '') :-
    system_checks(Manifest, Dir, Checks),
    kb_report(Checks, Findings),
    (   Findings == [] -> Code = 0 ; Code = 1 ),
    sam_report_out(Format, Dir, Checks, Findings, Meta, Out).
sam_run_command(query(Name, Ids), _, Dir, Meta, Format, Code, Out, Err) :-
    catch(( kb_query(Name, Ids, Results), Code = 0, Err = '',
            sam_query_out(Format, Dir, Name, Ids, Results, Meta, Out) ),
          Error,
          sam_query_error(Error, Code, Out, Err)).

sam_query_error(error(existence_error(kb_entity, Id), _), 2, '', Err) :- !,
    format_to_atom(Err, 'sam: unknown entity ~w~n', [Id]).
sam_query_error(Error, 1, '', Err) :-
    kb_policy_finding(Error, [finding(policy, _, M)]),
    format_to_atom(Err, 'sam: policy error: ~w~n', [M]).

% --- output ------------------------------------------------------------------------------

sam_report_out(text, Dir, Checks, Findings, Meta, Out) :-
    length(Findings, N),
    json_get(Meta, profile, P0),
    ( P0 == null -> P = none ; P = P0 ),
    format_to_atom(Head, '~w: ~w finding(s), profile ~w ~w~n', [Dir, N, P, Checks]),
    findall(L, ( member(finding(Ch, E, M), Findings),
                 (   E == null
                 ->  format_to_atom(L, '  ~w: ~w~n', [Ch, M])
                 ;   format_to_atom(L, '  ~w ~w: ~w~n', [Ch, E, M])
                 ) ), Ls),
    sam_meta_line(Meta, ML),
    append([Head|Ls], [ML], All),
    sam_concat_all(All, Out).
sam_report_out(json, Dir, Checks, Findings, Meta, Out) :-
    json_get(Meta, profile, P),
    findall(json([check=Ch, entity=E, message=M]), member(finding(Ch, E, M), Findings), JF),
    to_json(json([command=report, dir=Dir, profile=P, checks=Checks, findings=JF, metadata=Meta]), J),
    format_to_atom(Out, '~w~n', [J]).

sam_query_out(text, _, _, _, Results, _, Out) :-
    findall(L, ( member(R, Results), format_to_atom(L, '~w~n', [R]) ), Ls),
    sam_concat_all(Ls, Out).
sam_query_out(json, Dir, Name, Ids, Results, Meta, Out) :-
    to_json(json([command=query, dir=Dir, query=Name, arguments=Ids, results=Results, metadata=Meta]), J),
    format_to_atom(Out, '~w~n', [J]).

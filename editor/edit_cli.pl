% edit_cli.pl: the `sam-edit` command line (docs/cli.md#sam-edit).
%
%   sam-edit list sites DIR | racks DIR [--site ID] | hosts DIR [--rack ID | --site ID]
%   sam-edit list DIR HOST [--type TYPE]
%   sam-edit search name DIR REGEXP [--type TYPE] | dependents DIR ID [--transitive]
%   sam-edit add TYPE DIR [--parent ID] [--template | --from FILE|-] [--yes]
%   sam-edit modify DIR (ID | --name REGEXP) [--template | --from FILE|-] [--yes]
%   sam-edit delete DIR (ID | --name REGEXP) [--yes]
%
% A binary of its own because it writes the model file and runs a program (the editor), which
% `sam` never does. It writes one file only: the manifest's model.infrastructure inside DIR,
% never committing. Exit codes: 0 done (also: no answers), 1 the system or the result is
% invalid (nothing written), 2 usage, unknown id or unreadable file, 3 cancelled.
% Entry point: scripts/edit_main.pl. Linked with the collectors (the clock, SHA-256).

ed_usage('usage: sam-edit list sites DIR [--format text|json]\n       sam-edit list racks DIR [--site ID] [--format text|json]\n       sam-edit list hosts DIR [--rack ID | --site ID] [--format text|json]\n       sam-edit list DIR HOST [--type TYPE] [--format text|json]\n       sam-edit search name DIR REGEXP [--type TYPE] [--format text|json]\n       sam-edit search dependents DIR ID [--transitive] [--format text|json]\n       sam-edit add TYPE DIR [--parent ID] [--template | --from FILE|-] [--yes]\n       sam-edit modify DIR (ID | --name REGEXP) [--template | --from FILE|-] [--yes]\n       sam-edit delete DIR (ID | --name REGEXP) [--yes]\n       sam-edit --version | --help\n').

% ed_run(+Args, -Code): run, print.
ed_run(Args, Code) :-
    catch(once(ed_exec(Args, Code, Out, Err)), E,
          (   format_to_atom(Err, 'sam-edit: internal error: ~w~n', [E]), Out = '', Code = 2 )),
    write(Out),
    (   Err == '' -> true ; format(user_error, '~w', [Err]) ).

% ed_exec(+Args, -Code, -Stdout, -Stderr): what the tests call. The interactive parts
% (editor, prompts) use the terminal directly and only run where standard input is one.
ed_exec([], 2, '', Usage) :- !, ed_usage(Usage).
ed_exec(['--help'], 0, Usage, '') :- !, ed_usage(Usage).
ed_exec(['--version'], 0, Out, '') :- !,
    sam_version(V),
    format_to_atom(Out, 'sam-edit ~w~n', [V]).
ed_exec([Cmd|Rest], Code, Out, Err) :-
    memberchk(Cmd, [list, search, add, modify, delete]), !,
    (   catch(ed_command(Cmd, Rest, Code, Out, Err), ed_error(C, M), ed_fail(C, M, Code, Out, Err))
    ->  true
    ;   Code = 2, Out = '', ed_usage(Err)
    ).
ed_exec(_, 2, '', Usage) :- ed_usage(Usage).

ed_fail(Code, Msg, Code, '', Err) :- format_to_atom(Err, 'sam-edit: ~w~n', [Msg]).

ed_die(Code, Fmt, Args) :- format_to_atom(M, Fmt, Args), throw(ed_error(Code, M)).

% --- arguments -------------------------------------------------------------------------

% ed_args(+Args, +ValueOptions, +Flags, -Positional, -Options): Options is Name=Value
% (Name without the dashes, a flag has the value true). Fails on anything else.
ed_args([], _, _, [], []).
ed_args([A|T], Vs, Fs, Pos, Opts) :-
    (   atom_concat('--', Name, A), Name \== ''
    ->  (   memberchk(Name, Vs), T = [V|T1], \+ sub_atom(V, 0, 2, _, '--')
        ->  Opts = [Name=V|O1], ed_args(T1, Vs, Fs, Pos, O1)
        ;   memberchk(Name, Fs)
        ->  Opts = [Name=true|O1], ed_args(T, Vs, Fs, Pos, O1)
        ),
        \+ memberchk(Name=_, O1)
    ;   Pos = [A|P1], ed_args(T, Vs, Fs, P1, Opts)
    ).

ed_opt(Opts, Name, Default, V) :- ( memberchk(Name=V0, Opts) -> V = V0 ; V = Default ).

ed_format(Opts, Format) :-
    ed_opt(Opts, format, text, Format),
    memberchk(Format, [text, json]).

% --- the system ----------------------------------------------------------------------------

% ed_load(+Dir, -Sys): the validated system with its model in the knowledge base.
% Sys = sys(Dir, SystemId, ModelRel, ModelPath, Snapshot, Sha256). An invalid system or an
% unreadable one stops the command (exit 1, 2).
ed_load(Dir, sys(Dir, SystemId, ModelRel, Path, Snap, Sha)) :-
    sam_build(C, D),
    system_validate(Dir, build(C, D), opts(none, none, none), Result),
    (   Result = io(M) -> throw(ed_error(2, M))
    ;   Result = result([_|_], _) ->
        sam_system_result(Result, Dir, text, _, Report, _),
        throw(ed_error(1, Report))
    ;   true
    ),
    sam_manifest(Dir, Manifest),
    json_get(Manifest, system_id, SystemId),
    json_get(Manifest, model, Mo),
    json_get(Mo, infrastructure, ModelRel),
    system_join(Dir, ModelRel, Path),
    json_load(Path, Snap),
    collector_sha256_file(Path, Sha, _),
    kb_load_snapshot(Snap).

ed_entity(Id) :- kb_entity(Id, _).

ed_known(Id, What) :-
    (   ed_entity(Id) -> true ; ed_die(2, 'unknown ~w ~w', [What, Id]) ).

% --- list and search ------------------------------------------------------------------------

ed_command(list, Args, Code, Out, Err) :- !, ed_list(Args, Code, Out, Err).
ed_command(search, Args, Code, Out, Err) :- !, ed_search(Args, Code, Out, Err).
ed_command(add, Args, Code, Out, Err) :- !, ed_add(Args, Code, Out, Err).
ed_command(modify, Args, Code, Out, Err) :- !, ed_modify(Args, Code, Out, Err).
ed_command(delete, Args, Code, Out, Err) :- !, ed_delete(Args, Code, Out, Err).

ed_list(Args, Code, Out, Err) :-
    ed_args(Args, [format, site, rack, type], [], Pos, Opts),
    ed_format(Opts, Format),
    (   Pos = [What, Dir], memberchk(What, [sites, racks, hosts]), \+ sub_atom(Dir, _, _, _, ':')
    ->  ed_list_options(What, Allowed), ed_only(Opts, [format|Allowed]),
        ed_load(Dir, sys(_, _, _, _, Snap, _)),
        ed_list_what(What, Opts, Snap, Format, Out)
    ;   Pos = [Dir, Host]
    ->  ed_only(Opts, [format, type]),
        ed_load(Dir, sys(_, _, _, _, Snap, _)),
        (   kb_host(Host) -> true ; ed_die(2, '~w is not a host of the model', [Host]) ),
        ed_type_opt(Opts, Type),
        mq_on_host(Snap, Host, Type, Rows),
        ed_out_rows(Format, list, Dir, Rows, Out)
    ),
    Code = 0, Err = ''.

ed_type_opt(Opts, Type) :-
    (   memberchk(type=T, Opts)
    ->  (   snapshot_entity_type(T) -> Type = T ; ed_die(2, 'unknown entity type ~w', [T]) )
    ;   Type = none
    ).

ed_list_what(sites, _, Snap, Format, Out) :-
    mq_sites(Snap, Rows),
    ed_out_rows(Format, sites, '', Rows, Out).
ed_list_what(racks, Opts, Snap, Format, Out) :-
    (   memberchk(site=Site, Opts) -> ed_known(Site, site), ( kb_entity(Site, site) -> true ; ed_die(2, '~w is not a site', [Site]) ) ; Site = none ),
    mq_racks(Snap, Site, Rows),
    ed_out_rows(Format, racks, '', Rows, Out).
ed_list_what(hosts, Opts, Snap, Format, Out) :-
    (   memberchk(rack=R, Opts), memberchk(site=_, Opts) -> ed_die(2, '--rack and --site exclude each other', [])
    ;   memberchk(rack=R, Opts) -> ed_known(R, rack), Filter = rack(R)
    ;   memberchk(site=S, Opts) -> ed_known(S, site), Filter = site(S)
    ;   Filter = none
    ),
    mq_hosts(Snap, Filter, Groups),
    ed_out_groups(Format, Groups, Out).

ed_list_options(sites, []).
ed_list_options(racks, [site]).
ed_list_options(hosts, [rack, site]).

% every option is one of Allowed, else a usage error
ed_only(Opts, Allowed) :- forall(member(K=_, Opts), memberchk(K, Allowed)).

ed_search(Args, Code, Out, Err) :-
    ed_args(Args, [format, type], [transitive], Pos, Opts),
    ed_format(Opts, Format),
    Err = '', Code = 0,
    (   Pos = [name, Dir, Regexp], \+ memberchk(transitive=_, Opts)
    ->  ed_load(Dir, sys(_, _, _, _, Snap, _)),
        ed_type_opt(Opts, Type),
        catch(mq_search_name(Snap, Regexp, Type, Rows), error(syntax_error(M), _),
              ed_die(2, 'regular expression ~w: ~w', [Regexp, M])),
        ed_out_rows(Format, search, Dir, Rows, Out)
    ;   Pos = [dependents, Dir, Id], \+ memberchk(type=_, Opts)
    ->  ed_load(Dir, sys(_, _, _, _, Snap, _)),
        ed_known(Id, entity),
        mq_dependents(Snap, Id, Groups),
        (   memberchk(transitive=true, Opts) -> mq_dependents_transitive(Snap, Id, Trans) ; Trans = none ),
        ed_out_dependents(Format, Id, Groups, Trans, Out)
    ).

% --- output ----------------------------------------------------------------------------------

ed_row_line(row(Id, _, Name, Status), L) :-
    (   Name == '' -> format_to_atom(L, '~w  ~w~n', [Id, Status])
    ;   format_to_atom(L, '~w  ~w  ~w~n', [Id, Status, Name])
    ).

ed_row_json(row(Id, Type, Name, Status), json([id=Id, type=Type, name=Name, status=Status])).

ed_lines(Rows, Prefix, Text) :-
    findall(L, ( member(R, Rows), ed_row_line(R, L0), atom_concat(Prefix, L0, L) ), Ls),
    sam_concat_all(Ls, Text).

ed_json_out(Pairs, Out) :-
    to_json(json(Pairs), J),
    format_to_atom(Out, '~w~n', [J]).

% a flat list of rows; text groups by type for a host
ed_out_rows(text, list, _, Rows, Out) :- !,
    findall(T, member(row(_, T, _, _), Rows), Ts0), sort(Ts0, Ts),
    findall(B, ( member(T, Ts),
                 findall(R, ( member(R, Rows), R = row(_, T, _, _) ), Rs),
                 length(Rs, N), format_to_atom(H, '~w (~w)~n', [T, N]),
                 ed_lines(Rs, '  ', Ls), atom_concat(H, Ls, B) ), Bs),
    sam_concat_all(Bs, Out).
ed_out_rows(text, _, _, Rows, Out) :- !, ed_lines(Rows, '', Out).
ed_out_rows(json, What, Dir, Rows, Out) :-
    findall(J, ( member(R, Rows), ed_row_json(R, J) ), Js),
    ed_json_out([command=What, dir=Dir, results=Js], Out).

ed_out_groups(text, Groups, Out) :-
    findall(B, ( member(R-Rows, Groups),
                 (   R == none -> H = '(no rack)\n' ; format_to_atom(H, '~w~n', [R]) ),
                 ed_lines(Rows, '  ', Ls), atom_concat(H, Ls, B) ), Bs),
    sam_concat_all(Bs, Out).
ed_out_groups(json, Groups, Out) :-
    findall(json([rack=R1, hosts=Hs]), ( member(R-Rows, Groups), ( R == none -> R1 = null ; R1 = R ),
                                         findall(J, ( member(Row, Rows), ed_row_json(Row, J) ), Hs) ), Js),
    ed_json_out([command=hosts, results=Js], Out).

ed_out_dependents(text, Id, Groups, Trans, Out) :-
    findall(B, ( member(T-Rs, Groups), format_to_atom(H, '~w~n', [T]),
                 findall(L, ( member(row(F, _, N, _)-S, Rs), format_to_atom(L, '  ~w  ~w  ~w~n', [F, S, N]) ), Ls),
                 sam_concat_all([H|Ls], B) ), Bs),
    (   Trans == none -> Tail = ''
    ;   format_to_atom(H2, 'lost if ~w fails (depends_on, runs_on, hosted_by, without a quorum policy):~n', [Id]),
        ed_lines(Trans, '  ', L2), atom_concat(H2, L2, Tail)
    ),
    sam_concat_all(Bs, Direct),
    atom_concat(Direct, Tail, Out).
ed_out_dependents(json, Id, Groups, Trans, Out) :-
    findall(json([type=T, entities=Es]), ( member(T-Rs, Groups),
              findall(json([id=F, name=N, status=S, relationship_status=RS]),
                      member(row(F, _, N, S)-RS, Rs), Es) ), Gs),
    (   Trans == none -> Extra = []
    ;   findall(J, ( member(R, Trans), ed_row_json(R, J) ), Js), Extra = [transitive=Js]
    ),
    append([command=dependents, id=Id, results=Gs], Extra, Pairs),
    ed_json_out(Pairs, Out).

% --- add, modify, delete -----------------------------------------------------------------------

ed_add(Args, Code, Out, Err) :-
    ed_args(Args, [from, now, parent], [template, yes], Pos, Opts),
    Pos = [Type, Dir],
    (   snapshot_entity_type(Type) -> true ; ed_die(2, 'unknown entity type ~w', [Type]) ),
    ed_load(Dir, Sys),
    ed_parent(Opts, Type, Parent),
    Sys = sys(_, System, ModelRel, _, _, _),
    Ctx = ctx(System, ModelRel),
    ed_edit(add, Ctx, Type, new(Parent), Sys, Opts, Code, Out, Err).

ed_parent(Opts, Type, Parent) :-
    (   memberchk(parent=P, Opts)
    ->  ed_known(P, parent),
        (   mt_containment(Type, Rel), snapshot_endpoints(Rel, _, Tos), kb_entity(P, PT), memberchk(PT, Tos)
        ->  Parent = P
        ;   ed_die(2, 'a ~w cannot be placed in ~w', [Type, P])
        )
    ;   Parent = none
    ).

ed_modify(Args, Code, Out, Err) :-
    ed_args(Args, [from, now, name], [template, yes], Pos, Opts),
    (   Pos = [Dir, Id0], \+ memberchk(name=_, Opts)
    ;   Pos = [Dir], memberchk(name=_, Opts)
    ),
    ed_load(Dir, Sys),
    Sys = sys(_, System, ModelRel, _, Snap, _),
    ed_resolve(Snap, Id0, Opts, Id),
    kb_entity(Id, Type),
    ed_edit(modify(Id), ctx(System, ModelRel), Type, old(Snap, Id), Sys, Opts, Code, Out, Err).

ed_delete(Args, Code, Out, Err) :-
    ed_args(Args, [name], [yes], Pos, Opts),
    (   Pos = [Dir, Id0], \+ memberchk(name=_, Opts)
    ;   Pos = [Dir], memberchk(name=_, Opts)
    ),
    ed_load(Dir, Sys),
    Sys = sys(_, _, _, _, Snap, _),
    ed_resolve(Snap, Id0, Opts, Id),
    ed_display(Snap, Id),
    ed_consequences(Snap, Id),
    (   memberchk(yes=true, Opts) -> true
    ;   ed_is_tty, ed_ask('[c]ancel / [d]elete ? ', c, A), A == d -> true
    ;   ed_is_tty -> throw(ed_error(3, 'cancelled'))
    ;   throw(ed_error(3, 'not confirmed: pass --yes to delete without a terminal'))
    ),
    me_delete(Snap, Id, NewSnap, N),
    ed_validate(NewSnap, Errors),
    (   Errors == []
    ->  ed_commit(Sys, NewSnap),
        ed_hint(Sys, Hint),
        format_to_atom(Out, 'deleted ~w, ~w relationship(s)~n~w', [Id, N, Hint]),
        Code = 0, Err = ''
    ;   ed_error_text(Errors, NewSnap, Text),
        Code = 1, Out = '', format_to_atom(Err, 'sam-edit: the model without ~w is invalid, nothing written:~n~w', [Id, Text])
    ).

ed_hint(sys(Dir, _, ModelRel, _, _, _), Hint) :-
    format_to_atom(Hint, 'review: git -C ~w diff -- ~w~n', [Dir, ModelRel]).

% ed_resolve(+Snap, +Id|_, +Opts, -Id): the entity named, or the one --name matches
ed_resolve(_, Id0, Opts, Id) :-
    \+ memberchk(name=_, Opts), !,
    ed_known(Id0, entity), Id = Id0.
ed_resolve(Snap, _, Opts, Id) :-
    memberchk(name=Re, Opts),
    catch(mq_search_name(Snap, Re, none, Rows), error(syntax_error(M), _),
          ed_die(2, 'regular expression ~w: ~w', [Re, M])),
    (   Rows = [row(Id, _, _, _)] -> true
    ;   Rows == [] -> ed_die(2, 'no entity matches ~w', [Re])
    ;   ed_is_tty -> ed_pick(Rows, Id)
    ;   ed_lines(Rows, '  ', L),
        ed_die(2, '~w matches several entities, give the id:~n~w', [Re, L])
    ).

ed_pick(Rows, Id) :-
    findall(N-R, nth_row(Rows, N, R), Numbered),
    forall(member(N-row(I, _, Name, S), Numbered), format(user_error, '~w) ~w  ~w  ~w~n', [N, I, S, Name])),
    format(user_error, 'number (empty: cancel) ? ', []), flush_output(user_error),
    ed_read_line(Cs),
    (   catch(number_codes(K, Cs), _, fail), memberchk(K-row(Id, _, _, _), Numbered) -> true
    ;   throw(ed_error(3, 'cancelled'))
    ).

nth_row(Rows, N, R) :- nth_row(Rows, 1, N, R).
nth_row([R|_], N, N, R).
nth_row([_|T], N0, N, R) :- N1 is N0 + 1, nth_row(T, N1, N, R).

% the entity with all its relationships, in both directions
ed_display(Snap, Id) :-
    json_get(Snap, entities, Es), member(E, Es), json_get(E, id, Id), !,
    json_get(E, status, S), json_get(E, provenance, P),
    (   json_get(E, name, N) -> true ; N = '' ),
    format('~w  ~w  ~w~n  provenance: ~w~n', [Id, S, N, P]),
    mq_relationships(Snap, Id, Out, In),
    forall(member(rel(T, _, To, RS), Out), format('  ~w ~w (~w)~n', [T, To, RS])),
    forall(member(rel(T, F, _, RS), In), format('  ~w ~w ~w (~w)~n', [F, T, Id, RS])).

% what deleting Id leaves behind: entities placed in it, and what depends on it
ed_consequences(Snap, Id) :-
    findall(F, kb_rel(hosted_by, F, Id), Hosted0), sort(Hosted0, Hosted),
    mq_rows(Snap, Hosted, HRows),
    (   HRows == [] -> true
    ;   format('these entities lose their place (hosted_by ~w) and are not deleted:~n', [Id]),
        ed_lines(HRows, '  ', L1), write(L1)
    ),
    mq_dependents_transitive(Snap, Id, Deps),
    (   Deps == [] -> true
    ;   format('lost without ~w (depends_on, runs_on, hosted_by, no quorum policy):~n', [Id]),
        ed_lines(Deps, '  ', L2), write(L2)
    ).

% --- one edit --------------------------------------------------------------------------------------

% ed_edit(+Mode, +Ctx, +Type, +Spec, +Sys, +Opts, -Code, -Out, -Err)
ed_edit(Mode, Ctx, Type, Spec, Sys, Opts, Code, Out, Err) :-
    ed_verb(Mode, Verb),
    (   memberchk(template=true, Opts), memberchk(from=_, Opts)
    ->  ed_die(2, '--template and --from exclude each other', [])
    ;   memberchk(template=true, Opts)
    ->  mt_template(Verb, Ctx, Type, Spec, Text), atom_concat(Text, '\n', Out), Code = 0, Err = ''
    ;   memberchk(from=Src, Opts)
    ->  ed_now(Opts, Now), ed_read_source(Src, Read),
        ed_attempt_read(Read, Mode, Sys, Type, Now, Ctx, Result),
        ed_finish(Result, Sys, Code, Out, Err)
    ;   ed_is_tty
    ->  ed_now(Opts, Now), ed_display_spec(Spec),
        ed_interactive(Verb, Mode, Ctx, Type, Spec, Sys, Now, Result),
        ed_finish(Result, Sys, Code, Out, Err)
    ;   ed_die(2, 'no terminal: use --template to get a template and --from FILE (or -) to apply one', [])
    ).

ed_verb(add, add).
ed_verb(modify(_), modify).

ed_read_source('-', Result) :- !, mt_read_stream(user_input, Result).
ed_read_source(File, Result) :-
    (   file_exists(File) -> true ; ed_die(2, 'cannot read ~w', [File]) ),
    mt_read_file(File, Result).

% ed_attempt_read(+Read, ...): the outcome of a template: ok(NewSnap, Summary) or errors(Lines)
ed_attempt_read(errors(Es), _, _, _, _, _, errors(Ls)) :- !,
    findall(L, ( member(E, Es), ed_template_error_line(E, L) ), Ls).
ed_attempt_read(ok(Items), Mode, sys(_, _, _, _, Snap, _), Type, Now, Ctx, Result) :-
    mt_check(Mode, Snap, Type, Items, Errors),
    (   Errors \== []
    ->  findall(L, ( member(E, Errors), ed_template_error_line(E, L) ), Ls),
        Result = errors(Ls)
    ;   me_apply(Mode, Ctx, Now, Snap, Type, Items, NewSnap, Summary),
        ed_validate(NewSnap, MErrors),
        (   MErrors == []
        ->  Result = ok(NewSnap, Summary)
        ;   findall(L, ( member(error(P, M), MErrors), format_to_atom(L, 'the model would be invalid: ~w: ~w', [P, M]) ), Ls),
            Result = errors(Ls)
        )
    ).

ed_template_error_line(error(none, M), M) :- !.
ed_template_error_line(error(L, M), Line) :- format_to_atom(Line, 'line ~w: ~w', [L, M]).

% ed_finish(+Result, +Sys, -Code, -Out, -Err): write the change
ed_finish(errors(Ls), _, 1, '', Err) :- !,
    findall(L, ( member(M, Ls), format_to_atom(L, '  ~w~n', [M]) ), Lines),
    sam_concat_all(Lines, Text),
    atom_concat('sam-edit: the template is refused, nothing written:\n', Text, Err).
ed_finish(cancelled, _, 3, '', 'sam-edit: cancelled\n') :- !.
ed_finish(ok(NewSnap, Summary), Sys, 0, Out, '') :-
    me_summary_text(Summary, Text),
    Sys = sys(_, _, _, _, Snap, _),
    (   NewSnap == Snap
    ->  format_to_atom(Out, '~w~n', [Text])
    ;   ed_commit(Sys, NewSnap),
        ed_hint(Sys, Hint),
        format_to_atom(Out, '~w~n~w', [Text, Hint])
    ).

ed_validate(Snap, Errors) :-
    sam_schema(Schema),
    snapshot_validate(Schema, Snap, Errors).

ed_error_text(Errors, Snap, Text) :- sam_text_lines(Errors, Snap, Text).

% ed_now(+Opts, -Now): --now, else the clock (date -u)
ed_now(Opts, Now) :-
    (   memberchk(now=Now, Opts)
    ->  (   pl_regexp(Now, '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$', _) -> true
        ;   ed_die(2, '--now ~w: expected YYYY-MM-DDTHH:MM:SSZ', [Now])
        )
    ;   collector_common(real, date, Now)
    ).

% --- writing the model --------------------------------------------------------------------------------

% ed_commit(+Sys, +NewSnap): write next to the model and rename over it, unless the model
% changed since it was read (its SHA-256) or a temporary file is there already.
ed_commit(sys(_, _, ModelRel, Path, _, Sha), NewSnap) :-
    atom_concat(Path, '.sam-edit', Tmp),
    (   file_exists(Tmp)
    ->  ed_die(2, '~w exists: another sam-edit is running, or one stopped; remove the file if it is not running', [Tmp])
    ;   true
    ),
    catch(mw_write_file(Tmp, NewSnap), E, ( ed_remove(Tmp), ed_die(2, 'cannot write ~w: ~w', [Tmp, E]) )),
    (   collector_sha256_file(Path, Sha1, _), Sha1 == Sha
    ->  true
    ;   ed_remove(Tmp),
        ed_die(2, '~w changed while sam-edit was running: nothing written', [ModelRel])
    ),
    catch(rename_file(Tmp, Path), E2, ( ed_remove(Tmp), ed_die(2, 'cannot replace ~w: ~w', [Path, E2]) )).

ed_remove(File) :- catch(delete_file(File), _, true).

% --- the terminal ---------------------------------------------------------------------------------------

% ed_no_tty: asserted by the tests, which must never wait for an answer
:- dynamic(ed_no_tty/0).

ed_is_tty :- \+ ed_no_tty, shell('test -t 0', 0).

% ed_read_line(-Codes): a line of standard input without its newline; -1 at the end of input
ed_read_line(Cs) :-
    get_code(user_input, C),
    (   C =:= -1 -> Cs = [-1]
    ;   C =:= 10 -> Cs = []
    ;   Cs = [C|T], ed_read_line(T)
    ).

% ed_ask(+Prompt, +Default, -Answer): the first letter of the answer, lowercase; Default for an
% empty answer, c (cancel) at the end of input
ed_ask(Prompt, Default, Answer) :-
    format(user_error, '~w', [Prompt]), flush_output(user_error),
    ed_read_line(Cs),
    (   Cs == [-1] -> Answer = c
    ;   Cs = [C|_], C > 32 -> Lower is C \/ 32, char_code(Answer, Lower)
    ;   Answer = Default
    ).

% the editor: $VISUAL, $EDITOR, else vi
ed_editor(Cmd) :-
    (   environ('VISUAL', V), V \== '' -> Cmd = V
    ;   environ('EDITOR', E), E \== '' -> Cmd = E
    ;   Cmd = vi
    ).

% ed_shell_quote(+Atom, -Quoted): for the shell, in single quotes
ed_shell_quote(A, Q) :-
    atom_codes(A, Cs),
    findall(X, ( member(C, Cs), ( C =:= 39 -> member(X, [39, 92, 39, 39]) ; X = C ) ), Xs),
    kb_append_all([[39], Xs, [39]], All),
    atom_codes(Q, All).

ed_interactive(Verb, Mode, Ctx, Type, Spec, Sys, Now, Result) :-
    Sys = sys(_, _, _, Path, _, _),
    mt_template(Verb, Ctx, Type, Spec, Text),
    atom_concat(Path, '.sam-edit-template.pl', File),
    (   file_exists(File) -> ed_die(2, '~w exists: another sam-edit is running, or one stopped; remove the file if it is not running', [File]) ; true ),
    catch(ed_loop(Text, File, Mode, Sys, Type, Now, Ctx, Result), E, ( ed_remove(File), throw(E) )),
    ed_remove(File).

ed_loop(Text, File, Mode, Sys, Type, Now, Ctx, Result) :-
    ed_write_text(File, Text),
    ed_editor(Editor), ed_shell_quote(File, QF),
    format_to_atom(Cmd, '~w ~w', [Editor, QF]),
    (   shell(Cmd, 0) -> true ; ed_die(2, 'the editor ~w failed', [Editor]) ),
    mt_read_file(File, Read),
    ed_attempt_read(Read, Mode, Sys, Type, Now, Ctx, Attempt),
    (   Attempt = errors(Ls)
    ->  ed_file_text(File, Edited),
        ed_with_errors(Ls, Edited, Text1),
        forall(member(L, Ls), format(user_error, 'error: ~w~n', [L])),
        ed_ask('[e]dit again / [c]ancel ? ', e, A),
        (   A == e -> ed_loop(Text1, File, Mode, Sys, Type, Now, Ctx, Result)
        ;   Result = cancelled
        )
    ;   Result = Attempt
    ).

ed_write_text(File, Text) :-
    open(File, write, S), write(S, Text), nl(S), close(S).

ed_file_text(File, Text) :-
    open(File, read, S), ed_read_all(S, Cs), close(S),
    atom_codes(Text, Cs).

ed_read_all(S, Cs) :-
    get_code(S, C),
    (   C =:= -1 -> Cs = [] ; Cs = [C|T], ed_read_all(S, T) ).

% the errors as `% error:` lines at the top, those of an earlier round removed
ed_with_errors(Ls, Edited, Text) :-
    atom_codes(Edited, Cs),
    ed_strip_errors(Cs, Rest),
    findall(L, ( member(M, Ls), mt_comment(L0, 'error: ~w', [M]), atom_concat(L0, '\n', L) ), Lines),
    sam_concat_all(Lines, Head),
    atom_codes(R, Rest),
    atom_concat(Head, R, Text).

ed_strip_errors(Cs, Rest) :-
    (   append("% error:", After, Cs)
    ->  (   append(_, [10|Next], After) -> ed_strip_errors(Next, Rest) ; Rest = [] )
    ;   Rest = Cs
    ).

ed_display_spec(new(_)).
ed_display_spec(old(Snap, Id)) :- ed_display(Snap, Id).

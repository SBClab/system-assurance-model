% model_template.pl: the templates of sam-edit (docs/cli.md#sam-edit).
%
% A template is a text file of Prolog terms, read with read_term/3 (nothing is executed,
% no operators beyond the defaults, variables are refused):
%
%   entity(Type, IdName, [status(S), provenance(P), name(N), quality(Q), collection_interval_s(I),
%                         attr(Name, Value, Status), attr(Name, Value, Status, Provenance),
%                         attr_unknown(Name)]).
%   hosted_by(Target, Status).        any relationship type, this entity is the `from` end
%   dependent(Type, FromId, Status).  a relationship from another entity to this one
%
% Comments (%) are ignored. The terms are converted to the canonical JSON by src/model_edit.pl.
%
%   mt_template(+Verb, +Ctx, +Type, +Spec, -Text)   Verb add|modify; Ctx = ctx(SystemId, ModelRel);
%                                                    Spec = new(Parent|none) | old(Snap, Id)
%   mt_read_file(+File, -Result)                     ok(Items) | errors([error(Line, Message)...]);
%                                                    Items are at(Line, Term)
%   mt_check(+Mode, +Snap, +Type, +Items, -Errors)   Mode add | modify(Id)
%
% Relationship types allowed at an entity type come from snapshot_endpoints/3, the target
% types listed in the template from the same table.

mt_relationship_type(R) :- member(R, [runs_on, hosted_by, connected_to, depends_on,
                                          replicates_to, member_of, monitored_by]).

% mt_allowed_relationships(+Type, -Rels): the relationship types an entity of Type may have
mt_allowed_relationships(Type, Rels) :-
    findall(R, ( mt_relationship_type(R), snapshot_endpoints(R, Froms, _), memberchk(Type, Froms) ), Rels).

% mt_containment(+Type, -Rel): the relationship that places an entity of this type
mt_containment(service, runs_on) :- !.
mt_containment(Type, hosted_by) :- snapshot_endpoints(hosted_by, Froms, _), memberchk(Type, Froms).

% --- generation ----------------------------------------------------------------------

mt_template(Verb, ctx(System, ModelRel), Type, Spec, Text) :-
    mt_spec_values(Spec, Type, ModelRel, Id, IdName, EntOpts, Rels, Deps),
    mt_comment(H1, 'sam-edit ~w ~w: system ~w, model ~w', [Verb, Type, System, ModelRel]),
    (   Verb == add
    ->  mt_comment(H2, 'id: ~w:<name>; the name is made of lowercase letters, digits, ''.'', ''_'' and ''-''. Host components are named <host>.<label>.', [Type])
    ;   mt_comment(H2, 'id: ~w. It cannot change: a rename is add plus delete.', [Id])
    ),
    Head = [H1,
            '% Edit the values and save; lines starting with % are ignored.',
            H2,
            '% Status: declared | assumed | unknown   (observed and derived are for collectors).',
            '% name(Text) is only needed if the name differs from the id name.',
            '% attr(Name, Value, Status), attr(Name, Value, Status, Provenance), attr_unknown(Name):',
            '%   Value is text, a number, true, false, a list or json([key=Value, ...]).',
            ''],
    mt_entity_lines(Type, IdName, EntOpts, EntLines),
    mt_relationship_lines(Type, Rels, RelLines),
    mt_dependent_lines(Deps, DepLines),
    kb_append_all([Head, EntLines, [''], RelLines, [''], DepLines], Lines),
    mt_join(Lines, Text).

% mt_spec_values(+Spec, +Type, +ModelRel, -Id, -IdName, -Options, -Rels, -Deps)
% Rels: rel(Type, To, Status); Deps: dependent(Type, From, Status) listed as comments.
mt_spec_values(new(Parent), Type, ModelRel, none, IdName, EntOpts, Rels, []) :-
    format_to_atom(Prov, '~w, added by the operator', [ModelRel]),
    EntOpts = [status(declared), provenance(Prov)],
    (   Parent \== none, mt_containment(Type, Rel)
    ->  Rels = [rel(Rel, Parent, assumed)]
    ;   Rels = []
    ),
    (   Parent \== none, atom_concat('host:', HostName, Parent), Type \== host, Type \== service
    ->  atom_concat(HostName, '.CHANGE-ME', IdName)
    ;   IdName = 'CHANGE-ME'
    ).
mt_spec_values(old(Snap, Id), Type, _, Id, IdName, EntOpts, Rels, Deps) :-
    mt_entity_json(Snap, Id, E),
    atom_concat(Type, ':', P), atom_concat(P, IdName, Id),
    json_get(E, status, Status), json_get(E, provenance, Prov),
    findall(O, mt_scalar_option(E, IdName, O), Scalars),
    (   json_get(E, attributes, json(As)) -> true ; As = [] ),
    findall(O, ( member(N=F, As), mt_attr_option(N, F, Prov, O) ), AttrOpts),
    EntOpts0 = [status(Status), provenance(Prov)],
    append(EntOpts0, Scalars, O1), append(O1, AttrOpts, EntOpts),
    mq_relationships(Snap, Id, Out, In),
    findall(rel(T, To, S), member(rel(T, _, To, S), Out), Rels),
    findall(dependent(T, F, S), member(rel(T, F, _, S), In), Deps).

mt_entity_json(Snap, Id, E) :-
    json_get(Snap, entities, Es),
    member(E, Es), json_get(E, id, Id), !.

% the options other than status and provenance an entity carries
mt_scalar_option(E, IdName, name(N)) :- json_get(E, name, N), N \== IdName.
mt_scalar_option(E, _, quality(Q)) :- json_get(E, quality, Q).
mt_scalar_option(E, _, collection_interval_s(I)) :- json_get(E, collection_interval_s, I).

mt_attr_option(N, F, _, attr_unknown(N)) :- json_get(F, status, unknown), !.
mt_attr_option(N, F, Prov, O) :-
    json_get(F, value, V), json_get(F, status, S), json_get(F, provenance, P),
    (   P == Prov -> O = attr(N, V, S) ; O = attr(N, V, S, P) ).

mt_entity_lines(Type, IdName, Opts, Lines) :-
    format_to_atom(First, 'entity(~w, ~q, [', [Type, IdName]),
    mt_option_lines(Opts, OptLines),
    kb_append_all([[First], OptLines, ['    % more attr(...) lines here', ']).']], Lines).

mt_option_lines([], []).
mt_option_lines([O|T], [L|Ls]) :-
    mt_option_text(O, Text),
    (   T == [] -> format_to_atom(L, '    ~w', [Text]) ; format_to_atom(L, '    ~w,', [Text]) ),
    mt_option_lines(T, Ls).

% the active relationships, then one commented line per other allowed type
mt_relationship_lines(Type, Rels, Lines) :-
    mt_allowed_relationships(Type, Allowed),
    findall(L, ( member(rel(R, To, S), Rels), format_to_atom(L, '~w(~q, ~q).', [R, To, S]) ), Active),
    (   Allowed == []
    ->  Hints = ['% no relationships start at this type of entity.']
    ;   findall(L, ( member(R, Allowed), mt_rel_hint(R, L) ), Hints0),
        Hints = ['% relationships of this entity (remove the % of a line to use it); Target and its types:'|Hints0]
    ),
    append(Active, Hints, Lines).

mt_rel_hint(R, L) :-
    snapshot_endpoints(R, _, Tos),
    mt_comment(L, '~w(Target, declared).   Target: ~w', [R, Tos]).

mt_dependent_lines(Deps, Lines) :-
    findall(L, ( member(dependent(T, F, S), Deps), mt_comment(L, 'existing, remove it at the other entity: dependent(~q, ~q, ~q).', [T, F, S]) ), Ls),
    append(['% dependent(Type, FromId, Status).  A relationship from another entity to this one (added or updated here).'], Ls, Lines).

mt_join([L], L) :- !.
mt_join([L|T], Text) :-
    mt_join(T, Rest),
    atom_concat(L, '\n', L1),
    atom_concat(L1, Rest, Text).

% --- reading -------------------------------------------------------------------------

mt_read_file(File, Result) :-
    open(File, read, S),
    catch(mt_read_stream(S, Result), E, ( close(S), throw(E) )),
    close(S).

% mt_read_stream(+Stream, -Result): the same from an open stream (standard input).
mt_read_stream(S, Result) :-
    mt_read_terms(S, Items, Errors),
    (   Errors == [] -> Result = ok(Items) ; Result = errors(Errors) ).

mt_read_terms(S, Items, Errors) :-
    (   catch(read_term(S, T, []), error(syntax_error(Msg), _), T = '$syntax'(Msg)) -> true
    ;   T = '$syntax'('cannot read the term')
    ),
    stream_line_column(S, Line, _),
    (   T == end_of_file
    ->  Items = [], Errors = []
    ;   T = '$syntax'(Msg1)
    ->  Items = [], Errors = [error(none, Msg1)]        % the position after a syntax error is unreliable
    ;   term_variables(T, [_|_])
    ->  Errors = [error(Line, 'variables are not allowed in a template')|Es],
        mt_read_terms(S, Items, Es)
    ;   Items = [at(Line, T)|Is],
        mt_read_terms(S, Is, Errors)
    ).

% --- checking ------------------------------------------------------------------------

% mt_check(+Mode, +Snap, +Type, +Items, -Errors): the template as a whole. The result is
% validated again as a model (src/snapshot.pl) after it is applied.
mt_check(Mode, Snap, Type, Items, Errors) :-
    findall(L-T, ( member(at(L, T), Items), T = entity(_, _, _) ), Ents),
    (   Ents = [Line-Ent]
    ->  mt_check_entity(Mode, Snap, Type, Line, Ent, E1),
        mt_old_entity(Mode, Snap, Old),
        mt_check_attrs(Line, Ent, Old, E2)
    ;   Ents == []
    ->  E1 = [error(none, 'the template has no entity(...) term')], E2 = []
    ;   E1 = [error(none, 'the template has more than one entity(...) term')], E2 = []
    ),
    findall(E, ( member(at(L, T), Items), \+ T = entity(_, _, _),
                 mt_check_relationship(Mode, Snap, Type, L, T, E) ), E3),
    mt_duplicate_errors(Items, E4),
    kb_append_all([E1, E2, E3, E4], Errors).

mt_old_entity(modify(Id), Snap, E) :- !, mt_entity_json(Snap, Id, E).
mt_old_entity(_, _, none).

mt_check_entity(Mode, Snap, Type, Line, entity(T, IdName, Opts), Errors) :-
    findall(E, mt_entity_error(Mode, Snap, Type, Line, T, IdName, Opts, E), Errors).

mt_entity_error(_, _, Type, L, T, _, _, error(L, M)) :-
    T \== Type,
    format_to_atom(M, 'the entity type is ~w, this is a ~w', [T, Type]).
mt_entity_error(_, _, _, L, _, N, _, error(L, 'the id name must be an atom')) :-
    \+ atom(N).
mt_entity_error(_, _, _, L, _, N, _, error(L, M)) :-
    atom(N), \+ pl_regexp(N, '^[a-z0-9][a-z0-9._-]*$', _),
    format_to_atom(M, 'id name ~q: lowercase letters, digits, ''.'', ''_'' and ''-'' only, starting with a letter or digit (a placeholder CHANGE-ME is not a name)', [N]).
mt_entity_error(_, _, _, L, _, N, _, error(L, M)) :-
    atom(N), sub_atom(N, _, 1, 0, '.'),
    format_to_atom(M, 'id name ~q is not complete', [N]).
mt_entity_error(add, Snap, Type, L, _, N, _, error(L, M)) :-
    atom(N), atom_concat(Type, ':', P), atom_concat(P, N, Id),
    mt_entity_json(Snap, Id, _),
    format_to_atom(M, 'the entity ~w exists already', [Id]).
mt_entity_error(modify(Id), _, Type, L, _, N, _, error(L, M)) :-
    atom(N), atom_concat(Type, ':', P), atom_concat(P, N, Id1), Id1 \== Id,
    format_to_atom(M, 'the id cannot change (~w to ~w): a rename is add plus delete', [Id, Id1]).
mt_entity_error(Mode, Snap, _, L, _, _, Opts, E) :-
    mt_old_entity(Mode, Snap, Old),
    mt_option_error(Opts, Old, L, E).
mt_entity_error(_, _, _, L, _, _, Opts, error(L, 'the options must be a list')) :-
    \+ is_list(Opts).

mt_option_error(Opts, Old, L, E) :-
    is_list(Opts),
    (   member(O, Opts), mt_one_option_error(O, Old, M), E = error(L, M)
    ;   \+ memberchk(status(_), Opts), E = error(L, 'status(...) is missing')
    ;   \+ memberchk(provenance(_), Opts), E = error(L, 'provenance(...) is missing')
    ;   member(K, [status, provenance, name, quality, collection_interval_s]),
        O1 =.. [K, _], O2 =.. [K, _],
        select(O1, Opts, Rest), memberchk(O2, Rest),
        format_to_atom(M, '~w(...) is given twice', [K]), E = error(L, M)
    ).

mt_one_option_error(status(S), Old, M) :- \+ mt_status_ok(S, Old, entity), format_to_atom(M, 'status ~q: declared, assumed or unknown', [S]).
mt_one_option_error(provenance(P), _, M) :- \+ mt_text(P), M = 'provenance must be a non-empty quoted atom (single quotes)'.
mt_one_option_error(name(N), _, M) :- \+ mt_text(N), M = 'name must be a non-empty quoted atom (single quotes)'.
mt_one_option_error(quality(Q), _, M) :- \+ memberchk(Q, [high, medium, low]), M = 'quality: high, medium or low'.
mt_one_option_error(collection_interval_s(I), _, M) :- \+ ( integer(I), I >= 1 ), M = 'collection_interval_s must be an integer, at least 1'.
mt_one_option_error(O, _, M) :-
    \+ mt_known_option(O),
    format_to_atom(M, 'unknown option ~q', [O]).

mt_known_option(O) :- functor(O, F, A), memberchk(F/A, [status/1, provenance/1, name/1, quality/1,
                                                         collection_interval_s/1, attr/3, attr/4, attr_unknown/1]).

mt_text(A) :- atom(A), A \== ''.

% operators write declared or assumed; the value an entity already has is allowed unchanged
mt_status_ok(S, _, _) :- memberchk(S, [declared, assumed, unknown]), !.
mt_status_ok(S, Old, entity) :- Old \== none, json_get(Old, status, S).

% attribute names are unique, their parts well formed
mt_check_attrs(Line, entity(_, _, Opts), Old, Errors) :-
    (   is_list(Opts)
    ->  findall(E, mt_attr_error(Line, Opts, Old, E), Errors)
    ;   Errors = []
    ).

mt_attr_error(Line, Opts, Old, error(Line, M)) :-
    member(O, Opts), mt_attr_parts(O, N, _, S, P),
    (   \+ mt_text(N), M = 'attribute names must be non-empty quoted atoms'
    ;   S \== unknown, \+ mt_attr_status_ok(S, Old, N), format_to_atom(M, 'attribute ~w: status ~q is not declared or assumed', [N, S])
    ;   P \== none, \+ mt_text(P), format_to_atom(M, 'attribute ~w: provenance must be a non-empty quoted atom', [N])
    ;   S \== unknown, mt_attr_value(O, V), \+ mt_json_value(V), format_to_atom(M, 'attribute ~w: the value is not text, a number, true, false, a list or json([...])', [N])
    ).
mt_attr_error(Line, Opts, _, error(Line, M)) :-
    member(O, Opts), mt_attr_parts(O, N, _, _, _),
    select(O, Opts, Rest), member(O2, Rest), mt_attr_parts(O2, N, _, _, _),
    format_to_atom(M, 'attribute ~w is given twice', [N]).

mt_attr_status_ok(S, _, _) :- memberchk(S, [declared, assumed]), !.
mt_attr_status_ok(S, Old, N) :-
    Old \== none, json_get(Old, attributes, As), json_get(As, N, F), json_get(F, status, S).

% mt_attr_parts(+Option, -Name, -Value, -Status, -Provenance)
mt_attr_parts(attr(N, V, S), N, V, S, none).
mt_attr_parts(attr(N, V, S, P), N, V, S, P).
mt_attr_parts(attr_unknown(N), N, none, unknown, none).

mt_attr_value(attr(_, V, _), V).
mt_attr_value(attr(_, V, _, _), V).

% mt_json_value(+Term): a value that converts to JSON (src/jsonutil.pl representation)
mt_json_value(V) :- atom(V), !.
mt_json_value(V) :- number(V), !.
mt_json_value([]) :- !.
mt_json_value(L) :- is_list(L), !, forall(member(X, L), mt_json_value(X)).
mt_json_value(json(Ps)) :- is_list(Ps), forall(member(P, Ps), ( nonvar(P), P = (K=V), atom(K), mt_json_value(V) )).

% relationships: type allowed at this entity type, target exists with an allowed type
mt_check_relationship(Mode, Snap, Type, L, T, error(L, M)) :-
    T =.. [Functor|Args],
    (   Functor == dependent
    ->  mt_dependent_error(Mode, Snap, Type, Args, M)
    ;   mt_relationship_type(Functor)
    ->  mt_rel_error(Snap, Type, Functor, Args, M)
    ;   length(Args, ArgsLen),
        format_to_atom(M, 'unknown term ~q: use entity/3, dependent/3 or a relationship type', [Functor/ArgsLen])
    ).

mt_rel_error(_, _, R, Args, M) :-
    \+ Args = [_, _],
    format_to_atom(M, '~w needs two arguments: ~w(Target, Status)', [R, R]).
mt_rel_error(Snap, Type, R, [To, S], M) :-
    (   \+ ( mt_allowed_relationships(Type, Allowed), memberchk(R, Allowed) )
    ->  format_to_atom(M, 'a ~w has no ~w relationship', [Type, R])
    ;   \+ atom(To)
    ->  M = 'the target must be an entity id in single quotes'
    ;   \+ mt_entity_json(Snap, To, _)
    ->  format_to_atom(M, '~w: unknown entity ~w', [R, To])
    ;   mt_entity_type(Snap, To, TT), snapshot_endpoints(R, _, Tos), \+ memberchk(TT, Tos)
    ->  format_to_atom(M, '~w: target ~w is a ~w, expected one of ~w', [R, To, TT, Tos])
    ;   \+ mt_rel_status_ok(S)
    ->  format_to_atom(M, '~w ~w: status ~q: declared, assumed or unknown', [R, To, S])
    ).

mt_dependent_error(_, _, _, Args, M) :-
    \+ Args = [_, _, _],
    M = 'dependent needs three arguments: dependent(Type, FromId, Status)'.
mt_dependent_error(_, Snap, Type, [R, From, S], M) :-
    (   \+ ( atom(R), mt_relationship_type(R) )
    ->  format_to_atom(M, 'dependent: unknown relationship type ~q', [R])
    ;   \+ atom(From)
    ->  M = 'dependent: the id must be in single quotes'
    ;   \+ mt_entity_json(Snap, From, _)
    ->  format_to_atom(M, 'dependent ~w: unknown entity ~w', [R, From])
    ;   mt_entity_type(Snap, From, FT), snapshot_endpoints(R, Froms, Tos),
        ( \+ memberchk(FT, Froms) ; \+ memberchk(Type, Tos) )
    ->  format_to_atom(M, 'dependent ~w: a ~w cannot have ~w to a ~w', [R, FT, R, Type])
    ;   \+ mt_rel_status_ok(S)
    ->  format_to_atom(M, 'dependent ~w ~w: status ~q: declared, assumed or unknown', [R, From, S])
    ).

mt_rel_status_ok(S) :- memberchk(S, [declared, assumed, unknown]).

mt_entity_type(Snap, Id, Type) :- mt_entity_json(Snap, Id, E), json_get(E, type, Type).

% the same relationship twice
mt_duplicate_errors(Items, Errors) :-
    findall(error(L, M), ( select(at(_, T1), Items, Rest), mt_rel_key(T1, K),
                           member(at(L, T2), Rest), mt_rel_key(T2, K),
                           format_to_atom(M, 'the relationship ~w is given twice', [K]) ), Errors).

mt_rel_key(T, K) :-
    T =.. [F, A, B|_], F \== entity,
    (   F == dependent -> K = dependent(A, B)
    ;   mt_relationship_type(F), K = rel(F, A)
    ).

% mt_comment(-Line, +Format, +Args): a comment line. GNU Prolog's format_to_atom/3 refuses a
% format string that starts with a percent sign.
mt_comment(Line, Fmt, Args) :-
    format_to_atom(T, Fmt, Args),
    atom_concat('% ', T, Line).

% mt_option_text(+Option, -Text): an entity option, arguments separated by ", "
mt_option_text(O, Text) :-
    O =.. [F|Args],
    findall(T, ( member(A, Args), format_to_atom(T, '~q', [A]) ), Ts),
    me_join_parts(Ts, ', ', Inner),
    format_to_atom(Text, '~w(~w)', [F, Inner]).

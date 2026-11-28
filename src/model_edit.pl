% model_edit.pl: the changes of sam-edit on the snapshot term (docs/cli.md#sam-edit).
%
%   me_apply(+Mode, +Ctx, +Now, +Snap, +Type, +Items, -NewSnap, -Summary)
%       Mode add | modify(Id); Items the checked template terms (src/model_template.pl);
%       Ctx = ctx(SystemId, ModelRel); Now the UTC timestamp of the change.
%       Summary = summary(Verb, Id, EntityChanged, RelsAdded, RelsRemoved, RelsUpdated).
%   me_delete(+Snap, +Id, -NewSnap, -RelsRemoved)
%   me_summary_text(+Summary, -Text)
%
% What does not change keeps its object, so its timestamp, source, provenance and any
% quality or collection interval stay and a diff shows only the change (the same order, the
% same layout, src/model_write.pl). A changed value gets Now. New entities and relationships
% go to the end of their section, source sam-<system_id>.

me_apply(Mode, ctx(System, _), Now, Snap, Type, Items, NewSnap, summary(Verb, Id, EntChanged, RA, RR, RU)) :-
    memberchk(at(_, entity(_, IdName, Opts)), Items),
    atom_concat(Type, ':', P), atom_concat(P, IdName, Id),
    atom_concat('sam-', System, Source),
    memberchk(provenance(Prov), Opts),
    findall(R, ( member(at(_, T), Items), T =.. [F, To, S], mt_relationship_type(F), R = rel(F, To, S) ), Rels),
    findall(dep(F, From, S), member(at(_, dependent(F, From, S)), Items), Deps),
    json_get(Snap, entities, Es),
    json_get(Snap, relationships, Rs),
    (   Mode == add
    ->  Verb = added, Old = none
    ;   Verb = modified, me_find(Es, Id, Old)
    ),
    me_entity(Old, Id, Type, IdName, Opts, Prov, Source, Now, NewE),
    (   Old == none -> append(Es, [NewE], Es1) ; me_replace(Es, Id, NewE, Es1) ),
    (   NewE == Old -> EntChanged = false ; EntChanged = true ),
    me_rels(Rs, Id, Rels, Deps, Source, Now, Prov, Rs1, RA, RR, RU),
    me_set(Snap, entities, Es1, Snap1),
    me_set(Snap1, relationships, Rs1, NewSnap).

me_find(Es, Id, E) :- member(E, Es), json_get(E, id, Id), !.

me_replace([E|T], Id, New, [New|T]) :- json_get(E, id, Id), !.
me_replace([E|T], Id, New, [E|T1]) :- me_replace(T, Id, New, T1).

% me_set(+Object, +Key, +Value, -Object2): replace in place, else append
me_set(json(Ps), K, V, json(Ps1)) :-
    (   memberchk(K=_, Ps) -> me_set_pair(Ps, K, V, Ps1) ; append(Ps, [K=V], Ps1) ).

me_set_pair([K0=V0|T], K, V, [K0=V1|T1]) :-
    (   K0 == K -> V1 = V, T1 = T ; V1 = V0, me_set_pair(T, K, V, T1) ).

% the key without its value
me_unset(json(Ps), K, json(Ps1)) :- json_del_pairs(Ps, K, Ps1).

% --- the entity -----------------------------------------------------------------------

me_entity(none, Id, Type, IdName, Opts, Prov, Source, Now, json(Pairs)) :- !,
    memberchk(status(Status), Opts),
    (   memberchk(name(N), Opts) -> true ; N = IdName ),
    me_attrs(json([]), Opts, Prov, Source, Now, Attrs),
    Head = [id=Id, type=Type, name=N, status=Status, source=Source, timestamp=Now],
    (   memberchk(collection_interval_s(I), Opts) -> Iv = [collection_interval_s=I] ; Iv = [] ),
    (   memberchk(quality(Q), Opts) -> Ql = [quality=Q] ; Ql = [] ),
    (   Attrs == json([]) -> At = [] ; At = [attributes=Attrs] ),
    kb_append_all([Head, Iv, [provenance=Prov], Ql, At], Pairs).
me_entity(Old, _, _, _, Opts, Prov, Source, Now, New) :-
    memberchk(status(Status), Opts),
    findall(K-V, me_scalar(K, Opts, Old, Status, Prov, V), Wanted),
    me_scalar_keys([name, status, quality, collection_interval_s, provenance], Wanted, Old, Old, false, E1, Changed),
    (   Changed == true -> me_set(E1, timestamp, Now, E2) ; E2 = E1 ),
    (   json_get(Old, attributes, OldAs) -> true ; OldAs = json([]) ),
    me_attrs(OldAs, Opts, Prov, Source, Now, NewAs),
    (   NewAs == json([])
    ->  me_unset(E2, attributes, New)
    ;   me_set(E2, attributes, NewAs, New)
    ).

% me_scalar(+Key, +Opts, +Old, +Status, +Prov, -Wanted): the value a scalar field should have
% (absent: it should not be there). Without a name(...) option the name stays as it is.
me_scalar(status, _, _, S, _, S).
me_scalar(provenance, _, _, _, P, P).
me_scalar(name, Opts, Old, _, _, N) :-
    (   memberchk(name(N0), Opts) -> N = N0 ; json_get(Old, name, N) ).
me_scalar(quality, Opts, _, _, _, Q) :- memberchk(quality(Q), Opts).
me_scalar(collection_interval_s, Opts, _, _, _, I) :- memberchk(collection_interval_s(I), Opts).

me_scalar_keys([], _, _, E, C, E, C).
me_scalar_keys([K|Ks], Wanted, Old, E0, C0, E, C) :-
    (   memberchk(K-W, Wanted)
    ->  (   json_get(Old, K, O), O == W -> E1 = E0, C1 = C0 ; me_set(E0, K, W, E1), C1 = true )
    ;   json_get(Old, K, _) -> me_unset(E0, K, E1), C1 = true
    ;   E1 = E0, C1 = C0
    ),
    me_scalar_keys(Ks, Wanted, Old, E1, C1, E, C).

% --- attributes -------------------------------------------------------------------------

% me_attrs(+OldAttrs, +Opts, +Prov, +Source, +Now, -NewAttrs): json([Name=Fact...]), the old
% ones in their order, then the new ones.
me_attrs(json(Old), Opts, Prov, Source, Now, json(New)) :-
    findall(N-O, ( member(O, Opts), mt_attr_parts(O, N, _, _, _) ), Wanted),
    findall(N=F, ( member(N=F0, Old), memberchk(N-O, Wanted),
                   me_fact(O, F0, Prov, Source, Now, F) ), Kept),
    findall(N=F, ( member(N-O, Wanted), \+ memberchk(N=_, Old),
                   me_fact(O, none, Prov, Source, Now, F) ), Added),
    append(Kept, Added, New).

% me_fact(+Option, +OldFact|none, +Prov, +Source, +Now, -Fact)
me_fact(O, Old, _, _, _, Old) :-
    Old \== none, me_fact_same(O, Old), !.
me_fact(O, _, Prov, Source, Now, Fact) :-
    mt_attr_parts(O, _, V, S, P0),
    (   P0 == none -> P = Prov ; P = P0 ),
    (   S == unknown
    ->  Fact = json([status=unknown, source=Source, timestamp=Now, provenance=P])
    ;   Fact = json([value=V, status=S, source=Source, timestamp=Now, provenance=P])
    ).

me_fact_same(O, Old) :-
    mt_attr_parts(O, _, V, S, P),
    json_get(Old, status, S),
    (   S == unknown -> true ; json_get(Old, value, V0), V0 == V ),
    (   P == none -> true ; json_get(Old, provenance, P0), P0 == P ).

% --- relationships ----------------------------------------------------------------------

% me_rels(+Rs, +Id, +Rels, +Deps, +Source, +Now, +Prov, -Rs2, -Added, -Removed, -Updated)
me_rels(Rs, Id, Rels, Deps, Source, Now, Prov, Rs2, Added, Removed, Updated) :-
    me_rels_pass(Rs, Id, Rels, Deps, Now, Kept, Matched, 0, Removed, 0, Updated),
    findall(New, ( ( member(rel(T, To, S), Rels), \+ memberchk(m(T, Id, To), Matched), F = Id, Ty = T, S1 = S, To1 = To
                   ; member(dep(T, From, S), Deps), \+ memberchk(m(T, From, Id), Matched), F = From, Ty = T, S1 = S, To1 = Id ),
                   New = json([type=Ty, from=F, to=To1, status=S1, source=Source, timestamp=Now, provenance=Prov]) ), News),
    length(News, Added),
    append(Kept, News, Rs2).

me_rels_pass([], _, _, _, _, [], [], R, R, U, U).
me_rels_pass([R|T], Id, Rels, Deps, Now, Kept, Matched, R0, R9, U0, U9) :-
    json_get(R, type, Ty), json_get(R, from, F), json_get(R, to, To), json_get(R, status, S0),
    (   F == Id
    ->  (   memberchk(rel(Ty, To, S), Rels)
        ->  me_rel_keep(R, S0, S, Now, R1, U0, U1), Kept = [R1|K1], Matched = [m(Ty, F, To)|M1], R1c = R0
        ;   Kept = K1, Matched = M1, R1c is R0 + 1, U1 = U0
        )
    ;   To == Id, memberchk(dep(Ty, F, S), Deps)
    ->  me_rel_keep(R, S0, S, Now, R1, U0, U1), Kept = [R1|K1], Matched = [m(Ty, F, To)|M1], R1c = R0
    ;   Kept = [R|K1], Matched = M1, R1c = R0, U1 = U0
    ),
    me_rels_pass(T, Id, Rels, Deps, Now, K1, M1, R1c, R9, U1, U9).

me_rel_keep(R, S, S, _, R, U, U) :- !.
me_rel_keep(R, _, S, Now, R2, U0, U) :-
    me_set(R, status, S, R1), me_set(R1, timestamp, Now, R2),
    U is U0 + 1.

% --- delete -------------------------------------------------------------------------------

me_delete(Snap, Id, NewSnap, Removed) :-
    json_get(Snap, entities, Es),
    json_get(Snap, relationships, Rs),
    findall(E, ( member(E, Es), \+ json_get(E, id, Id) ), Es1),
    findall(R, ( member(R, Rs), \+ json_get(R, from, Id), \+ json_get(R, to, Id) ), Rs1),
    length(Rs, N0), length(Rs1, N1), Removed is N0 - N1,
    me_set(Snap, entities, Es1, Snap1),
    me_set(Snap1, relationships, Rs1, NewSnap).

% --- text ---------------------------------------------------------------------------------

me_summary_text(summary(Verb, Id, EntChanged, RA, RR, RU), Text) :-
    (   Verb == added -> Parts0 = [] ; EntChanged == true -> Parts0 = ['entity updated'] ; Parts0 = [] ),
    findall(P, ( member(N-W, [RA-added, RR-removed, RU-updated]), N > 0,
                 format_to_atom(P, '~w relationship(s) ~w', [N, W]) ), Parts1),
    append(Parts0, Parts1, Parts),
    (   Verb == added
    ->
        (   RA > 0 -> format_to_atom(Text, 'added ~w, ~w relationship(s)', [Id, RA]) ; format_to_atom(Text, 'added ~w', [Id]) )
    ;   Parts == []
    ->  format_to_atom(Text, '~w: no changes', [Id])
    ;   me_join_parts(Parts, ', ', Tail),
        format_to_atom(Text, 'modified ~w: ~w', [Id, Tail])
    ).

me_join_parts([], _, '').
me_join_parts([P], _, P) :- !.
me_join_parts([P|T], Sep, Out) :-
    me_join_parts(T, Sep, R),
    atom_concat(P, Sep, P1), atom_concat(P1, R, Out).

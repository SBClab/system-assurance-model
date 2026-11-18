% jsonschema.pl: validator for a subset of JSON Schema (draft 2020-12).
%
% Instances and schemas use the pl_toolbox JSON representation (see
% jsonutil.pl). Supported keywords: $ref (local "#/$defs/Name"), type, enum,
% const, required, properties, additionalProperties, items, minItems,
% minLength, minimum, pattern, oneOf. Annotation keywords ($schema, $id,
% $comment, $defs, title, description, default, examples, x-*) are ignored.
% Any other keyword raises error(unsupported_schema_keyword(K), _) so a
% constraint is never silently skipped.
%
% "pattern" uses pl_regexp/3 (POSIX extended regular expressions). Patterns
% must be trusted, i.e. come from the engine's own schemas, never from user
% input (see pl_regexp README: patterns can be made to run very long).
%
% Because the toolbox cannot tell the string "null" from the literal null,
% type "string" excludes the atoms true, false, null and [] (documented limit).
%
% Errors are error(Path, Message) terms; Path is a JSON-pointer-like atom
% ('' is the document root, '/entities/0/id' a nested value).

% schema_validate(+Schema, +Instance, -Errors): Errors == [] means valid.
schema_validate(Schema, Instance, Errors) :-
    sv(Schema, Schema, Instance, '', Errors).

% schema_validate_ref(+Root, +Ref, +Instance, -Errors): validate against a
% sub-schema of Root, e.g. Ref = '#/$defs/fact'.
schema_validate_ref(Root, Ref, Instance, Errors) :-
    sv(Root, json(['$ref'=Ref]), Instance, '', Errors).

sv(_, true, _, _, []) :- !.
sv(_, false, _, P, [error(P, 'no value is allowed here')]) :- !.
sv(Root, json(Kws), I, P, Es) :- sv_kws(Kws, Root, Kws, I, P, Es).

sv_kws([], _, _, _, _, []).
sv_kws([K=V|T], Root, All, I, P, Es) :-
    sv_kw(K, V, Root, All, I, P, E1),
    sv_kws(T, Root, All, I, P, E2),
    append(E1, E2, Es).

sv_kw('$ref', Ref, Root, _, I, P, Es) :- !,
    sv_resolve(Root, Ref, Target),
    sv(Root, Target, I, P, Es).
sv_kw(type, T, _, _, I, P, Es) :- !,
    (   is_list(T) -> Types = T ; Types = [T] ),
    (   member(Ty, Types), sv_type_ok(Ty, I)
    ->  Es = []
    ;   format_to_atom(M, 'expected type ~w', [Types]),
        Es = [error(P, M)]
    ).
sv_kw(enum, L, _, _, I, P, Es) :- !,
    (   memberchk(I, L)
    ->  Es = []
    ;   format_to_atom(M, 'must be one of ~w', [L]),
        Es = [error(P, M)]
    ).
sv_kw(const, V, _, _, I, P, Es) :- !,
    (   V == I
    ->  Es = []
    ;   format_to_atom(M, 'must be ~w', [V]),
        Es = [error(P, M)]
    ).
sv_kw(required, Ks, _, _, I, P, Es) :- !,
    (   I = json(Ps)
    ->  sv_missing(Ks, Ps, P, Es)
    ;   Es = []
    ).
sv_kw(properties, json(PSchemas), Root, _, I, P, Es) :- !,
    (   I = json(Ps)
    ->  sv_props(PSchemas, Root, Ps, P, Es)
    ;   Es = []
    ).
sv_kw(additionalProperties, V, Root, All, I, P, Es) :- !,
    (   I = json(Ps)
    ->  (   memberchk(properties=json(Known), All) -> true ; Known = [] ),
        sv_additional(Ps, Known, V, Root, P, Es)
    ;   Es = []
    ).
sv_kw(items, S, Root, _, I, P, Es) :- !,
    (   is_list(I)
    ->  sv_items(I, 0, S, Root, P, Es)
    ;   Es = []
    ).
sv_kw(minItems, N, _, _, I, P, Es) :- !,
    (   is_list(I), length(I, L), L < N
    ->  format_to_atom(M, 'expected at least ~w items', [N]),
        Es = [error(P, M)]
    ;   Es = []
    ).
sv_kw(minLength, N, _, _, I, P, Es) :- !,
    (   sv_string(I), atom_length(I, L), L < N
    ->  format_to_atom(M, 'expected at least ~w characters', [N]),
        Es = [error(P, M)]
    ;   Es = []
    ).
sv_kw(minimum, N, _, _, I, P, Es) :- !,
    (   number(I), I < N
    ->  format_to_atom(M, 'must be >= ~w', [N]),
        Es = [error(P, M)]
    ;   Es = []
    ).
sv_kw(pattern, Pat, _, _, I, P, Es) :- !,
    (   sv_string(I), \+ pl_regexp(I, Pat, _)
    ->  format_to_atom(M, 'value ~w does not match pattern ~w', [I, Pat]),
        Es = [error(P, M)]
    ;   Es = []
    ).
sv_kw(oneOf, Ss, Root, _, I, P, Es) :- !,
    sv_branches(Ss, Root, I, P, Results),
    sv_count_valid(Results, N),
    (   N =:= 1
    ->  Es = []
    ;   N =:= 0
    ->  sv_flatten(Results, Nested),
        Es = [error(P, 'matches none of the allowed alternatives')|Nested]
    ;   Es = [error(P, 'matches more than one of the allowed alternatives')]
    ).
sv_kw(K, _, _, _, _, _, []) :-
    sv_annotation(K), !.
sv_kw(K, _, _, _, _, _, _) :-
    throw(error(unsupported_schema_keyword(K), schema_validate/3)).

sv_annotation('$schema').
sv_annotation('$id').
sv_annotation('$comment').
sv_annotation('$defs').
sv_annotation(title).
sv_annotation(description).
sv_annotation(default).
sv_annotation(examples).
sv_annotation(K) :- sub_atom(K, 0, 2, _, 'x-').

sv_resolve(Root, Ref, Target) :-
    (   atom_concat('#/$defs/', Name, Ref),
        Root = json(Kws), memberchk('$defs'=json(Defs), Kws),
        memberchk(Name=Target, Defs)
    ->  true
    ;   throw(error(unresolved_schema_ref(Ref), schema_validate/3))
    ).

% A JSON string is an atom, except the atoms the toolbox uses for literals.
sv_string(I) :- atom(I), \+ sv_literal(I).

sv_literal(true).
sv_literal(false).
sv_literal(null).
sv_literal([]).

sv_type_ok(string, I) :- sv_string(I).
sv_type_ok(object, json(_)).
sv_type_ok(array, I) :- is_list(I).
sv_type_ok(number, I) :- number(I).
sv_type_ok(integer, I) :- integer(I).
% an integer beyond max_integer of a 32-bit GNU Prolog is a float without fraction
sv_type_ok(integer, I) :- float(I), I =:= float_integer_part(I).
sv_type_ok(boolean, true).
sv_type_ok(boolean, false).
sv_type_ok(null, null).

sv_missing([], _, _, []).
sv_missing([K|T], Ps, P, Es) :-
    sv_missing(T, Ps, P, Rest),
    (   memberchk(K=_, Ps)
    ->  Es = Rest
    ;   format_to_atom(M, 'missing required property ~w', [K]),
        Es = [error(P, M)|Rest]
    ).

sv_props([], _, _, _, []).
sv_props([K=S|T], Root, Ps, P, Es) :-
    (   memberchk(K=Val, Ps)
    ->  sv_path(P, K, Pk),
        sv(Root, S, Val, Pk, E1)
    ;   E1 = []
    ),
    sv_props(T, Root, Ps, P, E2),
    append(E1, E2, Es).

sv_additional([], _, _, _, _, []).
sv_additional([K=Val|T], Known, V, Root, P, Es) :-
    (   memberchk(K=_, Known)
    ->  E1 = []
    ;   sv_path(P, K, Pk),
        (   V == false
        ->  format_to_atom(M, 'unexpected property ~w', [K]),
            E1 = [error(Pk, M)]
        ;   sv(Root, V, Val, Pk, E1)
        )
    ),
    sv_additional(T, Known, V, Root, P, E2),
    append(E1, E2, Es).

sv_items([], _, _, _, _, []).
sv_items([X|T], N, S, Root, P, Es) :-
    sv_path(P, N, Pn),
    sv(Root, S, X, Pn, E1),
    N1 is N + 1,
    sv_items(T, N1, S, Root, P, E2),
    append(E1, E2, Es).

sv_branches([], _, _, _, []).
sv_branches([S|T], Root, I, P, [E|Rest]) :-
    sv(Root, S, I, P, E),
    sv_branches(T, Root, I, P, Rest).

sv_count_valid([], 0).
sv_count_valid([E|T], N) :-
    sv_count_valid(T, N0),
    (   E == [] -> N is N0 + 1 ; N = N0 ).

sv_flatten([], []).
sv_flatten([E|T], Es) :- sv_flatten(T, R), append(E, R, Es).

sv_path(P, K, Pk) :- format_to_atom(Pk, '~w/~w', [P, K]).

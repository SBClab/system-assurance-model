% collector_jsonparse.pl: a JSON reader for command output (issue #7).
%
% smartctl --json prints tens of kilobytes. pl_toolbox from_json/2 needs the text as
% one atom, and GNU Prolog hangs building atoms of about 16000 codes (see
% collector_text.pl), so the output, a list of line atoms, is read as a code list.
% The result has the form of pl_toolbox: objects json([Key=Value, ...]), arrays
% as lists, strings as atoms, numbers, and the atoms true, false and null.
%
% collector_parse_json(+Lines, -Json): fails if the text is not exactly one JSON value.
collector_parse_json(Lines, Json) :-
    collector_lines_codes(Lines, Codes),
    collector_jws(Codes, C1),
    collector_jvalue(C1, Json, C2),
    collector_jws(C2, []).

collector_lines_codes([], []).
collector_lines_codes([L|T], Codes) :-
    atom_codes(L, Cs),
    collector_lines_codes(T, Rest),
    append(Cs, [10|Rest], Codes).

collector_jws([C|T], R) :- ( C =:= 32 ; C =:= 9 ; C =:= 10 ; C =:= 13 ), !, collector_jws(T, R).
collector_jws(R, R).

collector_jvalue([123|T], json(Pairs), R) :- !, collector_jws(T, T1), collector_jobject(T1, Pairs, R).
collector_jvalue([91|T], List, R) :- !, collector_jws(T, T1), collector_jarray(T1, List, R).
collector_jvalue([34|T], Atom, R) :- !, collector_jstring(T, Cs, R), atom_codes(Atom, Cs).
collector_jvalue(Cs, true, R) :- append("true", R, Cs), !.
collector_jvalue(Cs, false, R) :- append("false", R, Cs), !.
collector_jvalue(Cs, null, R) :- append("null", R, Cs), !.
collector_jvalue(Cs, N, R) :- collector_jnumber(Cs, Ds, R), Ds \== [], collector_jnum(Ds, N).

collector_jobject([125|T], [], T) :- !.
collector_jobject([34|T], [Key=V|Ps], R) :-
    collector_jstring(T, KCs, T1), atom_codes(Key, KCs),
    collector_jws(T1, [58|T2]), collector_jws(T2, T3),
    collector_jvalue(T3, V, T4), collector_jws(T4, T5),
    (   T5 = [44|T6] -> collector_jws(T6, T7), T7 = [34|_], collector_jobject(T7, Ps, R)
    ;   T5 = [125|R], Ps = []
    ).

collector_jarray([93|T], [], T) :- !.
collector_jarray(Cs, [V|Vs], R) :-
    collector_jvalue(Cs, V, T1), collector_jws(T1, T2),
    (   T2 = [44|T3] -> collector_jws(T3, T4), collector_jarray(T4, Vs, R)
    ;   T2 = [93|R], Vs = []
    ).

% string body up to the closing quote
collector_jstring([34|T], [], T) :- !.
collector_jstring([92, E|T], [C|Cs], R) :- !, collector_jescape(E, T, C, T1), collector_jstring(T1, Cs, R).
collector_jstring([C|T], [C|Cs], R) :- C >= 32, collector_jstring(T, Cs, R).

collector_jescape(34, T, 34, T).
collector_jescape(92, T, 92, T).
collector_jescape(47, T, 47, T).
collector_jescape(98, T, 8, T).
collector_jescape(102, T, 12, T).
collector_jescape(110, T, 32, T).   % a newline in a value is kept as a space
collector_jescape(114, T, 32, T).
collector_jescape(116, T, 32, T).
collector_jescape(117, [A, B, C, D|T], Code, T) :-   % \uXXXX, below 256 only; else '?'
    collector_hex4([A, B, C, D], V),
    (   V < 256, V >= 32 -> Code = V ; Code = 63 ).

collector_hex4([], 0).
collector_hex4([D|T], V) :-
    length(T, N),
    collector_hexdigit(D, X),
    collector_hex4(T, V0),
    collector_pow16(N, P),
    V is V0 + X * P.

collector_pow16(0, 1) :- !.
collector_pow16(N, P) :- N1 is N - 1, collector_pow16(N1, P0), P is P0 * 16.

collector_hexdigit(C, V) :- C >= 48, C =< 57, !, V is C - 48.
collector_hexdigit(C, V) :- C >= 97, C =< 102, !, V is C - 87.
collector_hexdigit(C, V) :- C >= 65, C =< 70, V is C - 55.

collector_jnumber([C|T], [C|Ds], R) :-
    (   C >= 48, C =< 57 ; C =:= 45 ; C =:= 43 ; C =:= 46 ; C =:= 101 ; C =:= 69 ), !,
    collector_jnumber(T, Ds, R).
collector_jnumber(R, [], R).

% JSON 1e5 and 1E5 have no dot: insert ".0" before the exponent for Prolog
collector_jnum(Ds, N) :-
    (   catch(number_codes(N, Ds), _, fail) -> true
    ;   collector_big_integer(Ds, N) -> true
    ;   append(Mant, [E|Exp], Ds), ( E =:= 101 ; E =:= 69 ), \+ memberchk(46, Mant),
        append(Mant, [46, 48, 101|Exp], Ds2),
        catch(number_codes(N, Ds2), _, fail)
    ).

% --- navigation ---------------------------------------------------------------------

% collector_jpath(+Json, +Path, -Value): Path is a list of object keys
collector_jpath(Json, [], Json).
collector_jpath(json(Pairs), [K|T], V) :- memberchk(K=V0, Pairs), collector_jpath(V0, T, V).

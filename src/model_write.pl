% model_write.pl: the canonical layout of a model file (docs/cli.md#sam-edit).
%
%   mw_write_json(+Stream, +Json)    pretty-print: two-space indentation, one key or one array
%                                    item per line, `{}` and `[]` for empty ones, a newline
%                                    at the end. The layout of the existing model files
%                                    (sam-sbclab), so that a diff of an edit shows only the change.
%   mw_write_file(+File, +Json)      the same into File (created or replaced)
%
% Key order is the order of the term: nothing is sorted, so a parse-print round trip of a
% file in this layout is byte-identical (tests/test_model_write.pl). A file in another layout
% (the compact fixtures of examples/) is rewritten in this one.
%
% Limitation (the toolbox parser, src/jsonutil.pl): a string equal to true, false, null or []
% is written as the literal.

mw_write_file(File, Json) :-
    open(File, write, S),
    catch(mw_write_json(S, Json), E, ( close(S), throw(E) )),
    close(S).

mw_write_json(S, Json) :-
    mw_value(Json, 0, S),
    nl(S).

mw_value(json([]), _, S) :- !, write(S, '{}').
mw_value(json(Ps), N, S) :- !,
    write(S, '{'), nl(S),
    N1 is N + 1,
    mw_pairs(Ps, N1, S),
    nl(S), mw_indent(N, S), write(S, '}').
mw_value([], _, S) :- !, write(S, '[]').
mw_value(L, N, S) :-
    is_list(L), !,
    write(S, '['), nl(S),
    N1 is N + 1,
    mw_items(L, N1, S),
    nl(S), mw_indent(N, S), write(S, ']').
mw_value(A, _, S) :-
    atom(A), !,
    (   memberchk(A, [true, false, null]) -> write(S, A) ; mw_string(A, S) ).
mw_value(X, _, S) :-
    number(X),
    write(S, X).

mw_pairs([K=V|T], N, S) :-
    mw_indent(N, S), mw_string(K, S), write(S, ': '), mw_value(V, N, S),
    (   T == [] -> true ; write(S, ','), nl(S), mw_pairs(T, N, S) ).

mw_items([V|T], N, S) :-
    mw_indent(N, S), mw_value(V, N, S),
    (   T == [] -> true ; write(S, ','), nl(S), mw_items(T, N, S) ).

mw_indent(N, S) :-
    N2 is N * 2,
    forall(between(1, N2, _), put_char(S, ' ')).

mw_string(A, S) :-
    put_char(S, '"'),
    atom_codes(A, Cs),
    mw_escape(Cs, S),
    put_char(S, '"').

mw_escape([], _).
mw_escape([C|T], S) :-
    mw_escape_code(C, S),
    mw_escape(T, S).

mw_escape_code(0'", S) :- !, write(S, '\\"').
mw_escape_code(0'\\, S) :- !, write(S, '\\\\').
mw_escape_code(10, S) :- !, write(S, '\\n').
mw_escape_code(13, S) :- !, write(S, '\\r').
mw_escape_code(9, S) :- !, write(S, '\\t').
mw_escape_code(8, S) :- !, write(S, '\\b').
mw_escape_code(12, S) :- !, write(S, '\\f').
mw_escape_code(C, S) :- C < 32, !,
    Hi is C >> 4, Lo is C /\ 15,
    write(S, '\\u00'), mw_hex(Hi, S), mw_hex(Lo, S).
mw_escape_code(C, S) :- put_code(S, C).

mw_hex(D, S) :-
    (   D < 10 -> C is 0'0 + D ; C is 0'a + D - 10 ),
    put_code(S, C).

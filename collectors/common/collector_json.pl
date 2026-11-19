% collector_json.pl: streaming JSON output (issue #6).
%
% to_json/2 of pl_toolbox hangs once the encoded text is larger than roughly 10 to
% 20 KB (reproduced standalone; an inventory snapshot is larger). This writes the
% structure itself, piece by piece, and lets to_json/2 encode only the leaves
% (strings, numbers, true, false, null), so string escaping stays the toolbox's.
% Representation as in jsonutil.pl: json([K=V, ...]) object, list array.

% collector_write_json(+Stream, +Json)
collector_write_json(S, json(Pairs)) :- !,
    write(S, '{'),
    collector_write_members(Pairs, S),
    write(S, '}').
collector_write_json(S, List) :-
    is_list(List), List \== [], !,
    write(S, '['),
    collector_write_elements(List, S),
    write(S, ']').
collector_write_json(S, Leaf) :-
    float(Leaf), Leaf =:= float_integer_part(Leaf), !,
    format(S, '~0f', [Leaf]).
collector_write_json(S, Leaf) :-
    float(Leaf), !,                      % 1.88, not 1.8799999999999999
    format(S, '~15g', [Leaf]).
collector_write_json(S, Leaf) :-
    to_json(Leaf, Text),
    write(S, Text).

collector_write_members([], _).
collector_write_members([K=V|T], S) :-
    to_json(K, KText),
    write(S, KText), write(S, ':'),
    collector_write_json(S, V),
    (   T == [] -> true ; write(S, ','), collector_write_members(T, S) ).

collector_write_elements([V|T], S) :-
    collector_write_json(S, V),
    (   T == [] -> true ; write(S, ','), collector_write_elements(T, S) ).

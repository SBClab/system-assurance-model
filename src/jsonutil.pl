% jsonutil.pl: small helpers on top of the pl_toolbox JSON parser.
%
% JSON parsing and encoding come from pl_toolbox (from_json/2, to_json/2,
% json_from_file/2; see the prolog-utilities image). Representation:
%   object  json([Key=Value, ...])     array  list     string  atom
%   number  number                     true | false | null  atoms
%
% Limitation (toolbox): a JSON string equal to true, false, null or [] is
% indistinguishable from the literal or the empty array.

% json_load(+File, -Json): parse a file; throws error(json_syntax_error(File), _).
json_load(File, Json) :-
    (   json_from_file(File, Json)
    ->  true
    ;   throw(error(json_syntax_error(File), json_load/2))
    ).

% json_get(+Object, +Key, -Value): value of Key in an object (first match).
json_get(json(Ps), Key, Value) :- memberchk(Key=Value, Ps).

% json_put(+Object, +Key, +Value, -Object2): replace or add Key.
json_put(json(Ps), Key, Value, json(Ps2)) :-
    json_del_pairs(Ps, Key, Rest),
    append(Rest, [Key=Value], Ps2).

% json_del(+Object, +Key, -Object2)
json_del(json(Ps), Key, json(Rest)) :- json_del_pairs(Ps, Key, Rest).

json_del_pairs([], _, []).
json_del_pairs([K=V|T], Key, Out) :-
    (   K == Key
    ->  Out = Rest
    ;   Out = [K=V|Rest]
    ),
    json_del_pairs(T, Key, Rest).

% jsonutil.pl helpers and the assumptions the validator makes about the
% pl_toolbox JSON parser.

test_jsonutil_load_file :-
    json_load('examples/minimal-snapshot.json', J),
    json_get(J, schema_version, '1.0'),
    json_get(J, entities, Es), is_list(Es), Es \== [].

test_jsonutil_load_syntax_error_throws :-
    catch(( json_load('tests/test_jsonutil.pl', _), fail ),
          error(json_syntax_error(_), _), true).

test_jsonutil_put_replaces_and_adds :-
    from_json('{"a": 1, "b": 2}', J),
    json_put(J, a, 9, J1), json_get(J1, a, 9),
    json_put(J, c, 3, J2), json_get(J2, c, 3), json_get(J2, b, 2).

test_jsonutil_del :-
    from_json('{"a": 1, "b": 2}', J),
    json_del(J, b, J1), J1 == json([a=1]).

% The validator relies on this representation (see jsonschema.pl).
test_jsonutil_toolbox_representation :-
    from_json('{"s": "x", "n": 1.5, "t": true, "z": null, "l": [], "o": {}}', J),
    J == json([s=x, n=1.5, t=true, z=null, l=[], o=json([])]).

test_jsonutil_string_literal_limitation :-
    % documented limit: strings equal to literals are not distinguishable
    from_json('"null"', null).

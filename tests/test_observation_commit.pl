% Tests of schemas/observation-commit.schema.json, the record sam-publish commits
% with every snapshot (issue #8). Run from the repository root.

t_oc_schema(S) :- json_load('schemas/observation-commit.schema.json', S).

t_oc_example(J) :- json_load('examples/observation-commit.json', J).

% t_oc_rejects(+Key, +Value): the example with Key set to Value is invalid
t_oc_rejects(Key, Value) :-
    t_oc_schema(S), t_oc_example(J0),
    json_put(J0, Key, Value, J),
    schema_validate(S, J, Es), Es \== [].

t_oc_snapshot(Key, Value, Snap) :-
    t_oc_example(J), json_get(J, snapshot, Snap0), json_put(Snap0, Key, Value, Snap).

test_observation_commit_accepts_example :-
    t_oc_schema(S), t_oc_example(J), schema_validate(S, J, []).

test_observation_commit_rejects_unknown_field :-
    t_oc_rejects(command, 'rm -rf /').

test_observation_commit_rejects_operation_outside_the_set :-
    t_oc_rejects(operations, [json([operation=exec_shell, status=ok])]).

test_observation_commit_rejects_empty_operations :-
    t_oc_rejects(operations, []).

test_observation_commit_rejects_seq_zero :-
    t_oc_rejects(seq, 0).

test_observation_commit_rejects_other_contract_version :-
    t_oc_rejects(contract_version, '2').

test_observation_commit_rejects_bad_host_id :-
    t_oc_rejects(host_id, 'host:Node1'),
    t_oc_rejects(host_id, 'host:../node1'),
    t_oc_rejects(host_id, 'node1').

test_observation_commit_rejects_path_outside_host_directory :-
    t_oc_snapshot(path, 'observations/../prolog/load.pl', S1), t_oc_rejects(snapshot, S1),
    t_oc_snapshot(path, 'prolog/load.pl', S2), t_oc_rejects(snapshot, S2),
    t_oc_snapshot(path, 'observations/node1/other.json', S3), t_oc_rejects(snapshot, S3).

test_observation_commit_rejects_bad_digest :-
    t_oc_snapshot(sha256, 'ABC', S), t_oc_rejects(snapshot, S).

% the binaries carry the commit record schema (sam-verify validates records with it)
test_observation_commit_embedded_schema_is_current :-
    t_cli_codes('schemas/observation-commit.schema.json', C),
    atom_codes(T, C), sam_observation_commit_schema_text(T).

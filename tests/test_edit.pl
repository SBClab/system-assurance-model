% Tests of sam-edit (editor/edit_cli.pl): ed_exec/4 on copies of the example systems in
% build/test-edit. Run from the repository root.

t_ed_prepare(Name, Dir) :-
    atom_concat('build/test-edit/', Name, Dir),
    format_to_atom(Cmd, 'rm -rf ~w && mkdir -p build/test-edit && cp -R examples/systems/beta ~w', [Dir, Dir]),
    shell(Cmd, 0),
    ( ed_no_tty -> true ; assertz(ed_no_tty) ).

t_ed_model(Dir, Path) :- atom_concat(Dir, '/model/infrastructure.json', Path).

t_ed_write(File, Text) :-
    open(File, write, S), write(S, Text), nl(S), close(S).

t_ed_codes(File, Cs) :- t_mw_codes(File, Cs).

t_ed(Args, Code, Out, Err) :- ed_exec(Args, Code, Out, Err).

t_ed_has(Atom, Part) :- sub_atom(Atom, _, _, _, Part), !.

t_ed_valid(Dir) :- sam_exec([validate, system, Dir], 0, _, _).

t_ed_host_template('entity(host, nixos31, [status(declared), provenance(p1), attr(role, build, declared)]).\nhosted_by(\'site:beta-lab\', assumed).').

% add: appended at the end, the system stays valid, a diff shows only the new entity
test_ed_add_from_file :-
    t_ed_prepare(add, Dir), t_ed_model(Dir, M),
    t_mw_codes(M, Before),
    t_ed_host_template(T), atom_concat(Dir, '/t.pl', TF), t_ed_write(TF, T),
    t_ed([add, host, Dir, '--from', TF, '--now', '2030-01-01T00:00:00Z'], 0, Out, ''),
    t_ed_has(Out, 'added host:nixos31, 1 relationship(s)'),
    t_ed_has(Out, 'git -C'),
    t_ed_valid(Dir),
    json_load(M, J), json_get(J, entities, Es), last(Es, E),
    json_get(E, id, 'host:nixos31'), json_get(E, source, 'sam-beta'), json_get(E, timestamp, '2030-01-01T00:00:00Z'),
    % the layout is the canonical one, so removing the new entity restores the original bytes
    t_ed([delete, Dir, 'host:nixos31', '--yes'], 0, _, _),
    t_mw_codes(M, Before),
    \+ file_exists('build/test-edit/add/model/infrastructure.json.sam-edit').

test_ed_add_template_and_unchanged_layout :-
    t_ed_prepare(tpl, Dir),
    t_ed([add, host, Dir, '--template', '--parent', 'site:beta-lab'], 0, Out, ''),
    t_ed_has(Out, 'entity(host'), t_ed_has(Out, 'hosted_by(\'site:beta-lab\''),
    t_ed([add, host, Dir, '--template', '--parent', 'host:nope'], 2, '', _),
    t_ed([add, host, Dir, '--template', '--parent', 'site:beta-lab', '--from', x], 2, '', _),
    t_ed([add, toaster, Dir, '--template'], 2, '', _).

% a refused template leaves the file as it was
test_ed_refused_template_changes_nothing :-
    t_ed_prepare(refused, Dir), t_ed_model(Dir, M), t_mw_codes(M, Before),
    atom_concat(Dir, '/t.pl', TF),
    t_ed_write(TF, 'entity(host, \'Bad\', [status(declared), provenance(p)]).'),
    t_ed([add, host, Dir, '--from', TF], 1, '', Err), t_ed_has(Err, 'nothing written'),
    t_ed_write(TF, 'entity(host, a, [status(declared'),
    t_ed([add, host, Dir, '--from', TF], 1, '', _),
    t_mw_codes(M, Before).

test_ed_modify_and_delete :-
    t_ed_prepare(modify, Dir), t_ed_model(Dir, M),
    t_ed_host_template(T), atom_concat(Dir, '/t.pl', TF), t_ed_write(TF, T),
    t_mw_codes(M, Original),
    t_ed([add, host, Dir, '--from', TF, '--now', '2030-01-01T00:00:00Z'], 0, _, ''),
    t_ed([modify, Dir, 'host:nixos31', '--template'], 0, Tpl, ''),
    t_ed_has(Tpl, 'attr(role, build, declared)'),
    % unchanged template: nothing happens
    t_ed_write(TF, Tpl),
    t_ed([modify, Dir, 'host:nixos31', '--from', TF, '--now', '2031-01-01T00:00:00Z'], 0, Out1, ''),
    t_ed_has(Out1, 'no changes'),
    % a changed attribute
    t_ed_write(TF, 'entity(host, nixos31, [status(declared), provenance(p1), attr(role, runner, declared)]).\nhosted_by(\'site:beta-lab\', assumed).'),
    t_ed([modify, Dir, 'host:nixos31', '--from', TF, '--now', '2031-01-01T00:00:00Z'], 0, Out2, ''),
    t_ed_has(Out2, 'modified host:nixos31'),
    json_load(M, J), json_get(J, entities, Es), last(Es, E),
    json_get(E, attributes, As), json_get(As, role, Role), json_get(Role, value, runner),
    json_get(Role, timestamp, '2031-01-01T00:00:00Z'),
    json_get(E, timestamp, '2030-01-01T00:00:00Z'),
    t_ed_valid(Dir),
    % delete needs --yes without a terminal, then restores the original model
    t_ed([delete, Dir, 'host:nixos31'], 3, _, Err), t_ed_has(Err, '--yes'),
    t_ed([delete, Dir, '--name', '^nixos'], 3, _, _),
    t_ed([delete, Dir, '--name', '^nixos', '--yes'], 0, Out3, ''),
    t_ed_has(Out3, 'deleted host:nixos31, 1 relationship(s)'),
    t_mw_codes(M, Original),
    t_ed([delete, Dir, 'host:nixos31', '--yes'], 2, '', _),
    t_ed([delete, Dir, '--name', 'no-such', '--yes'], 2, '', _).

% a model that would be invalid is refused, nothing written (the observation of a deleted host)
test_ed_invalid_result_is_refused :-
    t_ed_prepare(invalid, Dir), t_ed_model(Dir, M),
    t_ed_host_template(T), atom_concat(Dir, '/t.pl', TF), t_ed_write(TF, T),
    t_ed([add, host, Dir, '--from', TF], 0, _, ''),
    json_load(M, J),
    json_put(J, observations, [json([host_id='host:nixos31', component_id='host:nixos31', metric=uptime_seconds, value=100,
                                      unit=seconds, status=observed, source=x, observed_at='2026-11-19T10:00:00Z', provenance=y])], J1),
    json_put(J1, schema_version, '1.1', J2),
    mw_write_file(M, J2),
    t_ed_valid(Dir),
    t_mw_codes(M, Before),
    t_ed([delete, Dir, 'host:nixos31', '--yes'], 1, _, Err),
    t_ed_has(Err, 'nothing written'),
    t_mw_codes(M, Before).

% the model changed since it was read: nothing written, the other change is kept
test_ed_concurrent_change_is_detected :-
    t_ed_prepare(race, Dir), t_ed_model(Dir, M),
    ed_load(Dir, Sys),
    Sys = sys(_, _, _, _, Snap, _),
    me_delete(Snap, 'site:beta-lab', New, _),
    open(M, append, S), write(S, '\n'), close(S),
    t_mw_codes(M, Edited),
    catch(( ed_commit(Sys, New), fail ), ed_error(2, Msg), t_ed_has(Msg, 'changed while')),
    t_mw_codes(M, Edited),
    \+ file_exists('build/test-edit/race/model/infrastructure.json.sam-edit').

test_ed_leftover_temporary_file_is_refused :-
    t_ed_prepare(left, Dir), t_ed_model(Dir, M),
    atom_concat(M, '.sam-edit', Tmp), t_ed_write(Tmp, 'x'),
    ed_load(Dir, Sys), Sys = sys(_, _, _, _, Snap, _),
    catch(( ed_commit(Sys, Snap), fail ), ed_error(2, Msg), t_ed_has(Msg, 'exists')),
    t_mw_codes(Tmp, [0'x, 10]).

% only the file the manifest names is written; a path leaving the repository makes the system invalid
test_ed_manifest_path_outside_is_refused :-
    t_ed([list, sites, 'examples/invalid/systems/path-escape'], 1, '', Err),
    t_ed_has(Err, 'leaves the system repository'),
    t_ed([add, host, 'examples/invalid/systems/path-escape', '--template'], 1, '', _),
    t_ed([list, sites, 'examples/invalid/systems/no-manifest'], 2, '', _),
    t_ed([list, sites, 'examples/does-not-exist'], 2, '', _).

test_ed_list_and_search :-
    t_ed([list, sites, 'examples/systems/gamma'], 0, Out, ''), t_ed_has(Out, 'site:lab  declared  Lab'),
    t_ed([list, racks, 'examples/systems/gamma', '--site', 'site:lab'], 0, O2, ''), t_ed_has(O2, 'rack:lab-r2'),
    t_ed([list, hosts, 'examples/systems/gamma', '--rack', 'rack:lab-r2'], 0, O3, ''),
    t_ed_has(O3, 'host:node-03'), \+ t_ed_has(O3, 'host:node-01'),
    t_ed([list, 'examples/systems/gamma', 'host:node-01', '--type', disk], 0, O4, ''), t_ed_has(O4, 'disk:node-01.disk1'),
    t_ed([search, name, 'examples/systems/gamma', 'etcd', '--type', service], 0, O5, ''), t_ed_has(O5, 'service:etcd-3'),
    t_ed([search, name, 'examples/systems/gamma', 'no-such-thing'], 0, '', ''),
    t_ed([search, dependents, 'examples/systems/gamma', 'host:node-01', '--transitive'], 0, O6, ''),
    t_ed_has(O6, 'service:postgresql-primary'),
    t_ed([search, dependents, 'examples/systems/gamma', 'cluster:etcd', '--format', json], 0, O7, ''),
    from_json(O7, J), json_get(J, command, dependents), json_get(J, results, [_|_]).

test_ed_json_output_is_parseable :-
    t_ed([list, hosts, 'examples/systems/gamma', '--format', json], 0, O, ''),
    from_json(O, J), json_get(J, results, [G|_]), json_get(G, rack, 'rack:lab-r1'), json_get(G, hosts, [_|_]),
    t_ed([list, sites, 'examples/systems/gamma', '--format', json], 0, O2, ''),
    from_json(O2, J2), json_get(J2, results, [S]), json_get(S, id, 'site:lab').

test_ed_usage_and_unknown_ids :-
    t_ed([], 2, '', U), t_ed_has(U, 'usage: sam-edit'),
    t_ed(['--version'], 0, V, ''), t_ed_has(V, 'sam-edit '),
    t_ed([bogus], 2, '', _),
    t_ed([list], 2, '', _),
    t_ed([list, sites], 2, '', _),
    t_ed([list, sites, 'examples/systems/gamma', '--type', host], 2, '', _),
    t_ed([list, sites, 'examples/systems/gamma', '--format', yaml], 2, '', _),
    t_ed([list, hosts, 'examples/systems/gamma', '--rack', a, '--site', b], 2, '', _),
    t_ed([list, racks, 'examples/systems/gamma', '--site', 'site:nope'], 2, '', E1), t_ed_has(E1, 'unknown site'),
    t_ed([list, 'examples/systems/gamma', 'service:etcd-1'], 2, '', E2), t_ed_has(E2, 'not a host'),
    t_ed([search, name, 'examples/systems/gamma', '['], 2, '', _),
    t_ed([search, dependents, 'examples/systems/gamma', 'host:nope'], 2, '', _),
    t_ed([modify, 'examples/systems/gamma', 'host:nope', '--template'], 2, '', _),
    t_ed([modify, 'examples/systems/gamma', '--template'], 2, '', _),
    t_ed([add, host], 2, '', _),
    t_ed([add, host, 'examples/systems/gamma'], 2, '', _).      % no terminal, no --from

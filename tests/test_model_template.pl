% Tests of the templates (src/model_template.pl, src/model_edit.pl). Run from the repository root.

t_mt_ctx(ctx(reference, 'model/infrastructure.json')).

t_mt_write(File, Text) :-
    open(File, write, S), write(S, Text), nl(S), close(S).

t_mt_snapshot(Snap) :-
    json_load('examples/reference-infrastructure.json', Snap).

% read a template text: ok(Items) or errors(Errors)
t_mt_read(Text, Result) :-
    t_mt_write('build/test-mt.pl', Text),
    mt_read_file('build/test-mt.pl', Result).

% the errors of a text as a template for Mode on entities of Type
t_mt_errors(Mode, Type, Text, Errors) :-
    t_mt_snapshot(Snap),
    t_mt_read(Text, ok(Items)),
    mt_check(Mode, Snap, Type, Items, Errors).

t_mt_has(Errors, Part) :-
    member(error(_, M), Errors), sub_atom(M, _, _, _, Part), !.

% a template of every type reads back without a syntax error and needs a name
test_mt_template_per_type :-
    t_mt_ctx(Ctx),
    forall(snapshot_entity_type(T),
           (   mt_template(add, Ctx, T, new(none), Text),
               t_mt_read(Text, ok(Items)),
               t_mt_snapshot(Snap),
               mt_check(add, Snap, T, Items, Errors),
               t_mt_has(Errors, 'CHANGE-ME')
           )).

% the relationships a template offers are the ones the endpoint table allows for the type
test_mt_template_lists_allowed_relationships :-
    t_mt_ctx(Ctx),
    mt_template(add, Ctx, service, new(none), Text),
    sub_atom(Text, _, _, _, 'runs_on(Target'),
    sub_atom(Text, _, _, _, 'depends_on(Target'),
    \+ sub_atom(Text, _, _, _, 'hosted_by(Target'),
    mt_template(add, Ctx, site, new(none), T2),
    sub_atom(T2, _, _, _, 'no relationships start').

test_mt_parent_fills_containment_and_prefix :-
    t_mt_ctx(Ctx),
    mt_template(add, Ctx, disk, new('host:node-01'), Text),
    sub_atom(Text, _, _, _, 'hosted_by(\'host:node-01\''),
    sub_atom(Text, _, _, _, 'node-01.CHANGE-ME'),
    mt_template(add, Ctx, service, new('host:node-01'), T2),
    sub_atom(T2, _, _, _, 'runs_on(\'host:node-01\'').

% entity -> template -> entity is the identity, for every entity of the reference infrastructure
test_mt_modify_roundtrip_is_identity :-
    t_mt_snapshot(Snap), t_mt_ctx(Ctx),
    json_get(Snap, entities, Es),
    forall(member(E, Es),
           (   json_get(E, id, Id), json_get(E, type, Type),
               mt_template(modify, Ctx, Type, old(Snap, Id), Text),
               t_mt_read(Text, ok(Items)),
               mt_check(modify(Id), Snap, Type, Items, []),
               me_apply(modify(Id), Ctx, '2030-01-01T00:00:00Z', Snap, Type, Items, New, summary(_, _, false, 0, 0, 0)),
               New == Snap
           )).

test_mt_malformed_term :-
    t_mt_read('entity(host, a, [status(declared)', errors([error(none, _)])).

test_mt_variables_refused :-
    t_mt_read('entity(host, X, []).', errors([error(_, M)])),
    sub_atom(M, _, _, _, 'variables').

test_mt_unknown_term_and_relationship :-
    t_mt_errors(add, host, 'entity(host, new1, [status(declared), provenance(p)]).\nfoo(bar).\nrunns_on(a, b).', Es),
    t_mt_has(Es, 'unknown term foo/1'),
    t_mt_has(Es, 'unknown term runns_on/2').

test_mt_wrong_endpoint_types :-
    t_mt_errors(add, host, 'entity(host, new1, [status(declared), provenance(p)]).\nhosted_by(\'service:monitoring\', declared).\nruns_on(\'host:node-01\', declared).\nhosted_by(\'rack:nope\', declared).', Es),
    t_mt_has(Es, 'is a service, expected one of'),
    t_mt_has(Es, 'a host has no runs_on'),
    t_mt_has(Es, 'unknown entity rack:nope').

test_mt_entity_checks :-
    t_mt_errors(add, host, 'entity(host, \'node-01\', [status(declared), provenance(p)]).', E1), t_mt_has(E1, 'exists already'),
    t_mt_errors(add, host, 'entity(rack, r, [status(declared), provenance(p)]).', E2), t_mt_has(E2, 'the entity type is rack'),
    t_mt_errors(add, host, 'entity(host, \'Bad Name\', [status(observed), provenance(p)]).', E3),
    t_mt_has(E3, 'lowercase'), t_mt_has(E3, 'status observed'),
    t_mt_errors(add, host, '', E4), t_mt_has(E4, 'no entity'),
    t_mt_errors(add, host, 'entity(host, a, []).\nentity(host, b, []).', E5), t_mt_has(E5, 'more than one'),
    t_mt_errors(add, host, 'entity(host, a, [provenance(p), status(declared), nope(1)]).', E6), t_mt_has(E6, 'unknown option'),
    t_mt_errors(add, host, 'entity(host, a, [provenance("p"), status(declared)]).', E7), t_mt_has(E7, 'provenance must be').

test_mt_changed_id_refused :-
    t_mt_errors(modify('host:node-01'), host, 'entity(host, \'node-09\', [status(declared), provenance(p)]).', Es),
    t_mt_has(Es, 'the id cannot change').

test_mt_attribute_checks :-
    t_mt_errors(add, host, 'entity(host, a, [status(declared), provenance(p), attr(x, 1, observed), attr(y, f(z), declared), attr(x, 2, declared)]).', Es),
    t_mt_has(Es, 'status observed'), t_mt_has(Es, 'is not text'), t_mt_has(Es, 'given twice').

test_mt_duplicate_relationship :-
    t_mt_errors(add, host, 'entity(host, a, [status(declared), provenance(p)]).\nhosted_by(\'rack:lab-r1\', declared).\nhosted_by(\'rack:lab-r1\', assumed).', Es),
    t_mt_has(Es, 'given twice').

% an attribute whose value changes gets the new time, one that does not keeps its object
test_mt_apply_keeps_unchanged_and_stamps_changed :-
    t_mt_snapshot(Snap), t_mt_ctx(Ctx),
    mt_template(modify, Ctx, cpu, old(Snap, 'cpu:node-01.cpu0'), Text0),
    t_mt_read(Text0, ok(Items0)),
    select(at(L, entity(cpu, N, Opts0)), Items0, Rest),
    append(Opts0, [attr(threads, 16, declared)], Opts1),
    Items = [at(L, entity(cpu, N, Opts1))|Rest],
    mt_check(modify('cpu:node-01.cpu0'), Snap, cpu, Items, []),
    me_apply(modify('cpu:node-01.cpu0'), Ctx, '2030-01-01T00:00:00Z', Snap, cpu, Items, New, summary(modified, _, true, 0, 0, 0)),
    json_get(New, entities, Es), member(E, Es), json_get(E, id, 'cpu:node-01.cpu0'), !,
    json_get(E, attributes, As),
    json_get(As, cores, Cores), json_get(Cores, timestamp, '2026-11-17T10:00:00Z'),
    json_get(As, threads, Th), json_get(Th, timestamp, '2030-01-01T00:00:00Z'),
    json_get(Th, value, 16).

% modify: relationships of the entity are replaced, the dependent/3 lines add to those pointing at it
test_mt_apply_relationships :-
    t_mt_snapshot(Snap), t_mt_ctx(Ctx),
    Text = 'entity(service, monitoring, [status(declared), provenance(p)]).\nruns_on(\'host:node-03\', declared).\ndependent(depends_on, \'service:etcd-1\', assumed).',
    t_mt_read(Text, ok(Items)),
    mt_check(modify('service:monitoring'), Snap, service, Items, []),
    me_apply(modify('service:monitoring'), Ctx, '2030-01-01T00:00:00Z', Snap, service, Items, New,
             summary(modified, _, true, 2, 1, 0)),
    json_get(New, relationships, Rs),
    \+ ( member(R, Rs), json_get(R, from, 'service:monitoring'), json_get(R, to, 'host:node-02') ),
    member(R2, Rs), json_get(R2, from, 'service:monitoring'), json_get(R2, to, 'host:node-03'), !,
    member(R3, Rs), json_get(R3, from, 'service:etcd-1'), json_get(R3, to, 'service:monitoring'),
    json_get(R3, type, depends_on), json_get(R3, status, assumed), !.

test_mt_delete_removes_relationships_both_ways :-
    t_mt_snapshot(Snap),
    me_delete(Snap, 'host:node-01', New, Removed),
    Removed > 5,
    json_get(New, relationships, Rs),
    \+ ( member(R, Rs), ( json_get(R, from, 'host:node-01') ; json_get(R, to, 'host:node-01') ) ),
    json_get(New, entities, Es),
    \+ ( member(E, Es), json_get(E, id, 'host:node-01') ).

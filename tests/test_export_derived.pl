t_edr_load(Snap) :-
    json_load('examples/reference-infrastructure.json', Snap),
    kb_load_snapshot(Snap).

test_edr_placement_and_on_host_use_model_rules :-
    t_edr_load(Snap), export_derived(Snap, D),
    json_get(D, placement, json(P)), memberchk('service:etcd-1'=json(EtcdP),P),
    memberchk(hosts=['host:node-01'],EtcdP), memberchk(rack='rack:lab-r1',EtcdP),
    json_get(D, on_host, json(H)), memberchk('host:node-01'=Items,H),
    memberchk('disk:node-01.disk0',Items), memberchk('service:etcd-1',Items).

test_edr_hosted_components_have_a_placement :-
    t_edr_load(Snap), export_derived(Snap, D), json_get(D, placement, json(P)),
    memberchk('disk:node-01.disk0'=json(DiskP),P),
    memberchk(hosts=['host:node-01'],DiskP), memberchk(rack='rack:lab-r1',DiskP).

test_edr_relationships_and_transitive_dependents :-
    t_edr_load(Snap), export_derived(Snap, D),
    json_get(D, dependencies, json(Deps)),
    memberchk('service:postgresql-primary'=Out,Deps),
    member(json([type=depends_on,id='storage:node-01.tank'|_]),Out),
    json_get(D, dependencies_transitive, json(Trans)),
    memberchk('service:postgresql-primary'=Needs,Trans), memberchk('storage:node-01.tank',Needs),
    json_get(D, dependents, json(Rev)), memberchk('storage:node-01.tank'=Incoming,Rev),
    member(json([type=depends_on,id='service:postgresql-primary'|_]),Incoming).

test_edr_health_includes_model_components :-
    t_edr_load(Snap), export_derived(Snap, D), json_get(D, health, json(H)),
    memberchk('host:node-01'=unknown,H).

test_edr_attribute_states_are_exported :-
    t_edr_load(Snap), export_derived(Snap, D), json_get(D, attribute_state, json(States)),
    memberchk('disk:node-01.disk0'=DiskStates,States),
    member(json([attribute=smart_health,state=current,value=healthy]),DiskStates),
    memberchk('disk:node-03.disk0'=StaleStates,States),
    member(json([attribute=smart_health,state=stale,value=healthy]),StaleStates),
    memberchk('disk:node-01.disk1'=UnknownStates,States),
    member(json([attribute=smart_health,state=unknown]),UnknownStates).

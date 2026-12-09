% Facts already owned by the engine, prepared for the read-only UI export.

export_derived(Snap, json([placement=json(Placement), on_host=json(OnHost), on_site=json(OnSite),
                           dependencies=json(Dependencies), dependents=json(Dependents),
                           dependencies_transitive=json(Transitive), attribute_state=json(AttributeState),
                           health=json(Health)])) :-
    export_entity_ids(Snap,Entities),
    findall(Host=Ids, (findall(H,kb_host(H),Hs0),sort(Hs0,Hs),member(Host,Hs),
                       mq_on_host(Snap, Host, none, Rows),
                       findall(Id, member(row(Id,_,_,_), Rows), Ids)), OnHost),
    findall(Id=Value, (member(Id,Entities), export_placement(Id, OnHost, Value)), Placement),
    findall(Site=Ids, (kb_entity(Site, site),
                       findall(Id, (kb_located_in(Host, Site), kb_host(Host),
                                    mq_on_host(Snap, Host, none, Rows),
                                    member(row(Id,_,_,_), Rows)), Ids0),
                       sort(Ids0, Ids)), OnSite),
    findall(Id=Rels, (member(Id, Entities),
                      export_relationships(Id, out, Rels)), Dependencies),
    findall(Id=Rels, (member(Id, Entities),
                      export_relationships(Id, in, Rels)), Dependents),
    findall(Id=Ids, (member(Id, Entities),
                     findall(Dep, kb_depends_transitively(Id, Dep), Deps0),
                     sort(Deps0, Ids)), Transitive),
    findall(Id=State, (member(Id, Entities),
                       kb_health(Id, State)), Health),
    findall(Id=States, (member(Id,Entities), export_attribute_states(Snap,Id,States)), AttributeState).

export_attribute_states(Snap, Id, States) :-
    json_get(Snap,entities,Entities),
    findall(Attr, (member(E,Entities),json_get(E,id,Id),json_get(E,attributes,json(Attrs)),
                   member(Attr=_,Attrs)), Attrs0),
    sort(Attrs0,Attrs),
    findall(Item, (member(Attr,Attrs),kb_attribute_state(Id,Attr,State),
                   export_attribute_state(Attr,State,Item)), States).

export_attribute_state(Attr,current(Value),json([attribute=Attr,state=current,value=Value])).
export_attribute_state(Attr,stale(Value),json([attribute=Attr,state=stale,value=Value])).
export_attribute_state(Attr,unknown,json([attribute=Attr,state=unknown])).
export_attribute_state(Attr,absent,json([attribute=Attr,state=absent])).

export_entity_ids(Snap,Ids) :-
    json_get(Snap,entities,Entities), findall(Id,(member(E,Entities),json_get(E,id,Id)),Ids0),sort(Ids0,Ids).

export_placement(Id, OnHost, json(Pairs)) :-
    (kb_entity(Id, host) -> Hosts=[Id] ; findall(H, (member(H=Ids,OnHost),memberchk(Id,Ids)), Hs0), sort(Hs0,Hosts)),
    findall(R, (member(H,Hosts),kb_located_in(H,R),kb_entity(R,rack)), Rs0), sort(Rs0,Racks),
    findall(S, (member(H,Hosts),kb_located_in(H,S),kb_entity(S,site)), Ss0), sort(Ss0,Sites),
    export_placement_pairs(Hosts,Racks,Sites,Pairs).

export_placement_pairs(Hosts,Racks,Sites,Pairs) :-
    export_single_placement(rack,Racks,R0), export_single_placement(site,Sites,S0),
    append(R0,S0,P1), append([hosts=Hosts],P1,Pairs).
export_single_placement(_, [], []) :- !.
export_single_placement(Key, [Value], [Key=Value]) :- !.
export_single_placement(_, _, []).

export_relationships(Id, Direction, Relations) :-
    findall(json([type=Type,id=Other,status=Status]),
            (kb_relationship(Type,From,To,Status),
             export_relation_direction(Direction,Id,From,To,Other)), Rs),
    sort(Rs, Relations).

export_relation_direction(out, Id, Id, To, To).
export_relation_direction(in, Id, From, Id, From).

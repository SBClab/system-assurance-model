% kb_topology.pl: generic topology rules over the facts of src/kb_load.pl
% (issue #5, docs/architecture/prolog-model.md): host inventory, placement,
% failure domains, dependencies. No system-specific facts.

% kb_rel(?Type, ?From, ?To): an asserted relationship. A relationship whose
% status is `unknown` is not asserted: it holds no information (see
% kb_unknown_relationship/3), and an absent one is no evidence either way.
kb_rel(Type, From, To) :-
    kb_relationship(Type, From, To, Status),
    Status \== unknown.

% kb_unknown_relationship(?Type, ?From, ?To): recorded as unknown.
kb_unknown_relationship(Type, From, To) :-
    kb_relationship(Type, From, To, unknown).

% kb_reach(+Type, ?From, ?To): To is reachable from From over one or more
% relationships of Type. Cycle-safe (visited list); each To is returned once.
% On a cycle, From is reachable from itself. An unbound From enumerates entities.
kb_reach(Type, From, To) :-
    (   nonvar(From) -> true ; kb_entity(From, _) ),
    kb_reach_set(Type, [From], [], Reached),
    member(To, Reached).

kb_reach_set(Type, Frontier, Seen, Reached) :-
    findall(N, ( member(X, Frontier), kb_rel(Type, X, N), \+ memberchk(N, Seen) ), Ns0),
    sort(Ns0, Ns),
    (   Ns == []
    ->  Reached = Seen
    ;   append(Seen, Ns, Seen1),
        kb_reach_set(Type, Ns, Seen1, Reached)
    ).

% --- inventory ----------------------------------------------------------------

% kb_host(?Host)
kb_host(Host) :- kb_entity(Host, host).

% kb_host_inventory(?Host, ?Type, ?Component): Component (cpu, memory, disk,
% network_interface, storage, ...) is hosted directly by Host.
kb_host_inventory(Host, Type, Component) :-
    kb_host(Host),
    kb_rel(hosted_by, Component, Host),
    kb_entity(Component, Type).

% kb_located_in(?Entity, ?Container): Entity is contained in Container through
% one or more hosted_by relationships (disk in host in rack in site).
kb_located_in(Entity, Container) :- kb_reach(hosted_by, Entity, Container).

% --- placement and failure domains -----------------------------------------------

% kb_runs_on_host(?Entity, ?Host): the host an entity (usually a service)
% executes on: directly, or, if it runs on a cluster, the hosts that are
% members of the cluster or run its member services (one level).
kb_runs_on_host(Entity, Host) :-
    kb_rel(runs_on, Entity, Host),
    kb_host(Host).
kb_runs_on_host(Entity, Host) :-
    kb_rel(runs_on, Entity, Cluster),
    kb_entity(Cluster, cluster),
    kb_rel(member_of, Member, Cluster),
    (   kb_host(Member)
    ->  Host = Member
    ;   kb_rel(runs_on, Member, Host),
        kb_host(Host)
    ).

% kb_failure_domain(?Entity, ?Rack): the rack Entity is in, or, for a service,
% the rack of a host it runs on. One answer per rack; a service spread over
% several racks has several. An entity with no recorded rack has no answer:
% its domain is unknown, not "none".
kb_failure_domain(Entity, Rack) :-
    setof(R, kb_failure_domain_(Entity, R), Racks),
    member(Rack, Racks).

kb_failure_domain_(Entity, Rack) :-
    (   kb_located_in(Entity, Rack)
    ;   kb_runs_on_host(Entity, Host),
        kb_located_in(Host, Rack)
    ),
    kb_entity(Rack, rack).

% --- dependencies -----------------------------------------------------------------

% kb_depends_on(?A, ?B): A needs B (direct).
kb_depends_on(A, B) :- kb_rel(depends_on, A, B).

% kb_depends_transitively(?A, ?B): A needs B directly or through others.
% Cycle-safe: a cyclic dependency terminates and each A and B depend on each
% other (and on themselves).
kb_depends_transitively(A, B) :- kb_reach(depends_on, A, B).

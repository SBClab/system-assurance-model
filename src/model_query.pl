% model_query.pl: list and search over a loaded model (docs/cli.md#sam-edit).
%
% The snapshot (JSON term) gives names and statuses; the generic knowledge base
% (src/kb_load.pl, prolog/generic/kb_topology.pl) gives the topology, so kb_load_snapshot/1
% must have loaded the same snapshot. No system hooks. Rows are row(Id, Type, Name, Status),
% sorted by Id.

% mq_row(+Snap, +Id, -Row)
mq_row(Snap, Id, row(Id, Type, Name, Status)) :-
    json_get(Snap, entities, Es),
    member(E, Es), json_get(E, id, Id), !,
    json_get(E, type, Type),
    json_get(E, status, Status),
    (   json_get(E, name, Name) -> true ; Name = '' ).

mq_rows(Snap, Ids, Rows) :-
    sort(Ids, Sorted),
    findall(R, ( member(I, Sorted), mq_row(Snap, I, R) ), Rows).

% mq_of_type(+Snap, +Type, -Rows)
mq_of_type(Snap, Type, Rows) :-
    findall(I, kb_entity(I, Type), Ids),
    mq_rows(Snap, Ids, Rows).

mq_sites(Snap, Rows) :- mq_of_type(Snap, site, Rows).

% mq_racks(+Snap, +Site|none, -Rows)
mq_racks(Snap, none, Rows) :- !, mq_of_type(Snap, rack, Rows).
mq_racks(Snap, Site, Rows) :-
    findall(R, ( kb_rel(hosted_by, R, Site), kb_entity(R, rack) ), Ids),
    mq_rows(Snap, Ids, Rows).

% mq_hosts(+Snap, +Filter, -Groups): Filter is none, rack(Id) or site(Id). Groups is a
% list Rack-Rows, Rack an id or none: a host without a rack is listed (an unknown failure
% domain is not "none"), last.
mq_hosts(Snap, Filter, Groups) :-
    findall(H, ( kb_host(H), mq_host_selected(Filter, H) ), Hosts),
    sort(Hosts, Sorted),
    findall(R, ( member(H, Sorted), mq_host_rack(H, R) ), Racks0),
    sort(Racks0, Racks),
    findall(R-Rows, ( member(R, Racks), R \== none,
                      findall(H, ( member(H, Sorted), mq_host_rack(H, R) ), Hs),
                      mq_rows(Snap, Hs, Rows) ), Grouped),
    findall(none-Rows, ( memberchk(none, Racks),
                         findall(H, ( member(H, Sorted), mq_host_rack(H, none) ), Hs),
                         mq_rows(Snap, Hs, Rows) ), NoRack),
    append(Grouped, NoRack, Groups).

mq_host_selected(none, _).
mq_host_selected(rack(R), H) :- kb_rel(hosted_by, H, R).
mq_host_selected(site(S), H) :- kb_located_in(H, S).

% the racks of a host; none if it has no rack
mq_host_rack(H, R) :-
    (   kb_rel(hosted_by, H, R0), kb_entity(R0, rack) -> R = R0
    ;   R = none
    ).

% mq_on_host(+Snap, +Host, +Type|none, -Rows): everything hosted by Host (transitively:
% disks, storage, datasets in its pools) or running on it (kb_runs_on_host/2, services on
% a cluster the host belongs to included).
mq_on_host(Snap, Host, Type, Rows) :-
    mq_reverse_closure([hosted_by], Host, Hosted),
    findall(S, kb_runs_on_host(S, Host), Running),
    append(Hosted, Running, All0),
    findall(I, ( member(I, All0), I \== Host, kb_entity(I, T), ( Type == none ; T == Type ) ), All),
    mq_rows(Snap, All, Rows).

% mq_search_name(+Snap, +Regexp, +Type|none, -Rows): name or id matches (POSIX, not
% anchored). Throws error(syntax_error(_), _) for a bad expression.
mq_search_name(Snap, Regexp, Type, Rows) :-
    json_get(Snap, entities, Es),
    findall(I, ( member(E, Es), json_get(E, id, I), json_get(E, type, T),
                 ( Type == none ; T == Type ),
                 (   json_get(E, name, N) -> true ; N = '' ),
                 ( pl_regexp(I, Regexp, _) ; pl_regexp(N, Regexp, _) ) ), Ids),
    mq_rows(Snap, Ids, Rows).

% mq_dependents(+Snap, +Id, -Groups): Type-[row(From, Status)...], the relationships
% pointing at Id, by relationship type.
mq_dependents(Snap, Id, Groups) :-
    findall(T, kb_relationship(T, _, Id, _), Ts0),
    sort(Ts0, Ts),
    findall(T-Rs, ( member(T, Ts),
                    findall(F-S, kb_relationship(T, F, Id, S), Fs0),
                    sort(Fs0, Fs),
                    findall(R-S, ( member(F-S, Fs), mq_row(Snap, F, R) ), Rs) ), Groups).

% mq_dependents_transitive(+Snap, +Id, -Rows): what is lost if Id fails, without the quorum
% policy: the closure of depends_on, runs_on and hosted_by towards Id.
mq_dependents_transitive(Snap, Id, Rows) :-
    mq_reverse_closure([depends_on, runs_on, hosted_by], Id, Ids),
    mq_rows(Snap, Ids, Rows).

% mq_reverse_closure(+Types, +Id, -Ids): the entities with a path of asserted relationships
% of these Types to Id (Id itself only on a cycle).
mq_reverse_closure(Types, Id, Ids) :-
    mq_reverse_set(Types, [Id], [], Ids).

mq_reverse_set(Types, Frontier, Seen, Ids) :-
    findall(F, ( member(X, Frontier), member(T, Types), kb_rel(T, F, X), \+ memberchk(F, Seen) ), Fs0),
    sort(Fs0, Fs),
    (   Fs == []
    ->  Ids = Seen
    ;   append(Seen, Fs, Seen1),
        mq_reverse_set(Types, Fs, Seen1, Ids)
    ).

% mq_relationships(+Snap, +Id, -Out, -In): the relationships of the model with Id at the
% from end (Out) or the to end (In), as rel(Type, From, To, Status).
mq_relationships(Snap, Id, Out, In) :-
    json_get(Snap, relationships, Rs),
    findall(rel(T, Id, To, S), ( member(R, Rs), json_get(R, from, Id), json_get(R, to, To),
                                 json_get(R, type, T), json_get(R, status, S) ), Out),
    findall(rel(T, F, Id, S), ( member(R, Rs), json_get(R, to, Id), json_get(R, from, F),
                                json_get(R, type, T), json_get(R, status, S) ), In).

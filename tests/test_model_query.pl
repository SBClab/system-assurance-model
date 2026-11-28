% Tests of list and search (src/model_query.pl) on the reference infrastructure
% (examples/reference-infrastructure.json). Run from the repository root.

t_mq_snapshot(Snap) :-
    json_load('examples/reference-infrastructure.json', Snap),
    kb_load_snapshot(Snap).

t_mq_ids(Rows, Ids) :- findall(I, member(row(I, _, _, _), Rows), Ids).

test_mq_sites :-
    t_mq_snapshot(S), mq_sites(S, Rows), t_mq_ids(Rows, ['site:lab']).

test_mq_racks :-
    t_mq_snapshot(S),
    mq_racks(S, none, R1), t_mq_ids(R1, ['rack:lab-r1', 'rack:lab-r2']),
    mq_racks(S, 'site:lab', R2), t_mq_ids(R2, ['rack:lab-r1', 'rack:lab-r2']),
    mq_racks(S, 'site:elsewhere', []).

test_mq_hosts_grouped_by_rack :-
    t_mq_snapshot(S),
    mq_hosts(S, none, [R1-H1, R2-H2]),
    R1 == 'rack:lab-r1', t_mq_ids(H1, ['host:node-01', 'host:node-02']),
    R2 == 'rack:lab-r2', t_mq_ids(H2, ['host:node-03']),
    mq_hosts(S, rack('rack:lab-r2'), [_-H3]), t_mq_ids(H3, ['host:node-03']),
    mq_hosts(S, site('site:lab'), G), length(G, 2).

% a host without a rack is listed, last: an unknown failure domain is not "none"
test_mq_host_without_rack_is_listed :-
    json_load('examples/reference-infrastructure.json', S0),
    json_get(S0, relationships, Rs),
    findall(R, ( member(R, Rs), \+ ( json_get(R, from, 'host:node-03'), json_get(R, type, hosted_by) ) ), Rs1),
    json_put(S0, relationships, Rs1, S),
    kb_load_snapshot(S),
    mq_hosts(S, none, Groups),
    last(Groups, none-Rows),
    t_mq_ids(Rows, ['host:node-03']),
    mq_hosts(S, site('site:lab'), G2), length(G2, 1).

test_mq_on_host :-
    t_mq_snapshot(S),
    mq_on_host(S, 'host:node-01', none, Rows), t_mq_ids(Rows, Ids),
    memberchk('disk:node-01.disk0', Ids),            % hosted_by
    memberchk('storage:node-01.tank', Ids),
    memberchk('service:etcd-1', Ids),                % runs_on
    memberchk('service:k8s-control-plane', Ids),     % runs on a cluster the host belongs to
    \+ memberchk('service:etcd-2', Ids),
    \+ memberchk('host:node-01', Ids),
    mq_on_host(S, 'host:node-01', disk, D), t_mq_ids(D, ['disk:node-01.disk0', 'disk:node-01.disk1']).

test_mq_search_name :-
    t_mq_snapshot(S),
    mq_search_name(S, 'etcd', none, R1), t_mq_ids(R1, ['cluster:etcd', 'service:etcd-1', 'service:etcd-2', 'service:etcd-3']),
    mq_search_name(S, 'etcd', service, R2), t_mq_ids(R2, ['service:etcd-1', 'service:etcd-2', 'service:etcd-3']),
    mq_search_name(S, '^node-0[12] cpu', none, R3), t_mq_ids(R3, ['cpu:node-01.cpu0', 'cpu:node-02.cpu0']),
    mq_search_name(S, 'no-such-thing', none, []).

test_mq_search_bad_regexp_throws :-
    t_mq_snapshot(S),
    catch(( mq_search_name(S, '[', none, _), fail ), error(syntax_error(_), _), true).

test_mq_dependents_direct :-
    t_mq_snapshot(S),
    mq_dependents(S, 'cluster:etcd', Groups),
    memberchk(depends_on-Deps, Groups), memberchk(row('service:k8s-control-plane', _, _, _)-_, Deps),
    memberchk(member_of-Members, Groups), length(Members, 3),
    mq_dependents(S, 'host:node-02', G2),
    \+ memberchk(depends_on-_, G2).

test_mq_dependents_transitive :-
    t_mq_snapshot(S),
    mq_dependents_transitive(S, 'host:node-01', Rows), t_mq_ids(Rows, Ids),
    memberchk('service:postgresql-primary', Ids),
    memberchk('disk:node-01.disk1', Ids),
    memberchk('service:etcd-1', Ids),
    \+ memberchk('service:etcd-2', Ids),
    mq_dependents_transitive(S, 'service:monitoring', []).

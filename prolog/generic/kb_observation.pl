% kb_observation.pl: unknown, stale and missing information (issue #5,
% docs/architecture/prolog-model.md). Only a current observation of the
% expected value counts as healthy; unknown, stale and absent never do.

% kb_attribute_state(+Id, +Attr, -State): what the KB knows about one attribute.
%   current(Value)  a value, not stale
%   stale(Value)    a value older than the freshness threshold; may no longer hold
%   unknown         recorded as unknown (status unknown, no value)
%   absent          no assertion was made: not evidence of anything
kb_attribute_state(Id, Attr, State) :-
    (   kb_attr_unknown(Id, Attr, _)
    ->  State = unknown
    ;   kb_attr(Id, Attr, Value, _, Epoch, Interval)
    ->  (   kb_is_stale(Epoch, Interval)
        ->  State = stale(Value)
        ;   State = current(Value)
        )
    ;   State = absent
    ).

% kb_is_stale(+Epoch, +Interval): provisional rule from #3 until #7: stale when
% the snapshot time minus the fact's timestamp exceeds twice its
% collection_interval_s. A fact without an interval has no threshold and is
% never stale (shortcut: #7 may define defaults).
kb_is_stale(Epoch, Interval) :-
    Interval \== none,
    kb_snapshot_time(Now),
    Now - Epoch > 2 * Interval.

% kb_stale(?Id, ?Attr): the attribute holds a stale value.
kb_stale(Id, Attr) :-
    kb_attr(Id, Attr, _, _, _, _),
    kb_attribute_state(Id, Attr, stale(_)).

% kb_unknown(?Id, ?Attr): the attribute is recorded as unknown.
kb_unknown(Id, Attr) :-
    kb_attr_unknown(Id, Attr, _).

% kb_healthy(?Id, ?Attr): the attribute has a current value that means healthy.
% Provisional values until #7.
kb_healthy(Id, Attr) :-
    kb_attr(Id, Attr, _, _, _, _),
    kb_attribute_state(Id, Attr, current(Value)),
    kb_healthy_value(Value).

kb_healthy_value(healthy).

% --- monitoring ---------------------------------------------------------------------

% kb_monitorable(?Entity): an entity type that the model lets be monitored_by
% a service (snapshot_endpoints/3 in src/snapshot.pl).
kb_monitorable(Entity) :-
    snapshot_endpoints(monitored_by, FromTypes, _),
    kb_entity(Entity, Type),
    memberchk(Type, FromTypes).

% kb_missing_monitoring(?Entity): monitorable, but no monitored_by relationship
% is asserted (a relationship recorded as unknown does not count).
kb_missing_monitoring(Entity) :-
    kb_monitorable(Entity),
    \+ kb_rel(monitored_by, Entity, _).

% kb_requires_monitoring(+Entity): the system's sys_requires_monitoring/1 holds for
% Entity; without that hook, every monitorable entity must be monitored.
kb_requires_monitoring(Entity) :-
    (   kb_hook_defined(sys_requires_monitoring)
    ->  kb_hook_holds(sys_requires_monitoring, [Entity])
    ;   true
    ).

% kb_required_monitoring_missing(?Entity): must be monitored, but is not.
kb_required_monitoring_missing(Entity) :-
    kb_missing_monitoring(Entity),
    kb_requires_monitoring(Entity).

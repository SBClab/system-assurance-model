% kb_health.pl: hardware health from telemetry observations (issue #7,
% docs/policies/hardware-health.md, docs/architecture/telemetry-model.md).
%
% States of a component: healthy, degraded, critical, stale, unknown.
% Only a current observation can make a component healthy; stale, unknown and absent
% observations never do. Thresholds are generic defaults and differ per device
% model: see "Limits" in docs/policies/hardware-health.md.

% --- freshness -------------------------------------------------------------------------

% kb_max_age(+Metric, +Interval, -Seconds): an observation older than this at the
% evaluation time (kb_snapshot_time/1) is stale. With a collection interval it is two
% intervals (a missed run is tolerated, two are not); without one, the default of the
% metric class.
kb_max_age(_, Interval, Max) :- number(Interval), !, Max is 2 * Interval.
kb_max_age(Metric, none, Max) :- kb_default_max_age(Metric, Max).

% slow: SMART attributes change over days; fast: everything else (1 day, 15 minutes)
kb_default_max_age(Metric, 86400) :- kb_slow_metric(Metric), !.
kb_default_max_age(_, 900).

kb_slow_metric(smart_passed).
kb_slow_metric(power_on_hours).
kb_slow_metric(reallocated_sectors).
kb_slow_metric(pending_sectors).
kb_slow_metric(uncorrectable_sectors).
kb_slow_metric(nvme_critical_warning).
kb_slow_metric(nvme_available_spare).
kb_slow_metric(nvme_percentage_used).
kb_slow_metric(nvme_media_errors).

% --- state of one metric ------------------------------------------------------------------

% kb_obs_state(?Comp, ?Metric, -State): the newest observation of the metric decides.
%   current(Value)     a value, not stale
%   stale(Value, Age)  a value older than kb_max_age/3 (Age in seconds); may no longer hold
%   unknown            the newest observation is recorded as unknown (no value)
%   absent             no observation at all: not evidence of anything
kb_obs_state(Comp, Metric, State) :-
    kb_obs_metric(Comp, Metric),
    findall(E-known(V, I), kb_obs(_, Comp, Metric, V, _, E, I), Ks),
    findall(E-unknown, kb_obs_unknown(_, Comp, Metric, E), Us),
    append(Ks, Us, All),
    (   All == []
    ->  State = absent
    ;   msort(All, Sorted), last(Sorted, Newest),
        kb_state_of(Newest, Metric, State)
    ).

% every component and metric with an observation (so that absent can be asked for)
kb_obs_metric(Comp, Metric) :-
    (   nonvar(Comp), nonvar(Metric) -> true
    ;   kb_obs_pair(Comp, Metric)
    ).

kb_obs_pair(Comp, Metric) :-
    findall(C-M, ( kb_obs(_, C, M, _, _, _, _) ; kb_obs_unknown(_, C, M, _) ), Ps0),
    sort(Ps0, Ps), member(Comp-Metric, Ps).

kb_state_of(_-unknown, _, unknown).
kb_state_of(E-known(V, I), Metric, State) :-
    kb_snapshot_time(Now),
    Age is Now - E,
    kb_max_age(Metric, I, Max),
    (   Age > Max -> State = stale(V, Age) ; State = current(V) ).

% kb_stale_observation(?Comp, ?Metric): the newest observation is older than its threshold
kb_stale_observation(Comp, Metric) :-
    kb_obs_state(Comp, Metric, stale(_, _)).

% --- thresholds (generic defaults) -------------------------------------------------------

% kb_limit(?Metric, ?DegradedFrom, ?CriticalFrom): high values are bad; none = no critical level
kb_limit(temperature, 55, 65).             % disk, Celsius
kb_limit(cpu_temperature, 85, 95).
kb_limit(board_temperature, 70, 85).
kb_limit(reallocated_sectors, 1, none).    % any remapped sector
kb_limit(pending_sectors, 1, none).
kb_limit(uncorrectable_sectors, 1, none).
kb_limit(nvme_media_errors, 1, none).
kb_limit(nvme_percentage_used, 90, 100).

% kb_low_limit(?Metric, ?DegradedBelow, ?CriticalBelow): low values are bad
kb_low_limit(nvme_available_spare, 20, 10).

% kb_severity(+Metric, +Value, -Severity): ok, degraded or critical. Fails for a metric
% that is not judged (load, counters, uptime): informational.
kb_severity(smart_passed, true, ok) :- !.
kb_severity(smart_passed, false, critical) :- !.
kb_severity(nvme_critical_warning, 0, ok) :- !.
kb_severity(nvme_critical_warning, _, critical) :- !.
kb_severity(Metric, V, Severity) :-
    kb_limit(Metric, D, C), !,
    (   C \== none, V >= C -> Severity = critical
    ;   V >= D -> Severity = degraded
    ;   Severity = ok
    ).
kb_severity(Metric, V, Severity) :-
    kb_low_limit(Metric, D, C),
    (   V < C -> Severity = critical
    ;   V < D -> Severity = degraded
    ;   Severity = ok
    ).

% --- health of a component -------------------------------------------------------------

% kb_key_metric(?Type, ?Metric): the observation without which a component of this type
% is never healthy
kb_key_metric(disk, smart_passed).
kb_key_metric(cpu, cpu_temperature).
kb_key_metric(host, board_temperature).

% kb_health(?Comp, -State): healthy, degraded, critical, stale or unknown
%   critical   a current observation is critical
%   degraded   a current observation is degraded
%   stale      a judged observation is older than its threshold (and nothing worse is current)
%   healthy    the key metric is current and every judged current observation is ok
%   unknown    the key metric is unknown or absent
kb_health(Comp, State) :-
    kb_entity(Comp, Type),
    kb_key_metric(Type, Key),
    findall(S, kb_judged(Comp, _, current, S), Current),
    (   memberchk(critical, Current) -> State = critical
    ;   memberchk(degraded, Current) -> State = degraded
    ;   kb_judged(Comp, _, stale, _) -> State = stale
    ;   kb_obs_state(Comp, Key, current(_)) -> State = healthy
    ;   State = unknown
    ).

% kb_judged(?Comp, ?Metric, ?Freshness, ?Severity): an observation with a threshold rule
kb_judged(Comp, Metric, Freshness, Severity) :-
    kb_obs_pair(Comp, Metric),
    kb_obs_state(Comp, Metric, S),
    (   S = current(V) -> Freshness = current ; S = stale(V, _), Freshness = stale ),
    kb_severity(Metric, V, Severity).

% kb_health_reason(?Comp, ?Metric, ?Severity): a current observation that is not ok
kb_health_reason(Comp, Metric, Severity) :-
    kb_judged(Comp, Metric, current, Severity),
    Severity \== ok.

% kb_degraded_storage(?Disk, -State): a disk whose health is degraded or critical
kb_degraded_storage(Disk, State) :-
    kb_entity(Disk, disk),
    kb_health(Disk, State),
    ( State == degraded ; State == critical ).

% alert_config.pl: the monitor file of a system (alerts/monitors.json, issue #33,
% docs/alerting.md).
%
% schemas/monitors.schema.json checks the structure. This file checks what a schema
% cannot express and turns a valid file into the terms the rules (alert_rules.pl) use, so
% that a typo fails `sam validate system` instead of an alert that never fires:
%
%   - the metric is in the registry (telemetry.pl) and not a raw one; select.type and
%     select.entity name the component type of the metric
%   - the threshold has the value type of the metric; booleans only with == and !=
%   - mode rate only for counters; clear on the safe side of the threshold
%   - every channel a monitor routes to exists, and there is a route at all
%   - select.name is a regular expression
%
% alert_config_errors(+Config, -Errors): error(Pointer, Message) of a schema-valid file.
% alert_monitors(+Config, -Monitors): mon(Id, Target, Op, Threshold, Clear, Mode, ForRuns,
%   Renotify, Severity, Notify, Select); Target metric(Name) | health(States);
%   Select sel(Entity, Host, Type, Name) with any for what is not given; Severity warning,
%   critical or from_health.

% ids of the built-in alerts: a monitor cannot take one
alert_builtin_id('host-verification').
alert_builtin_id('value-unknown').
alert_builtin_id('value-stale').
alert_builtin_id('monitor-error').
alert_builtin_id(fetch).

alert_default(for_runs, 2).
alert_default(renotify_s, 21600).

alert_config_errors(Config, Errors) :-
    json_get(Config, channels, json(Channels)),
    findall(Name, member(Name=_, Channels), Names),
    json_get(Config, monitors, Monitors),
    alert_defaults_errors(Config, Names, E0),
    alert_monitors_errors(Monitors, 0, [], Names, Config, E1),
    append(E0, E1, Errors).

alert_defaults_errors(Config, Names, Errors) :-
    findall(error(P, M), ( member(Key-Ptr, [defaults-'/defaults/notify', builtin_notify-'/builtin_notify']),
                           ( Key == defaults -> json_get(Config, defaults, D), json_get(D, notify, L)
                           ; json_get(Config, Key, L) ),
                           member(C, L), \+ memberchk(C, Names),
                           P = Ptr, format_to_atom(M, 'channel ~w is not defined in channels', [C]) ), Errors).

alert_monitors_errors([], _, _, _, _, []).
alert_monitors_errors([M|T], N, Seen, Names, Config, Errors) :-
    json_get(M, id, Id),
    format_to_atom(P, '/monitors/~w', [N]),
    (   memberchk(Id, Seen)
    ->  format_to_atom(Msg, 'monitor id ~w is used more than once', [Id]), E1 = [error(P, Msg)]
    ;   alert_builtin_id(Id)
    ->  format_to_atom(Msg, 'monitor id ~w is the id of a built-in alert', [Id]), E1 = [error(P, Msg)]
    ;   E1 = []
    ),
    alert_monitor_errors(M, P, Names, Config, E2),
    N1 is N + 1,
    alert_monitors_errors(T, N1, [Id|Seen], Names, Config, Rest),
    append(E1, E2, E12), append(E12, Rest, Errors).

% alert_monitor_errors(+Monitor, +Pointer, +ChannelNames, +Config, -Errors)
alert_monitor_errors(M, P, Names, Config, Errors) :-
    alert_target_errors(M, P, E1),
    alert_select_errors(M, P, E2),
    alert_route_errors(M, P, Names, Config, E3),
    append(E1, E2, E12), append(E12, E3, Errors).

alert_err(P, Key, Fmt, Args, error(Ptr, Msg)) :-
    atom_concat(P, '/', P1), atom_concat(P1, Key, Ptr),
    format_to_atom(Msg, Fmt, Args).

alert_has(M, K) :- json_get(M, K, _).

alert_target_errors(M, P, Errors) :-
    (   alert_has(M, metric), alert_has(M, health)
    ->  alert_err(P, health, 'give either metric or health, not both', [], E), Errors = [E]
    ;   json_get(M, metric, Metric)
    ->  alert_metric_errors(M, P, Metric, Errors)
    ;   alert_has(M, health)
    ->  alert_health_errors(M, P, Errors)
    ;   alert_err(P, id, 'a monitor needs a metric or a health list', [], E), Errors = [E]
    ).

% a metric monitor
alert_metric_errors(M, P, Metric, Errors) :-
    (   telemetry_metric(Metric, CType, _, VType, Kind), Kind \== raw
    ->  alert_condition_errors(M, P, VType, Kind, E1),
        (   json_get(M, select, S), json_get(S, type, T), T \== CType
        ->  alert_err(P, select, 'metric ~w is measured on a ~w, not on a ~w', [Metric, CType, T], E2), Es2 = [E2]
        ;   Es2 = []
        ),
        (   alert_has(M, severity_from)
        ->  alert_err(P, severity_from, 'severity_from health needs a health monitor', [], E3), Es3 = [E3]
        ;   Es3 = []
        ),
        append(E1, Es2, E12), append(E12, Es3, Errors)
    ;   telemetry_metric(Metric, _, _, _, raw)
    ->  alert_err(P, metric, 'metric ~w is raw source data, not a value to compare', [Metric], E), Errors = [E]
    ;   alert_err(P, metric, 'unknown metric ~w (see src/telemetry.pl)', [Metric], E), Errors = [E]
    ).

alert_condition_errors(M, P, VType, Kind, Errors) :-
    (   json_get(M, op, Op), json_get(M, threshold, Th)
    ->  alert_op_errors(P, Op, Th, VType, E1),
        (   json_get(M, mode, rate), Kind \== counter
        ->  alert_err(P, mode, 'mode rate needs a counter metric', [], E2), Es2 = [E2]
        ;   Es2 = []
        ),
        (   json_get(M, clear, Clear)
        ->  alert_clear_errors(P, Op, Th, Clear, Es3)
        ;   Es3 = []
        ),
        append(E1, Es2, E12), append(E12, Es3, Errors)
    ;   alert_err(P, op, 'a metric monitor needs op and threshold', [], E), Errors = [E]
    ).

alert_op_errors(P, Op, Th, VType, Errors) :-
    (   VType == boolean
    ->  (   memberchk(Th, [true, false]), memberchk(Op, ['==', '!=']) -> Errors = []
        ;   alert_err(P, threshold, 'a boolean metric needs a boolean threshold with == or !=', [], E), Errors = [E]
        )
    ;   number(Th)
    ->  Errors = []
    ;   alert_err(P, threshold, 'the metric is a number: the threshold must be a number', [], E), Errors = [E]
    ).

alert_clear_errors(P, Op, Th, _, Errors) :-
    (   \+ memberchk(Op, ['>', '>=', '<', '<=']) ; \+ number(Th) ),
    !,
    alert_err(P, clear, 'clear is for the operators > >= < <= on numbers', [], E), Errors = [E].
alert_clear_errors(P, Op, Th, Clear, Errors) :-
    (   memberchk(Op, ['>', '>=']), Clear >= Th -> Safe = no
    ;   memberchk(Op, ['<', '<=']), Clear =< Th -> Safe = no
    ;   Safe = yes
    ),
    (   Safe == yes -> Errors = []
    ;   alert_err(P, clear, 'clear ~w must lie on the safe side of the threshold ~w', [Clear, Th], E), Errors = [E]
    ).

% a health monitor: no value comparison
alert_health_errors(M, P, Errors) :-
    findall(E, ( member(K, [op, threshold, clear, mode]), alert_has(M, K),
                 alert_err(P, K, '~w does not apply to a health monitor', [K], E) ), E1),
    (   json_get(M, select, S), json_get(S, type, T), \+ kb_key_metric(T, _)
    ->  alert_err(P, select, 'type ~w has no health (kb_key_metric/2)', [T], E2), Es2 = [E2]
    ;   Es2 = []
    ),
    (   alert_has(M, severity), alert_has(M, severity_from)
    ->  alert_err(P, severity, 'give either severity or severity_from', [], E3), Es3 = [E3]
    ;   Es3 = []
    ),
    append(E1, Es2, E12), append(E12, Es3, Errors).

alert_select_errors(M, P, Errors) :-
    (   json_get(M, select, S)
    ->  findall(E, alert_select_error(M, S, P, E), Errors)
    ;   Errors = []
    ).

alert_select_error(M, S, P, E) :-
    (   json_get(S, name, Re), \+ alert_regexp_ok(Re),
        alert_err(P, select, 'select.name ~w is not a regular expression', [Re], E)
    ;   json_get(S, entity, Id), alert_id_type(Id, T),
        (   json_get(S, type, T0), T0 \== T
        ->  alert_err(P, select, 'select.entity ~w is not of type ~w', [Id, T0], E)
        ;   json_get(M, metric, Metric), telemetry_metric(Metric, CT, _, _, _), CT \== T
        ->  alert_err(P, select, 'select.entity ~w: metric ~w is measured on a ~w', [Id, Metric, CT], E)
        )
    ;   json_get(S, host, H), json_get(S, entity, Id), Id \== H, \+ alert_host_of(Id, H),
        alert_err(P, select, 'select.entity ~w is not on ~w', [Id, H], E)
    ).

% the host a component id belongs to: <type>:<label>.<name>
alert_host_of(Id, Host) :-
    atom_concat('host:', Label, Host), atom_concat(Label, '.', LDot),
    sub_atom(Id, B, 1, _, ':'), !,
    B1 is B + 1, sub_atom(Id, B1, _, 0, Rest),
    atom_concat(LDot, _, Rest).

alert_id_type(Id, Type) :- sub_atom(Id, B, _, _, ':'), !, sub_atom(Id, 0, B, _, Type).

alert_regexp_ok(Re) :- catch(( pl_regexp('', Re, _) ; true ), _, fail).

% routes: the monitor's notify, or the defaults'
alert_route_errors(M, P, Names, Config, Errors) :-
    (   json_get(M, notify, L) -> Own = true
    ;   json_get(Config, defaults, D), json_get(D, notify, L) -> Own = false      % checked at /defaults/notify
    ;   L = [], Own = false
    ),
    (   L == []
    ->  alert_err(P, id, 'no channel: give notify here or defaults.notify', [], E0), Errors = [E0]
    ;   Own == false -> Errors = []
    ;   findall(E, ( member(C, L), \+ memberchk(C, Names),
                     alert_err(P, notify, 'channel ~w is not defined in channels', [C], E) ), Errors)
    ).

% --- the monitors as terms ----------------------------------------------------------

alert_monitors(Config, Monitors) :-
    json_get(Config, monitors, Ms),
    ( json_get(Config, defaults, D) -> true ; D = json([]) ),
    findall(Mon, ( member(M, Ms), alert_monitor(M, D, Mon) ), Monitors).

alert_monitor(M, D, mon(Id, Target, Op, Th, Clear, Mode, ForRuns, Renotify, Sev, Notify, sel(E, H, T, N))) :-
    json_get(M, id, Id),
    (   json_get(M, metric, Metric)
    ->  Target = metric(Metric), json_get(M, op, Op), json_get(M, threshold, Th)
    ;   json_get(M, health, States), Target = health(States), Op = none, Th = none
    ),
    alert_opt(M, clear, none, Clear),
    alert_opt(M, mode, value, Mode),
    alert_opt2(M, D, for_runs, ForRuns),
    alert_opt2(M, D, renotify_s, Renotify),
    (   json_get(M, severity, Sev0) -> Sev = Sev0
    ;   json_get(M, severity_from, health) -> Sev = from_health
    ;   Sev = warning
    ),
    alert_opt2(M, D, notify, Notify),
    ( json_get(M, select, S) -> true ; S = json([]) ),
    alert_opt(S, entity, any, E), alert_opt(S, host, any, H),
    alert_opt(S, type, any, T), alert_opt(S, name, any, N).

alert_opt(J, K, Default, V) :- ( json_get(J, K, V0) -> V = V0 ; V = Default ).

% the monitor's value, else the defaults', else the engine's
alert_opt2(M, D, K, V) :-
    (   json_get(M, K, V0) -> V = V0
    ;   json_get(D, K, V0) -> V = V0
    ;   alert_default(K, V)
    ).

% the channels of the built-in alerts
alert_builtin_notify(Config, L) :-
    (   json_get(Config, builtin_notify, L0) -> L = L0
    ;   json_get(Config, defaults, D), json_get(D, notify, L0) -> L = L0
    ;   L = []
    ).

% kb_hooks.pl: the extension points of the generic rules (issue #20,
% docs/architecture/prolog-model.md#extension-points).
%
% A system defines hooks in its own Prolog (prolog/load.pl of the system repository),
% which `make system` links into build/sam-<system_id>. The generic rules never call a
% hook directly: a call to a predicate nobody defines fails the link of every binary
% without that system. They call it through kb_policy/3 or kb_hook_holds/2, which use
% the engine default when the hook is not defined.

% kb_hook(?Name, ?Arity): the declared extension points (src/system_prolog.pl rejects a
% system clause with one of these names and another arity).
%   sys_quorum_policy(+Cluster, -Policy)   majority (default), all or any
%   sys_requires_monitoring(?Entity)       default: every monitorable entity
kb_hook(sys_quorum_policy, 2).
kb_hook(sys_requires_monitoring, 1).

% kb_hook_defined(+Name): the linked system defines the hook.
kb_hook_defined(Name) :-
    kb_hook(Name, Arity),
    current_predicate(Name/Arity).

% kb_policy(+Name, +Args, -Value): the system's answer for Args (the hook called with
% Args and one more argument), or none when the hook is not defined or has no answer
% for Args. Two different answers are a conflict and throw
% error(policy_conflict(Name, Args, Values), kb_policy/3): never pick one.
kb_policy(Name, Args, Value) :-
    (   kb_hook_defined(Name)
    ->  append(Args, [V], CallArgs),
        G =.. [Name|CallArgs],
        findall(V, call(G), Vs0),
        sort(Vs0, Vs),
        (   Vs == [] -> Value = none
        ;   Vs = [Value] -> true
        ;   throw(error(policy_conflict(Name, Args, Vs), kb_policy/3))
        )
    ;   Value = none
    ).

% kb_hook_holds(+Name, +Args): the system's hook holds for Args. Fails when the hook
% is not defined: the caller decides the default.
kb_hook_holds(Name, Args) :-
    kb_hook_defined(Name),
    G =.. [Name|Args],
    once(call(G)).

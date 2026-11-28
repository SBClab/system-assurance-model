% The monitor file (issue #33): schemas/monitors.schema.json, src/alert_config.pl and
% their place in `sam validate system`. Run from the repository root.

t_alc_errors(Dir, Errors) :-
    atom_concat(Dir, '/alerts/monitors.json', F),
    json_load(F, J),
    sam_monitors_schema_text(T), from_json(T, Schema),
    schema_validate(Schema, J, SE),
    (   SE == [] -> alert_config_errors(J, Errors) ; Errors = SE ).

t_alc_messages(Errors, Ms) :- findall(M, member(error(_, M), Errors), Ms).

t_alc_has(Ms, Part) :- member(M, Ms), sub_atom(M, _, _, _, Part), !.

% a monitor file from text: the channel of the invalid fixtures plus the given monitors
t_alc_text_errors(Monitors, Errors) :-
    format_to_atom(T, '{"schema_version":"1","defaults":{"notify":["k"]},"channels":{"k":{"type":"keybase_webhook","url_env":"HOOK_URL"}},"monitors":~w}', [Monitors]),
    from_json(T, J),
    sam_monitors_schema_text(ST), from_json(ST, Schema),
    schema_validate(Schema, J, SE),
    (   SE == [] -> alert_config_errors(J, Errors) ; Errors = SE ).

test_alc_example_is_valid :-
    t_alc_errors('examples/systems/alpha', []),
    sam_exec([validate, system, 'examples/systems/alpha'], 0, _, '').

test_alc_unknown_metric :-
    t_alc_errors('examples/invalid/systems/alert-unknown-metric', Es),
    t_alc_messages(Es, Ms), t_alc_has(Ms, 'unknown metric temprature').

test_alc_value_types_and_types :-
    t_alc_errors('examples/invalid/systems/alert-wrong-type', Es),
    t_alc_messages(Es, Ms), length(Ms, 4),
    t_alc_has(Ms, 'boolean threshold'), t_alc_has(Ms, 'threshold must be a number'),
    t_alc_has(Ms, 'measured on a memory, not on a disk'), t_alc_has(Ms, 'mode rate needs a counter').

test_alc_clear_on_the_safe_side :-
    t_alc_errors('examples/invalid/systems/alert-clear-side', Es),
    t_alc_messages(Es, Ms), length(Ms, 2), t_alc_has(Ms, 'safe side'),
    % on the safe side, for both directions
    t_alc_text_errors('[{"id":"a","metric":"temperature","op":">","threshold":50,"clear":47},{"id":"b","metric":"nvme_available_spare","op":"<","threshold":20,"clear":25}]', []),
    % no clear for an equality
    t_alc_text_errors('[{"id":"a","metric":"smart_passed","op":"==","threshold":false,"clear":1}]', Es2),
    t_alc_messages(Es2, Ms2), t_alc_has(Ms2, 'clear is for the operators').

test_alc_channels_and_ids :-
    t_alc_errors('examples/invalid/systems/alert-unknown-channel', Es),
    t_alc_messages(Es, Ms),
    t_alc_has(Ms, 'channel pager is not defined'), t_alc_has(Ms, 'channel nowhere is not defined'),
    t_alc_has(Ms, 'built-in alert'),
    % no route at all
    format_to_atom(T, '{"schema_version":"1","channels":{"k":{"type":"keybase_webhook","url_env":"HOOK_URL"}},"monitors":[{"id":"a","metric":"temperature","op":">","threshold":1}]}', []),
    from_json(T, J), alert_config_errors(J, Es2), t_alc_messages(Es2, Ms2), t_alc_has(Ms2, 'no channel'),
    % the same id twice
    t_alc_text_errors('[{"id":"a","metric":"temperature","op":">","threshold":1},{"id":"a","metric":"temperature","op":">","threshold":2}]', Es3),
    t_alc_messages(Es3, Ms3), t_alc_has(Ms3, 'used more than once').

% a secret in the file is a structure error: only _env names are allowed
test_alc_secret_in_the_file_is_refused :-
    t_alc_errors('examples/invalid/systems/alert-secret', Es),
    t_alc_messages(Es, Ms),
    t_alc_has(Ms, 'unexpected property password'), t_alc_has(Ms, 'unexpected property url'),
    t_alc_has(Ms, 'smtp://user:secret@mail.example.org:587 does not match'),
    sam_exec([validate, system, 'examples/invalid/systems/alert-secret'], 1, _, '').

test_alc_health_and_selection :-
    t_alc_text_errors('[{"id":"h","health":["critical"],"select":{"type":"disk"},"severity":"critical"}]', []),
    t_alc_text_errors('[{"id":"h","health":["critical"],"select":{"type":"service"}}]', Es1),
    t_alc_messages(Es1, Ms1), t_alc_has(Ms1, 'has no health'),
    t_alc_text_errors('[{"id":"h","health":["critical"],"op":">"}]', Es2),
    t_alc_messages(Es2, Ms2), t_alc_has(Ms2, 'does not apply to a health monitor'),
    t_alc_text_errors('[{"id":"m","metric":"temperature","health":["critical"]}]', Es3),
    t_alc_messages(Es3, Ms3), t_alc_has(Ms3, 'either metric or health'),
    t_alc_text_errors('[{"id":"m"}]', Es4), t_alc_messages(Es4, Ms4), t_alc_has(Ms4, 'needs a metric or a health'),
    t_alc_text_errors('[{"id":"m","metric":"temperature","op":">","threshold":1,"select":{"name":"["}}]', Es5),
    t_alc_messages(Es5, Ms5), t_alc_has(Ms5, 'not a regular expression'),
    t_alc_text_errors('[{"id":"m","metric":"temperature","op":">","threshold":1,"select":{"entity":"host:a"}}]', Es6),
    t_alc_messages(Es6, Ms6), t_alc_has(Ms6, 'measured on a disk'),
    t_alc_text_errors('[{"id":"m","metric":"temperature","op":">","threshold":1,"select":{"entity":"disk:a.sda","host":"host:b"}}]', Es7),
    t_alc_messages(Es7, Ms7), t_alc_has(Ms7, 'is not on host:b'),
    t_alc_text_errors('[{"id":"m","metric":"temperature","op":">","threshold":1,"select":{"entity":"disk:a.sda","host":"host:a"}}]', []),
    t_alc_text_errors('[{"id":"m","metric":"smart_raw","op":"==","threshold":1}]', Es8),
    t_alc_messages(Es8, Ms8), t_alc_has(Ms8, 'raw source data').

test_alc_monitors_as_terms :-
    json_load('examples/systems/alpha/alerts/monitors.json', J),
    alert_monitors(J, Ms), length(Ms, 8),
    memberchk(mon('disk-temperature', metric(temperature), '>', 50, 47, value, 2, 21600, warning, ['ops-email', 'ops-keybase'], sel(any, any, disk, any)), Ms),
    memberchk(mon('smart-failed', metric(smart_passed), '==', false, none, value, 1, 21600, critical, _, _), Ms),
    memberchk(mon('net-rx-errors', metric(net_rx_errors), '>', 1, none, rate, 2, 21600, warning, _, sel(any, 'host:node-01', any, any)), Ms),
    memberchk(mon('component-health', health([degraded, critical]), none, none, none, value, 2, 21600, from_health, _, _), Ms),
    alert_builtin_notify(J, ['ops-email', 'ops-keybase']).

% the manifest key: a path outside the repository or a missing file is an error of the manifest
test_alc_manifest_path :-
    t_sys_copy_alerting('../monitors.json', Es1), t_alc_has_text(Es1, 'leaves the system repository'),
    t_sys_copy_alerting('alerts/missing.json', Es2), t_alc_has_text(Es2, 'does not exist').

t_alc_has_text(Out, Part) :- sub_atom(Out, _, _, _, Part).

t_sys_copy_alerting(Path, Out) :-
    shell('rm -rf build/test-alc && mkdir -p build/test-alc && cp -R examples/systems/alpha build/test-alc/s', 0),
    format_to_atom(Cmd, 'sed -i.bak "s#alerts/monitors.json#~w#" build/test-alc/s/system.json && rm build/test-alc/s/system.json.bak', [Path]),
    shell(Cmd, 0),
    sam_exec([validate, system, 'build/test-alc/s'], 1, Out, _).

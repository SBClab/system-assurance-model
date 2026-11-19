% system_tla.pl: the TLC result of a system's TLA+ composition (issue #20,
% docs/architecture/repositories.md#model-checking-the-composition).
%
% `make tla-system` runs TLC on the manifest's tla.specification and tla.configuration
% and writes build/tlc/<system_id>.json (schemas/tlc-result.schema.json).
% `sam validate system DIR --tla-result FILE` checks that file against the manifest and
% the engine's pinned TLC jar, and records it in the metadata (key `tla`).
%
% shortcut: the result names the spec and cfg files but carries no digest of their
% content, so a result from an older checkout of the same system passes; bind it to the
% system revision (or file digests) once results are kept outside one CI run.

% system_tla(+Manifest, +File, -Errors, -Tla): Errors error(File, Pointer, Message) of
% the result in File; Tla its JSON for the metadata, null if it is not structurally valid.
% The caller has made sure File can be read.
system_tla(Manifest, File, Errors, Tla) :-
    sam_load(File, Loaded),
    (   Loaded = ok(J)
    ->  sam_tlc_result_schema_text(Text),
        from_json(Text, Schema),
        schema_validate(Schema, J, SchemaErrors),
        (   SchemaErrors == []
        ->  system_tla_meta(J, Tla),
            findall(error(File, P, M), system_tla_error(Manifest, J, P, M), Errors)
        ;   Tla = null,
            findall(error(File, P, M), member(error(P, M), SchemaErrors), Errors)
        )
    ;   Tla = null,
        Errors = [error(File, '', 'file is not valid JSON')]
    ).

% The metadata in a fixed key order, whatever the order in the file.
system_tla_meta(J, json(Pairs)) :-
    findall(K=V, ( member(K, [tlc_version, jar_sha256, specification, configuration, outcome]),
                   json_get(J, K, V) ), Pairs).

system_tla_error(Manifest, _, '', M) :-
    \+ json_get(Manifest, tla, _),
    M = 'the manifest has no tla section: a TLC result does not apply to this system'.
system_tla_error(Manifest, J, P, M) :-
    json_get(Manifest, tla, T),
    member(Key-P, [specification-'/specification', configuration-'/configuration']),
    json_get(T, Key, Want),
    json_get(J, Key, Got),
    Got \== Want,
    format_to_atom(M, 'TLC checked ~w, the manifest names ~w', [Got, Want]).
system_tla_error(_, J, '/jar_sha256', M) :-
    json_get(J, jar_sha256, Sha),
    system_tlc_pin(Pin),
    Sha \== Pin,
    format_to_atom(M, 'TLC ran from a jar with SHA-256 ~w, this engine pins ~w (ext/tla2tools.jar.sha256)', [Sha, Pin]).
system_tla_error(_, J, '/outcome', M) :-
    json_get(J, outcome, O),
    O \== passed,
    format_to_atom(M, 'TLC outcome is ~w, not passed: see the TLC log next to the result', [O]).

% system_tlc_pin(-Sha): the SHA-256 of the engine's tla2tools.jar, from the embedded
% ext/tla2tools.jar.sha256 (sha256sum format: the digest first).
system_tlc_pin(Sha) :-
    sam_tlc_pin_text(Text),
    sub_atom(Text, 0, 64, _, Sha).

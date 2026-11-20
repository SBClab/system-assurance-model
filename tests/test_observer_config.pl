% Tests of the embedded observer configuration (collectors/common/observer_config.pl,
% scripts/embed_observer_config.pl, issue #18). Run from the repository root.

% the check binary links no data file; tests add the facts of a configured binary
:- dynamic(observer_config/2).

t_ocfg_pin('sha256//AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=').
t_ocfg_ca(['-----BEGIN CERTIFICATE-----', 'MIIBszCCAVmgAwIBAgIU', 'FzEVMBMGA1UEAwwMc2Ft', '-----END CERTIFICATE-----']).

t_ocfg_valid([host_id-'host:node-01', repository_url-'https://git.example.org/SBC/sam-x-observations.git',
            pinned_pubkey-P, ca_bundle-Ca]) :- t_ocfg_pin(P), t_ocfg_ca(Ca).

% t_ocfg_error(+Key, +Value, +Part): replacing Key by Value gives one error containing Part
t_ocfg_error(Key, Value, Part) :-
    t_ocfg_valid(V0),
    ( select(Key-_, V0, V1) -> true ; V1 = V0 ),
    observer_config_errors([Key-Value|V1], [E]),
    ( sub_atom(E, _, _, _, Part) -> true ; format("error ~w lacks ~w~n", [E, Part]), fail ).

test_oc_valid_configuration :-
    t_ocfg_valid(V), observer_config_errors(V, []),
    t_ocfg_pin(P), atom_concat(P, ';', P1), atom_concat(P1, P, Two),
    t_ocfg_valid([_, _, _|R]), observer_config_errors([host_id-'host:node-01', repository_url-'https://x.example/r.git',
                                                     pinned_pubkey-Two|R], []),
    observer_config_errors([binary(uname)-'/nix/store/abc-coreutils-9.5/bin/uname'|V], []).

test_oc_required_and_unique :-
    observer_config_errors([], Es), length(Es, 4),
    t_ocfg_valid(V), V = [H|_], observer_config_errors([H|V], [E]), sub_atom(E, _, _, _, 'more than once').

% only https://, no credentials, query, fragment, traversal or white space in the URL
test_oc_url_only_https :-
    forall(member(U-Part, ['http://git.example.org/r.git'-'only https', 'ssh://git@x/r'-'only https',
                           'file:///srv/r'-'only https', 'ext::sh -c x'-'only https',
                           'https://user:pw@x/r'-'no user', 'https://x/r?a=b'-'no user', 'https://x/r#f'-'no user',
                           'https://x/r z'-'space', 'https:///r'-'no host', 'https://:443/r'-'no host',
                           'https://x/../r'-'/../', 'https://x/r/..'-'/../']),
           t_ocfg_error(repository_url, U, Part)).

test_oc_pin_format :-
    forall(member(P, [abc, 'sha256//', 'sha256//AAAA=', 'sha1//AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
                      'sha256//AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA*=', 'sha256//AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=;']),
           t_ocfg_error(pinned_pubkey, P, 'sha256//')).

% the CA bundle holds certificates only: a private key or other text is refused
test_oc_ca_certificates_only :-
    t_ocfg_error(ca_bundle, [], 'no certificate'),
    t_ocfg_error(ca_bundle, ['-----BEGIN PRIVATE KEY-----', 'MIIE', '-----END PRIVATE KEY-----'], 'only PEM'),
    t_ocfg_error(ca_bundle, ['-----BEGIN CERTIFICATE-----', 'MIIB'], 'only PEM'),          % unterminated
    t_ocfg_error(ca_bundle, ['subject=CN x', '-----BEGIN CERTIFICATE-----', 'MIIB', '-----END CERTIFICATE-----'], 'only PEM'),
    t_ocfg_error(ca_bundle, ['-----BEGIN CERTIFICATE-----', 'MI IB', '-----END CERTIFICATE-----'], 'only PEM'),
    length(Big, 1200), maplist(=('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'), Big),
    append(['-----BEGIN CERTIFICATE-----'|Big], ['-----END CERTIFICATE-----'], Ca),
    t_ocfg_error(ca_bundle, Ca, 'larger than').

test_oc_host_id_and_binaries :-
    forall(member(H, ['node-01', 'host:', 'host:Node', 'host:-x', 'host:a b', 'disk:x']),
           t_ocfg_error(host_id, H, 'host:<label>')),
    forall(member(P, ['bin/uname', '', '/nix/store/x y', '/nix/../bin/sh', '/nix//x', '/x/..', '/x;rm']),
           t_ocfg_error(binary(uname), P, path)),
    t_ocfg_error(binary('../x'), '/bin/x', 'name').

% unconfigured (no facts): nothing embedded, --version says so
test_oc_unconfigured :-
    retractall(observer_config(_, _)),
    \+ observer_configured, \+ observer_get(host_id, _),
    observer_config_text(T), sub_atom(T, _, _, _, 'not configured').

% configured: the embedded host id is the default, another --host-id is refused, an
% embedded binary path wins over the platform table and has no fallback
test_oc_configured_collector :-
    retractall(observer_config(_, _)),
    t_ocfg_valid(V), forall(member(K-X, V), assertz(observer_config(K, X))),
    assertz(observer_config(binary(lscpu), '/nonexistent/lscpu')),
    (   catch(( observer_config_text(T), sub_atom(T, _, _, _, 'host:node-01'), sub_atom(T, _, _, _, '1 CA certificate'),
            collector_collect([], fixture('tests/fixtures/linux-minimal'), Snap, _),
            json_get(Snap, entities, Es), member(H, Es), json_get(H, type, host), json_get(H, id, 'host:node-01'),
            collector_options(['--host-id', 'host:node-01'], [host_id('host:node-01')], real),
            catch(( collector_options(['--host-id', 'host:other'], _, _), Ok = false ),
                  error(collector_fatal(M), _), ( sub_atom(M, _, _, _, 'host:node-01'), Ok = true )),
            Ok == true,
            \+ collector_binary_path(linux, lscpu, _),
            collector_do(linux, run(lscpu, []), 127, []) ), _, fail)
    ->  R = true ; R = false
    ),
    retractall(observer_config(_, _)),   % always: the other tests run unconfigured
    R == true.

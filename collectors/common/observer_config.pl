% observer_config.pl: the configuration compiled into an observer binary (issue #18,
% docs/security/remote-observer.md#git-hardening-sam-publish).
%
% scripts/embed_observer_config.pl validates the values with observer_config_errors/2
% and writes them as observer_config/2 facts into build/observer_config_data.pl, which
% `make collect OBSERVER_URL=...` links into the binary. Nothing on the host can change
% them without replacing the binary. Keys:
%
%   host_id          host:<label>, the host this binary observes
%   repository_url   https:// URL of sam-<system>-observations (no user, query or fragment)
%   pinned_pubkey    sha256//<base64>, several separated by ; (key rotation): http.pinnedPubkey
%   ca_bundle        the lines of the PEM CA bundle (certificates only): http.sslCAInfo
%   binary(Name)     absolute path of a program, ahead of the platform's binary table
%                    (the NixOS derivation embeds the store paths)
%
% Without the data file (a development build) the binary is unconfigured: observer_get/2
% fails for every key. The file is never committed: it is per host.

% observer_get(?Key, ?Value): the embedded value. Called through current_predicate so that
% a binary without the data file links (the predicate is then not defined at all).
observer_get(Key, Value) :-
    current_predicate(observer_config/2),
    G =.. [observer_config, Key, Value],
    call(G).

observer_configured :- observer_get(host_id, _), !.

observer_limit(url_bytes, 2048).
observer_limit(ca_bytes, 65536).

% observer_config_errors(+Pairs, -Errors): Pairs Key-Value with the keys above; Errors
% atoms, one per problem. All of host_id, repository_url, pinned_pubkey and ca_bundle are
% required, a key at most once (binary(Name) at most once per Name).
observer_config_errors(Pairs, Errors) :-
    findall(E, observer_config_error(Pairs, E), Errors).

observer_config_error(Pairs, E) :-
    member(K, [host_id, repository_url, pinned_pubkey, ca_bundle]),
    \+ memberchk(K-_, Pairs),
    format_to_atom(E, '~w is missing', [K]).
observer_config_error(Pairs, E) :-
    append(_, [K-_|Rest], Pairs), memberchk(K-_, Rest),
    format_to_atom(E, '~w is given more than once', [K]).
observer_config_error(Pairs, E) :-
    member(K-V, Pairs),
    observer_value_error(K, V, M),
    format_to_atom(E, '~w: ~w', [K, M]).

% observer_value_error(+Key, +Value, -Message)
observer_value_error(host_id, V, 'must be host:<label>, label [a-z0-9][a-z0-9._-]*') :-
    \+ ( atom(V), atom_concat('host:', L, V), atom_codes(L, [C|Cs]),
         observer_label_start(C), forall(member(X, Cs), observer_label_code(X)) ).
observer_value_error(repository_url, V, M) :-
    (   \+ atom(V) -> M = 'not text'
    ;   \+ atom_concat('https://', _, V) -> M = 'only https:// URLs are accepted'
    ;   atom_length(V, N), observer_limit(url_bytes, Max), N > Max -> format_to_atom(M, 'longer than ~w bytes', [Max])
    ;   atom_concat('https://', Rest, V), observer_url_rest_error(Rest, M)
    ).
observer_value_error(pinned_pubkey, V, 'must be sha256//<44 base64 characters>, several separated by ;') :-
    \+ ( atom(V), atom_codes(V, Cs), observer_split(Cs, 0';, Pins),
         forall(member(P, Pins), observer_pin(P)) ).
observer_value_error(ca_bundle, Lines, M) :-
    (   \+ ( is_list(Lines), forall(member(L, Lines), atom(L)) ) -> M = 'not a list of lines'
    ;   observer_bytes(Lines, B), observer_limit(ca_bytes, Max), B > Max
    ->  format_to_atom(M, 'larger than ~w bytes', [Max])
    ;   \+ observer_pem(Lines, out, 0, _) -> M = 'only PEM certificates (BEGIN/END CERTIFICATE blocks of base64 lines, blank lines between)'
    ;   observer_pem(Lines, out, 0, 0) -> M = 'no certificate'
    ).
observer_value_error(binary(Name), Path, M) :-
    (   \+ ( atom(Name), atom_codes(Name, [C|Cs]), forall(member(X, [C|Cs]), observer_name_code(X)) )
    ->  M = 'the name must be letters, digits, . _ -'
    ;   \+ ( atom(Path), atom_codes(Path, [0'/|Ps]), forall(member(X, Ps), observer_path_code(X)) )
    ->  M = 'must be an absolute path of letters, digits and . _ + - /'
    ;   ( sub_atom(Path, _, _, _, '/../') ; sub_atom(Path, _, 3, 0, '/..') ; sub_atom(Path, _, _, _, '//') )
    ->  M = 'no .. or empty path components'
    ).

observer_url_rest_error(Rest, M) :-
    atom_codes(Rest, Cs),
    (   \+ forall(member(C, Cs), observer_url_code(C))
    ->  M = 'only letters, digits and . _ ~ - / : % (no user, query, fragment, space or quote)'
    ;   ( append(H, [0'/|_], Cs) -> true ; H = Cs ), ( H == [] ; H = [0':|_] )
    ->  M = 'no host'
    ;   ( sub_atom(Rest, _, _, _, '/../') ; sub_atom(Rest, _, 3, 0, '/..') ) -> M = 'no /../'
    ).

observer_pin(Cs) :-
    atom_codes('sha256//', P), append(P, B, Cs),
    length(B, 44), append(B43, [0'=], B), forall(member(C, B43), observer_base64_code(C)).

% observer_pem(+Lines, +State, +Count0, -Count): only certificate blocks and blank lines
observer_pem([], out, N, N).
observer_pem([L|T], out, N0, N) :-
    (   L == '' -> observer_pem(T, out, N0, N)
    ;   L == '-----BEGIN CERTIFICATE-----' -> observer_pem(T, in, N0, N)
    ).
observer_pem([L|T], in, N0, N) :-
    (   L == '-----END CERTIFICATE-----' -> N1 is N0 + 1, observer_pem(T, out, N1, N)
    ;   atom_codes(L, [C|Cs]), forall(member(X, [C|Cs]), ( observer_base64_code(X) ; X =:= 0'= )),
        observer_pem(T, in, N0, N)
    ).

observer_bytes(Lines, B) :-
    findall(N, ( member(L, Lines), atom_length(L, N0), N is N0 + 1 ), Ns),
    sum_list(Ns, B).

observer_split(Cs, Sep, [Part|Parts]) :-
    (   append(Part, [Sep|Rest], Cs) -> observer_split(Rest, Sep, Parts) ; Part = Cs, Parts = [] ).

observer_label_start(C) :- ( C >= 0'a, C =< 0'z ; C >= 0'0, C =< 0'9 ), !.
observer_label_code(C) :- ( observer_label_start(C) ; memberchk(C, [0'., 0'_, 0'-]) ), !.
observer_alnum(C) :- ( C >= 0'a, C =< 0'z ; C >= 0'A, C =< 0'Z ; C >= 0'0, C =< 0'9 ), !.
observer_url_code(C) :- ( observer_alnum(C) ; memberchk(C, [0'., 0'_, 0'~, 0'-, 0'/, 0':, 0'%]) ), !.
observer_name_code(C) :- ( observer_alnum(C) ; memberchk(C, [0'., 0'_, 0'-]) ), !.
observer_path_code(C) :- ( observer_alnum(C) ; memberchk(C, [0'., 0'_, 0'+, 0'-, 0'/]) ), !.
observer_base64_code(C) :- ( observer_alnum(C) ; C =:= 0'+ ; C =:= 0'/ ), !.

% observer_config_text(-Text): one line for `sam-collect --version`
observer_config_text(Text) :-
    (   observer_configured
    ->  observer_get(host_id, H), observer_get(repository_url, U), observer_get(pinned_pubkey, P),
        observer_get(ca_bundle, Ca), observer_pem(Ca, out, 0, N),
        findall(B, observer_get(binary(B), _), Bs), length(Bs, NB),
        format_to_atom(Text, 'observer: ~w, ~w, pin ~w, ~w CA certificate(s), ~w embedded binary path(s)',
                       [H, U, P, N, NB])
    ;   Text = 'observer: not configured (development build)'
    ).

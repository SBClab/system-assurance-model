% observation_rules.pl: the engine's rules for accepting the head of a host's observation
% branch (issue #18, docs/security/remote-observer.md#the-commit-contract; the engine's
% `Acceptable` of docs/formal/observer-protocol.md).
%
% Pure: no I/O, no program is run. collectors/common/verify_observations.pl (the binary
% sam-verify) gathers the facts with git and ssh-keygen and hands them to these rules;
% the tests feed them crafted facts.
%
% A finding is finding(Check, Message). Checks:
%   commit        the commit object is not of the form the publisher writes
%   unsigned      the commit has no signature
%   signature     the signature does not verify for the host's key in allowed_signers
%   path          the tree is not exactly observations/<label>/{commit.json,snapshot.json}
%   size          a file is larger than its limit
%   record        commit.json is not a valid commit record, or names another host or path
%   digest        snapshot.json is not the file the record describes
%   snapshot      snapshot.json is not a valid snapshot, or does not match the record
%   namespace     the snapshot describes entities of another host
%   fast_forward  the head is not a fast-forward of the last accepted commit
%   replay        seq is not greater than the last accepted
%   older         generated_at is older than the last accepted
%   future        generated_at is in the future
%   stale         the newest data is older than the profile's maximum age
%   silent        the host has a key but no branch
%   unknown_host  a branch of a host without a key in allowed_signers
%   git           git failed (the repository is not readable, an object is missing)

% --- limits and defaults (docs/security/remote-observer.md#limits-timeouts-and-errors) -----

obsv_limit(snapshot_bytes, 16777216).     % 16 MiB
obsv_limit(record_bytes, 65536).          % 64 KiB
obsv_limit(commit_bytes, 16384).          % a commit object; also the stdin limit of the runner

% used when the selected profile (or the system) does not set them
obsv_default(max_snapshot_age_s, 900).
obsv_default(clock_skew_s, 60).

% --- text ----------------------------------------------------------------------------------

% obsv_safe(+Term, -Safe): data from a repository goes into messages: control characters
% become spaces, at most 120 bytes.
obsv_safe(Term, Safe) :-
    (   atom(Term) -> A = Term ; format_to_atom(A, '~w', [Term]) ),
    atom_codes(A, Cs0),
    obsv_printable(Cs0, Cs1),
    (   length(Cs1, N), N > 120
    ->  length(Pre, 120), append(Pre, _, Cs1), append(Pre, [0'., 0'., 0'.], Cs2)
    ;   Cs2 = Cs1
    ),
    atom_codes(Safe, Cs2).

obsv_printable([], []).
obsv_printable([C|T], [D|R]) :-
    (   ( C < 32 ; C =:= 127 ) -> D = 32 ; D = C ),
    obsv_printable(T, R).

% obsv_first(+N, +List, -Prefix)
obsv_first(N, L, P) :- ( length(L, Len), Len > N -> length(P, N), append(P, _, L) ; P = L ).

% obsv_label(+Label): a host label, the name of the branch obs/<label> and of the directory
obsv_label(Label) :-
    atom(Label), atom_codes(Label, [C|Cs]),
    obsv_lc_start(C),
    \+ ( member(X, Cs), \+ obsv_lc_body(X) ),
    length([C|Cs], N), N =< 100.

obsv_lc_start(C) :- ( C >= 0'a, C =< 0'z ; C >= 0'0, C =< 0'9 ), !.
obsv_lc_body(C) :- ( obsv_lc_start(C) ; C =:= 0'. ; C =:= 0'_ ; C =:= 0'- ), !.

% obsv_host_label(?HostId, ?Label)
obsv_host_label(HostId, Label) :-
    atom(HostId), atom_concat('host:', Label, HostId), obsv_label(Label).

% a git object id: 40 (SHA-1) or 64 (SHA-256) lower-case hexadecimal digits
obsv_hex_id(Codes) :-
    length(Codes, N), ( N =:= 40 ; N =:= 64 ), !,
    \+ ( member(C, Codes), \+ ( C >= 0'0, C =< 0'9 ; C >= 0'a, C =< 0'f ) ).

obsv_hex_atom(A) :- atom(A), atom_codes(A, Cs), obsv_hex_id(Cs).

% obsv_timestamp(+Atom): "2026-11-19T12:00:00Z"
obsv_timestamp(A) :-
    atom(A), atom_codes(A, Cs), length(Cs, 20),
    obsv_ts_template(Cs, "dddd-dd-ddTdd:dd:ddZ").

obsv_ts_template([], []).
obsv_ts_template([C|Cs], [T|Ts]) :-
    (   T =:= 0'd -> C >= 0'0, C =< 0'9 ; C =:= T ),
    obsv_ts_template(Cs, Ts).

obsv_split(Cs, Sep, [Part|Parts]) :-
    (   append(Part, [Sep|Rest], Cs) -> obsv_split(Rest, Sep, Parts) ; Part = Cs, Parts = [] ).

obsv_unique([], []).
obsv_unique([X|T], [X|R]) :- obsv_remove(X, T, T1), obsv_unique(T1, R).

obsv_remove(_, [], []).
obsv_remove(X, [Y|T], R) :- ( X == Y -> R = R1 ; R = [Y|R1] ), obsv_remove(X, T, R1).

obsv_concat([], []).
obsv_concat([L|T], Cs) :- obsv_concat(T, R), append(L, R, Cs).

% --- allowed_signers ----------------------------------------------------------------------

% obsv_signer_hosts(+Lines, -HostIds): the hosts that have a key: the literal principals
% host:<label> of the file (principal[,principal...] [options] keytype key [comment]). A
% principal with a wildcard names no host.
obsv_signer_hosts(Lines, Hosts) :-
    findall(H, ( member(L, Lines), collector_words(L, [First|_]),
                 \+ atom_concat('#', _, First),
                 atom_codes(First, Cs), obsv_split(Cs, 0',, Ps), member(P, Ps),
                 atom_codes(H, P), obsv_host_label(H, _) ),
            Hs0),
    obsv_unique(Hs0, Hosts).

% --- the commit object ------------------------------------------------------------------------

% obsv_parse_commit(+Codes, -Result): Codes are the bytes of `git cat-file commit`.
% Result is commit(Tree, Parents, Signature, Payload) or error(Message). Signature is the
% text of the gpgsig header, or none; Payload the commit without that header: exactly what
% the signature covers (git removes it the same way). Only the form sam-publish writes is
% accepted: tree, at most one parent, author, committer, at most one gpgsig, a message.
% Anything else (more headers, a merge, a second signature, a NUL) is an error: what the
% signature covers and what git reads must not be able to differ.
obsv_parse_commit(Codes, Result) :-
    obsv_limit(commit_bytes, Max),
    (   length(Codes, N), N > Max -> Result = error('the commit object is too large')
    ;   memberchk(0, Codes) -> Result = error('the commit contains a NUL byte')
    ;   obsv_raw_lines(Codes, Lines), obsv_split_header(Lines, Head, Rest)
    ->  obsv_headers(Head, Hs),
        (   obsv_structure(Hs, Tree, Parents, Sig, Kept)
        ->  (   Parents = [_, _|_]
            ->  Result = error('a merge commit: a branch of observations has no merges')
            ;   append(Kept, Rest, PayloadLines), obsv_concat(PayloadLines, Payload),
                Result = commit(Tree, Parents, Sig, Payload)
            )
        ;   Result = error('not the form the publisher writes: tree, at most one parent, author, committer, at most one signature')
        )
    ;   Result = error('the commit has no message separator')
    ).

% lines, each with its terminating newline
obsv_raw_lines([], []) :- !.
obsv_raw_lines(Cs, [Line|T]) :-
    (   append(L0, [10|Rest], Cs) -> append(L0, [10], Line), obsv_raw_lines(Rest, T)
    ;   Line = Cs, T = []
    ).

% the header is everything before the first empty line, which starts Rest
obsv_split_header(Lines, Head, [[10]|After]) :-
    append(Head, [[10]|After], Lines), !.

% h(Name, Value, Continuations, RawLines): a header and its continuation lines (a leading space)
obsv_headers([], []).
obsv_headers([L|Ls], [h(Name, Value, Conts, [L|Raws])|Hs]) :-
    obsv_chomp(L, Cs),
    (   append(NCs, [32|VCs], Cs) -> true ; NCs = Cs, VCs = [] ),
    atom_codes(Name, NCs), Value = VCs,
    obsv_continuations(Ls, Conts, Raws, Rest),
    obsv_headers(Rest, Hs).

obsv_continuations([L|Ls], [C|Cs], [L|Raws], Rest) :-
    L = [32|C0], !, obsv_chomp(C0, C),
    obsv_continuations(Ls, Cs, Raws, Rest).
obsv_continuations(Rest, [], [], Rest).

obsv_chomp(L, Cs) :- ( append(Cs0, [10], L) -> Cs = Cs0 ; Cs = L ).

% obsv_structure(+Headers, -Tree, -Parents, -Signature, -KeptRawLines)
obsv_structure(Hs, Tree, Parents, Sig, Kept) :-
    Hs = [h(tree, T, [], R0)|H1],
    obsv_hex_id(T), atom_codes(Tree, T),
    obsv_parent_headers(H1, Parents, R1, H2),
    H2 = [h(author, A, [], R2), h(committer, C, [], R3)|H3],
    A \== [], C \== [],
    obsv_sig_header(H3, Sig),
    append(R0, R1, K1), append(K1, R2, K2), append(K2, R3, Kept).

obsv_parent_headers([h(parent, P, [], R)|Hs], [Parent|Ps], Raws, Rest) :- !,
    obsv_hex_id(P), atom_codes(Parent, P),
    obsv_parent_headers(Hs, Ps, Raws0, Rest),
    append(R, Raws0, Raws).
obsv_parent_headers(Rest, [], [], Rest).

obsv_sig_header([], none).
obsv_sig_header([h(gpgsig, V, Conts, _)], Sig) :-
    obsv_join_lines([V|Conts], Cs), length(Cs, N), N =< 4096,
    atom_codes(Sig, Cs).

obsv_join_lines([], []).
obsv_join_lines([L|T], Cs) :- obsv_join_lines(T, R), append(L, [10|R], Cs).

% obsv_signature_findings(+Sig, +Verdict, -Findings): Sig as of the commit, Verdict
% good | bad(Message) (what ssh-keygen -Y verify said; ignored for an unsigned commit)
obsv_signature_findings(none, _, [finding(unsigned, 'the commit is not signed')]) :- !.
obsv_signature_findings(_, good, []) :- !.
obsv_signature_findings(_, bad(M), [finding(signature, M)]).

% --- the tree ---------------------------------------------------------------------------------

% obsv_parse_tree(+Codes, -Result): the output of `git ls-tree -r -z --full-tree`:
% "<mode> <type> <oid>\t<path>\0" per entry. Result is tree(Entries), e(Mode, Type, Oid, Path),
% or error(Message).
obsv_parse_tree(Codes, Result) :-
    obsv_split(Codes, 0, Parts0),
    (   append(Parts, [[]], Parts0) -> true ; Parts = Parts0 ),
    (   obsv_tree_entries(Parts, Entries) -> Result = tree(Entries)
    ;   Result = error('the tree listing is malformed')
    ).

obsv_tree_entries([], []).
obsv_tree_entries([P|Ps], [e(Mode, Type, Oid, Path)|Es]) :-
    append(MCs, [32|R1], P), !,
    append(TCs, [32|R2], R1), !,
    append(OCs, [9|PCs], R2), !,
    obsv_hex_id(OCs),
    atom_codes(Mode, MCs), atom_codes(Type, TCs), atom_codes(Oid, OCs), atom_codes(Path, PCs),
    obsv_tree_entries(Ps, Es).

% obsv_tree_findings(+Label, +Entries, -Findings, -Blobs): the tree of the head commit must
% be exactly the two files of the host's directory, regular files. Blobs is
% blobs(RecordOid, SnapshotOid) when there are no findings, else none.
obsv_tree_findings(Label, Entries, Findings, Blobs) :-
    format_to_atom(Dir, 'observations/~w/', [Label]),
    atom_concat(Dir, 'commit.json', RP), atom_concat(Dir, 'snapshot.json', SP),
    findall(S, ( member(e(_, _, _, P), Entries), P \== RP, P \== SP, obsv_safe(P, S) ), Other0),
    obsv_first(3, Other0, Other),
    length(Other0, NOther),
    (   Other == [] -> F1 = []
    ;   obsv_join(Other, ', ', List),
        ( NOther > 3 -> More = ' ...' ; More = '' ),
        format_to_atom(M1, 'the tree has entries other than the two files of ~w: ~w~w', [Dir, List, More]),
        F1 = [finding(path, M1)]
    ),
    findall(finding(path, M), ( member(F, [RP, SP]), obsv_tree_entry(Entries, F, Status),
                                obsv_tree_entry_error(Status, F, M) ), F2),
    append(F1, F2, Findings),
    (   Findings == [], obsv_tree_entry(Entries, RP, found(RO)), obsv_tree_entry(Entries, SP, found(SO))
    ->  Blobs = blobs(RO, SO)
    ;   Blobs = none
    ).

obsv_tree_entry(Entries, Path, Status) :-
    (   memberchk(e(Mode, Type, Oid, Path), Entries)
    ->  (   Mode == '100644', Type == blob -> Status = found(Oid) ; Status = bad(Mode, Type) )
    ;   Status = missing
    ).

obsv_tree_entry_error(missing, F, M) :- format_to_atom(M, '~w is missing', [F]).
obsv_tree_entry_error(bad(Mode, Type), F, M) :-
    obsv_safe(Mode, SM), obsv_safe(Type, ST),
    format_to_atom(M, '~w is not a regular file (mode ~w, type ~w)', [F, SM, ST]).

obsv_join([X], _, X) :- !.
obsv_join([X|T], Sep, Out) :- obsv_join(T, Sep, R), atom_concat(X, Sep, X1), atom_concat(X1, R, Out).

% obsv_size_findings(+What, +Size, +Max, -Findings)
obsv_size_findings(What, Size, Max, Fs) :-
    (   Size > Max
    ->  format_to_atom(M, '~w has ~w bytes, the limit is ~w', [What, Size, Max]),
        Fs = [finding(size, M)]
    ;   Fs = []
    ).

% --- the commit record ----------------------------------------------------------------------------

% obsv_record_findings(+Schema, +Label, +Record, -Findings): Schema is the parsed
% schemas/observation-commit.schema.json
obsv_record_findings(Schema, Label, Record, Findings) :-
    schema_validate(Schema, Record, Es),
    (   Es \== []
    ->  obsv_first(5, Es, Es5),
        findall(finding(record, M), ( member(error(P, Msg), Es5),
                                      format_to_atom(M0, '~w: ~w', [P, Msg]), obsv_safe(M0, M) ), Findings)
    ;   json_get(Record, host_id, H), json_get(Record, snapshot, S), json_get(S, path, Path),
        atom_concat('host:', Label, Host),
        format_to_atom(Want, 'observations/~w/snapshot.json', [Label]),
        findall(finding(record, M), ( ( H \== Host, obsv_safe(H, SH),
                                        format_to_atom(M, 'host_id is ~w, the branch is of ~w', [SH, Host])
                                      ; Path \== Want, obsv_safe(Path, SP),
                                        format_to_atom(M, 'snapshot.path is ~w, expected ~w', [SP, Want]) ) ),
                Findings)
    ).

% obsv_digest_findings(+Record, +Sha256, +Bytes, -Findings): the snapshot file is the one
% the record describes
obsv_digest_findings(Record, Sha, Bytes, Findings) :-
    json_get(Record, snapshot, S),
    findall(finding(digest, M), ( ( json_get(S, sha256, W), W \== Sha,
                                    format_to_atom(M, 'snapshot.json has SHA-256 ~w, the record says ~w', [Sha, W])
                                  ; json_get(S, bytes, WB), WB =\= Bytes,
                                    format_to_atom(M, 'snapshot.json has ~w bytes, the record says ~w', [Bytes, WB]) ) ),
            Findings).

% --- the snapshot -------------------------------------------------------------------------------------

% obsv_snapshot_findings(+SnapshotSchema, +Label, +Known, +Record, +Snapshot, -Findings):
% Known are the labels of all hosts that have a key. Structure and semantics first; only
% a valid snapshot is compared with the record and checked for its namespace.
obsv_snapshot_findings(Schema, Label, Known, Record, Snapshot, Findings) :-
    snapshot_validate(Schema, Snapshot, Es),
    (   Es \== []
    ->  obsv_first(5, Es, Es5),
        findall(finding(snapshot, M), ( member(error(P, Msg), Es5),
                                        format_to_atom(M0, '~w: ~w', [P, Msg]), obsv_safe(M0, M) ), Findings)
    ;   obsv_snapshot_matches(Record, Snapshot, F1),
        obsv_namespace_findings(Label, Known, Snapshot, F2),
        append(F1, F2, Findings)
    ).

obsv_snapshot_matches(Record, Snapshot, Findings) :-
    json_get(Record, snapshot, S),
    findall(finding(snapshot, M), ( ( json_get(Record, generated_at, G), json_get(Snapshot, generated_at, SG), G \== SG,
                                      format_to_atom(M, 'generated_at is ~w, the record says ~w', [SG, G])
                                    ; json_get(S, schema_version, V), json_get(Snapshot, schema_version, SV), V \== SV,
                                      format_to_atom(M, 'schema_version is ~w, the record says ~w', [SV, V]) ) ),
            Findings).

% obsv_namespace_findings(+Label, +Known, +Snapshot, -Findings): the data of a host is
% about that host: one host entity, host:<label>; every other entity <type>:<label>.<name>;
% every observation of that host. An id that belongs to another host (a host whose label
% extends this one: a and a.b) is foreign too. Data attributed to the host of the path
% must not be able to feed another host's results.
obsv_namespace_findings(Label, Known, Snapshot, Findings) :-
    atom_concat('host:', Label, Host),
    json_get(Snapshot, entities, Es),
    findall(Id, ( member(E, Es), json_get(E, id, Id), \+ obsv_in_namespace(Id, Label, Known) ), Bad0),
    (   json_get(Snapshot, observations, Os) -> true ; Os = [] ),
    findall(Id, ( member(O, Os), ( json_get(O, component_id, Id), \+ obsv_in_namespace(Id, Label, Known)
                                 ; json_get(O, host_id, Id), Id \== Host ) ),
            Bad1),
    append(Bad0, Bad1, Bad2), obsv_unique(Bad2, Bad),
    findall(x, ( member(E, Es), json_get(E, type, host) ), Hosts), length(Hosts, NHosts),
    (   Bad == [] -> F1 = []
    ;   obsv_first(3, Bad, Bad3), maplist(obsv_safe, Bad3, Safe), obsv_join(Safe, ', ', List),
        length(Bad, NBad),
        format_to_atom(M1, '~w id(s) outside the namespace of ~w: ~w', [NBad, Host, List]),
        F1 = [finding(namespace, M1)]
    ),
    (   NHosts =:= 1 -> F2 = []
    ;   format_to_atom(M2, 'the snapshot has ~w host entities, expected exactly one (~w)', [NHosts, Host]),
        F2 = [finding(namespace, M2)]
    ),
    append(F1, F2, Findings).

% obsv_in_namespace(+Id, +Label, +Known): host:<label> itself, or <type>:<label>.<rest> not
% belonging to a known host whose label extends <label>
obsv_in_namespace(Id, Label, Known) :-
    atom(Id), sub_atom(Id, Before, 1, After, ':'), !,
    sub_atom(Id, 0, Before, _, Type0), sub_atom(Id, _, After, 0, Name),
    (   Type0 == host -> Name == Label
    ;   atom_concat(Label, '.', Prefix), atom_concat(Prefix, _, Name),
        \+ ( member(L2, Known), L2 \== Label, atom_concat(Prefix, _, L2),
             ( Name == L2 ; atom_concat(L2, '.', P2), atom_concat(P2, _, Name) ) )
    ).

% --- order and time -------------------------------------------------------------------------------------

% obsv_order_findings(+State, +Record, +FastForward, -Findings): State is none (first
% sight) or state(Commit, Seq, GeneratedAt) of the last accepted commit; FastForward
% yes | no says whether the head descends from that commit.
obsv_order_findings(none, _, _, []) :- !.
obsv_order_findings(state(_, Seq0, Gen0), Record, FastForward, Findings) :-
    json_get(Record, seq, Seq), json_get(Record, generated_at, Gen),
    findall(finding(Check, M),
            (   FastForward == no, Check = fast_forward,
                M = 'the branch is not a fast-forward of the last accepted commit: it was rewound or rewritten'
            ;   Seq =< Seq0, Check = replay,
                format_to_atom(M, 'seq ~w is not greater than the last accepted ~w', [Seq, Seq0])
            ;   Gen @< Gen0, Check = older,
                format_to_atom(M, 'generated_at ~w is older than the last accepted ~w', [Gen, Gen0])
            ),
            Findings).

% obsv_time_findings(+Now, +MaxAge, +Skew, +GeneratedAt, -Findings): Now and GeneratedAt
% are timestamps. Not in the future (beyond Skew seconds) and not older than MaxAge.
obsv_time_findings(Now, MaxAge, Skew, Gen, Findings) :-
    kb_epoch(Now, N), kb_epoch(Gen, G),
    (   G > N + Skew
    ->  Ahead is G - N,
        format_to_atom(M, 'generated_at ~w is ~w s ahead of the engine clock ~w (tolerance ~w s)', [Gen, Ahead, Now, Skew]),
        Findings = [finding(future, M)]
    ;   Age is N - G, Age > MaxAge
    ->  format_to_atom(M, 'the newest data (~w) is ~w s old, the profile accepts ~w s', [Gen, Age, MaxAge]),
        Findings = [finding(stale, M)]
    ;   Findings = []
    ).

% --- the engine's memory ------------------------------------------------------------------------------------

% The state file: {"schema_version":"1","hosts":{"host:<label>":{"commit":..,"seq":..,
% "generated_at":..,"accepted_at":..}}}: the last commit accepted for each host.
% obsv_state_parse(+Json, -Result): Result is state(Pairs), Pairs HostId-s(Commit, Seq,
% GeneratedAt, AcceptedAt), or error(Message).
obsv_state_parse(Json, Result) :-
    (   Json = json(_), json_get(Json, schema_version, '1'), json_get(Json, hosts, json(Hs)),
        obsv_state_hosts(Hs, Pairs)
    ->  Result = state(Pairs)
    ;   Result = error('the state file is not {"schema_version":"1","hosts":{host id: {commit, seq, generated_at, accepted_at}}}')
    ).

obsv_state_hosts([], []).
obsv_state_hosts([H=V|T], [H-s(C, Seq, G, A)|R]) :-
    obsv_host_label(H, _),
    V = json(_), json_get(V, commit, C), obsv_hex_atom(C),
    json_get(V, seq, Seq), integer(Seq), Seq >= 1,
    json_get(V, generated_at, G), obsv_timestamp(G),
    json_get(V, accepted_at, A), obsv_timestamp(A),
    \+ memberchk(H=_, T),
    obsv_state_hosts(T, R).

% obsv_state_json(+Pairs, -Json)
obsv_state_json(Pairs, json([schema_version='1', hosts=json(Hs)])) :-
    findall(H=json([commit=C, seq=Seq, generated_at=G, accepted_at=A]), member(H-s(C, Seq, G, A), Pairs), Hs).

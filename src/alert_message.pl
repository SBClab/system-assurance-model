% alert_message.pl: what sam-alert sends (issue #33, docs/alerting.md): one message per
% channel and run that groups every change, and the curl command line that delivers it.
% Pure: no I/O, so the text and the argument vectors are tested as data.
%
% A message names severity, alert, entity, host, value with unit, threshold, observation
% time, the commit the value comes from and a link. Nothing else of a snapshot: no serial
% numbers, addresses or finding texts reach mail or chat (host-verification gives the names
% of the failed checks only).
%
%   Ctx     ctx(SystemId, UiBase|none, NowEpoch, Commits)   Commits: Host-Commit pairs
%   Infos   Key-Info pairs of this run's items (Info: Name=Value list)

% alert_message(+Format, +Ctx, +Notices, +Infos, -Text): Format text | markdown
alert_message(Format, Ctx, Notices, Infos, Text) :-
    Ctx = ctx(System, _, Now, _),
    alert_sorted(Notices, Sorted),
    findall(L, ( member(N, Sorted), alert_notice_text(Format, Ctx, Infos, N, L) ), Blocks),
    alert_summary(Notices, Sum),
    alert_iso(Now, Iso),
    (   Format == text
    ->  format_to_atom(Head, 'SAM ~w: ~w (~w)~n~n', [System, Sum, Iso])
    ;   format_to_atom(Head, '*SAM ~w*: ~w (~w)~n~n', [System, Sum, Iso])
    ),
    alert_join(Blocks, '\n', Body),
    atom_concat(Head, Body, Text).

% critical before warning, firing before resolved, then by key
alert_sorted(Notices, Sorted) :-
    findall(K-N, ( member(N, Notices), N = n(Kind, e(_, cfg(Sev, _, _, _), _, _, _, _, _)),
                   alert_rank(Sev, R0), R is 3 - R0, ( Kind == resolve -> Z = 1 ; Z = 0 ),
                   N = n(_, e(Key, _, _, _, _, _, _)), K = k(Z, R, Key) ), Ks),
    msort(Ks, S), findall(N, member(_-N, S), Sorted).

% "2 firing, 1 resolved"
alert_summary(Notices, Sum) :-
    findall(x, ( member(n(K, _), Notices), K \== resolve ), F), length(F, NF),
    findall(x, member(n(resolve, _), Notices), R), length(R, NR),
    (   NR =:= 0 -> format_to_atom(Sum, '~w firing', [NF])
    ;   NF =:= 0 -> format_to_atom(Sum, '~w resolved', [NR])
    ;   format_to_atom(Sum, '~w firing, ~w resolved', [NF, NR])
    ).

% the worst severity among the firing notices of a message, for the subject
alert_worst(Notices, Worst) :-
    (   member(n(K, e(_, cfg(critical, _, _, _), _, _, _, _, _)), Notices), K \== resolve -> Worst = critical
    ;   member(n(K, _), Notices), K \== resolve -> Worst = warning
    ;   Worst = resolved
    ).

alert_notice_text(Format, ctx(_, Ui, _, Commits), Infos, n(Kind, E), Text) :-
    E = e(Key, cfg(Sev, _, _, _), _, Since, _, _, _),
    Key = k(Id, Sub, Ent),
    ( memberchk(Key-Info, Infos) -> true ; Info = [] ),
    alert_kind_word(Kind, Word),
    alert_what(Id, Sub, Ent, Info, What),
    alert_lines(Kind, Sev, Since, Ent, Info, Commits, Ui, Lines),
    (   Format == text
    ->  format_to_atom(Head, '~w ~w ~w~n', [Sev, Word, What])
    ;   format_to_atom(Head, '*~w ~w* ~w~n', [Sev, Word, What])
    ),
    alert_prefixed(Format, Lines, Rest),
    atom_concat(Head, Rest, Text).

alert_kind_word(fire, 'FIRING').
alert_kind_word(renotify, 'STILL FIRING').
alert_kind_word(resolve, 'RESOLVED').

% the alert in words: monitor and entity, or the built-in alert
alert_what('host-verification', Sub, Ent, Info, W) :- !,
    alert_safe(Ent, E),
    (   memberchk(checks=Cs, Info), Cs \== []
    ->  alert_join(Cs, ', ', CT), format_to_atom(W, 'host verification ~w: ~w (failed checks: ~w)', [Sub, E, CT])
    ;   format_to_atom(W, 'host verification ~w: ~w', [Sub, E])
    ).
alert_what('value-unknown', Mon, Ent, _, W) :- !,
    alert_safe(Ent, E), format_to_atom(W, 'value of ~w is unknown: ~w', [Mon, E]).
alert_what('value-stale', Mon, Ent, Info, W) :- !,
    alert_safe(Ent, E),
    (   memberchk(age=A, Info), integer(A)
    ->  format_to_atom(W, 'value of ~w is stale (~w s old): ~w', [Mon, A, E])
    ;   format_to_atom(W, 'value of ~w is stale: ~w', [Mon, E])
    ).
alert_what('monitor-error', _, _, Info, W) :- !,
    ( memberchk(detail=D, Info) -> true ; D = 'the monitor could not be evaluated' ),
    W = D.
alert_what(fetch, _, _, _, 'fetching the observations failed: values may be out of date') :- !.
alert_what(Mon, _, Ent, _, W) :-
    alert_safe(Ent, E), format_to_atom(W, '~w: ~w', [Mon, E]).

% the detail lines: value, host, since, commit, link
alert_lines(Kind, _, Since, Ent, Info, Commits, Ui, Lines) :-
    (   memberchk(value=V, Info), memberchk(threshold=T, Info)
    ->  alert_value_line(V, T, Info, VL), Ls1 = [VL]
    ;   Ls1 = []
    ),
    (   memberchk(host=H, Info) -> alert_safe(H, HS), format_to_atom(HL, 'host ~w', [HS]), Ls2 = [HL] ; Ls2 = [] ),
    (   Kind == resolve -> Ls3 = []
    ;   alert_iso(Since, SI), format_to_atom(SL, 'since ~w', [SI]), Ls3 = [SL]
    ),
    (   memberchk(host=H, Info), memberchk(H-C, Commits), atom_length(C, CL), CL >= 12
    ->  sub_atom(C, 0, 12, _, C12), format_to_atom(CL1, 'commit ~w', [C12]), Ls4 = [CL1]
    ;   Ls4 = []
    ),
    (   Ui \== none, Ent \== ('-')
    ->  alert_encode_id(Ent, Enc), format_to_atom(UL, 'link ~w#/entity/~w', [Ui, Enc]), Ls5 = [UL]
    ;   Ls5 = []
    ),
    alert_append([Ls1, Ls2, Ls3, Ls4, Ls5], Lines).

alert_value_line(V, T, Info, L) :-
    (   memberchk(unit=U0, Info), U0 \== none -> atom_concat(' ', U0, U) ; U = '' ),
    ( memberchk(op=Op, Info) -> true ; Op = 'in' ),
    ( memberchk(observed_at=O, Info), integer(O) -> alert_iso(O, OI), format_to_atom(OT, ', observed ~w', [OI]) ; OT = '' ),
    alert_num(V, VT),
    format_to_atom(L, 'value ~w~w (~w ~w)~w', [VT, U, Op, T, OT]).

% a rate or a float: at most 3 decimals
alert_num(V, T) :-
    (   float(V) -> format_to_atom(T, '~3f', [V])
    ;   format_to_atom(T, '~w', [V])
    ).

alert_prefixed(text, Lines, Text) :-
    findall(L, ( member(X, Lines), format_to_atom(L, '  ~w~n', [X]) ), Ls), alert_concat(Ls, Text).
alert_prefixed(markdown, Lines, Text) :-
    findall(L, ( member(X, Lines), format_to_atom(L, '> ~w~n', [X]) ), Ls), alert_concat(Ls, Text).

% an id from a snapshot, printable and short
alert_safe(A, S) :- obsv_safe(A, S).

% the id in a link is percent-encoded (plan_ui_001): ":" is %3A, and nothing but letters, digits and . _ ~ - stays as it is
alert_encode_id(Id, Enc) :-
    atom_codes(Id, Cs), alert_enc_codes(Cs, Es), atom_codes(Enc, Es).

alert_enc_codes([], []).
alert_enc_codes([C|T], R) :-
    (   ( C >= 0'a, C =< 0'z ; C >= 0'A, C =< 0'Z ; C >= 0'0, C =< 0'9 ; memberchk(C, [0'., 0'_, 0'~, 0'-]) )
    ->  R = [C|R1]
    ;   Hi is C // 16, Lo is C mod 16, alert_hex(Hi, H), alert_hex(Lo, L), R = [0'%, H, L|R1]
    ),
    alert_enc_codes(T, R1).

alert_hex(N, C) :- ( N < 10 -> C is 0'0 + N ; C is 0'A + N - 10 ).

alert_concat([], '').
alert_concat([A|T], R) :- alert_concat(T, R0), atom_concat(A, R0, R).

alert_join([], _, '').
alert_join([A], _, A) :- !.
alert_join([A|T], Sep, R) :- alert_join(T, Sep, R0), atom_concat(A, Sep, A1), atom_concat(A1, R0, R).

% --- email ----------------------------------------------------------------------------------

% alert_email(+Channel, +Ctx, +Notices, +Body, -Message): the RFC 5322 message, lines ending
% in CRLF, ASCII only. From, To and the subject carry nothing but validated configuration.
alert_email(Chan, Ctx, Notices, Body, Message) :-
    Ctx = ctx(System, _, Now, _),
    json_get(Chan, from, From), json_get(Chan, to, To),
    alert_join(To, ', ', ToText),
    alert_summary(Notices, Sum), alert_worst(Notices, Worst),
    alert_civil(Now, Y, Mo, D, H, Mi, S, Wd),
    nth0(Wd, ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'], WdName),
    nth1(Mo, ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'], MoName),
    alert_pad(H, H2), alert_pad(Mi, Mi2), alert_pad(S, S2), alert_pad(D, D2),
    format_to_atom(Head, 'From: ~w\nTo: ~w\nSubject: [SAM ~w] ~w: ~w\nDate: ~w, ~w ~w ~w ~w:~w:~w +0000\nContent-Type: text/plain; charset=us-ascii\nMIME-Version: 1.0\n\n',
                   [From, ToText, System, Worst, Sum, WdName, D2, MoName, Y, H2, Mi2, S2]),
    atom_concat(Head, Body, Text),
    alert_crlf(Text, Message).

alert_crlf(Text, Crlf) :-
    atom_codes(Text, Cs), alert_crlf_codes(Cs, Ds), atom_codes(Crlf, Ds).

alert_crlf_codes([], []).
alert_crlf_codes([10|T], [13, 10|R]) :- !, alert_crlf_codes(T, R).
alert_crlf_codes([C|T], [C|R]) :- alert_crlf_codes(T, R).

% --- curl -----------------------------------------------------------------------------------

% The secrets (the SMTP login, the webhook URL) go to curl on standard input as a config
% file, never in an argument that every local user can read in the process list.

% alert_curl_email(+Channel, +MessageFile, +User|none, +Password|none, -Args, -ConfigText)
alert_curl_email(Chan, File, User, Password, Args, Config) :-
    json_get(Chan, from, From), json_get(Chan, to, To), json_get(Chan, smtp, Smtp),
    json_get(Smtp, url, Url),
    findall(A, ( member(R, To), member(A, ['--mail-rcpt', R]) ), Rcpts),
    (   json_get(Smtp, starttls, true), sub_atom(Url, 0, _, _, 'smtp://') -> Tls = ['--ssl-reqd'] ; Tls = [] ),
    alert_append([['-q', '--silent', '--show-error', '--fail', '--max-time', '60', '--proto', '=smtp,smtps'],
            Tls, ['--mail-from', From], Rcpts, ['--upload-file', File, '--config', '-']], Args),
    alert_curl_quote(Url, QU),
    format_to_atom(C1, 'url = ~w\n', [QU]),
    (   User \== none, Password \== none
    ->  atom_concat(User, ':', UP0), atom_concat(UP0, Password, UP),
        alert_curl_quote(UP, QUP), format_to_atom(C2, 'user = ~w\n', [QUP])
    ;   C2 = ''
    ),
    atom_concat(C1, C2, Config).

% alert_curl_webhook(+DataFile, +Url, -Args, -ConfigText): POST the JSON file to the webhook
alert_curl_webhook(File, Url, Args, Config) :-
    atom_concat('@', File, Data),
    Args = ['-q', '--silent', '--show-error', '--fail', '--max-time', '30', '--proto', '=https',
            '--proto-redir', '=https', '--max-redirs', '0', '--header', 'Content-Type: application/json',
            '--data-binary', Data, '--config', '-'],
    alert_curl_quote(Url, QU),
    format_to_atom(Config, 'url = ~w\n', [QU]).

% alert_curl_quote(+Text, -Quoted): a curl config string; fails for a control character
% (a newline would start another option) or an empty text
alert_curl_quote(Text, Quoted) :-
    atom_codes(Text, Cs), Cs \== [],
    \+ ( member(C, Cs), ( C < 32 ; C =:= 127 ) ),
    alert_quote_codes(Cs, Qs),
    alert_append([[0'"], Qs, [0'"]], All), atom_codes(Quoted, All).

alert_quote_codes([], []).
alert_quote_codes([C|T], R) :-
    (   ( C =:= 0'\\ ; C =:= 0'" ) -> R = [0'\\, C|R1] ; R = [C|R1] ),
    alert_quote_codes(T, R1).

% the JSON body of the Keybase webhook bot
alert_webhook_body(Text, Body) :-
    to_json(json([msg=Text]), J), format_to_atom(Body, '~w~n', [J]).

% alert_append(+Lists, -List): the concatenation (GNU Prolog has no append/2)
alert_append([], []).
alert_append([L|Ls], R) :- alert_append(Ls, R0), append(L, R0, R).

% What sam-alert sends (issue #33, src/alert_message.pl): one message per channel that
% groups the changes, nothing of a snapshot but what the alert needs, and curl command lines
% that keep the secrets out of the arguments. Run from the repository root.

t_alm_firing(Key, Sev, Since, n(fire, e(Key, cfg(Sev, [k], 1, 3600), firing, Since, 0, none, 0))).
t_alm_resolved(Key, Sev, n(resolve, e(Key, cfg(Sev, [k], 1, 3600), ok, 100, 0, firing, 200))).

t_alm_ctx(ctx(sbclab, 'https://sam.example.org/sbclab/', 1795000000, ['host:h1'-'0123456789abcdef0123456789abcdef01234567'])).

t_alm_notices([N1, N2, N3]) :-
    t_alm_firing(k(hot, '', 'disk:h1.sdb'), warning, 1794999000, N1),
    t_alm_firing(k('smart-failed', '', 'disk:h1.sda'), critical, 1794999400, N2),
    t_alm_resolved(k(load, '', 'host:h1'), warning, N3).

t_alm_infos([k(hot, '', 'disk:h1.sdb')-[host='host:h1', value=55, op=('>'), threshold=50, unit=celsius, observed_at=1794999900],
             k('smart-failed', '', 'disk:h1.sda')-[host='host:h1', value=false, op=('=='), threshold=false, unit=none, observed_at=1794999900],
             k(load, '', 'host:h1')-[host='host:h1', value=1.23456, op=('>'), threshold=8, unit=load, observed_at=1794999900]]).

t_alm_has(Text, Part) :- sub_atom(Text, _, _, _, Part), !.

% one message groups every change of the run, critical first, resolved last
test_alm_message_groups_the_changes :-
    t_alm_notices(Ns), t_alm_infos(Is), t_alm_ctx(Ctx),
    alert_message(text, Ctx, Ns, Is, Text),
    t_alm_has(Text, '2 firing, 1 resolved'),
    t_alm_has(Text, 'critical FIRING smart-failed: disk:h1.sda'),
    t_alm_has(Text, 'warning FIRING hot: disk:h1.sdb'),
    t_alm_has(Text, 'warning RESOLVED load: host:h1'),
    t_alm_has(Text, 'value 55 celsius (> 50), observed 2026-'),
    t_alm_has(Text, 'value false (== false)'),
    t_alm_has(Text, 'value 1.235 load (> 8)'),
    t_alm_has(Text, 'host host:h1'),
    t_alm_has(Text, 'commit 0123456789ab'),
    t_alm_has(Text, 'link https://sam.example.org/sbclab/#/entity/disk%3Ah1.sda'),
    sub_atom(Text, P1, _, _, 'smart-failed'), sub_atom(Text, P2, _, _, 'hot: disk'), sub_atom(Text, P3, _, _, 'RESOLVED'),
    P1 < P2, P2 < P3, !.

% Keybase gets Markdown, with the same content
test_alm_markdown_and_webhook_body :-
    t_alm_notices(Ns), t_alm_infos(Is), t_alm_ctx(Ctx),
    alert_message(markdown, Ctx, Ns, Is, Text),
    t_alm_has(Text, '*critical FIRING* smart-failed: disk:h1.sda'),
    alert_webhook_body(Text, Body),
    t_alm_has(Body, '{"msg":"*SAM sbclab*: 2 firing, 1 resolved'),
    sub_atom(Body, _, 1, 0, '\n'),
    from_json(Body, J), json_get(J, msg, Text).

% the built-in alerts say what is wrong without a snapshot's text
test_alm_builtin_alerts :-
    t_alm_ctx(Ctx),
    t_alm_firing(k('host-verification', rejected, 'host:h1'), critical, 1794999000, N1),
    t_alm_firing(k('value-stale', hot, 'disk:h1.sda'), warning, 1794999000, N2),
    t_alm_firing(k('value-unknown', hot, 'disk:h1.sdb'), warning, 1794999000, N3),
    t_alm_firing(k('monitor-error', '', bad), critical, 1794999000, N4),
    t_alm_firing(k(fetch, '', '-'), critical, 1794999000, N5),
    Infos = [k('host-verification', rejected, 'host:h1')-[host='host:h1', checks=[digest, signature]],
             k('value-stale', hot, 'disk:h1.sda')-[host='host:h1', age=9000]],
    alert_message(text, Ctx, [N1, N2, N3, N4, N5], Infos, Text),
    t_alm_has(Text, 'host verification rejected: host:h1 (failed checks: digest, signature)'),
    t_alm_has(Text, 'value of hot is stale (9000 s old): disk:h1.sda'),
    t_alm_has(Text, 'value of hot is unknown: disk:h1.sdb'),
    t_alm_has(Text, 'the monitor could not be evaluated'),
    t_alm_has(Text, 'fetching the observations failed'),
    \+ t_alm_has(Text, 'link https://sam.example.org/sbclab/#/entity/-').

% control characters of an id (it comes from a repository) never reach the message
test_alm_ids_are_printable :-
    t_alm_ctx(Ctx),
    atom_codes(Bad, [0'd, 0'i, 0's, 0'k, 0':, 0'x, 10, 0'y]),
    t_alm_firing(k(hot, '', Bad), warning, 1794999000, N),
    alert_message(text, Ctx, [N], [], Text),
    t_alm_has(Text, 'disk:x y'), \+ t_alm_has(Text, 'x\ny'), t_alm_has(Text, '#/entity/disk%3Ax%0Ay').

test_alm_email_has_headers_and_crlf :-
    t_alm_notices(Ns), t_alm_infos(Is), t_alm_ctx(Ctx),
    Chan = json([type=email, from='sam@example.org', to=['ops@example.org', 'oncall@example.org'],
                 smtp=json([url='smtp://mail.example.org:587', starttls=true])]),
    alert_message(text, Ctx, Ns, Is, Body),
    alert_email(Chan, Ctx, Ns, Body, Msg),
    t_alm_has(Msg, 'From: sam@example.org\r\n'),
    t_alm_has(Msg, 'To: ops@example.org, oncall@example.org\r\n'),
    t_alm_has(Msg, 'Subject: [SAM sbclab] critical: 2 firing, 1 resolved\r\n'),
    t_alm_has(Msg, 'Date: Wed, 18 Nov 2026 '),          % 1795000000 is 2026-11-18
    t_alm_has(Msg, '\r\n\r\nSAM sbclab: 2 firing'),
    atom_codes(Msg, Cs), \+ ( append(_, [C, 10|_], Cs), C \== 13 ),               % no bare LF
    \+ ( member(C2, Cs), C2 > 126 ).

% the SMTP login and the webhook URL travel on standard input, never in the arguments
test_alm_curl_keeps_secrets_out_of_the_arguments :-
    Chan = json([type=email, from='sam@example.org', to=['ops@example.org', 'b@example.org'],
                 smtp=json([url='smtp://mail.example.org:587', starttls=true])]),
    alert_curl_email(Chan, '/tmp/m.txt', 'sam-user', 'pa"ss\\word', Args, Config),
    \+ ( member(A, Args), ( sub_atom(A, _, _, _, 'pa"ss' ) ; sub_atom(A, _, _, _, 'sam-user') ) ),
    memberchk('--ssl-reqd', Args), memberchk('--fail', Args), memberchk('-q', Args), Args = ['-q'|_],
    memberchk('--mail-from', Args), memberchk('sam@example.org', Args),
    memberchk('--upload-file', Args), memberchk('/tmp/m.txt', Args), memberchk('--config', Args),
    findall(R, ( append(_, ['--mail-rcpt', R|_], Args) ), Rs), Rs == ['ops@example.org', 'b@example.org'],
    Config == 'url = "smtp://mail.example.org:587"\nuser = "sam-user:pa\\"ss\\\\word"\n',
    % no STARTTLS asked, none required; no login, no user line
    Chan2 = json([type=email, from='sam@example.org', to=['ops@example.org'], smtp=json([url='smtps://mail.example.org:465'])]),
    alert_curl_email(Chan2, '/tmp/m.txt', none, none, Args2, Config2),
    \+ memberchk('--ssl-reqd', Args2), Config2 == 'url = "smtps://mail.example.org:465"\n',
    alert_curl_webhook('/tmp/b.json', 'https://hook.example.org/x/SECRET', Args3, Config3),
    \+ ( member(A3, Args3), sub_atom(A3, _, _, _, 'SECRET') ),
    memberchk('=https', Args3), memberchk('@/tmp/b.json', Args3),
    Config3 == 'url = "https://hook.example.org/x/SECRET"\n'.

% a newline in a secret would start another curl option
test_alm_curl_quote_refuses_control_characters :-
    atom_codes(Bad, [0'a, 10, 0'b]),
    \+ alert_curl_quote(Bad, _),
    \+ alert_curl_quote('', _),
    alert_curl_quote('a b', Q), Q == '"a b"'.

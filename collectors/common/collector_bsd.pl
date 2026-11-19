% collector_bsd.pl: parsers shared by the BSD family, FreeBSD and Darwin (issue #6):
% `sysctl name ...` ("name: value" lines) and `ifconfig -a`.

% collector_bsd_sysctl(+Text, -Pairs): Name-Value, a number where the value is one.
collector_bsd_sysctl(Lines, Pairs) :-
    findall(K-V, ( member(L, Lines), collector_kv(L, 58, K, V0), V0 \== '',
                   ( collector_number(V0, N) -> V = N ; V = V0 ) ),
            Pairs).

% --- ifconfig -a -------------------------------------------------------------------

% collector_bsd_ifconfig(+Text, -Items): one nic item per interface. A header line starts
% in column 0 ("em0: flags=8843<UP,...> metric 0 mtu 1500"), the details are indented.
collector_bsd_ifconfig(Lines, Items) :-
    collector_if_blocks(Lines, Blocks),
    findall(nic(Name, Props), ( member(block(Name, Head, Body), Blocks),
                                collector_if_props(Name, Head, Body, Props) ), Items),
    Items \== [].

collector_if_blocks([], []).
collector_if_blocks([L|T], [block(Name, L, Body)|R]) :-
    atom_codes(L, [C|_]), \+ collector_space(C),
    collector_has(L, ': flags='),
    !,
    collector_words(L, [NameW|_]),
    atom_concat(Name, ':', NameW),
    collector_if_body(T, Body, Rest),
    collector_if_blocks(Rest, R).
collector_if_blocks([_|T], R) :- collector_if_blocks(T, R).

collector_if_body([L|T], [L|B], Rest) :-
    atom_codes(L, [C|_]), collector_space(C), !,
    collector_if_body(T, B, Rest).
collector_if_body(Rest, [], Rest).

collector_if_props(Name, Head, Body, Props) :-
    collector_words(Head, HeadWords),
    findall(P, collector_if_prop(Name, Head, HeadWords, Body, P), Props).

collector_if_prop(_, _, HW, _, mtu=Mtu) :- append(_, [mtu, M|_], HW), collector_number(M, Mtu).
collector_if_prop(_, Head, _, Body, state=S) :-
    collector_if_state(Head, Body, S).
collector_if_prop(_, _, _, Body, mac=Mac) :-
    member(L, Body), collector_words(L, [ether, Mac|_]).
collector_if_prop(_, _, _, Body, addresses=Addrs) :-
    findall(A, ( member(L, Body), collector_words(L, Ws), collector_if_address(Ws, A) ), Addrs),
    Addrs \== [].
collector_if_prop(_, _, _, Body, speed_mbps=Speed) :-
    member(L, Body), collector_trim(L, T), atom_concat('media:', _, T),
    collector_words(T, Ws), once(( member(W, Ws), collector_media_speed(W, Speed) )).
collector_if_prop(Name, _, _, Body, hints=Hints) :- collector_if_hints(Name, Body, Hints).
collector_if_prop(Name, Head, _, Body, platform_data=json([flags=Flags, groups=Groups, media=Media,
                                                           name=Name])) :-
    collector_words(Head, [_, FlagsW|_]), collector_kv(FlagsW, 61, flags, Flags),
    ( collector_if_line(Body, 'groups:', G) -> Groups = G ; Groups = '' ),
    ( collector_if_line(Body, 'media:', M) -> Media = M ; Media = '' ).

% state: "status: active" is up, "no carrier" down; without status the UP flag decides
collector_if_state(Head, Body, S) :-
    (   collector_if_line(Body, 'status:', St)
    ->  (   ( St == active ; St == associated ) -> S = up
        ;   collector_has(St, 'no carrier') -> S = down
        ;   collector_lower(St, S)
        )
    ;   collector_has(Head, '<UP') -> S = up
    ;   collector_has(Head, ',UP') -> S = up
    ;   S = down
    ).

% collector_if_line(+Body, +Prefix, -Rest): the first indented line starting with Prefix
collector_if_line(Body, Prefix, Rest) :-
    member(L, Body), collector_trim(L, T), atom_concat(Prefix, R0, T), !,
    collector_trim(R0, Rest).

% inet 192.168.1.5 netmask 0xffffff00 ... / inet6 fe80::1%lo0 prefixlen 64 ...
collector_if_address([inet, Addr|Rest], A) :-
    (   append(_, [netmask, Mask|_], Rest), collector_mask_prefix(Mask, P)
    ->  format_to_atom(A, '~w/~w', [Addr, P])
    ;   A = Addr
    ).
collector_if_address([inet6, Addr0|Rest], A) :-
    atom_codes(Addr0, Cs),
    (   append(Pre, [37|_], Cs) -> atom_codes(Addr, Pre) ; Addr = Addr0 ),
    (   append(_, [prefixlen, P|_], Rest) -> format_to_atom(A, '~w/~w', [Addr, P]) ; A = Addr ).

% 0xffffff00 to 24; a dotted or decimal mask is not expected from BSD ifconfig
collector_mask_prefix(Mask, Prefix) :-
    atom_concat('0x', Hex, Mask),
    atom_codes(Hex, Cs),
    collector_hex_bits(Cs, 0, Prefix).

collector_hex_bits([], N, N).
collector_hex_bits([C|T], N0, N) :-
    collector_hexval(C, V),
    collector_popcount(V, B),
    N1 is N0 + B,
    collector_hex_bits(T, N1, N).

collector_popcount(0, 0) :- !.
collector_popcount(V, B) :- V1 is V >> 1, collector_popcount(V1, B0), B is B0 + (V /\ 1).

% 1000baseT, 10Gbase-T: the speed in Mbit/s
collector_media_speed(Word0, Speed) :-
    collector_lower(Word0, Word),                % FreeBSD prints both 1000baseT and 2500Base-T
    atom_codes(Word, Cs0),
    (   Cs0 = [40|Cs] -> true ; Cs = Cs0 ),
    collector_leading_digits(Cs, Ds, Rest), Ds \== [],
    number_codes(N, Ds),
    (   Rest = [103|R2] -> Mult = 1000 ; Rest = R2, Mult = 1 ),
    atom_codes(Base, R2), atom_concat(base, _, Base),
    Speed is N * Mult.

collector_leading_digits([C|T], [C|D], Rest) :- C >= 48, C =< 57, !, collector_leading_digits(T, D, Rest).
collector_leading_digits(Rest, [], Rest).

% type words the kernel reports: interface groups, a wlan media, and for systems
% without groups (macOS) the name prefix
collector_if_hints(Name, Body, Hints) :-
    (   collector_if_line(Body, 'groups:', G) -> collector_words(G, Gs0) ; Gs0 = [] ),
    collector_lower_list(Gs0, Gs1),
    (   Gs1 == [] -> collector_name_hint(Name, NameHints) ; NameHints = [] ),
    (   collector_if_line(Body, 'media:', M), collector_has(M, '802.11') -> W = [wlan] ; W = [] ),
    (   member(L, Body), collector_words(L, [ether|_]) -> E = [ether] ; E = [] ),
    collector_join_lists([Gs1, NameHints, W, E], H0),
    collector_hint_names(H0, Hints).

collector_hint_names([], []).
collector_hint_names([lo|T], [loopback|R]) :- !, collector_hint_names(T, R).
collector_hint_names([H|T], [H|R]) :- collector_hint_names(T, R).

collector_name_hint(Name, [Hint]) :-
    member(Prefix-Hint, [lo-loopback, utun-utun, gif-gif, stf-stf, bridge-bridge, vlan-vlan,
                         tun-tun, tap-tap, ppp-ppp]),
    atom_concat(Prefix, Rest, Name),
    ( Rest == '' ; atom_codes(Rest, [C|_]), C >= 48, C =< 57 ), !.
collector_name_hint(_, []).

% --- load and uptime (FreeBSD, macOS), issue #7 ----------------------------------------

% sysctl vm.loadavg kern.boottime; date -u +%s
%   vm.loadavg: { 1.49 1.96 2.17 }
%   kern.boottime: { sec = 1781895996, usec = 896061 } Fri Jun 19 21:06:36 2026
%   1795043487
collector_bsd_uptime_load(Lines, Items) :-
    findall(I, ( member(L, Lines), collector_prefix('vm.loadavg:', L, R),
                 collector_words(R, ['{', A, B, C, '}']),
                 collector_number(A, NA), collector_number(B, NB), collector_number(C, NC),
                 member(I, [obs(host, load_average_1m, NA), obs(host, load_average_5m, NB),
                            obs(host, load_average_15m, NC)]) ),
            Load),
    findall(Up, ( member(L, Lines), collector_prefix('kern.boottime:', L, R),
                  collector_words(R, ['{', sec, '=', S0|_]),
                  atom_concat(S1, ',', S0), collector_number(S1, Boot),
                  member(NowL, Lines), collector_number(NowL, Now), Now > Boot,
                  U0 is float(Now) - float(Boot), collector_to_int(U0, U),
                  Up = obs(host, uptime_seconds, U) ),
            Ups),
    ( Ups = [Up1|_] -> Items = [Up1|Load] ; Items = Load ),
    Items \== [].

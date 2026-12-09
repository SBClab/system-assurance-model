% collector_text.pl: text helpers for the collector parsers (issue #6).
%
% Parsers are pure: they get the output of a command as a list of line atoms and
% return items. Output is never held as one atom: in GNU Prolog 1.5 atom_codes/2 hangs
% once it builds an atom from about 16000 codes, and command output is larger than
% that (lsmod, mounts, ip). Lines stay far below it.

% collector_codes_lines(+Codes, -Lines): the lines of command output as atoms. Output is
% untrusted data that ends up in JSON strings: control characters (except tab, including
% NUL and DEL) and the separators U+2028 and U+2029 (valid in JSON, line breaks to
% JavaScript) become spaces, carriage returns are dropped. A line longer than the string
% limit (collector_run.pl) is truncated, never inside a UTF-8 sequence. A final newline
% does not make an extra empty line.
collector_codes_lines(Codes, Lines) :-
    collector_clean_codes(Codes, Clean),
    collector_split(Clean, 10, Parts0),
    (   append(Parts, [[]], Parts0) -> true ; Parts = Parts0 ),
    collector_limit(string_bytes, Max),
    collector_truncate_all(Parts, Max, Short),
    collector_atoms(Short, Lines).

collector_truncate_all([], _, []).
collector_truncate_all([P|T], Max, [S|R]) :- collector_truncate(P, Max, S), collector_truncate_all(T, Max, R).

% collector_truncate(+Codes, +Max, -Short): at most Max bytes; the last, possibly cut,
% UTF-8 sequence (continuation bytes 0x80-0xBF and their lead byte) is dropped.
collector_truncate(Cs, Max, Short) :-
    length(Cs, N),
    (   N =< Max -> Short = Cs
    ;   length(Pre, Max), append(Pre, _, Cs),
        reverse(Pre, R0), collector_drop_utf8_tail(R0, R1), reverse(R1, Short)
    ).

collector_drop_utf8_tail([C|T], R) :- C >= 128, C =< 191, !, collector_drop_utf8_tail(T, R).
collector_drop_utf8_tail([C|T], T) :- C >= 192, !.
collector_drop_utf8_tail(R, R).

collector_clean_codes([], []).
collector_clean_codes([0xE2, 0x80, X|T], [32|Rest]) :- ( X =:= 0xA8 ; X =:= 0xA9 ), !,   % U+2028, U+2029
    collector_clean_codes(T, Rest).
collector_clean_codes([C|T], Out) :-
    (   C =:= 13 -> Out = Rest
    ;   ( C < 32, C =\= 10, C =\= 9 ; C =:= 127 ) -> Out = [32|Rest]
    ;   Out = [C|Rest]
    ),
    collector_clean_codes(T, Rest).

collector_atoms([], []).
collector_atoms([Cs|T], [A|R]) :- atom_codes(A, Cs), collector_atoms(T, R).

% collector_split(+Codes, +Sep, -Parts): split at every Sep code; always at least one part.
collector_split(Cs, Sep, [Part|Parts]) :-
    (   append(Part, [Sep|Rest], Cs)
    ->  collector_split(Rest, Sep, Parts)
    ;   Part = Cs, Parts = []
    ).

% collector_trim(+Atom, -Trimmed): without leading and trailing white space.
collector_trim(Atom, Trimmed) :-
    atom_codes(Atom, Cs),
    collector_drop_space(Cs, Cs1),
    reverse(Cs1, R1),
    collector_drop_space(R1, R2),
    reverse(R2, Cs2),
    atom_codes(Trimmed, Cs2).

collector_drop_space([C|T], R) :- collector_space(C), !, collector_drop_space(T, R).
collector_drop_space(Cs, Cs).

collector_space(32).
collector_space(9).
collector_space(10).
collector_space(13).

% Shared by the Linux and BSD text parsers for hexadecimal escapes/masks.
collector_hexval(C, V) :- C >= 48, C =< 57, !, V is C - 48.
collector_hexval(C, V) :- C >= 97, C =< 102, !, V is C - 87.
collector_hexval(C, V) :- C >= 65, C =< 70, V is C - 55.

% collector_words(+Atom, -Words): split at white space, no empty words.
collector_words(Atom, Words) :-
    atom_codes(Atom, Cs),
    collector_words_codes(Cs, Ws),
    collector_atoms(Ws, Words).

collector_words_codes(Cs, Words) :-
    collector_drop_space(Cs, Cs1),
    (   Cs1 == []
    ->  Words = []
    ;   collector_take_word(Cs1, W, Rest),
        Words = [W|More],
        collector_words_codes(Rest, More)
    ).

collector_take_word([C|T], [C|W], Rest) :- \+ collector_space(C), !, collector_take_word(T, W, Rest).
collector_take_word(Rest, [], Rest).

% collector_kv(+Line, +SepCode, -Key, -Value): split at the first SepCode, both trimmed.
collector_kv(Line, Sep, Key, Value) :-
    atom_codes(Line, Cs),
    append(K, [Sep|V], Cs), !,
    atom_codes(K0, K), atom_codes(V0, V),
    collector_trim(K0, Key),
    collector_trim(V0, Value).

% collector_number(+Atom, -Number): fails unless Atom is a number.
collector_number(Atom, Number) :-
    atom(Atom),
    atom_codes(Atom, Cs),
    Cs \== [],
    (   catch(number_codes(Number, Cs), _, fail) -> true
    ;   collector_big_integer(Cs, Number)
    ),
    number(Number).

% collector_unquote(+Atom, -Atom2): strip one pair of surrounding double or single quotes.
collector_unquote(Atom, Unquoted) :-
    atom_codes(Atom, Cs),
    (   Cs = [Q|Rest], ( Q =:= 34 ; Q =:= 39 ),
        append(Inner, [Q], Rest)
    ->  atom_codes(Unquoted, Inner)
    ;   Unquoted = Atom
    ).

% collector_prefix(+Prefix, +Atom, -Rest)
collector_prefix(Prefix, Atom, Rest) :- atom_concat(Prefix, Rest, Atom).

% collector_has(+Atom, +Sub): Sub occurs in Atom.
collector_has(Atom, Sub) :- sub_atom(Atom, _, _, _, Sub), !.

% collector_lower(+Atom, -Lower): ASCII lower case.
collector_lower(Atom, Lower) :-
    atom_codes(Atom, Cs),
    collector_lower_codes(Cs, Ls),
    atom_codes(Lower, Ls).

collector_lower_codes([], []).
collector_lower_codes([C|T], [L|R]) :-
    (   C >= 65, C =< 90 -> L is C + 32 ; L = C ),
    collector_lower_codes(T, R).

% collector_label(+Atom, -Label): usable as the name part of an entity id
% ([a-z0-9][a-z0-9._-]*): lower case, other characters become '-', no leading
% '.', '-' or '_', never empty. An interface name "eth0@if3" keeps only "eth0".
collector_label(Atom, Label) :-
    atom_codes(Atom, Cs0),
    (   append(Before, [64|_], Cs0) -> Cs1 = Before ; Cs1 = Cs0 ),
    collector_label_codes(Cs1, Cs2),
    collector_strip_lead(Cs2, Cs3),
    (   Cs3 == [] -> Cs = [120] ; Cs = Cs3 ),
    atom_codes(Label, Cs).

collector_label_codes([], []).
collector_label_codes([C|T], [L|R]) :-
    (   C >= 65, C =< 90 -> L is C + 32
    ;   ( C >= 97, C =< 122 ; C >= 48, C =< 57 ; C =:= 46 ; C =:= 95 ; C =:= 45 ) -> L = C
    ;   L = 45
    ),
    collector_label_codes(T, R).

collector_strip_lead([C|T], R) :- ( C =:= 46 ; C =:= 95 ; C =:= 45 ), !, collector_strip_lead(T, R).
collector_strip_lead(Cs, Cs).

% collector_sum(+Numbers, -Sum)
collector_sum([], 0).
collector_sum([N|T], S) :- collector_sum(T, S0), collector_add(S0, N, S).

% collector_read_file(+File, -Text): the whole file as an atom; fails if unreadable.
collector_read_file(File, Text) :-
    collector_read_file_codes(File, Cs),
    atom_codes(Text, Cs).

% collector_read_file_codes(+File, -Codes): the file as a code list (for large files
% never an atom, see the top of this file); fails if unreadable.
collector_read_file_codes(File, Cs) :-
    catch(open(File, read, S), _, fail),
    collector_read_codes(S, Cs),
    close(S).

collector_read_codes(S, Cs) :-
    get_code(S, C),
    (   C =:= -1 -> Cs = [] ; Cs = [C|T], collector_read_codes(S, T) ).

% collector_lower_list(+Atoms, -Lower)
collector_lower_list([], []).
collector_lower_list([A|T], [L|R]) :- collector_lower(A, L), collector_lower_list(T, R).

% collector_dedupe(+List, -Unique): first occurrences, in order
collector_dedupe([], []).
collector_dedupe([X|T], [X|R]) :-
    findall(Y, ( member(Y, T), Y \== X ), T2),
    collector_dedupe(T2, R).

% --- integers beyond max_integer -----------------------------------------------------
% GNU Prolog on a 32-bit machine (armv7) has max_integer 2^28-1, and byte counts exceed
% it. Such a value is kept as a float (exact up to 2^53); on 64-bit nothing changes.

% digits (optional sign) that number_codes/2 rejected as too large: read as a float
collector_big_integer(Cs, F) :-
    Cs = [C0|_],
    (   C0 =:= 45 -> Cs = [_|Ds] ; Ds = Cs ),
    Ds \== [], collector_all_digits(Ds),
    append(Cs, [46, 48], FCs),
    catch(number_codes(F, FCs), _, fail).

collector_all_digits([]).
collector_all_digits([C|T]) :- C >= 48, C =< 57, collector_all_digits(T).

collector_add(A, B, C) :-
    catch(C is A + B, error(evaluation_error(int_overflow), _), C is float(A) + B).

collector_mul(A, B, C) :-
    catch(C is A * B, error(evaluation_error(int_overflow), _), C is float(A) * B).

% collector_whole(+N): an integer, or a float without fraction (an oversized integer)
collector_whole(N) :- integer(N), !.
collector_whole(N) :- float(N), N =:= float_integer_part(N).

% collector_to_int(+Number, -Integer): truncated; a float beyond max_integer (32-bit) stays whole
collector_to_int(N, I) :- integer(N), !, I = N.
collector_to_int(N, I) :- catch(I is truncate(N), _, I is float_integer_part(N)).

% collector_max(+Numbers, -Max): fails for []
collector_max([N|T], Max) :- collector_max(T, N, Max).
collector_max([], M, M).
collector_max([N|T], M0, M) :- ( N > M0 -> collector_max(T, N, M) ; collector_max(T, M0, M) ).

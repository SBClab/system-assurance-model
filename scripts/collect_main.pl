% Entry point of the `sam-collect` binary. Build from the repository root:
%
%   make build-data && gplc -o build/sam-collect scripts/collect_main.pl src/*.pl build/sam_build_data.pl collectors/*/*.pl collectors/native/*.c \
%     $PLLIB/libpltoolbox-$(uname -s).a $PLLIB/libplregexp-$(uname -s).a
%
% (the Makefile target is `make collect`). Kept out of src/ and collectors/ so
% that sourcing those (tests, scripts/check.pl) does not run it.

% Never called: makes gplc link the pl_toolbox and pl_regexp objects.
link_libraries :- from_json(_, _), to_json(_, _), pl_regexp(_, _, _).

main :-
    argument_list(Args),
    (   collector_cli(Args, Code, Err) -> true ; Code = 2, Err = '' ),
    (   Err == '' -> true ; format(user_error, '~w', [Err]) ),
    halt(Code).

:- initialization(main).

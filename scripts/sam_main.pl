% Entry point of the `sam` binary. Build from the repository root:
%
%   make build-data && gplc -o build/sam scripts/sam_main.pl src/*.pl build/sam_build_data.pl \
%     $PLLIB/libpltoolbox-$(uname -s).a $PLLIB/libplregexp-$(uname -s).a
%
% Kept out of src/ so that sourcing src/ (tests, scripts/check.pl) does not run it.

% Never called. The validator reaches pl_regexp/3 only through call/N-like paths
% gplc does not follow; a static reference makes it link the library objects
% (same trick as scripts/check.pl).
link_libraries :- from_json(_, _), to_json(_, _), pl_regexp(_, _, _).

main :-
    argument_list(Args),
    (   sam_run(Args, Code) -> true ; Code = 2 ),
    halt(Code).

:- initialization(main).

% Entry point of the `sam-edit` binary (editor/edit_cli.pl). Build from the
% repository root with `make edit`. Kept out of editor/ so that sourcing it does not run it.

% Never called: makes gplc link the pl_toolbox and pl_regexp objects.
link_libraries :- from_json(_, _), to_json(_, _), pl_regexp(_, _, _).

main :-
    argument_list(Args),
    (   ed_run(Args, Code) -> true ; Code = 2 ),
    halt(Code).

:- initialization(main).

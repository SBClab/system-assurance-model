% Entry point of the `sam-alert` binary (issue #33, collectors/common/alert_run.pl).
% Build from the repository root with `make alert`. Kept out of collectors/ so that
% sourcing those does not run it.

% Never called: makes gplc link the pl_toolbox and pl_regexp objects.
link_libraries :- from_json(_, _), to_json(_, _), pl_regexp(_, _, _).

main :-
    argument_list(Args),
    (   alert_cli(Args, Code, Out, Err) -> true ; Code = 2, Out = '', Err = 'sam-alert: internal error\n' ),
    write(Out),
    format(user_error, '~w', [Err]),
    halt(Code).

:- initialization(main).

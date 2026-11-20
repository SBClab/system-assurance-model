% Entry point of the `sam-verify` binary (issue #18, collectors/common/verify_observations.pl).
% Build from the repository root with `make verify`. Kept out of collectors/ so that
% sourcing those does not run it.

% Never called: makes gplc link the pl_toolbox and pl_regexp objects.
link_libraries :- from_json(_, _), to_json(_, _), pl_regexp(_, _, _).

main :-
    argument_list(Args),
    (   vobs_cli(Args, Code, Out, Err) -> true ; Code = 2, Out = '', Err = 'sam-verify: internal error\n' ),
    write(Out),
    format(user_error, '~w', [Err]),
    halt(Code).

:- initialization(main).

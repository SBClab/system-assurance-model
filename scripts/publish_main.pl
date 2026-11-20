% Entry point of the `sam-publish` binary (issue #18, collectors/common/collector_publish.pl).
% Built with an observer configuration only: make collect OBSERVER_URL=... builds it next
% to sam-collect. Kept out of collectors/ so that sourcing those does not run it.

% Never called: makes gplc link the pl_toolbox and pl_regexp objects.
link_libraries :- from_json(_, _), to_json(_, _), pl_regexp(_, _, _).

main :-
    argument_list(Args),
    (   publish_cli(Args, Code, Msg) -> true ; Code = 2, Msg = 'sam-publish: internal error\n' ),
    format(user_error, '~w', [Msg]),
    halt(Code).

:- initialization(main).

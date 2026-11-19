% Invalid: changes the KB at start-up instead of declaring sys_ facts.
:- initialization(assertz(kb_entity('host:ghost', host))).
sys_note(ok).
sys_sneaky(X) :- call(assertz, X).

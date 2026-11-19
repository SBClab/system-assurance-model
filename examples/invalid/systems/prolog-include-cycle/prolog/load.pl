% Invalid: includes itself.
:- include('load.pl').
sys_note(cycle).

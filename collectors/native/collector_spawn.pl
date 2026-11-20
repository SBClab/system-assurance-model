% collector_spawn.pl: the foreign declaration of collector_spawn.c (issue #18).
% Linked into sam-collect and build/check; not consulted (a foreign directive only
% works compiled), so this directory is not in the source list of scripts/check.pl.

:- foreign(collector_spawn_c(+string, +string, +integer, +integer, +integer, -term, -term)).

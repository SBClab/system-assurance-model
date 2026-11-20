% collector_spawn.pl: the foreign declarations of collector_spawn.c (running programs,
% private temporary directories) and collector_sha256.c (issue #18). Linked into
% sam-collect, sam-publish and build/check; not consulted (a foreign directive only works
% compiled), so this directory is not in the source list of scripts/check.pl.

:- foreign(collector_spawn_c(+string, +string, +string, +integer, +integer, +integer, -term, -term)).
:- foreign(collector_spawn_file_c(+string, +string, +string, +string, +integer, +integer, +integer, -term, -integer)).
:- foreign(collector_sha256_file(+string, -term, -integer)).
:- foreign(collector_private_dir(+string)).

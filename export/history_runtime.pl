% Paths and spawn helpers for programs called by the Linux-only sam-history pod binaries.
% Kept out of the hardware collector's per-platform binary table.

history_binary(Name,Path) :-
    history_binary_env(Name,EnvName), environ(EnvName,Path), Path \== '', !.
history_binary(duckdb, '/usr/local/bin/duckdb').
history_binary('sam-history', '/usr/local/bin/sam-history').
history_binary('sam-history-snapshot', '/usr/local/bin/sam-history-snapshot').
history_binary('sam-history-ingest', '/usr/local/bin/sam-history-ingest').
history_binary(git, '/usr/bin/git').

history_binary_env(duckdb,'SAM_DUCKDB').
history_binary_env('sam-history','SAM_HISTORY_SUPERVISOR').
history_binary_env('sam-history-snapshot','SAM_HISTORY_SNAPSHOT').
history_binary_env('sam-history-ingest','SAM_HISTORY_INGEST').

% Children get a clean environment; the GNU Prolog table sizes are passed on, or the workers
% fall back to the small defaults.
history_env(Env,Fields) :-
    findall(A,(member(Name,['MAX_ATOM','GLOBALSZ']), environ(Name,Value),
               atom_concat(Name,'=',Prefix), atom_concat(Prefix,Value,A)), Sizes),
    append(Sizes,Env,All), collector_fields(All,Fields).

% The collector's 30 s are for hardware commands; database work grows with the history.
history_timeout(duckdb,600) :- !.
history_timeout('sam-history-ingest',900) :- !.      % two duckdb runs
history_timeout('sam-history',3600) :- !.            % one batch
history_timeout(Bin,Seconds) :- collector_timeout(Bin,Seconds).

history_spawn(Bin,Args,Env,Input,Max,Status,Codes) :-
    history_binary(Bin,Path), collector_fields([Path|Args],Argv), history_env(Env,Environment),
    history_timeout(Bin,Timeout), collector_limit(grace_s,Grace),
    collector_spawn_c(Argv,Environment,Input,Max,Timeout,Grace,Status,Codes).

history_spawn_file(Bin,Args,Env,Input,OutPath,Max,Status,Bytes) :-
    history_binary(Bin,Path), collector_fields([Path|Args],Argv), history_env(Env,Environment),
    history_timeout(Bin,Timeout), collector_limit(grace_s,Grace),
    collector_spawn_file_c(Argv,Environment,Input,OutPath,Max,Timeout,Grace,Status,Bytes).

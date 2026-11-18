% collector_posix.pl: parsers for commands that behave the same on every platform
% (uname, mounts, df, zpool, container runtimes) and shared text tools (issue #6).

% collector_posix_uname(+Lines, -Items): the output of
% `uname -s; uname -r; uname -m; uname -v`, one value per line.
collector_posix_uname([S, R, M, V|_], [host(kernel_name, S), host(kernel_release, R),
                                     host(architecture, M), host(kernel_version, V)]).

% --- mounts and usage ---------------------------------------------------------

% collector_posix_mounts(+Lines, -Items): `/proc/mounts` or `mount -p` (fstab format:
% device mountpoint fstype options dump pass). Only block-device backed
% filesystems are local filesystems of the host: pseudo, memory-backed, network and
% ZFS filesystems (a pool is reported as its own storage entity) are skipped. A
% device mounted several times (bind mounts, btrfs subvolumes, container volumes) is
% one filesystem: it is named after its shortest mountpoint and lists all of them.
collector_posix_mounts(Lines, Items) :-
    findall(Dev-m(Mount, Type, Opts),
            ( member(L, Lines),
              collector_words(L, [Dev0, Mount0, Type, Opts|_]),
              collector_unescape_octal(Dev0, Dev),
              collector_unescape_octal(Mount0, Mount),
              collector_block_device(Dev) ),
            Ms),
    findall(Dev, member(Dev-_, Ms), Devs0),
    collector_dedupe(Devs0, Devs),
    findall(filesystem(Mount, [device=Dev, fstype=Type, options=Opts, mountpoints=Mounts]),
            ( member(Dev, Devs),
              findall(Len-(M-m(T, O)), ( member(Dev-m(M, T, O), Ms), atom_length(M, Len) ), Keyed),
              keysort(Keyed, [_-(Mount-m(Type, Opts))|_]),
              findall(M, member(_-(M-_), Keyed), Mounts) ),
            Items).

collector_block_device(Dev) :-
    atom_concat('/dev/', Rest, Dev),
    \+ atom_concat(loop, _, Rest),
    \+ atom_concat(ram, _, Rest).

% "\040" (space) and other octal escapes of fstab-style output
collector_unescape_octal(Atom, Out) :-
    atom_codes(Atom, Cs),
    collector_octal(Cs, Os),
    atom_codes(Out, Os).

collector_octal([], []).
collector_octal([92, A, B, C|T], [V|R]) :-
    A >= 48, A =< 51, B >= 48, B =< 55, C >= 48, C =< 55, !,
    V is (A - 48) * 64 + (B - 48) * 8 + (C - 48),
    collector_octal(T, R).
collector_octal([C|T], [C|R]) :- collector_octal(T, R).

% collector_posix_df(+Text, -Items): `df -kP`: usage of the mounted filesystems.
collector_posix_df([_Header|Lines], Items) :-
    findall(filesystem_usage(Mount, [size_bytes=Size, used_bytes=Used, available_bytes=Avail]),
            ( member(L, Lines),
              collector_words(L, [_Dev, B, U, A, _Cap, M1|Ms]),
              collector_number(B, Bk), collector_number(U, Uk), collector_number(A, Ak),
              collector_join([M1|Ms], ' ', Mount),
              collector_mul(Bk, 1024, Size), collector_mul(Uk, 1024, Used), collector_mul(Ak, 1024, Avail) ),
            Items).

% --- ZFS ------------------------------------------------------------------------

% collector_posix_zpool(+Text, -Items): `zpool list -H -p -o name,size,allocated,free,health`
% (tab separated, sizes in bytes).
collector_posix_zpool(Lines, Items) :-
    findall(pool(Name, Props),
            ( member(L, Lines),
              atom_codes(L, Cs),
              collector_split(Cs, 9, Fields0),
              collector_atoms(Fields0, [Name, Size, Alloc, Free, Health]),
              findall(K=V, ( member(K-A, [size_bytes-Size, allocated_bytes-Alloc, free_bytes-Free]),
                             collector_number(A, V) ), Nums),
              Props = [kind='zfs-pool', pool_state=Health|Nums] ),
            Items).

% --- containers -----------------------------------------------------------------

% collector_posix_containers(+Runtime, +Text, -Items): docker or podman,
% `ps -a --format '{{.ID}}|{{.Names}}|{{.Image}}|{{.State}}'`.
collector_posix_containers(Runtime, Lines, Items) :-
    findall(container(Key, [runtime=Runtime, container_id=Id, container_name=Name, image=Image,
                            state=State]),
            ( member(L, Lines),
              atom_codes(L, Cs),
              collector_split(Cs, 124, Fields0),
              collector_atoms(Fields0, [Id, Name, Image, State]),
              Name \== '',
              atom_concat(Runtime, '-', P),
              atom_concat(P, Name, Key) ),
            Items).

% collector_posix_nixos_containers(+Text, -Items): `nixos-container list`, one name per line.
% The state is not collected.
collector_posix_nixos_containers(Lines, Items) :-
    findall(container(Key, [runtime='nixos-container', container_name=Name]),
            ( member(L, Lines), collector_trim(L, Name), Name \== '',
              atom_concat('nixos-container-', Name, Key) ),
            Items).

% --- PCI helpers shared by Linux and FreeBSD ----------------------------------------

% collector_pci_items(+Devices, -Items): host attributes from a list of PCI device
% objects (json terms with at least class_id): all devices, whether a GPU is present
% and which. Class codes 03xx are display controllers.
collector_pci_items(Devices, [host(pci_devices, Devices), host(gpu_present, Present),
                              host(gpus, Gpus)]) :-
    findall(json([address=A, vendor=V, device=D]),
            ( member(Dev, Devices), json_get(Dev, class_id, CI), atom_concat('03', _, CI),
              json_get(Dev, address, A), json_get(Dev, vendor, V), json_get(Dev, device, D) ),
            Gpus),
    (   Gpus == [] -> Present = false ; Present = true ).

% collector_hex_strip(+Atom, -Atom2): "0x8086" to "8086"
collector_hex_strip(Atom, Out) :-
    (   atom_concat('0x', Out0, Atom) -> Out = Out0 ; Out = Atom ).

% Linux parsers (collectors/linux/collector_linux.pl) on captured and
% representative command output. Run from the repository root.

t_coll_fx(Name, Lines) :-
    collector_fixture('tests/fixtures/linux-arm64-debian13', Name, result(_, Lines)).

t_coll_cpus(Items, Cpus) :- findall(P, member(cpu(P), Items), Cpus).

% --- uname, os-release, memory, board -------------------------------------------

test_coll_uname :-
    collector_linux_parse(uname, ['Linux', '6.1.63', aarch64, '#1 SMP Mon'], Items),
    memberchk(host(kernel_name, 'Linux'), Items),
    memberchk(host(kernel_release, '6.1.63'), Items),
    memberchk(host(architecture, aarch64), Items),
    memberchk(host(kernel_version, '#1 SMP Mon'), Items).

test_coll_os_release :-
    t_coll_fx(os_release, Lines),
    collector_linux_parse(os_release, Lines, Items),
    memberchk(host(os_name, 'Debian GNU/Linux 13 (trixie)'), Items),
    memberchk(host(os_version, '13'), Items),
    memberchk(host(os_id, debian), Items).

test_coll_os_release_without_pretty_name :-
    collector_linux_parse(os_release, ['NAME="Tiny"', 'VERSION_ID=1.2'], Items),
    memberchk(host(os_name, 'Tiny'), Items),
    memberchk(host(os_version, '1.2'), Items),
    \+ collector_linux_parse(os_release, ['nothing useful'], _).

test_coll_memory :-
    collector_linux_parse(memory, ['MemTotal:       16384000 kB', 'MemFree:  1 kB',
                                   'SwapTotal:       2048 kB'], [memory(P)]),
    memberchk(size_bytes=16777216000, P),
    memberchk(swap_bytes=2097152, P),
    \+ collector_linux_parse(memory, ['MemFree: 1 kB'], _).

test_coll_board_dmi :-
    collector_linux_parse(board, ['/sys/class/dmi/id/board_vendor:ASUSTeK COMPUTER INC.',
                                  '/sys/class/dmi/id/board_name:PRIME B450M-A',
                                  '/sys/class/dmi/id/sys_vendor:ASUS', '/sys/class/dmi/id/board_serial:'], Items),
    memberchk(host(board_vendor, 'ASUSTeK COMPUTER INC.'), Items),
    memberchk(host(board_name, 'PRIME B450M-A'), Items),
    memberchk(host(system_vendor, 'ASUS'), Items),
    \+ memberchk(host(board_serial, _), Items),     % empty is not reported
    collector_linux_parse(board, [], []).

% ARM and RISC-V boards without DMI name themselves in the device tree
test_coll_devicetree :-
    collector_linux_parse(devicetree, ['spacemit k1-x deb1 board'], [host(board_name, 'spacemit k1-x deb1 board')]),
    collector_linux_parse(devicetree, [], []).

% --- CPU: the variants real lscpu versions and architectures print --------------

test_coll_cpu_x86_one_socket :-
    collector_linux_parse(cpu, ['Architecture:  x86_64', 'CPU(s):  4', 'Model name:  Intel(R) Core(TM) i5',
                                'Thread(s) per core:  2', 'Core(s) per socket:  2', 'Socket(s):  1',
                                'CPU max MHz:  3600.0000'], Items),
    t_coll_cpus(Items, [P]),
    memberchk(model='Intel(R) Core(TM) i5', P), memberchk(architecture=x86_64, P),
    memberchk(cores=2, P), memberchk(threads=4, P), memberchk(max_mhz=3600, P),
    memberchk(platform_data=json(Raw), P), memberchk('Model name'='Intel(R) Core(TM) i5', Raw).

% two sockets are two cpu entities, each with its own cores
test_coll_cpu_two_sockets :-
    collector_linux_parse(cpu, ['Architecture: x86_64', 'CPU(s): 32', 'Model name: Xeon',
                                'Thread(s) per core: 2', 'Core(s) per socket: 8', 'Socket(s): 2'], Items),
    t_coll_cpus(Items, [P1, P2]),
    memberchk(cores=8, P1), memberchk(threads=16, P1), memberchk(threads=16, P2).

% Apple/arm64 VM: no model name, "-" sockets, cores per cluster (real captured output)
test_coll_cpu_arm64_clusters :-
    t_coll_fx(cpu, Lines),
    collector_linux_parse(cpu, Lines, Items),
    t_coll_cpus(Items, [P]),
    memberchk(architecture=aarch64, P), memberchk(cores=4, P), memberchk(threads=4, P),
    \+ memberchk(model=_, P).

% RISC-V lscpu (real): "Core(s) per socket: 0" and "Socket(s): 0" are not data
test_coll_cpu_riscv_zero_is_unknown :-
    collector_linux_parse(cpu, ['Architecture: riscv64', 'CPU(s): 8', 'Model name: Spacemit(R) X60',
                                'Thread(s) per core: 1', 'Core(s) per socket: 0', 'Socket(s): 0'], Items),
    t_coll_cpus(Items, [P]),
    memberchk(threads=8, P), memberchk(model='Spacemit(R) X60', P),
    \+ memberchk(cores=_, P).

% --- PCI and GPU -------------------------------------------------------------------

test_coll_pci_devices_and_gpu :-
    collector_linux_parse(pci,
        ['00:02.0 "VGA compatible controller [0300]" "Intel Corporation [8086]" "UHD Graphics 620 [5917]" -r07 "Dell [1028]" "Device [07a3]"',
         '00:1f.3 "Audio device [0403]" "Intel Corporation [8086]" "Sunrise Point-LP HD Audio [9d71]" -r21 "Dell [1028]" "Device [07a3]"'],
        Items),
    memberchk(host(pci_devices, Devs), Items), length(Devs, 2),
    memberchk(host(gpu_present, true), Items),
    memberchk(host(gpus, [json(Gpu)]), Items),
    memberchk(vendor='Intel Corporation', Gpu), memberchk(address='00:02.0', Gpu),
    Devs = [json(D1)|_],
    memberchk(class_id='0300', D1), memberchk(vendor_id='8086', D1), memberchk(device_id='5917', D1),
    memberchk(revision='07', D1), memberchk(subsystem_vendor='Dell', D1).

% real output of a virtual machine: a PCI bus without a display device
test_coll_pci_no_gpu :-
    t_coll_fx(pci, Lines),
    collector_linux_parse(pci, Lines, Items),
    memberchk(host(gpu_present, false), Items),
    memberchk(host(gpus, []), Items),
    memberchk(host(pci_devices, Devs), Items), length(Devs, N), N > 5.

test_coll_vram :-
    collector_linux_parse(vram, ['/sys/class/drm/card0/device/mem_info_vram_total:8589934592',
                                 '/sys/class/drm/card1/device/mem_info_vram_total:1073741824'], Items),
    Items = [host(gpu_vram_bytes, 9663676416)],
    collector_linux_parse(vram, [], []).

% --- disks --------------------------------------------------------------------------

test_coll_disks_real_output_skips_placeholders :-
    t_coll_fx(disks, Lines),
    collector_linux_parse(disks, Lines, Items),
    findall(N, member(disk(N, _), Items), Names),
    memberchk(vda, Names), \+ memberchk(nbd0, Names).         % nbd0 has size 0

test_coll_disks_media :-
    collector_linux_parse(disks,
        ['NAME="sda" SIZE="500107862016" ROTA="0" TYPE="disk" MODEL="Samsung SSD 850 EVO 500GB" SERIAL="S21" WWN="0x5002538d" TRAN="sata"',
         'NAME="sdb" SIZE="4000787030016" ROTA="1" TYPE="disk" MODEL="WDC WD40EFRX" SERIAL="WD-1" WWN="" TRAN="sata"',
         'NAME="nvme0n1" SIZE="1000204886016" ROTA="0" TYPE="disk" MODEL="WDS100T3X0C" SERIAL="" WWN="" TRAN="nvme"',
         'NAME="sdc" SIZE="512110190592" ROTA="1" TYPE="disk" MODEL="USB Stick" SERIAL="" WWN="" TRAN="usb"',
         'NAME="zram0" SIZE="1042821120" ROTA="0" TYPE="disk" MODEL="" SERIAL="" WWN="" TRAN=""',
         'NAME="loop0" SIZE="1024" ROTA="0" TYPE="loop" MODEL="" SERIAL="" WWN="" TRAN=""',
         'NAME="sr0" SIZE="1073741312" ROTA="1" TYPE="rom" MODEL="DVD" SERIAL="" WWN="" TRAN="sata"'], Items),
    findall(N, member(disk(N, _), Items), [sda, sdb, nvme0n1, sdc]),
    Items = [disk(sda, A), disk(sdb, B), disk(nvme0n1, C), disk(sdc, D)],
    memberchk(media=ssd, A), memberchk(model='Samsung SSD 850 EVO 500GB', A), memberchk(serial='S21', A),
    memberchk(media=hdd, B), memberchk(rotational=true, B), \+ memberchk(wwn=_, B),
    memberchk(media=ssd, C), \+ memberchk(serial=_, C),
    \+ memberchk(media=_, D).                                % the rotational flag of USB bridges lies

% --- network ------------------------------------------------------------------------

t_coll_link(Line, Props) :-
    collector_linux_parse(nics, [Line], [nic(_, Props)]).

test_coll_nics_real_output :-
    t_coll_fx(nics, Lines),
    collector_linux_parse(nics, Lines, Items),
    memberchk(nic(lo, Lo), Items), memberchk(hints=[loopback], Lo), memberchk(mtu=65536, Lo),
    memberchk(state=unknown, Lo),
    memberchk(nic(eth0, Eth), Items),                        % "eth0@if223": the @peer is not part of the name
    memberchk(mac=_, Eth), memberchk(hints=[ether, veth], Eth), memberchk(state=up, Eth),
    memberchk(nic(tunl0, Tun), Items), memberchk(hints=[ipip, ipip], Tun).

test_coll_nics_wireguard_and_altname :-
    t_coll_link('5: wg0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1420 qdisc noqueue state UNKNOWN mode DEFAULT group default qlen 1000\\    link/none promiscuity 0 \\    wireguard addrgenmode none', P1),
    memberchk(hints=[none, wireguard], P1), \+ memberchk(mac=_, P1),
    t_coll_link('2: enp0s25: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc fq_codel state UP mode DEFAULT group default qlen 1000\\    link/ether 00:00:5e:00:53:01 brd ff:ff:ff:ff:ff:ff promiscuity 0 \\    altname enp0s25.alt', P2),
    memberchk(hints=[ether], P2), memberchk(mac='00:00:5e:00:53:01', P2).

test_coll_addrs_grouped_per_interface :-
    collector_linux_parse(addrs,
        ['1: lo    inet 127.0.0.1/8 scope host lo\\       valid_lft forever preferred_lft forever',
         '1: lo    inet6 ::1/128 scope host \\       valid_lft forever preferred_lft forever',
         '2: eth0    inet 192.0.2.5/24 brd 192.0.2.255 scope global eth0\\       valid_lft forever'], Items),
    Items = [nic(lo, [addresses=['127.0.0.1/8', '::1/128']]), nic(eth0, [addresses=['192.0.2.5/24']])].

test_coll_nic_speed_and_wireless :-
    collector_linux_parse(nic_speed, ['/sys/class/net/eth0/speed:1000', '/sys/class/net/wlan0/speed:-1'],
                          [nic(eth0, [speed_mbps=1000])]),
    collector_linux_parse(nic_wireless, ['/sys/class/net/wlan0/wireless'], [nic(wlan0, [wireless=true])]),
    collector_linux_parse(nic_wireless, [], []).

% --- kernel, filesystems, ZFS, containers --------------------------------------------

test_coll_modules :-
    collector_linux_parse(modules, ['Module                  Size  Used by', 'zfs  5226496  2',
                                    'wireguard  118784  0', 'kvm_intel  380928  0'], [host(kernel_modules, M)]),
    M = [kvm_intel, wireguard, zfs],
    \+ collector_linux_parse(modules, ['not a module list'], _).

test_coll_mounts_block_devices_only :-
    collector_linux_parse(mounts,
        ['proc /proc proc rw 0 0', '/dev/sda2 / ext4 rw,relatime 0 0', 'tmpfs /run tmpfs rw 0 0',
         '/dev/loop3 /snap/x squashfs ro 0 0', 'srv:/export /mnt nfs rw 0 0', 'tank/data /tank zfs rw 0 0',
         '/dev/sda1 /boot/efi vfat rw 0 0', '/dev/sdb1 /mnt/my\\040disk ext4 rw 0 0'], Items),
    findall(M, member(filesystem(M, _), Items), ['/', '/boot/efi', '/mnt/my disk']).

% one device mounted several times (Kubernetes volumes, bind mounts) is one filesystem
test_coll_mounts_one_filesystem_per_device :-
    collector_linux_parse(mounts,
        ['/dev/sda2 /var/lib/kubelet/pods/x/volume ext4 rw 0 0', '/dev/sda2 / ext4 rw 0 0',
         '/dev/sda2 /etc/hosts ext4 rw 0 0'], [filesystem(Name, P)]),
    Name == ('/'),
    memberchk(mountpoints=['/var/lib/kubelet/pods/x/volume', '/', '/etc/hosts'], P),
    memberchk(device='/dev/sda2', P), memberchk(fstype=ext4, P).

test_coll_df_and_zpool :-
    collector_linux_parse(df, ['Filesystem 1024-blocks Used Available Capacity Mounted on',
                               '/dev/sda2 1000 400 600 40% /', '/dev/sdb1 10 1 9 10% /mnt/my disk',
                               'garbage'], Items),
    memberchk(filesystem_usage('/', U), Items), memberchk(size_bytes=1024000, U), memberchk(used_bytes=409600, U),
    memberchk(filesystem_usage('/mnt/my disk', _), Items),
    collector_linux_parse(zpool, ['tank\t1992864825344\t122600636416\t1870264188928\tONLINE',
                                  'bad\t-\t-\t-\tUNAVAIL'], [pool(tank, P1), pool(bad, P2)]),
    memberchk(size_bytes=1992864825344, P1), memberchk(pool_state='ONLINE', P1),
    \+ memberchk(size_bytes=_, P2), memberchk(pool_state='UNAVAIL', P2).

test_coll_containers :-
    collector_linux_parse(docker, ['abc123|web|nginx:1.25|running', 'def456|db|postgres|exited'], Items),
    Items = [container('docker-web', P1), container('docker-db', _)],
    memberchk(runtime=docker, P1), memberchk(image='nginx:1.25', P1), memberchk(state=running, P1),
    collector_linux_parse(podman, ['x|y|z|created'], [container('podman-y', _)]),
    collector_linux_parse(nixos_container, ['web', 'db'], [container('nixos-container-web', _), _]),
    collector_linux_parse(docker, [], []).

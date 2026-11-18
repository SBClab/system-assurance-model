% FreeBSD and Darwin parsers on the FreeBSD fixture (tests/fixtures/freebsd-amd64-14.3,
% see tests/fixtures/README.md) and representative output. Run from the repository root.

t_colf_fx(Name, Lines) :-
    collector_fixture('tests/fixtures/freebsd-amd64-14.3', Name, result(_, Lines)).

test_colf_os_and_sysctl :-
    t_colf_fx(os_version, L1),
    collector_freebsd_parse(os_version, L1, Items1),
    memberchk(host(os_name, 'FreeBSD'), Items1), memberchk(host(os_version, '14.3-RELEASE-p15'), Items1),
    t_colf_fx(sysctl, L2),
    collector_freebsd_parse(sysctl, L2, [cpu(C), memory(M)]),
    memberchk(model='AMD Ryzen 7 2700 Eight-Core Processor', C),     % trailing blanks trimmed
    memberchk(architecture=amd64, C), memberchk(cores=8, C), memberchk(threads=16, C), memberchk(max_mhz=3193, C),
    memberchk(size_bytes=68581146624, M), memberchk(swap_bytes=0, M),
    memberchk(platform_data=json(['hw.realmem'=68719476736]), M).

test_colf_board_kenv :-
    t_colf_fx(board, Lines),
    collector_freebsd_parse(board, Lines, Items),
    memberchk(host(board_vendor, 'ASUSTeK COMPUTER INC.'), Items),
    memberchk(host(board_name, 'PRIME B450M-A'), Items),
    memberchk(host(board_serial, '0000000000'), Items),
    collector_freebsd_parse(board, [], []).

test_colf_pci :-
    t_colf_fx(pci, Lines),
    collector_freebsd_parse(pci, Lines, Items),
    memberchk(host(pci_devices, Devs), Items), length(Devs, N), N > 20,
    Devs = [json(D1)|_],
    memberchk(address=_, D1), memberchk(class_id=CI, D1), atom_length(CI, 4),
    memberchk(host(gpu_present, true), Items),                % the fixture has a display controller
    memberchk(host(gpus, Gpus), Items), Gpus \== [].

test_colf_pci_block_format :-
    collector_freebsd_parse(pci,
        ['hostb0@pci0:0:0:0:\tclass=0x060000 rev=0x00 hdr=0x00 vendor=0x8086 device=0x1237 subvendor=0x1af4 subdevice=0x1100',
         '    vendor     = ''Intel Corporation''', '    device     = ''440FX - 82441FX PMC [Natoma]''',
         '    class      = bridge', '    subclass   = HOST-PCI',
         'none1@pci0:0:2:0:\tclass=0x030000 rev=0x00 hdr=0x00 vendor=0x1234 device=0x1111 subvendor=0x1af4 subdevice=0x1100',
         '    vendor     = ''Bochs''', '    class      = display'], Items),
    memberchk(host(pci_devices, [json(A), json(B)]), Items),
    memberchk(address='pci0:0:0:0', A), memberchk(class='HOST-PCI', A), memberchk(class_id='0600', A),
    memberchk(vendor_id='8086', A), memberchk(device='440FX - 82441FX PMC [Natoma]', A),
    memberchk(class=display, B), memberchk(class_id='0300', B),
    memberchk(host(gpu_present, true), Items).

test_colf_disks :-
    t_colf_fx(disks, Lines),
    collector_freebsd_parse(disks, Lines, Items),
    Items = [disk(nda0, N), disk(ada0, A)],
    memberchk(capacity_bytes=2048408248320, N), memberchk(media=ssd, N), memberchk(transport=nvme, N),
    memberchk(model='KINGSTON SKC3000D2048G', N), memberchk(serial='SERIAL-NDA0', N),
    memberchk(media=hdd, A), memberchk(rotational=true, A), memberchk(capacity_bytes=8001563222016, A).

% rotationrate "unknown" is not a medium
test_colf_disk_rotation_unknown :-
    collector_freebsd_parse(disks, ['Geom name: da0', 'Providers:', '1. Name: da0',
                                    '   Mediasize: 1000204886016 (932G)', '   descr: Some Disk',
                                    '   rotationrate: unknown'], [disk(da0, P)]),
    \+ memberchk(media=_, P), \+ memberchk(rotational=_, P).

test_colf_ifconfig :-
    t_colf_fx(nics, Lines),
    collector_freebsd_parse(nics, Lines, Items),
    memberchk(nic(re0, Re), Items), memberchk(state=down, Re), memberchk(mac='00:00:5e:00:53:01', Re),
    memberchk(nic(ue0, Ue), Items), memberchk(state=up, Ue), memberchk(speed_mbps=2500, Ue),
    memberchk(addresses=['192.0.2.10/24', 'fe80::200:5eff:fe00:5302/64', '2001:db8::10/64'], Ue).


test_colf_ifconfig_hints :-
    t_colf_fx(nics, Lines),
    collector_freebsd_parse(nics, Lines, Items),
    memberchk(nic(lo0, Lo), Items), memberchk(hints=H1, Lo), memberchk(loopback, H1),
    memberchk(nic(e0a_web, E), Items), memberchk(hints=H2, E), memberchk(epair, H2), memberchk(speed_mbps=10000, E),
    memberchk(nic(tap0, T), Items), memberchk(hints=H3, T), memberchk(tap, H3),
    memberchk(nic(wlan0, W), Items), memberchk(hints=H4, W), memberchk(wlan, H4), memberchk(state=up, W),
    memberchk(nic(bridge0, B), Items), memberchk(hints=H5, B), memberchk(bridge, H5).

test_colf_modules_jails_mounts :-
    t_colf_fx(modules, L1),
    collector_freebsd_parse(modules, L1, [host(kernel_modules, Ms)]), memberchk(kernel, Ms),
    \+ ( member(M, Ms), atom_concat(_, '.ko', M) ),
    t_colf_fx(jails, L2),
    collector_freebsd_parse(jails, L2, [container('jail-web', J), container('jail-db', _)]),
    memberchk(runtime=jail, J), memberchk(path='/usr/local/jails/web', J), memberchk(state=running, J),
    t_colf_fx(mounts, L3),
    collector_freebsd_parse(mounts, L3, Fs),
    % block devices only (no zfs, devfs, procfs); /dev/ada0p3 mounted twice is one filesystem
    findall(Mnt, member(filesystem(Mnt, _), Fs), ['/', '/fast', '/tmp']).

test_colf_mounts_jails_on_one_device :-
    t_colf_fx(mounts, L3),
    collector_freebsd_parse(mounts, L3, Fs),
    memberchk(filesystem('/', P), Fs),
    memberchk(mountpoints=['/', '/jail/web-data'], P),
    \+ memberchk(filesystem('/tank', _), Fs),
    \+ memberchk(filesystem('/proc', _), Fs).

test_colf_zpool_fixture :-
    t_colf_fx(zpool, Lines),
    collector_freebsd_parse(zpool, Lines, [pool(tank, P1), pool(scratch, P2)]),
    memberchk(pool_state='ONLINE', P1), memberchk(pool_state='DEGRADED', P2).

% --- macOS ------------------------------------------------------------------------------

test_cold_sw_vers_and_ports :-
    collector_darwin_parse(sw_vers, ['ProductName:\t\tmacOS', 'ProductVersion:\t\t26.1', 'BuildVersion:\t\t25B78'], Items),
    memberchk(host(os_name, macOS), Items), memberchk(host(os_version, '26.1'), Items),
    memberchk(host(os_build, '25B78'), Items),
    collector_darwin_parse(ports, ['Hardware Port: Ethernet', 'Device: en5', 'Ethernet Address: 00:00:5e:00:53:09', '',
                                   'Hardware Port: Wi-Fi', 'Device: en0', 'Ethernet Address: 00:00:5e:00:53:0a'],
                           [nic(en0, [wireless=true])]).

test_cold_sysctl :-
    collector_darwin_parse(sysctl, ['hw.model: Mac14,5', 'hw.machine: arm64',
                                    'machdep.cpu.brand_string: Apple M2 Max', 'hw.physicalcpu: 12',
                                    'hw.logicalcpu: 12', 'hw.memsize: 68719476736'], [cpu(C), memory(M)|Host]),
    memberchk(model='Apple M2 Max', C), memberchk(cores=12, C), memberchk(architecture=arm64, C),
    memberchk(size_bytes=68719476736, M), memberchk(host(system_product, 'Mac14,5'), Host).

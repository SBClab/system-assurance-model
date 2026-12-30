# Deployment of the observer

Files to run the observer (issue #18, specification: [docs/security/remote-observer.md](../docs/security/remote-observer.md)) on Debian and derivatives, NixOS and FreeBSD. **Not tested yet**: the files follow the specification; every point marked "to verify" needs a real host (see the end).

Two programs, built per host by `make collect` with the configuration embedded, run as two users:

| Program | User | Has | Has not |
|---|---|---|---|
| `sam-collect --telemetry --spool DIR` (sam-observe) | `sam-observe` / `sam_observe` | read access to the disks | network, token, signing key |
| `sam-publish --spool DIR --state DIR --token FILE --key FILE` | `sam-publish` / `sam_publish` | network to the git server, token, signing key | disks, capabilities |

## Layout

```text
deploy/
├── README.md                    this file
├── systemd/                     Debian, Ubuntu and NixOS: shared units (one source of truth)
│   ├── sam-observe.service      oneshot, no network, CAP_SYS_RAWIO, read-only disk devices; starts sam-publish on success
│   ├── sam-publish.service      oneshot, network to the listed addresses, LoadCredential= for token and key
│   ├── sam-observe.timer        every 5 minutes, fixed per-host offset up to 240 s, persistent
│   ├── sam-publish.service.d/
│   │   └── server.conf.example  IPAddressAllow= of the git server and the name server (edit, install as server.conf)
│   ├── sysusers.conf            users sam-observe, sam-publish; groups sam-spool and sam-disk
│   ├── 99-sam-observe.rules     udev: the NVMe controller readable (0640) for the group sam-disk, only sam-observe is in it
│   └── check-security.sh        CI gate: systemd-analyze security --offline --threshold (needs systemd >= 250)
├── debian/
│   ├── install.sh               installs programs, units, users; DESTDIR= stages without changing the host
│   └── apparmor-local-ssh-keygen  local rules for the AppArmor profile of ssh-keygen (Ubuntu and derivatives only)
├── nixos/
│   ├── package.nix              derivation: make collect with the host configuration and the store paths of every tool
│   └── sam-observer.nix         module: options, users, units from the package, address list
└── freebsd/
    ├── install.sh               users, directories, programs, devfs rules, crontabs
    ├── devfs.rules              the group sam_observe gets read-write access to xpt0, pass* and nvme*: root-equivalent on the disks
    ├── crontab.sam_observe      lockf -t 0 sam-collect every 5 minutes
    ├── crontab.sam_publish      lockf -t 0 sam-publish, offset by 2 minutes
    └── pf.conf.sam              pf rules by user: sam_observe has no network, sam_publish only the server
```

## Per host, on every OS

1. **Build the binaries** for the host (on a build machine of the same OS and architecture):
   ```sh
   make collect OBSERVER_HOST_ID=host:NAME OBSERVER_URL=https://git.example.org/ORG/sam-SYSTEM-observations.git \
        OBSERVER_PIN='sha256//BASE64' OBSERVER_CA=ca.pem
   ```
   gives `build/sam-collect` and `build/sam-publish` (`sam-collect --version` shows the configuration). The pin is the SHA-256 of the server's public key, from the key file (`openssl pkey -in server.key -pubout -outform der | openssl dgst -sha256 -binary | openssl enc -base64`) or from the live server (`openssl s_client -connect HOST:443 -servername HOST </dev/null | openssl x509 -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | openssl enc -base64`), written as `sha256//BASE64`. With Let's Encrypt the key must stay the same across renewals (a fixed key and `certbot certonly --csr`, or a reused key), otherwise the pin breaks every 60 to 90 days. Several pins separated by `;` allow a key change: add the pin of a standby key before it is used.
2. **Signing key**, one per host: `ssh-keygen -t ed25519 -N '' -C host:NAME -f signing-key` (as root, on the host or elsewhere). Add the public key to the `allowed_signers` of the system repository (`host:NAME namespaces="git" ssh-ed25519 AAAA...`). The private key never leaves the host.
3. **Token**: a Forgejo token with write access to the observations repository only, one per host; one line of letters, digits and `. _ -`. Branch protection of `obs/<label>`: no force-push, no delete.
4. **Install** with the script of the OS, then put the two secrets in place:

| OS | Install | Secrets (root, mode 0600; FreeBSD: owner `sam_publish`, 0400) | Start |
|---|---|---|---|
| Debian, Ubuntu | `deploy/debian/install.sh build` | `/etc/sam/token`, `/etc/sam/signing-key` | `systemctl enable --now sam-observe.timer` |
| NixOS | module `services.sam-observer` | the same paths, provisioned outside the store (agenix, sops) | `nixos-rebuild switch` |
| FreeBSD | `deploy/freebsd/install.sh build` | `/usr/local/etc/sam/token`, `/usr/local/etc/sam/signing-key` | cron starts the jobs; add the `pf.conf.sam` rules |

## Variants

- **Debian 12, Ubuntu 22.04 and newer:** systemd 249+ (`OnSuccess=`), 250+ for `check-security.sh`. On an older systemd, drop `OnSuccess=` and give `sam-publish.service` its own timer a few minutes after `sam-observe`.
- **Ubuntu and derivatives (AppArmor):** `install.sh` installs `apparmor-local-ssh-keygen` when `/etc/apparmor.d/local` exists. Debian has no profile for ssh-keygen. riscv64 (Bianbu): see the note in the specification.
- **Name resolution:** `sam-publish` is confined to the addresses in `server.conf`. A name server that is not listed (a resolver on another address, or a change of the `/etc/resolv.conf`) breaks the push: the run fails and logs it.
- **NixOS:** the units are the ones of `deploy/systemd`, with `/usr/libexec/sam` replaced by the store path; the module adds users, the timer and the addresses. `prologUtilities` must be supplied (not in nixpkgs).
- **32-bit hosts (armv7):** the observer builds there but issue #22 (integer limit) is open; no deployment tested.
- **FreeBSD:** weaker isolation than systemd (no namespace, no capabilities, no `MemoryDenyWriteExecute`): `pf` by user stands in for `PrivateNetwork=`. Jails are not used.

## Rotation and decommissioning

- **Signing key:** generate a new key, add its public key to `allowed_signers` (the old one stays), replace `signing-key` on the host, remove the old line when the new key's first commit was accepted (`sam-verify`).
- **Token:** create a new token, replace the file, delete the old token in Forgejo.
- **Pin or CA change:** build and install new binaries with both pins (separated by `;`), then the new key only.
- **Decommission:** disable the timer (`systemctl disable --now sam-observe.timer`; FreeBSD: `crontab -r -u sam_observe` and `sam_publish`), delete the token in Forgejo, remove the host's key from `allowed_signers`; its branch stays as history.

## To verify on real hosts

These are the open points of the ticket's deployment boxes; none of the files was run.

- NVMe SMART inside the sandbox: whether `char-nvme rw` or `CAP_SYS_ADMIN` is needed on top of the `sam-disk` group and the udev rule (outside the sandbox, as `sam-observe`, `smartctl` works on `k1` once the node is readable). SATA and SCSI disks (`/dev/sd*`): the ACL rule of `99-sam-observe.rules` (`setfacl -m g:sam-disk:r`) is untested.
- `MemoryDenyWriteExecute=yes` with the gplc binaries.
- The exposure score of both units, then `SAM_SCORE_MAX` of `check-security.sh` and the CI step (not yet in `.forgejo/workflows`).
- `sam-publish` through `IPAddressAllow=` with `systemd-resolved` and with a plain resolver.
- AppArmor rules (path of the credentials directory, the temporary directory).
- FreeBSD: `lockf` and the crontab user files, the `pf` user rules.
- NixOS: the build (`prologUtilities`, the `.git`-less engine revision), the `systemd.packages` units and the timer.

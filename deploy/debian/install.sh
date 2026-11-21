#!/bin/sh
# Install the observer on Debian, Ubuntu and derivatives (systemd). Run as root.
#
#   deploy/debian/install.sh BINDIR            BINDIR holds sam-collect and sam-publish,
#                                              built for this host (make collect OBSERVER_URL=...)
#   DESTDIR=/stage deploy/debian/install.sh BINDIR   stage the files, change nothing on the host
#
# It installs files and creates the users. It does not enable the timer: first put the
# credentials in place (deploy/README.md), then `systemctl enable --now sam-observe.timer`.
set -eu

[ $# -eq 1 ] || { echo "usage: $0 BINDIR" >&2; exit 2; }
bin=$1
here=$(cd "$(dirname "$0")" && pwd)
sd="$here/../systemd"
d=${DESTDIR:-}
for f in sam-collect sam-publish; do [ -x "$bin/$f" ] || { echo "$bin/$f: not found" >&2; exit 2; }; done

# programs: root-owned, nobody can change them
install -d -m 0755 -o root -g root "$d/usr/libexec/sam"
install -m 0555 -o root -g root "$bin/sam-collect" "$bin/sam-publish" "$d/usr/libexec/sam/"

# units and users
install -d -m 0755 "$d/etc/systemd/system" "$d/usr/lib/sysusers.d"
install -m 0644 "$sd/sam-observe.service" "$sd/sam-publish.service" "$sd/sam-observe.timer" "$d/etc/systemd/system/"
install -m 0644 "$sd/sysusers.conf" "$d/usr/lib/sysusers.d/sam.conf"
install -d -m 0755 "$d/etc/udev/rules.d"
install -m 0644 "$sd/99-sam-observe.rules" "$d/etc/udev/rules.d/99-sam-observe.rules"

# credentials directory: root only (LoadCredential= reads it as root)
install -d -m 0700 -o root -g root "$d/etc/sam"

# the address drop-in: an example, to be edited
install -d -m 0755 "$d/etc/systemd/system/sam-publish.service.d"
[ -e "$d/etc/systemd/system/sam-publish.service.d/server.conf" ] ||
  install -m 0644 "$sd/sam-publish.service.d/server.conf.example" "$d/etc/systemd/system/sam-publish.service.d/server.conf"

# Ubuntu and derivatives: AppArmor confines ssh-keygen
if [ -d "$d/etc/apparmor.d/local" ] && [ ! -e "$d/etc/apparmor.d/local/ssh-keygen" ]; then
  install -m 0644 "$here/apparmor-local-ssh-keygen" "$d/etc/apparmor.d/local/ssh-keygen"
  echo "installed /etc/apparmor.d/local/ssh-keygen; load it: apparmor_parser -r /etc/apparmor.d/ssh-keygen"
fi

if [ -z "$d" ]; then
  systemd-sysusers /usr/lib/sysusers.d/sam.conf
  udevadm control --reload && udevadm trigger --subsystem-match=nvme
  systemctl daemon-reload
  cat <<MSG
next:
  1. edit /etc/systemd/system/sam-publish.service.d/server.conf (git server and name server addresses)
  2. put the token in /etc/sam/token and the signing key in /etc/sam/signing-key (mode 0600, root)
  3. systemctl enable --now sam-observe.timer
MSG
fi

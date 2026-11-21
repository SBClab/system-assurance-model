#!/bin/sh
# Install the observer on FreeBSD. Run as root.
#
#   deploy/freebsd/install.sh BINDIR     BINDIR holds sam-collect and sam-publish for this host
#
# Creates the users and directories, installs the programs, devfs rules and crontabs.
# Not done here (it needs your values): the pf rules, the credentials (deploy/README.md).
set -eu

[ $# -eq 1 ] || { echo "usage: $0 BINDIR" >&2; exit 2; }
bin=$1
here=$(cd "$(dirname "$0")" && pwd)
for f in sam-collect sam-publish; do [ -x "$bin/$f" ] || { echo "$bin/$f: not found" >&2; exit 2; }; done

# groups and users: no login, no home. sam_spool lets sam_publish read what sam_observe writes.
for g in sam_spool sam_observe sam_publish; do
  pw groupshow $g >/dev/null 2>&1 || pw groupadd $g
done
pw usershow sam_observe >/dev/null 2>&1 || pw useradd sam_observe -g sam_observe -d /nonexistent -s /usr/sbin/nologin -c "sam-observe - hardware telemetry"
pw usershow sam_publish >/dev/null 2>&1 || pw useradd sam_publish -g sam_publish -G sam_spool -d /nonexistent -s /usr/sbin/nologin -c "sam-publish - pushes the snapshot"

# programs: root-owned
install -d -m 0755 -o root -g wheel /usr/local/libexec/sam
install -m 0555 -o root -g wheel "$bin/sam-collect" "$bin/sam-publish" /usr/local/libexec/sam/

# state: files created in the spool inherit its group (FreeBSD), so sam_publish can read them
install -d -m 0755 -o root -g wheel /var/db/sam
install -d -m 0750 -o sam_observe -g sam_spool /var/db/sam/spool
install -d -m 0700 -o sam_publish -g sam_publish /var/db/sam/repo

# credentials directory
install -d -m 0750 -o root -g sam_publish /usr/local/etc/sam

# devfs: read access to the disk nodes for the group sam_observe only
if ! grep -q devfsrules_sam /etc/devfs.rules 2>/dev/null; then
  cat "$here/devfs.rules" >> /etc/devfs.rules
fi
sysrc devfs_system_ruleset="devfsrules_sam"
service devfs restart

# the two jobs, one crontab per user
crontab -u sam_observe "$here/crontab.sam_observe"
crontab -u sam_publish "$here/crontab.sam_publish"

cat <<MSG
next:
  1. put the token in /usr/local/etc/sam/token and the signing key in /usr/local/etc/sam/signing-key
     (owner sam_publish, mode 0400)
  2. add the rules of $here/pf.conf.sam to /etc/pf.conf (edit the addresses) and reload pf
MSG

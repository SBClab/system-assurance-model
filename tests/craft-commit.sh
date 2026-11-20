#!/bin/sh
# Test helper (tests/test_verify.pl): a signed commit on branch obs/<label> of a bare
# repository, with whatever tree the test needs, to exercise the engine's checks. Not
# part of the product: sam-publish never writes such commits.
#
#   craft-commit.sh GITDIR LABEL DIRLABEL RECORD SNAPSHOT EXTRA|- KEY PARENT|-
#
# The tree is observations/DIRLABEL/{commit.json=RECORD,snapshot.json=SNAPSHOT} and, with
# EXTRA, a top-level extra.txt. Signed with the SSH key KEY (gpg.format=ssh). TMPDIR must
# name a directory the signing may write to. Prints the commit id; the branch points to it.
set -e
g="git --git-dir=$1"
r=$($g hash-object -w "$4")
s=$($g hash-object -w "$5")
t1=$(printf '100644 blob %s\tcommit.json\n100644 blob %s\tsnapshot.json\n' "$r" "$s" | $g mktree)
t2=$(printf '040000 tree %s\t%s\n' "$t1" "$3" | $g mktree)
if [ "$6" != "-" ]; then
  e=$($g hash-object -w "$6")
  top=$(printf '040000 tree %s\tobservations\n100644 blob %s\textra.txt\n' "$t2" "$e" | $g mktree)
else
  top=$(printf '040000 tree %s\tobservations\n' "$t2" | $g mktree)
fi
if [ "$8" != "-" ]; then parent="-p $8"; else parent=""; fi
c=$($g -c gpg.format=ssh -c gpg.ssh.program=/usr/bin/ssh-keygen -c user.signingKey="$7" \
       -c user.name=test -c user.email=test@example.invalid commit-tree -S "$top" $parent -m crafted)
$g update-ref "refs/heads/obs/$2" "$c"
echo "$c"

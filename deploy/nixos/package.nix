# The observer for one NixOS host (issue #18): sam-collect and sam-publish built by
# `make collect` with the configuration of the host embedded and the store paths of every
# program the observer runs (no PATH lookup, no fallback). The units of deploy/systemd are
# installed with /usr/libexec/sam replaced by the store path.
#
# prologUtilities: a derivation with lib/gprolog/libpltoolbox-Linux.a and libplregexp-Linux.a
# (https://github.com/CodiePP/prolog-utilities, ./make.sh pl_toolbox pl_regexp). Not in nixpkgs.
{ lib, stdenv, gprolog, git, coreutils, util-linux, pciutils, iproute2, kmod, smartmontools
, openssh, zfs, withZfs ? false
, prologUtilities
, hostId, repositoryUrl, pin, caFile
}:

stdenv.mkDerivation {
  pname = "sam-observer";
  version = "0";
  src = lib.cleanSource ../..;
  nativeBuildInputs = [ gprolog git ];

  # git writes the engine revision into the binary; a source without .git builds as "unknown, modified"
  buildPhase = ''
    runHook preBuild
    make collect \
      PLLIB=${prologUtilities}/lib/gprolog \
      OBSERVER_HOST_ID='${hostId}' \
      OBSERVER_URL='${repositoryUrl}' \
      OBSERVER_PIN='${pin}' \
      OBSERVER_CA='${caFile}' \
      OBSERVER_BINARIES='uname=${coreutils}/bin/uname date=${coreutils}/bin/date df=${coreutils}/bin/df lscpu=${util-linux}/bin/lscpu lsblk=${util-linux}/bin/lsblk lspci=${pciutils}/bin/lspci ip=${iproute2}/bin/ip lsmod=${kmod}/bin/lsmod smartctl=${smartmontools}/sbin/smartctl git=${git}/bin/git ssh-keygen=${openssh}/bin/ssh-keygen${lib.optionalString withZfs " zpool=${zfs}/bin/zpool"}'
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -D -m 0555 build/sam-collect $out/libexec/sam/sam-collect
    install -D -m 0555 build/sam-publish $out/libexec/sam/sam-publish
    for u in sam-observe.service sam-publish.service sam-observe.timer; do
      install -D -m 0644 deploy/systemd/$u $out/lib/systemd/system/$u
    done
    substituteInPlace $out/lib/systemd/system/sam-observe.service --replace-fail /usr/libexec/sam $out/libexec/sam
    substituteInPlace $out/lib/systemd/system/sam-publish.service --replace-fail /usr/libexec/sam $out/libexec/sam
    runHook postInstall
  '';

  meta.description = "sam observer: hardware telemetry pushed as signed git commits";
}

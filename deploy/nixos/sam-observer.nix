# NixOS module for the observer (issue #18). Import it and set the options:
#
#   imports = [ ./deploy/nixos/sam-observer.nix ];
#   services.sam-observer = {
#     enable = true;
#     prologUtilities = <derivation>;
#     hostId = "host:node-03";
#     repositoryUrl = "https://code.example.org/org/sam-prod-observations.git";
#     pin = "sha256//BASE64";
#     caFile = ./ca.pem;
#     serverAddresses = [ "192.0.2.10" "127.0.0.53" ];   # the git server and the name server
#   };
#
# The token and the signing key are secrets: provision them outside the Nix store to
# /etc/sam/token and /etc/sam/signing-key (mode 0600, root), for example with agenix
# (age.secrets.NAME.path = "/etc/sam/token"). The units read them with LoadCredential=.
{ config, lib, pkgs, ... }:
let
  cfg = config.services.sam-observer;
  package = pkgs.callPackage ./package.nix {
    inherit (cfg) prologUtilities hostId repositoryUrl pin caFile;
    withZfs = cfg.withZfs;
  };
in
{
  options.services.sam-observer = {
    enable = lib.mkEnableOption "the sam observer (sam-observe and sam-publish)";
    prologUtilities = lib.mkOption { type = lib.types.package; description = "libpltoolbox and libplregexp of prolog-utilities"; };
    hostId = lib.mkOption { type = lib.types.str; example = "host:node-03"; };
    repositoryUrl = lib.mkOption { type = lib.types.str; description = "https:// URL of the observations repository"; };
    pin = lib.mkOption { type = lib.types.str; example = "sha256//BASE64"; description = "pinned public key of the server (curl format; several separated by ;)"; };
    caFile = lib.mkOption { type = lib.types.path; description = "PEM bundle that signs the server certificate. Give a path literal (./ca.pem), not a string: only a path literal is copied into the store, and the build sandbox cannot read \"/etc/nixos/ca.pem\"."; };
    serverAddresses = lib.mkOption { type = lib.types.listOf lib.types.str; description = "addresses sam-publish may reach: git server and name server"; };
    withZfs = lib.mkOption { type = lib.types.bool; default = false; description = "also run zpool (read-only)"; };
  };

  config = lib.mkIf cfg.enable {
    users.groups.sam-spool = { };
    users.groups.sam-disk = { };
    users.groups.sam-publish = { };
    users.users.sam-observe = { isSystemUser = true; group = "sam-spool"; extraGroups = [ "sam-disk" ]; description = "sam-observe - hardware telemetry"; };
    users.users.sam-publish = { isSystemUser = true; group = "sam-publish"; description = "sam-publish - pushes the snapshot"; };

    # read access to the NVMe controller and the SATA/SCSI disks for the group sam-disk
    # (deploy/systemd/99-sam-observe.rules); setfacl has no /usr/bin on NixOS
    services.udev.extraRules = builtins.replaceStrings [ "/usr/bin/setfacl" ] [ "${pkgs.acl}/bin/setfacl" ]
      (builtins.readFile ../systemd/99-sam-observe.rules);

    systemd.packages = [ package ];
    systemd.timers.sam-observe.wantedBy = [ "timers.target" ];
    systemd.services.sam-publish.serviceConfig.IPAddressAllow = cfg.serverAddresses;
  };
}

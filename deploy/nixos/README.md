# NixOS deployment of the observer

| File | Content |
|---|---|
| `sam-observer.nix` | Module `services.sam-observer`: options, users, the units of `deploy/systemd`, the address list |
| `package.nix` | Derivation: `make collect` with the host configuration embedded and the store path of every tool the observer runs |

The general procedure (signing key, token, `allowed_signers`, rotation) is in [../README.md](../README.md). This page covers what is specific to NixOS: where `prologUtilities` comes from.

## prologUtilities

`package.nix` links `sam-collect` and `sam-publish` against two GNU Prolog archives of [prolog-utilities](https://github.com/CodiePP/prolog-utilities), which is not in nixpkgs:

- `lib/gprolog/libpltoolbox-Linux.a`
- `lib/gprolog/libplregexp-Linux.a`

The option `services.sam-observer.prologUtilities` takes a derivation with those two files under `lib/gprolog`.

### Build only the GNU Prolog archives

The observer does not use SWI-Prolog. Do **not** run `ci/build.sh` or `./make.sh` for it: they also build the SWI-Prolog foreign libraries, which need SWI headers and a C compiler that accepts the SWI-Prolog header. With GCC 14 or newer (the default on current NixOS) `pl_toolbox/src/lowlevelroutines.c` fails with `-Wincompatible-pointer-types` on `PL_register_foreign`: the header declares `pl_function_t` with an empty parameter list, and the compiler treats that as an error.

The archives are separate make targets that need only `gplc`:

```sh
make -C pl_toolbox libpltoolbox-Linux.a
make -C pl_regexp  libplregexp-Linux.a
```

### The derivation

Keep this file in your NixOS configuration (the source path belongs to your machine, not to this repository). Replace the path with your checkout of prolog-utilities:

```nix
# prolog-utilities.nix
{ stdenv, lib, gprolog }:
stdenv.mkDerivation {
  pname = "prolog-utilities";
  version = "0";
  src = lib.cleanSource /path/to/prolog-utilities.git;
  nativeBuildInputs = [ gprolog ];
  buildPhase = ''
    make -C pl_toolbox libpltoolbox-Linux.a
    make -C pl_regexp  libplregexp-Linux.a
  '';
  installPhase = ''
    install -D -m 0444 pl_toolbox/libpltoolbox-Linux.a $out/lib/gprolog/libpltoolbox-Linux.a
    install -D -m 0444 pl_regexp/libplregexp-Linux.a   $out/lib/gprolog/libplregexp-Linux.a
  '';
}
```

Use it in the host configuration:

```nix
{ pkgs, ... }: {
  imports = [ /path/to/system-assurance-model/deploy/nixos/sam-observer.nix ];
  services.sam-observer = {
    enable = true;
    prologUtilities = pkgs.callPackage ./prolog-utilities.nix { };
    hostId = "host:node-03";
    # repositoryUrl, pin, caFile, serverAddresses: see sam-observer.nix
  };
}
```

### Notes

- **One `gprolog`.** The archives and `package.nix` must be built with the same `gprolog` from the same `pkgs`. `callPackage` as above does that. Archives built elsewhere (another GNU Prolog version, another architecture) do not link.
- **Absolute source paths need classic evaluation.** `lib.cleanSource /path/...` is refused by flake pure evaluation. In a flake, make the checkout an input (`path:/path/to/prolog-utilities.git`, or `git+file:` which only sees committed files).
- **The archive name carries the OS:** `Linux` here (`uname -s`). The Makefile of this repository looks for `libpltoolbox-$(uname -s).a`, so the file names must not change.
- **Test the derivation alone** before the observer:
  ```sh
  nix-build -E 'with import <nixpkgs> {}; callPackage ./prolog-utilities.nix {}'
  ls result/lib/gprolog
  ```
- **Status:** the build steps are untested on NixOS. If `gp-regexp-c.gpo` fails with a similar pointer-type or C-standard error, add `-std=gnu17` to `GP_CFLAGS` in `mk/common.mk` of prolog-utilities.

## caFile: a path literal, not a string

`make collect` runs in the Nix build sandbox, which cannot see `/etc/nixos`. Only a **path literal** is copied into the store when the configuration is evaluated:

```nix
services.sam-observer.caFile = ./observer-ca.pem;               # next to configuration.nix: works
services.sam-observer.caFile = /etc/nixos/observer-ca.pem;      # path literal, no quotes: works
services.sam-observer.caFile = "/etc/nixos/observer-ca.pem";    # string: fails
```

The string form fails the build with:

```text
embed_observer_config: cannot read the CA file /etc/nixos/observer-ca.pem
embed_observer_config: ca_bundle is missing
```

The error names the original path, not a store path, which is how to recognise it. In a flake, the file must also be tracked by git (`git add observer-ca.pem`). The CA certificate is public, so having it in the store is fine; this does not apply to the token and the signing key.

## Secrets

The token and the signing key stay outside the Nix store: `/etc/sam/token` and `/etc/sam/signing-key`, mode 0600, root (for example with agenix or sops). The units read them with `LoadCredential=`.

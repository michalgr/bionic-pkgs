# pkgs/default.nix
# Entrypoint coordinating shared upstream sources, build-machine tools, and Android target packages.
#
# Reading order:
#   1. ./sources  - Platform-independent upstream tarballs shared across build and Android scopes
#   2. ./build    - Native build-machine derivations and host builders (evaluated with hostPkgs/buildPackages)
#   3. ./android  - Android (Bionic libc) target packages, diagnostics, and bundles (evaluated with targetPkgs)

{
  mkSources = import ./sources;
  mkBuildPkgs = import ./build;
  mkAndroidPkgs = import ./android;
}

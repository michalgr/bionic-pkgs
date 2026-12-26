# pkgs/sources/default.nix
# Platform-independent upstream source metadata shared between build-machine and Android derivations.

{ fetchurl }:

{
  llvm = import ./llvm.nix { inherit fetchurl; };
  ncurses = import ./ncurses.nix { inherit fetchurl; };
}

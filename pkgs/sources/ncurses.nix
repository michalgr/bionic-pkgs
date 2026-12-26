# pkgs/sources/ncurses.nix
# Source derivation for ncurses 6.6 release tarball.

{ fetchurl }:

rec {
  version = "6.6";
  src = fetchurl {
    urls = [
      "https://invisible-island.net/archives/ncurses/ncurses-${version}.tar.gz"
      "https://invisible-mirror.net/archives/ncurses/ncurses-${version}.tar.gz"
    ];
    hash = "sha256-NVtMu+2ICwOBoExGYXt2VuNiWF1S6c+Epn4gCbdJ/xE=";
  };
}

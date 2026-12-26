# pkgs/build/ncurses-tic/default.nix
# Native host `tic` compiled with --disable-mixed-case and --enable-symlinks so cross-compiled
# target ncurses always generates hex-encoded terminfo subdirectories (e.g. `76/vt100`)
# identically across Linux and case-insensitive macOS (APFS) hosts.

{
  lib,
  stdenv,
  sources,
}:

stdenv.mkDerivation {
  pname = "ncurses-tic-native";
  inherit (sources.ncurses) version src;

  configureFlags = [
    "--disable-mixed-case"
    "--enable-symlinks"
    "--without-shared"
    "--without-debug"
    "--without-cxx"
    "--without-cxx-binding"
    "--without-ada"
    "--without-manpages"
    "--without-tests"
    "--without-gpm"
    "--disable-db-install"
  ];

  enableParallelBuilding = true;
  doCheck = false;

  installPhase = ''
    runHook preInstall
    if grep -q '#define MIXEDCASE_FILENAMES 1' include/ncurses_cfg.h; then
      echo "ERROR: native tic compiled with MIXEDCASE_FILENAMES=1; expected 0" >&2
      exit 1
    fi
    install -Dm755 progs/tic "$out/bin/tic"
    runHook postInstall
  '';

  meta = {
    description = "Native host terminfo compiler (tic) with hex-encoded terminfo layout";
    homepage = "https://www.gnu.org/software/ncurses/";
    license = lib.licenses.mit;
    platforms = lib.platforms.unix;
    maintainers = [ ];
  };
}

# pkgs/libs/ncurses/default.nix
# Terminal handling library (ncurses) and terminfo database for Android (Bionic libc).
#
# Builds a self-contained native host `tic` and target `libncursesw` both configured with
# `--disable-mixed-case` so hex-encoded terminfo directories (e.g. `76/vt100`) are produced
# and read identically across Linux and case-insensitive macOS (APFS) hosts.
# See docs/bionic-porting-guide.md for detailed cross-compilation rationale.

{
  lib,
  stdenv,
  fetchurl,
  buildPackages,
  pkg-config,
}:

let
  version = "6.6";

  src = fetchurl {
    urls = [
      "https://invisible-island.net/archives/ncurses/ncurses-${version}.tar.gz"
      "https://invisible-mirror.net/archives/ncurses/ncurses-${version}.tar.gz"
    ];
    hash = "sha256-NVtMu+2ICwOBoExGYXt2VuNiWF1S6c+Epn4gCbdJ/xE=";
  };

  # Native host `tic` compiled from the exact same source tarball with --disable-mixed-case
  # and --enable-symlinks so `make install.data` always generates hex-encoded terminfo
  # subdirectories with symlink aliases regardless of build host filesystem case sensitivity.
  buildTic = buildPackages.stdenv.mkDerivation {
    pname = "ncurses-tic-native";
    inherit version src;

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
  };
in
stdenv.mkDerivation {
  pname = "ncurses";
  inherit version src;

  outputs = [
    "out"
    "dev"
  ];
  setOutputFlags = false;

  nativeBuildInputs = [
    pkg-config
    buildTic
  ];

  # Prepend <stdbool.h> because curses.h.in emits `typedef @cf_cv_type_of_bool@ NCURSES_BOOL;`
  # before its own <stdbool.h> include; with cf_cv_type_of_bool=bool, C99/C11 consumers need
  # `bool` defined beforehand.
  postPatch = ''
    sed -i '1i #include <stdbool.h>' include/curses.h.in
  '';

  # Bionic & Cross-Host Porting Notes:
  # 1. --disable-mixed-case: Forces LEAF_FMT="./%02x" (hex subdirectories such as 76/vt100)
  #    matching buildTic on both Linux and case-insensitive macOS APFS hosts.
  # 2. LDFLAGS=-Wl,--undefined-version: lld 17+ defaults to --no-undefined-version, which
  #    rejects absent symbols listed in ncurses's version script.
  # 3. cf_cv_type_of_bool=bool: Prevents ncurses from defining `bool` as `unsigned char`.
  configureFlags = [
    "--libdir=${placeholder "out"}/lib"
    "--includedir=${placeholder "dev"}/include"
    "--bindir=${placeholder "dev"}/bin"
    "--with-pkg-config-libdir=${placeholder "dev"}/lib/pkgconfig"
    "--with-shared"
    "--without-normal"
    "--without-debug"
    "--without-cxx"
    "--without-cxx-binding"
    "--without-ada"
    "--without-manpages"
    "--without-tests"
    "--without-gpm"
    "--enable-widec"
    "--enable-pc-files"
    "--enable-symlinks"
    "--disable-stripping"
    "--with-versioned-syms"
    "--disable-mixed-case"
    "--with-build-cc=${buildPackages.stdenv.cc}/bin/${buildPackages.stdenv.cc.targetPrefix}cc"
    "LDFLAGS=-Wl,--undefined-version"
    "cf_cv_type_of_bool=bool"
  ];

  enableParallelBuilding = true;
  doCheck = false;

  postInstall = ''
    # Include-path compatibility symlinks for consumers using <ncursesw/*.h> or <ncurses/*.h>
    ln -sfn . "$dev/include/ncursesw"
    ln -sfn . "$dev/include/ncurses"

    # Config-script aliases
    ln -sfn ncursesw6-config "$dev/bin/ncurses6-config"
    ln -sfn ncursesw6-config "$dev/bin/ncurses-config"

    # Non-wide and libtinfo shared-library & pkg-config compatibility symlinks
    for libname in ncurses form menu panel; do
      ln -sfn "lib''${libname}w.so" "$out/lib/lib''${libname}.so"
      ln -sfn "lib''${libname}w.so.6" "$out/lib/lib''${libname}.so.6"
      ln -sfn "''${libname}w.pc" "$dev/lib/pkgconfig/''${libname}.pc"
    done

    for alias in tinfo tinfow; do
      ln -sfn libncursesw.so "$out/lib/lib''${alias}.so"
      ln -sfn libncursesw.so.6 "$out/lib/lib''${alias}.so.6"
    done

    for alias in tinfo tic; do
      ln -sfn ncursesw.pc "$dev/lib/pkgconfig/''${alias}w.pc"
      ln -sfn ncursesw.pc "$dev/lib/pkgconfig/''${alias}.pc"
    done

    # Move runtime ELF utilities to $out/bin while keeping ncurses*-config scripts in $dev/bin
    for tool in clear reset tabs tic tput tset captoinfo infotocap infocmp; do
      moveToOutput "bin/$tool" "$out"
    done

    # Build-time invariant check: target library and terminfo database must agree on hex layout
    if grep -q '#define MIXEDCASE_FILENAMES 1' include/ncurses_cfg.h; then
      echo "ERROR: target ncurses compiled with MIXEDCASE_FILENAMES=1; expected 0" >&2
      exit 1
    fi
    if [ ! -f "$out/share/terminfo/76/vt100" ]; then
      echo "ERROR: expected hex-encoded terminfo entry $out/share/terminfo/76/vt100 is missing" >&2
      exit 1
    fi
    if [ -e "$out/share/terminfo/v/vt100" ]; then
      echo "ERROR: unexpected single-letter terminfo entry $out/share/terminfo/v/vt100 exists" >&2
      exit 1
    fi
  '';

  meta = {
    description = "Free software emulation of curses in SVR4 and more";
    homepage = "https://www.gnu.org/software/ncurses/";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    maintainers = [ ];
  };
}

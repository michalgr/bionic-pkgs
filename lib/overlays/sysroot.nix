# lib/overlays/sysroot.nix
# Bionic libc sysroot, platform library stubs, and sanitized kernel headers overlay.

{ lib }:

final: prev: {
  # Custom Android 14+ (API 34) Bionic libc & NDK r27 sysroot with built-in shims
  bionic = final.callPackage ../sysroot { };

  # Expose Android platform zlib (NDK libz.so stub, <zlib.h>/<zconf.h>, zlib.pc)
  # as an isolated derivation rather than aliasing `final.bionic.dev`.
  #
  # Why isolation is required:
  # Putting `zlib` in `buildInputs` makes Nix's cc-wrapper inject
  # `-isystem ${zlib.dev}/include` into `NIX_CFLAGS_COMPILE` (and `pkg-config
  # --cflags zlib` emits `-I${zlib.dev}/include`). Pointing `zlib.dev` directly
  # at `final.bionic.dev` places the entire Bionic C sysroot (`stdlib.h`,
  # `math.h`, ...) ahead of libc++'s `-cxx-isystem .../include/c++/v1` wrapper
  # headers (overriding cc-wrapper's `-idirafter ${bionic.dev}/include`), which
  # breaks `#include <cstdlib>` / `<cmath>` in C++ builds such as GDB and LLVM.
  #
  # Keeping "bionic" in `pname` preserves `runtime-archive`'s `isPlatformPkg`
  # filter so the NDK `libz.so` stub is never staged into runtime archives.
  zlib = final.stdenvNoCC.mkDerivation {
    pname = "bionic-zlib";
    version = "1.3.2";

    dontUnpack = true;
    dontConfigure = true;
    dontBuild = true;

    outputs = [
      "out"
      "dev"
      "static"
    ];

    installPhase = ''
      mkdir -p "$out/lib" "$dev/include" "$dev/lib/pkgconfig" "$dev/share/pkgconfig" "$static/lib"

      ln -s "${final.bionic.out}/lib/libz.so" "$out/lib/libz.so"
      ln -s "${final.bionic.out}/lib/libz.a" "$out/lib/libz.a"
      ln -s "${final.bionic.out}/lib/libz.a" "$static/lib/libz.a"

      ln -s "${final.bionic.dev}/include/zlib.h" "$dev/include/zlib.h"
      ln -s "${final.bionic.dev}/include/zconf.h" "$dev/include/zconf.h"

      substitute ${../sysroot/pkgconfig/zlib.pc.in} "$dev/lib/pkgconfig/zlib.pc" \
        --subst-var-by out "$out" \
        --subst-var-by dev "$dev"
      ln -s "$dev/lib/pkgconfig/zlib.pc" "$dev/share/pkgconfig/zlib.pc"
    '';

    meta = final.bionic.meta // {
      description = "Android platform zlib NDK stub, headers, and pkg-config metadata";
    };
  };

  # Expose Linux kernel headers from sanitized Bionic sysroot
  linuxHeaders = final.bionic.dev;
}

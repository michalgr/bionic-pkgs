# lib/sysroot/default.nix
# Android 14+ (API 34) Bionic libc sysroot, NDK r27 headers, CRT objects, and compatibility shims.

{
  lib,
  stdenvNoCC,
  fetchurl,
}:

let
  targetArchDir =
    if stdenvNoCC.hostPlatform.isAarch64 then
      "aarch64-linux-android"
    else if stdenvNoCC.hostPlatform.isx86_64 then
      "x86_64-linux-android"
    else if stdenvNoCC.hostPlatform.isArm then
      "arm-linux-androideabi"
    else if stdenvNoCC.hostPlatform.isi686 then
      "i686-linux-android"
    else if stdenvNoCC.hostPlatform.isRiscV64 then
      "riscv64-linux-android"
    else
      throw "bionic: unsupported architecture ${stdenvNoCC.hostPlatform.parsed.cpu.name}";

  apiVersion = stdenvNoCC.hostPlatform.androidSdkVersion or "34";

  # Extract NDK tarballs directly into $out (case-sensitive /nix/store) rather
  # than using fetchzip, which unpacks into $TMPDIR/unpack. On macOS, /private/tmp
  # is case-insensitive APFS, so the 8 case-colliding Linux netfilter headers in
  # usr/include.tar.gz (e.g. xt_CONNMARK.h / xt_connmark.h) overwrite each other
  # and cause a fixed-output hash mismatch.
  fetchNdkArchive =
    { url, hash }:
    fetchurl {
      name = "source";
      inherit url hash;
      recursiveHash = true;
      downloadToTemp = true;
      postFetch = ''
        mkdir -p "$out"
        tar -xzf "$downloadedFile" -C "$out"
      '';
    };

  # Google Android NDK r27 platform headers (sysroot/usr/include)
  ndkHeaders = fetchNdkArchive {
    url = "https://android.googlesource.com/toolchain/prebuilts/ndk/r27/+archive/77eba0d553f8f58557f99fa98f327eb5f46e0c8c/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include.tar.gz";
    hash = "sha256-JA1JVLbea91yx7IHJ4fz4NypO7TjGt2H7kAjQbG3r3A=";
  };

  # Google Android NDK r27 platform shared library stubs and CRT files (sysroot/usr/lib)
  ndkLibs = fetchNdkArchive {
    url = "https://android.googlesource.com/toolchain/prebuilts/ndk/r27/+archive/77eba0d553f8f58557f99fa98f327eb5f46e0c8c/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib.tar.gz";
    hash = "sha256-fwiJ0h/wZDTzNwy8WIcw6KdLzgeLedDjZ9nR37zjk2Q=";
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "bionic";
  version = "ndk-r27";

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    mkdir -p "$dev/include" "$dev/lib/pkgconfig" "$dev/share/pkgconfig"
    mkdir -p "$out/lib"

    # =========================================================================
    # 1. Install NDK r27 Sysroot Headers
    # =========================================================================
    cp -rL "${ndkHeaders}"/* "$dev/include/"
    chmod -R u+w "$dev/include"

    # Promote target architecture asm headers to top-level <asm/*.h>
    if [ -d "$dev/include/${targetArchDir}/asm" ]; then
      cp -rL "$dev/include/${targetArchDir}/asm" "$dev/include/asm"
    fi

    # =========================================================================
    # 2. In-Tree Bionic Compatibility Header Fixes
    # =========================================================================

    # (a) POSIX in_addr_t and struct in_addr coordination with kernel <linux/in.h>
    # POSIX specifies in_addr_t availability in <sys/types.h>.
    # Bionic defines in_addr_t and struct in_addr in <bits/in_addr.h>.
    # We coordinate with UAPI <linux/libc-compat.h> via __UAPI_DEF_IN_ADDR so
    # kernel headers (e.g. bundled in strace) do not trigger struct in_addr redefinitions.
    mkdir -p "$dev/include/bits"
    cp ${./include/bits/in_addr.h} "$dev/include/bits/in_addr.h"

    echo -e '\n#include <bits/in_addr.h>' >> "$dev/include/sys/types.h"

    # (b) GNU gettext / <libintl.h> No-op Macro Shims
    # Android Bionic libc omits GNU gettext. We provide standard no-op macro definitions
    # so software including <libintl.h> compiles cleanly without requiring external gettext.
    cp ${./include/libintl.h} "$dev/include/libintl.h"

    # (c) <fnmatch.h> GNU Extension FNM_EXTMATCH (required by elfutils)
    cat ${./include/fnmatch.h} >> "$dev/include/fnmatch.h"

    # =========================================================================
    # 3. Install Platform Shared Libraries and CRT Objects
    # =========================================================================
    apiDir=""
    if [ -d "${ndkLibs}/${targetArchDir}/${apiVersion}" ]; then
      apiDir="${ndkLibs}/${targetArchDir}/${apiVersion}"
    else
      # Fall back to highest available API level directory
      apiDir="$(ls -d "${ndkLibs}/${targetArchDir}"/[0-9]* 2>/dev/null | sort -V | tail -n 1)"
    fi

    if [ -n "$apiDir" ] && [ -d "$apiDir" ]; then
      cp -v "$apiDir"/*.so "$out/lib/" || true
      cp -v "$apiDir"/*.o "$out/lib/" || true
    fi

    # GCC CRT naming compatibility symlinks
    ln -sf crtbegin_dynamic.o "$out/lib/crtbegin.o"
    ln -sf crtbegin_so.o "$out/lib/crtbeginS.o"
    ln -sf crtbegin_static.o "$out/lib/crtbeginT.o"
    ln -sf crtend_android.o "$out/lib/crtend.o"
    ln -sf crtend_so.o "$out/lib/crtendS.o"

    # Install compiler-rt extras if present
    if [ -f "${ndkLibs}/${targetArchDir}/libcompiler_rt-extras.a" ]; then
      cp -v "${ndkLibs}/${targetArchDir}/libcompiler_rt-extras.a" "$out/lib/"
    fi

    # Remove any C++ runtime stubs and prebuilt C++ headers from Bionic sysroot so they don't shadow or conflict with source-built libcxx
    rm -rf "$dev/include/c++"
    rm -f "$out/lib"/libc++*.so "$out/lib"/libc++*.a

    # =========================================================================
    # 4. GNU Linker Script Shims for Unified Bionic libc
    # =========================================================================
    # Bionic consolidates pthread, rt, dl, util, etc. into libc.so.
    # GNU linker scripts redirect legacy glibc library links directly to Bionic libc.so
    for libname in libpthread.so libpthread.a librt.so librt.a libutil.so libutil.a libresolv.so libresolv.a libcrypt.so libcrypt.a; do
      echo "INPUT(libc.so)" > "$out/lib/$libname"
    done
    echo "INPUT(libdl.so)" > "$out/lib/libdl.a"
    echo "INPUT(libm.so)" > "$out/lib/libm.a"
    echo "INPUT(libc.so)" > "$out/lib/libc.a"
    echo "INPUT(libz.so)" > "$out/lib/libz.a"
    echo "INPUT(liblog.so)" > "$out/lib/liblog.a"

    # =========================================================================
    # 5. Pkg-config Definitions for Android Platform zlib
    # =========================================================================
    substitute ${./pkgconfig/zlib.pc.in} "$dev/lib/pkgconfig/zlib.pc" \
      --subst-var-by out "$out" \
      --subst-var-by dev "$dev"
    cp "$dev/lib/pkgconfig/zlib.pc" "$dev/share/pkgconfig/zlib.pc"
  '';

  outputs = [
    "out"
    "dev"
  ];

  passthru = {
    linuxHeaders = finalAttrs.finalPackage.dev;
  };

  meta = {
    description = "Android Bionic libc implementation and NDK r27 sysroot with built-in compatibility shims";
    homepage = "https://android.googlesource.com/platform/bionic/";
    license = lib.licenses.asl20;
    platforms = lib.platforms.linux;
    maintainers = [ ];
    skipElfCheck = true;
    isPlatformPkg = true;
  };
})

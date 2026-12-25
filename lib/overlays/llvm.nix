# lib/overlays/llvm.nix
# LLVM toolchain scope overrides for target C++ runtime libraries on Android Bionic targets.

{ lib }:

final: prev:
let
  fixLlvm = lfinal: lprev: {
    # Built with clangNoLibcNoRt (cc.libc == null) so haveLibc stays false and
    # sanitizers/profile stay disabled. AArch64 builtins unconditionally include
    # <string.h>, <sys/auxv.h>, and <sys/system_properties.h> via
    # cpu_model/aarch64/lse_atomics/android.inc, so provide Bionic headers only
    # (mirroring nixpkgs's linuxHeaders/freebsd.include handling in compiler-rt).
    compiler-rt-no-libc = lprev.compiler-rt-no-libc.overrideAttrs (old: {
      buildInputs = (old.buildInputs or [ ]) ++ [ final.bionic.dev ];
      postInstall = ''
        mkdir -p $out/lib
        for f in $out/lib/*/*.a; do
          if [ -f "$f" ]; then
            ln -sf "$f" "$out/lib/$(basename "$f")"
          fi
        done
      '';
    });

    compiler-rt-libc = lfinal.compiler-rt-no-libc;
    compiler-rt = lfinal.compiler-rt-no-libc;

    libunwind = lprev.libunwind.overrideAttrs (old: {
      cmakeFlags = (old.cmakeFlags or [ ]) ++ [
        "-DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY"
        "-DLIBUNWIND_ENABLE_SHARED=OFF"
        "-DLIBUNWIND_ENABLE_STATIC=ON"
      ];
      postInstall = ''
        ln -sf $out/lib/libunwind.a $out/lib/libgcc_s.a || true
      '';
    });

    libcxx = lprev.libcxx.overrideAttrs (old: {
      cmakeFlags = (old.cmakeFlags or [ ]) ++ [
        (lib.cmakeBool "LIBCXX_ENABLE_STATIC_ABI_LIBRARY" true)
      ];
      postInstall = (old.postInstall or "") + ''
        ln -sf libc++.so.1 $out/lib/libc++_shared.so
        ln -sf libc++.a $out/lib/libc++_static.a
      '';
    });
  };
in
# Nixpkgs aliases `llvmPackages = llvmPackages_<N>` via the fixed point, and
# `buildPackages.llvmPackages.clang` splices to `targetPackages.llvmPackages_<N>`.
# Overriding only the versioned scopes prevents double-applying `fixLlvm` and
# keeps `llvmPackages` and `llvmPackages_<N>` identical.
lib.optionalAttrs (prev ? llvmPackages_21) {
  llvmPackages_21 = prev.llvmPackages_21.overrideScope fixLlvm;
}
// lib.optionalAttrs (prev ? llvmPackages_22) {
  llvmPackages_22 = prev.llvmPackages_22.overrideScope fixLlvm;
}

# lib/overlays/llvm.nix
# LLVM toolchain scope overrides for target C++ runtime libraries on Android Bionic targets.

{ lib }:

let
  minLlvmMajor = 21;

  # Match versioned `llvmPackages_<N>` scopes with major version >= minLlvmMajor.
  # Unversioned aliases (`llvmPackages`, `llvmPackages_latest`, `llvmPackages_git`)
  # are excluded: nixpkgs aliases `llvmPackages` and `llvmPackages_latest` to
  # versioned scopes through the fixed point, so overriding only versioned scopes
  # prevents double-applying `fixLlvm` and keeps `llvmPackages == llvmPackages_<N>`.
  isSupportedLlvmScope =
    name:
    let
      match = builtins.match "llvmPackages_([0-9]+)" name;
    in
    match != null && lib.toIntBase10 (builtins.head match) >= minLlvmMajor;
in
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

    libunwind =
      (lprev.libunwind.override {
        enableShared = false;
        doFakeLibgcc = false;
      }).overrideAttrs
        (old: {
          cmakeFlags = (old.cmakeFlags or [ ]) ++ [
            "-DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY"
            "-DLIBUNWIND_ENABLE_STATIC=ON"
          ];
          postInstall = (old.postInstall or "") + ''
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

  # Derive attribute keys strictly from `prev` (never `final`) to avoid Nix
  # overlay fixed-point infinite recursion; values stay lazy until forced.
  versionedLlvmScopes = builtins.filter isSupportedLlvmScope (builtins.attrNames prev);
in
lib.genAttrs versionedLlvmScopes (name: prev.${name}.overrideScope fixLlvm)

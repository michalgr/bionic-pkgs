# pkgs/android/build-support/runtime-archive/default.nix
# Target-aware derivation helper for computing Android package closures and staging runtime archives.
#
# Runtime closure invariants:
# - By default (`includeDeps = null`), transitive `buildInputs` walking is decided per package:
#   derivations with `meta.isStatic = true` are not expanded, while dynamic packages in the same
#   bundle still have their runtime dependencies resolved recursively. Setting `includeDeps = false`
#   skips dependency walking for every package; `includeDeps = true` walks all packages regardless
#   of `meta.isStatic`.
# - Android platform NDK stub derivations (`bionic`, `bionic-zlib`) set `meta.isPlatformPkg = true`
#   and are excluded by that explicit marker instead of substring matching so NDK stubs (e.g. `libz.so`)
#   never leak into `$out/lib` without accidentally dropping user packages whose name contains "bionic".
# - `stdenv.cc.libcxx` is staged only when `includeLibcxx = true` or a staged package declares
#   `meta.needsLibcxx = true`, keeping `libcxx` out of pure-C closures. Staging always invokes
#   `stage-runtime.sh --verify-needed` with host `llvm-readelf` so any C++ ELF missing `libc++.so.1`
#   fails the build loudly rather than shipping a broken archive.

{
  lib,
  stdenv,
  buildPackages,
  bionicBuild,
  stageRuntimeScript ? ../../../../scripts/stage-runtime.sh,
  envScript ? ../../../../scripts/env.sh,
}:

{
  pname,
  version ? "1.0.0",
  packages ? [ ],
  launcherProgram ? null,
  launcherName ? null,
  targetArch ? stdenv.hostPlatform.parsed.cpu.name,
  archiveName ? "${pname}-${targetArch}.tar.gz",
  compression ? "gzip",
  includeLibcxx ? null,
  includeDeps ? null,
  meta ? { },
}:

let
  isPlatformPkg = p: p.meta.isPlatformPkg or false;
  isStatic = p: p.meta.isStatic or false;

  getDirectDeps =
    skipStatic: p:
    if lib.isDerivation p && !(skipStatic && isStatic p) then
      lib.filter (d: lib.isDerivation d && d ? outPath) (
        (p.buildInputs or [ ]) ++ (p.propagatedBuildInputs or [ ])
      )
    else
      [ ];

  closeRuntimeClosure =
    skipStatic: pkgs:
    let
      step =
        current:
        let
          deps = lib.concatMap (getDirectDeps skipStatic) current;
          next = lib.unique (current ++ deps);
        in
        if builtins.length next == builtins.length current then current else step next;
    in
    step pkgs;

  resolveDeps = if includeDeps != null then includeDeps else lib.any (p: !(isStatic p)) packages;

  basePackages =
    if includeDeps == false then packages else closeRuntimeClosure (includeDeps == null) packages;

  needsLibcxx =
    if includeLibcxx != null then
      includeLibcxx
    else
      lib.any (p: p.meta.needsLibcxx or false) basePackages;

  libcxxPkgs = lib.optional (
    needsLibcxx && stdenv.cc ? libcxx && stdenv.cc.libcxx != null
  ) stdenv.cc.libcxx;

  allPackages = lib.filter (p: !isPlatformPkg p) (lib.unique (basePackages ++ libcxxPkgs));

  getRuntimeOutputs =
    pkg:
    if lib.isDerivation pkg then
      let
        available = lib.filter (out: pkg ? ${out}) [
          "out"
          "bin"
          "lib"
        ];
      in
      if available != [ ] then map (out: pkg.${out}) available else [ pkg ]
    else
      [ pkg ];

  packagePaths = lib.unique (map (p: "${p}") (lib.concatMap getRuntimeOutputs allPackages));

  stagedDir = buildPackages.stdenvNoCC.mkDerivation {
    pname = "${pname}-staged-${targetArch}";
    inherit version;

    buildCommand = ''
      bash "${stageRuntimeScript}" \
        --stage "$out" \
        --env-script "${envScript}" \
        --verify-needed \
        --readelf ${lib.escapeShellArg (lib.getExe' (lib.getBin buildPackages.llvmPackages.llvm) "llvm-readelf")} \
        ${
          lib.optionalString (launcherProgram != null) "--launcher ${lib.escapeShellArg launcherProgram}"
        } \
        ${
          lib.optionalString (launcherName != null) "--launcher-name ${lib.escapeShellArg launcherName}"
        } \
        -- \
        ${lib.escapeShellArgs packagePaths}
    '';

    passthru = {
      stagedPackages = allPackages;
      inherit needsLibcxx resolveDeps;
    };

    meta = {
      platforms = lib.platforms.all;
      skipElfCheck = true;
    };
  };
in
bionicBuild.makeArchive {
  pname = "${pname}-${targetArch}";
  inherit
    version
    archiveName
    compression
    ;
  src = stagedDir;
  meta = {
    description = "Android ${pname} runtime bundle archive (${targetArch})";
    homepage = "https://github.com/michalgr/bionic-pkgs";
    license = lib.licenses.mit;
  }
  // meta;
}

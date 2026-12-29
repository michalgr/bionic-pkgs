# pkgs/android/libs/llvm/libclang.nix
# Standalone target Clang libraries (libclang.so, libclang-cpp.so), headers, and builtin compiler headers for Android (Bionic libc).

{
  lib,
  stdenv,
  buildPackages,
  bionicBuild,
  sources,
  zlib,
  libllvm,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "libclang";
  version = sources.llvm.version;
  src = sources.llvm.src;
  sourceRoot = "llvm-project-${finalAttrs.version}.src/clang";

  nativeBuildInputs = [
    buildPackages.cmake
    buildPackages.ninja
    buildPackages.python3
    bionicBuild.llvm-tblgen
  ];

  buildInputs = [
    libllvm
    zlib
  ];

  cmakeFlags = [
    (lib.cmakeBool "ANDROID" true)
    (lib.cmakeBool "LLVM_NATIVE_BUILD" false)
    "-DLLVM_NATIVE_TOOL_DIR=${bionicBuild.llvm-tblgen}/bin"
    "-DLLVM_TABLEGEN=${bionicBuild.llvm-tblgen}/bin/llvm-tblgen"
    "-DLLVM_TABLEGEN_EXE=${bionicBuild.llvm-tblgen}/bin/llvm-tblgen"
    "-DCLANG_TABLEGEN=${bionicBuild.llvm-tblgen}/bin/clang-tblgen"
    "-DCLANG_TABLEGEN_EXE=${bionicBuild.llvm-tblgen}/bin/clang-tblgen"
    "-DLLVM_DIR=${libllvm}/lib/cmake/llvm"
    (lib.cmakeBool "CLANG_BUILD_TOOLS" false)
    (lib.cmakeBool "CLANG_INCLUDE_TESTS" false)
    (lib.cmakeBool "LLVM_INCLUDE_TESTS" false)
    (lib.cmakeBool "CLANG_ENABLE_LIBXML2" false)
    (lib.cmakeBool "CLANG_ENABLE_STATIC_ANALYZER" true)
    (lib.cmakeBool "CLANG_ENABLE_OBJC_REWRITER" false)
    (lib.cmakeBool "LIBCLANG_BUILD_STATIC" true)
    "-DCMAKE_SKIP_RPATH=ON"
  ];

  meta = {
    description = "C/C++ front-end libraries (libclang, libclang-cpp) and builtin headers";
    homepage = "https://clang.llvm.org/";
    license = lib.licenses.asl20;
    platforms = lib.platforms.linux;
    needsLibcxx = true;
  };
})

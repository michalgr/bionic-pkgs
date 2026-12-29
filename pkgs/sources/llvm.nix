# pkgs/sources/llvm.nix
# Source derivation for LLVM 22.1.8 release tarball.

{ fetchurl }:

rec {
  version = "22.1.8";
  src = fetchurl {
    url = "https://github.com/llvm/llvm-project/releases/download/llvmorg-${version}/llvm-project-${version}.src.tar.xz";
    hash = "sha256-ki8YF6DfexSJJy0YE07gCHqLBogo+HrGO5hhsamWWIg=";
  };
}

# pkgs/build/default.nix
# Native build-machine derivations and host packaging helpers evaluated against hostPkgs/buildPackages.

{
  buildPkgs,
  sources,
}:

let
  newScope = extra: buildPkgs.newScope ({ inherit sources; } // extra);
in
buildPkgs.lib.makeScope newScope (self: {
  make-archive = self.callPackage ./make-archive { };
  llvm-tblgen = self.callPackage ./llvm-tblgen { };
  ncurses-tic = self.callPackage ./ncurses-tic { };
})

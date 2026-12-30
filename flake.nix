# flake.nix
# Android (Bionic libc) cross-compilation package repository and tool suite.

{
  description = "Cross-compiled CLI tools, debugging suites, and profilers for Android (Bionic libc)";

  nixConfig = {
    extra-substituters = [ "https://bionic-pkgs.cachix.org" ];
    extra-trusted-public-keys = [
      "bionic-pkgs.cachix.org-1:6jDMfWYMBreZzvhxc33zCaASzmvW7UTKSYfWY1ThDkM="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      bionicLib = import ./lib { inherit (nixpkgs) lib; };
      bionicCompat = import ./lib/bionic-compat.nix { inherit (nixpkgs) lib; };
      bionicPkgSets = import ./pkgs;
    in
    {
      overlays.default =
        final: prev:
        prev.lib.optionalAttrs (prev.stdenv.hostPlatform.isAndroid or false) (
          (bionicCompat final prev)
          // (
            let
              sources = bionicPkgSets.mkSources { inherit (final.buildPackages) fetchurl; };
            in
            {
              bionicBuildPkgs = bionicPkgSets.mkBuildPkgs {
                buildPkgs = final.buildPackages;
                inherit sources;
              };
              bionicPkgs = bionicPkgSets.mkAndroidPkgs {
                targetPkgs = final;
                # Read through `final` so downstream overlays overriding `bionicBuildPkgs` propagate here
                bionicBuild = final.bionicBuildPkgs;
                inherit sources;
              };
            }
          )
        );
    }
    // bionicLib.eachSystem bionicLib.supportedSystems (
      system:
      let
        pkgs = import nixpkgs { inherit system; };

        sources = bionicPkgSets.mkSources { inherit (pkgs) fetchurl; };

        # Native build-machine derivations and host packaging helpers evaluated once per host
        buildPkgs = bionicPkgSets.mkBuildPkgs {
          buildPkgs = pkgs;
          inherit sources;
        };

        # Target matrix of all Android packages across all Android architectures
        targetMatrix = bionicLib.mkTargetMatrix {
          inherit nixpkgs system;
          packageSetFn =
            { targetPkgs }:
            bionicPkgSets.mkAndroidPkgs {
              inherit targetPkgs sources;
              bionicBuild = buildPkgs;
            };
        };
      in
      {
        # Nix RFC 166 code formatter
        formatter = pkgs.nixfmt-tree;

        # Dynamically generated flat package outputs (Android targets only: e.g. aarch64-android-strace)
        packages = bionicLib.generatePackages {
          inherit targetMatrix;
        };

        # Hierarchical packages for `nix build .#<target>.<pkg>` and `nix build .#build.<tool>`
        legacyPackages = targetMatrix // {
          build = buildPkgs;
        };

        # Dynamically generated ADB push deployment apps (e.g. push-aarch64-android-strace, push-x86_64-android-strace)
        apps = bionicLib.generateApps {
          inherit targetMatrix;
          hostPkgs = pkgs;
        };

        # Automated checks for CI and `nix flake check`
        checks = bionicLib.generateChecks {
          inherit targetMatrix;
          hostPkgs = pkgs;
        };

        # Development environment
        devShells.default = pkgs.mkShell {
          name = "bionic-pkgs-dev";
          packages = [
            pkgs.android-tools
            pkgs.llvmPackages.llvm
            pkgs.file
            pkgs.gh
            pkgs.nixfmt-tree
          ];

          shellHook = ''
            echo "bionic-pkgs development shell"
            echo "Host: ${system}"
            echo ""
            echo "Commands:"
            echo "  nix build .#aarch64-android.strace      # Build strace for aarch64-android"
            echo "  nix build .#x86_64-android.strace       # Build strace for x86_64-android"
            echo "  nix run .#push-aarch64-android-strace  # Push to connected ADB device"
          '';
        };
      }
    );
}

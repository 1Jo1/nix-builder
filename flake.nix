{
  description = "Prebuilt binary packaging (omp, workmux, unpoller) — no source";

  nixConfig = {
    extra-substituters = [ "https://nix-community.cachix.org" ];
    extra-trusted-public-keys = [
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # This repo compiles nothing, so the inputs below are unreferenced by
    # its outputs. They stay declared (and locked) because downstream flake
    # configs pin them with `follows = "omp/<input>"`, and dropping them would
    # break those configs at evaluation time.
    bun2nix = {
      url = "github:nix-community/bun2nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-bun = {
      url = "github:ryoppippi/nix-bun";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      ...
    }:
    let
      systems = [
        "aarch64-linux"
        "x86_64-linux"
      ];
      lib = nixpkgs.lib;
      forAllSystems = lib.genAttrs systems;
      pkgsFor = system: nixpkgs.legacyPackages.${system};

      prebuiltPackageFor = system: (pkgsFor system).callPackage ./nix/omp/package-bin.nix { };
      # The pinned release (nix/omp/release.json) ships linux-x64 only; a system
      # without an asset exposes no package at all rather than a build that
      # cannot succeed, so every OMP output below is gated on hasPrebuiltFor.
      releasePin = lib.importJSON ./nix/omp/release.json;
      hasPrebuiltFor = system: releasePin.assets ? ${(prebuiltPackageFor system).assetName};

      # These packages are independent of OMP: the outputs of each appear once
      # CI has published and committed its first pin (nix/<name>/release.json),
      # on the systems its meta.platforms names (workmux and unpoller ship
      # x86_64-linux only). Before that the file is absent and never
      # imported; once present, a broken pin fails evaluation instead of hiding
      # the package.
      pinnedPackageNames = [
        "workmux"
        "unpoller"
      ];
      pinnedPackageFor =
        system: name: (pkgsFor system).callPackage (./nix + "/${name}/package-bin.nix") { };
      hasPinnedFor =
        system: name:
        builtins.pathExists (./nix + "/${name}/release.json")
        && lib.meta.availableOn (pkgsFor system).stdenv.hostPlatform (pinnedPackageFor system name);
      pinnedPackagesFor = system: lib.filter (hasPinnedFor system) pinnedPackageNames;
    in
    {
      packages = forAllSystems (
        system:
        lib.optionalAttrs (hasPrebuiltFor system) (
          let
            omp = prebuiltPackageFor system;
          in
          {
            # `omp` is the historical name of the default package; it is an
            # alias here so existing `#omp` references keep resolving.
            omp = omp;
            omp-bin = omp;
            default = omp;
          }
        )
        // lib.listToAttrs (
          lib.concatMap (
            name:
            let
              package = pinnedPackageFor system name;
            in
            [
              (lib.nameValuePair name package)
              (lib.nameValuePair "${name}-bin" package)
            ]
          ) (pinnedPackagesFor system)
        )
      );

      apps = forAllSystems (
        system:
        lib.optionalAttrs (hasPrebuiltFor system) {
          default = {
            type = "app";
            program = "${self.packages.${system}.omp}/bin/omp";
            meta.description = "Run OMP";
          };
          omp = self.apps.${system}.default;
        }
        // lib.optionalAttrs (self.packages.${system} ? workmux) {
          workmux = {
            type = "app";
            program = "${self.packages.${system}.workmux}/bin/workmux";
            meta.description = "Run workmux";
          };
        }
      );

      checks = forAllSystems (
        system:
        lib.optionalAttrs (hasPrebuiltFor system) (
          let
            pkgs = pkgsFor system;
            homeManagerEvaluation = pkgs.lib.evalModules {
              specialArgs = { inherit pkgs; };
              modules = [
                {
                  options.home.packages = pkgs.lib.mkOption {
                    type = pkgs.lib.types.listOf pkgs.lib.types.package;
                    default = [ ];
                  };
                  options.home.activation = pkgs.lib.mkOption {
                    type = pkgs.lib.types.attrsOf pkgs.lib.types.anything;
                    default = { };
                  };
                }
                self.homeManagerModules.default
                {
                  programs.omp.enable = true;
                  programs.omp.settings.startup.quiet = true;
                }
              ];
            };
            nixosEvaluation = pkgs.lib.evalModules {
              specialArgs = { inherit pkgs; };
              modules = [
                {
                  options.environment.systemPackages = pkgs.lib.mkOption {
                    type = pkgs.lib.types.listOf pkgs.lib.types.package;
                    default = [ ];
                  };
                }
                self.nixosModules.default
                { programs.omp.enable = true; }
              ];
            };
            modulesEvaluate =
              assert builtins.elem self.packages.${system}.default
                homeManagerEvaluation.config.home.packages;
              assert homeManagerEvaluation.config.home.activation ? ompConfig;
              assert builtins.elem self.packages.${system}.default
                nixosEvaluation.config.environment.systemPackages;
              pkgs.runCommand "omp-module-evaluation" { } "touch $out";
          in
          {
            modules = modulesEvaluate;
            omp-bin = self.packages.${system}.omp;
          }
        )
        // lib.listToAttrs (
          map (name: lib.nameValuePair "${name}-bin" self.packages.${system}.${name}) (
            pinnedPackagesFor system
          )
        )
      );

      formatter = forAllSystems (system: (pkgsFor system).nixfmt);

      overlays.default =
        _final: previous:
        let
          prebuilt = self.packages.${previous.stdenv.hostPlatform.system} or { };
        in
        lib.getAttrs (lib.filter (name: prebuilt ? ${name}) ([ "omp" ] ++ pinnedPackageNames)) prebuilt;

      homeManagerModules.default = import ./nix/omp/home-manager.nix { inherit self; };
      homeManagerModules.omp = self.homeManagerModules.default;
      nixosModules.default = import ./nix/omp/nixos-module.nix { inherit self; };
      nixosModules.omp = self.nixosModules.default;
    };
}

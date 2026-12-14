{
  description = "Minimal macOS menu bar CO2 monitor for Aranet4 sensors";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "aarch64-darwin"
        "x86_64-darwin"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      mkPackage = pkgs: pkgs.callPackage ./package.nix { };
      darwinModule = import ./nix/module.nix { inherit self; };
      homeManagerModule = import ./nix/module.nix {
        inherit self;
        homeManager = true;
      };
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          ppmbar = mkPackage pkgs;
        in
        {
          inherit ppmbar;
          default = ppmbar;
        }
      );

      overlays.default = final: _prev: {
        ppmbar = mkPackage final;
      };

      darwinModules = {
        ppmbar = darwinModule;
        default = darwinModule;
      };

      homeManagerModules = {
        ppmbar = homeManagerModule;
        default = homeManagerModule;
      };

      apps = forAllSystems (system: {
        default = {
          type = "app";
          program = "${self.packages.${system}.default}/bin/ppmbar";
        };
      });

      checks = forAllSystems (system: {
        default = self.packages.${system}.default;
      });
    };
}

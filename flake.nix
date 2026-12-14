{
  description = "macOS menu bar monitor for Aranet4 CO2 sensors";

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
          aranet-monitor = mkPackage pkgs;
        in
        {
          inherit aranet-monitor;
          default = aranet-monitor;
        }
      );

      overlays.default = final: _prev: {
        aranet-monitor = mkPackage final;
      };

      darwinModules = {
        aranet-monitor = darwinModule;
        default = darwinModule;
      };

      homeManagerModules = {
        aranet-monitor = homeManagerModule;
        default = homeManagerModule;
      };

      apps = forAllSystems (system: {
        default = {
          type = "app";
          program = "${self.packages.${system}.default}/bin/aranet-monitor";
        };
      });

      checks = forAllSystems (system: {
        default = self.packages.${system}.default;
      });
    };
}

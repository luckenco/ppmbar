{
  self,
  homeManager ? false,
}:
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.ppmbar;
  serviceConfig = {
    ProgramArguments = [
      "${cfg.package}/Applications/ppmbar.app/Contents/MacOS/ppmbar"
    ];
    RunAtLoad = true;
    KeepAlive = cfg.launchd.keepAlive;
    ProcessType = "Interactive";
  };
in
{
  options.services.ppmbar = {
    enable = lib.mkEnableOption "ppmbar macOS menu bar app";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
      defaultText = lib.literalExpression "inputs.ppmbar.packages.\${pkgs.stdenv.hostPlatform.system}.default";
      description = "The ppmbar package to install.";
    };

    launchd = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Start ppmbar automatically at login via launchd.";
      };

      keepAlive = lib.mkOption {
        type = lib.types.either lib.types.bool (lib.types.attrsOf lib.types.bool);
        default = {
          SuccessfulExit = false;
        };
        description = "launchd KeepAlive policy (defaults to crash-restart only so Quit works).";
      };
    };
  };

  config = lib.mkIf cfg.enable (
    if homeManager then
      {
        assertions = [
          {
            assertion = pkgs.stdenv.hostPlatform.isDarwin;
            message = "services.ppmbar is only supported on Darwin (macOS).";
          }
        ];

        home.packages = [ cfg.package ];

        launchd.agents.ppmbar = {
          inherit (cfg.launchd) enable;
          config = serviceConfig;
        };
      }
    else
      {
        environment.systemPackages = [ cfg.package ];

        launchd.user.agents.ppmbar = lib.mkIf cfg.launchd.enable {
          inherit serviceConfig;
        };
      }
  );
}

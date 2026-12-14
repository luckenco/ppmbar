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
  cfg = config.services.aranet-monitor;
  serviceConfig = {
    ProgramArguments = [
      "${cfg.package}/Applications/AranetMonitor.app/Contents/MacOS/AranetMonitor"
    ];
    RunAtLoad = true;
    KeepAlive = cfg.launchd.keepAlive;
    ProcessType = "Interactive";
  };
in
{
  options.services.aranet-monitor = {
    enable = lib.mkEnableOption "Aranet Monitor macOS menu bar app";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
      defaultText = lib.literalExpression "inputs.aranet-monitor.packages.\${pkgs.stdenv.hostPlatform.system}.default";
      description = "The Aranet Monitor package to install.";
    };

    launchd = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Start Aranet Monitor automatically at login via launchd.";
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
            message = "services.aranet-monitor is only supported on Darwin (macOS).";
          }
        ];

        home.packages = [ cfg.package ];

        launchd.agents.aranet-monitor = {
          inherit (cfg.launchd) enable;
          config = serviceConfig;
        };
      }
    else
      {
        environment.systemPackages = [ cfg.package ];

        launchd.user.agents.aranet-monitor = lib.mkIf cfg.launchd.enable {
          inherit serviceConfig;
        };
      }
  );
}

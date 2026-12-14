<img src="assets/icon.png" width="128" alt="Aranet Monitor">

# Aranet Monitor

A minimal macOS menu bar monitor for Aranet4 CO₂ sensors.

- Uses the nearest sensor automatically
- Warns when CO₂ exceeds your threshold
- Nothing else

## Install

### DMG

1. Download the latest `AranetMonitor-*.dmg` from [GitHub Releases](https://github.com/luckenco/aranet-monitor/releases/latest).
2. Open the DMG and drag `AranetMonitor.app` to `Applications`.
3. Open **Aranet Monitor** and grant Bluetooth permission when prompted.

### Nix

Try it directly without installing:

```sh
nix run github:luckenco/aranet-monitor
```

Or install it via `nix-darwin` / Home Manager (see [nix-config](https://github.com/luckenco/nix-config) for a full macOS flake setup):

```nix
# flake.nix
inputs.aranet-monitor = {
  url = "github:luckenco/aranet-monitor";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

Import the module and enable the service:

```nix
# nix-darwin (or use inputs.aranet-monitor.homeManagerModules.default for Home Manager)
imports = [ inputs.aranet-monitor.darwinModules.default ];

services.aranet-monitor.enable = true;
```

This installs `AranetMonitor.app` and starts it at login via `launchd` (set `services.aranet-monitor.launchd.enable = false;` to opt out of auto-start).

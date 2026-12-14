<img src="assets/icon.png" width="128" alt="ppmbar">

# ppmbar

A minimal macOS menu bar CO₂ monitor for Aranet4 sensors.

- Uses the nearest sensor automatically
- Warns when CO₂ exceeds your threshold
- Nothing else

## Install

### DMG

1. Download the latest `ppmbar-*.dmg` from [GitHub Releases](https://github.com/luckenco/ppmbar/releases/latest).
2. Open the DMG and drag `ppmbar.app` to `Applications`.
3. Open **ppmbar** and grant Bluetooth permission when prompted.

### Nix

Try it directly without installing:

```sh
nix run github:luckenco/ppmbar
```

Or install it via `nix-darwin` / Home Manager (see [nix-config](https://github.com/luckenco/nix-config) for a full macOS flake setup):

```nix
# flake.nix
inputs.ppmbar = {
  url = "github:luckenco/ppmbar";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

Import the module and enable the service:

```nix
# nix-darwin (or use inputs.ppmbar.homeManagerModules.default for Home Manager)
imports = [ inputs.ppmbar.darwinModules.default ];

services.ppmbar.enable = true;
```

This installs `ppmbar.app` and starts it at login via `launchd` (set `services.ppmbar.launchd.enable = false;` to opt out of auto-start).

## Disclaimer

Independent open-source project. Not affiliated with, endorsed by, or sponsored by Aranet or SAF Tehnika JSC. Aranet and Aranet4 are trademarks of SAF Tehnika JSC.

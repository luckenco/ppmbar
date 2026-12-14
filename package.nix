{
  lib,
  swift,
  swiftpm,
  rcodesign,
  version ? "0.1.0",
  buildNumber ? "1",
}:

swift.stdenv.mkDerivation (finalAttrs: {
  pname = "aranet-monitor";
  inherit version;

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./Package.swift
      ./Sources
      ./Tests
      ./packaging
    ];
  };

  nativeBuildInputs = [
    swift
    swiftpm
    rcodesign
  ];

  doCheck = true;

  installPhase = ''
    runHook preInstall

    appDir="$out/Applications/AranetMonitor.app"
    mkdir -p "$appDir/Contents/MacOS" "$out/bin"

    install -Dm755 "$(swiftpmBinPath)/AranetMonitor" "$appDir/Contents/MacOS/AranetMonitor"

    substitute packaging/Info.plist "$appDir/Contents/Info.plist" \
      --replace-fail "@VERSION@" "${finalAttrs.version}" \
      --replace-fail "@BUILD_NUMBER@" "${buildNumber}"

    if [ -f packaging/AppIcon.icns ]; then
      install -Dm644 packaging/AppIcon.icns "$appDir/Contents/Resources/AppIcon.icns"
      if ! grep -q '<key>CFBundleIconFile</key>' "$appDir/Contents/Info.plist"; then
        substituteInPlace "$appDir/Contents/Info.plist" \
          --replace-fail '</dict>' $'    <key>CFBundleIconFile</key>\n    <string>AppIcon</string>\n</dict>'
      fi
    fi

    # Launch via LaunchServices so TCC attributes Bluetooth/notification permissions
    # to AranetMonitor.app rather than the calling terminal, and the app survives SIGHUP.
    # For launchd agents, invoke $out/Applications/AranetMonitor.app/Contents/MacOS/AranetMonitor directly.
    printf '#!/bin/sh\nexec /usr/bin/open -a %q "$@"\n' "$appDir" > "$out/bin/aranet-monitor"
    chmod 0755 "$out/bin/aranet-monitor"

    runHook postInstall
  '';

  # Sign the complete .app bundle after fixup/strip so Contents/_CodeSignature/CodeResources
  # seals Info.plist and passes `codesign --verify --strict`.
  postFixup = ''
    rcodesign sign "$out/Applications/AranetMonitor.app"
  '';

  meta = {
    description = "macOS menu bar monitor for Aranet4 CO2 sensors";
    homepage = "https://github.com/luckenco/aranet-monitor";
    mainProgram = "aranet-monitor";
    platforms = lib.platforms.darwin;
  };
})

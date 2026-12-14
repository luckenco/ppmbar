{
  lib,
  swift,
  swiftpm,
  rcodesign,
  version ? "0.2.1",
  buildNumber ? "1",
}:

swift.stdenv.mkDerivation (finalAttrs: {
  pname = "ppmbar";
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

    appDir="$out/Applications/ppmbar.app"
    mkdir -p "$out/bin"

    install -Dm755 "$(swiftpmBinPath)/ppmbar" "$appDir/Contents/MacOS/ppmbar"

    substitute packaging/Info.plist "$appDir/Contents/Info.plist" \
      --replace-fail "@VERSION@" "${finalAttrs.version}" \
      --replace-fail "@BUILD_NUMBER@" "${buildNumber}"

    install -Dm644 packaging/AppIcon.icns "$appDir/Contents/Resources/AppIcon.icns"

    # Launch via LaunchServices so TCC attributes Bluetooth/notification permissions
    # to ppmbar.app rather than the calling terminal, and the app survives SIGHUP.
    # For launchd agents, invoke $out/Applications/ppmbar.app/Contents/MacOS/ppmbar directly.
    printf '#!/bin/sh\nexec /usr/bin/open -a %q "$@"\n' "$appDir" > "$out/bin/ppmbar"
    chmod 0755 "$out/bin/ppmbar"

    runHook postInstall
  '';

  # Sign the complete .app bundle with Hardened Runtime after fixup/strip so
  # Contents/_CodeSignature/CodeResources seals Info.plist and passes `codesign --verify --strict`.
  postFixup = ''
    rcodesign sign --code-signature-flags runtime "$out/Applications/ppmbar.app"
  '';

  meta = {
    description = "Minimal macOS menu bar CO2 monitor for Aranet4 sensors";
    homepage = "https://github.com/luckenco/ppmbar";
    license = lib.licenses.mit;
    mainProgram = "ppmbar";
    platforms = lib.platforms.darwin;
  };
})

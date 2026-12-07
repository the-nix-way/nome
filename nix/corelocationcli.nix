{
  fetchurl,
  stdenvNoCC,
  unzip,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "corelocationcli";
  version = "4.0.9";

  # Signed and notarized upstream build, so macOS can grant it location access
  src = fetchurl {
    url = "https://github.com/fulldecent/corelocationcli/releases/download/${finalAttrs.version}/CoreLocationCLI.zip";
    hash = "sha256-xEc0uCE4+xoV1Ug5t6jQwQE2MXl3txWYdATl1+Ygs/c=";
  };

  nativeBuildInputs = [ unzip ];

  sourceRoot = ".";

  # Location permission is tied to the app bundle's signature, so the bundle
  # must stay intact and unmodified
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/Applications $out/bin
    cp -R CoreLocationCLI.app $out/Applications/
    ln -s $out/Applications/CoreLocationCLI.app/Contents/MacOS/CoreLocationCLI $out/bin/CoreLocationCLI
    runHook postInstall
  '';

  meta = {
    description = "Print your location from macOS Location Services";
    homepage = "https://github.com/fulldecent/corelocationcli";
    mainProgram = "CoreLocationCLI";
    platforms = [
      "aarch64-darwin"
      "x86_64-darwin"
    ];
  };
})

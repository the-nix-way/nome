{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:

# Amber, a plugin manager for Rex: https://github.com/rawnly/amber. Laid out like its
# Homebrew formula: the Lua library with the CLI in its bin/, where amber.lua looks for it.
buildGoModule (finalAttrs: {
  pname = "amber-rex";
  version = "0.2.4";

  src = fetchFromGitHub {
    owner = "rawnly";
    repo = "amber";
    tag = "v${finalAttrs.version}";
    hash = "sha256-awy7iwizQ3reWUIlA9L+5C6sXBfEXX2chdvta+awfVE=";
  };

  modRoot = "cli";

  vendorHash = "sha256-kz01/QMcTm3gMgGvYFzMoBiUSE0TZ46V9ddwfVodTpM=";

  subPackages = [ "cmd/amber" ];

  ldflags = [
    "-s"
    "-w"
    "-X github.com/rawnly/amber/cli/internal/cli.Version=v${finalAttrs.version}"
  ];

  postInstall = ''
    mkdir -p $out/libexec/bin
    cp -r ../amber.lua ../amber ../types $out/libexec/
    mv $out/bin/amber $out/libexec/bin/amber
    ln -s $out/libexec/bin/amber $out/bin/amber
  '';

  doCheck = false;

  meta = {
    description = "Plugin manager for Rex";
    homepage = "https://github.com/rawnly/amber";
    license = lib.licenses.asl20;
    mainProgram = "amber";
  };
})

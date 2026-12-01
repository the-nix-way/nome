{
  lib,
  fenix,
  fetchFromGitHub,
  makeRustPlatform,
}:

let
  # The nightly pinned in the repo's rust-toolchain.toml; it needs Rust 1.100
  toolchain =
    (fenix.toolchainOf {
      channel = "nightly";
      date = "2026-08-31";
      sha256 = "sha256-ko0a8G9o/p60mphrxmH0dNQsUdWkKMBaGexsqEqtCF4=";
    }).minimalToolchain;

  rustPlatform = makeRustPlatform {
    cargo = toolchain;
    rustc = toolchain;
  };
in
rustPlatform.buildRustPackage {
  pname = "frankensonos";
  # Pre-release with no tags yet, so pin a commit on main
  version = "0.1.0-unstable-2026-12-01";

  src = fetchFromGitHub {
    owner = "Dicklesworthstone";
    repo = "frankensonos";
    rev = "68b18ce575969b88eb9ee4116d413716a46455aa";
    hash = "sha256-Vxavv8hL0vYUCrfxtADeWjE8HmjTJUzfamsFt7CMsyE=";
  };

  cargoHash = "sha256-2f9lOrvyBvpqgr9VGnrkMVst6xrTVpqTfDWLv1tb0HA=";

  cargoBuildFlags = [
    "--package"
    "fsonos-cli"
  ];

  # The test suite runs a simulated Sonos house on loopback
  doCheck = false;

  meta = {
    description = "Controller for Sonos speakers on your LAN, with a CLI, HTTP API, and MCP server";
    homepage = "https://github.com/Dicklesworthstone/frankensonos";
    mainProgram = "fsonos";
  };
}

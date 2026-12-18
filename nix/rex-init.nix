{
  lib,
  runCommand,
  python3,
  amber,
  leaf,
  username,
}:

# Rex's init.lua: my config, then Amber, then Leaf's plugin block.
#
# The block matches what `leaf rex install` writes, so Leaf treats it as installed. Leaf
# rewrites its `-- open:` line to say what it shows, which changes init.lua and makes Rex's
# apps fetch the palette again; that's why Home Manager copies this file rather than linking it.
# Leaf leaves the rest alone as long as `-- plugin:` holds the FNV-1a hash of the plugin's source
# and `bin` names the binary that's running.
let
  plugin = "${leaf.src}/lua/leaf/init.lua";

  # The plugin runs Leaf with this PATH, which by default leaves out Nix's profiles
  path = lib.concatStringsSep ":" [
    "/etc/profiles/per-user/${username}/bin"
    "/run/current-system/sw/bin"
    "/nix/var/nix/profiles/default/bin"
    "${lib.homeDirectory}/.cargo/bin"
    "/usr/local/bin"
    "/usr/bin"
    "/bin"
    "/usr/sbin"
    "/sbin"
  ];
in
runCommand "rex-init.lua" { nativeBuildInputs = [ python3 ]; } ''
  hash=$(python3 -c '
  import sys
  h = 0xcbf29ce484222325
  for b in open(sys.argv[1], "rb").read():
      h = ((h ^ b) * 0x100000001b3) & 0xffffffffffffffff
  print(f"{h:016x}")
  ' ${plugin})

  cat ${../home-manager/config/rex/init.lua} > $out
  cat >> $out <<EOF

  -- Amber, the plugin manager. No plugins yet: it's here to experiment with.
  -- https://github.com/rawnly/amber
  local amber = dofile("${amber}/libexec/amber.lua")
  amber.setup({ plugins = {} })

  -- >>> leaf >>>
  -- Managed by Nix (nix/rex-init.nix); \`leaf rex uninstall\` doesn't stick.
  -- plugin: $hash
  dofile("${plugin}").setup({ bin = { "${lib.getExe leaf}" }, path = "${path}" })
  -- open: idle
  -- <<< leaf <<<
  EOF
''

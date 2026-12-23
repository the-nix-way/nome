{ writeShellApplication }:

writeShellApplication {
  name = "disk-scan";
  text = builtins.readFile ./disk-scan.sh;
}

# Measures the folders in $HOME, three levels deep, for Rex's disk block
# (home-manager/config/rex/disk/init.lua), which can't measure them itself:
# du takes over a minute on a full home folder, and a Lua block does one
# thing at a time.
#
# Writes $XDG_CACHE_HOME/rex-disk/home.tsv: a line with when it was measured,
# then du's lines, sizes in KiB. While it runs, the scanning file holds when
# it started.

cache="${XDG_CACHE_HOME:-$HOME/.cache}/rex-disk"
mkdir -p "$cache"
date +%s >"$cache/scanning"
tmp="$(mktemp "$cache/home.XXXXXX")"
trap 'rm -f "$tmp" "$cache/scanning"' EXIT

{
  printf '# measured %s\n' "$(date +%s)"
  # Folders it can't read are left out, rather than failing the scan
  /usr/bin/du -x -d 3 -k "$HOME" 2>/dev/null || true
} >"$tmp"
mv "$tmp" "$cache/home.tsv"

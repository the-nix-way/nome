{ pkgs }:

let
  inherit (pkgs.lib) fakeHash;

  nu =
    name: script:
    pkgs.nuenv.mkScript {
      inherit name script;
    };
in
[
  (pkgs.writeScriptBin "random-nix-hash" ''
    nix hash convert --from base16 --hash-algo sha1 --to nix32 "$(openssl rand -hex 20)"
  '')

  (pkgs.writeScriptBin "random-sha256-hash" ''
    echo -n "$(head -c 32 /dev/urandom)" | openssl dgst -sha256 -binary | openssl base64 | awk '{print "sha256-" $1}'
  '')

  # Build a package across all active DSP distributions and supported systems.
  # Extra args are passed to nix build, e.g. `dsp-all p11-kit --rebuild`.
  (pkgs.writeShellApplication {
    name = "dsp-all";
    text = ''
      if [ $# -lt 1 ]; then
        echo "usage: dsp-all <package> [nix build args...]" >&2
        exit 1
      fi
      pkg="$1"
      shift

      for dist in 25.11 26.05 rolling; do
        for sys in x86_64-linux aarch64-linux aarch64-darwin; do
          echo "=== secure-packages-$dist / $sys ==="
          nix build -L --no-link --print-out-paths "$@" \
            "https://flakehub.com/f/DeterminateSystems/secure-packages-$dist/*#legacyPackages.$sys.$pkg" \
            || echo "FAILED: $dist $sys"
        done
      done
    '';
  })

  # Download a video to ~/.misc
  (pkgs.writeShellApplication {
    name = "misc-dl";
    runtimeInputs = [ pkgs.yt-dlp ];
    text = ''
      if [ $# -ne 1 ]; then
        echo "usage: misc-dl '<url>'" >&2
        exit 1
      fi

      mkdir -p "$HOME/.misc"
      yt-dlp --paths "$HOME/.misc" -- "$1"
    '';
  })

  (nu "crate-hash" ''
    # Display the hash for a cargo crate
    def main [
      name: string, # Package name
      version: string, # Package version
    ] {
      nix-prefetch-url --type sha256 --unpack $"https://crates.io/api/v1/crates/($name)/($version)/download"
    }
  '')

  (nu "fake-hash" ''
    "${fakeHash}"
  '')

  (nu "find-port" ''
    # Find an open port for a local HTTP server
    def main [] {
      # Every port here is unprivileged and allowed by browsers, which block some lower ones (like 6000)
      for _ in 1..20 {
        let candidate = (port)
        # `port` only checks 127.0.0.1, so also rule out listeners on other addresses, including IPv6
        let listeners = (^/usr/sbin/lsof -nP $"-iTCP:($candidate)" -sTCP:LISTEN | complete | get stdout)
        if $candidate >= 49152 and ($listeners | is-empty) {
          return $candidate
        }
      }

      error make --unspanned { msg: "Couldn't find an open port" }
    }
  '')

  (nu "git-hash" ''
    # Get the hash for the GitHub URL at https://github.com/<owner>/<repo>/archive/<rev>.tar.gz
    def main [
      owner: string, # The repo owner
      repo: string, # The repo name
      rev: string # The Git revision
    ] {
      nix-prefetch-url --type sha256 --unpack $"https://github.com/($owner)/($repo)/archive/($rev).tar.gz"
    }
  '')

  (nu "has" ''
    # Search for a specific term in the local Nixpkgs repo
    def main [
      term: string # The search term
    ] {
      do {
        cd ~/nx/nixpkgs
        git grep $term
      }
    }
  '')

  (nu "wo" ''
    # See the path of an executable
    def main [
      executable: string, # The executable to trace
    ] {
      readlink $"(which $executable | get path.0)"
    }
  '')

  (nu "dvs" ''
    # Initialize a template from Nome
    def main [
      template: string, # The template to initialize
    ] {
      nix flake init --template $"https://flakehub.com/f/the-nix-way/nome/0.1#($template)"
    }
  '')

  (nu "heavy-cleanup" ''
    # Reclaim disk space from dev tooling: Nix, Docker, language caches, and build output in idle projects.
    # Everything removed is a cache or build output that gets re-downloaded or rebuilt on next use.
    def main [
      --days: int = 30, # Only clean projects idle for at least this many days (0 cleans every project)
      --node-days: int = 7, # The same for node_modules, which reinstalls quickly
      --target-hours: int = 48, # Only delete Rust target/ directories untouched for this many hours
    ] {
      let before = (free-bytes)

      print "> Cleaning up Nix with nh..."
      ${pkgs.nh}/bin/nh clean all

      # After garbage collection, so there's less to scan. Replaces identical files
      # in the store with hard links to one copy.
      print "> Deduplicating the Nix store..."
      nix store optimise

      docker-cleanup
      rust-cleanup
      js-cleanup
      misc-cleanup
      scanner-cleanup
      project-cleanup $days $node_days $target_hours

      let freed = ((free-bytes) - $before)
      print $"> Heavy cleanup complete, freed ($freed | into filesize) 🧹"
    }

    def docker-cleanup [] {
      if not (docker-running) {
        print "> Docker isn't running; skipping Docker"
        return
      }

      let images = (docker image ls --all --quiet | lines)
      if ($images | is-empty) {
        print "> No Docker images to delete"
      } else {
        print "> Deleting all Docker images..."
        docker image rm --force ...$images
      }

      print "> Pruning the Docker build cache..."
      docker builder prune --all --force
    }

    # Unpacked crate sources and git checkouts; Cargo re-extracts them from its .crate cache
    def rust-cleanup [] {
      if ($env.HOME | path join ".cargo" | path exists) {
        print "> Cleaning the Cargo registry and git caches..."
        ${pkgs.cargo-cache}/bin/cargo-cache --autoclean
      }
    }

    def js-cleanup [] {
      print "> Deleting the npm cache and npx packages..."
      [".npm/_cacache" ".npm/_npx"] | home-paths | remove-all

      # pnpm keeps one store per store version and never deletes the old ones
      if (installed pnpm) {
        let current = (do { cd $env.HOME; ^pnpm store path } | str trim | path expand)
        print "> Deleting old pnpm stores..."
        ["Library/pnpm/store" ".local/share/pnpm/store"]
        | home-paths
        | where {|root| $root | path exists }
        | each {|root| ls $root | where type == dir | get name }
        | flatten
        | where {|store| ($store | path expand) != $current }
        | remove-all

        print "> Pruning the pnpm store..."
        do { cd $env.HOME; ^pnpm store prune }
      }

      print "> Deleting the Yarn and Bun caches..."
      ["Library/Caches/Yarn" ".yarn/berry/cache" ".bun/install/cache"] | home-paths | remove-all

      # Keep only the newest download of each browser
      let puppeteer = ($env.HOME | path join ".cache/puppeteer")
      if ($puppeteer | path exists) {
        print "> Deleting old Puppeteer browsers..."
        ls $puppeteer
        | where type == dir
        | each {|browser| ls $browser.name | where type == dir | sort-by modified | drop 1 | get name }
        | flatten
        | remove-all
      }
    }

    def misc-cleanup [] {
      if (installed uv) {
        print "> Pruning the uv cache..."
        ^uv cache prune
      }

      if (installed go) {
        print "> Cleaning the Go build cache..."
        ^go clean -cache
      }
    }

    # Grype's vulnerability database; Grype downloads a fresh one on its next scan
    def scanner-cleanup [] {
      if (installed grype) {
        print "> Deleting the Grype database..."
        ^grype db delete
      }
    }

    # Rust target/ directories untouched for at least $target_hours hours, .next directories in
    # projects idle for at least $days days, and node_modules in ones idle for at least $node_days days
    def project-cleanup [days: int, node_days: int, target_hours: int] {
      print $"> Deleting Rust target/ untouched for ($target_hours)+ hours, .next in projects idle for ($days)+ days, and node_modules in ones idle for ($node_days)+ days, under ($env.HOME)..."
      let home = $env.HOME
      let now = (date now)

      (^${pkgs.findutils}/bin/find $home
        "(" -path $"($home)/.*" -o -path $"($home)/Library" -o -path $"($home)/Applications" -o -name .git -o -name .direnv ")" -prune
        -o -type d "(" -name target -o -name node_modules -o -name .next ")" -print -prune)
      | complete # find exits non-zero on unreadable directories; keep what it found
      | get stdout
      | lines
      | where {|dir|
          let project = ($dir | path dirname)
          let kind = ($dir | path basename)
          let manifest = if $kind == "target" { "Cargo.toml" } else { "package.json" }
          if not ($project | path join $manifest | path exists) {
            return false
          }
          match $kind {
            "target" => ((last-touched $dir $project) < ($now - ($target_hours * 1hr)))
            "node_modules" => ((last-active $project) < ($now - ($node_days * 1day)))
            _ => ((last-active $project) < ($now - ($days * 1day)))
          }
        }
      | remove-all
    }

    # When a Rust target/ directory was last touched: the newest of its project's activity and the
    # directories two levels into it, such as target/debug/deps, which every build that does
    # anything changes
    def last-touched [target: path, project: path]: nothing -> datetime {
      let built = (^${pkgs.findutils}/bin/find $target -maxdepth 2 -type d -print0
        | complete
        | get stdout
        | split row (char nul)
        | compact --empty
        | each {|d| ls --directory $d | get modified.0 })
      [(last-active $project)] | append $built | sort | last
    }

    # When a project was last worked on: its latest commit or Git index update, else the directory's mtime
    def last-active [dir: path]: nothing -> datetime {
      let root = (do { ^git -C $dir rev-parse --show-toplevel } | complete)
      if $root.exit_code != 0 {
        return (ls --directory $dir | get modified.0)
      }

      let root = ($root.stdout | str trim)
      let commit = (do { ^git -C $root log -1 --format=%cI } | complete | get stdout | str trim)
      let index = ($root | path join ".git/index")
      [
        (if ($commit | is-empty) { null } else { $commit | into datetime })
        (if ($index | path exists) { ls $index | get modified.0 } else { null })
        (ls --directory $root | get modified.0)
      ]
      | compact
      | sort
      | last
    }

    # Expand paths relative to the home directory
    def home-paths []: list<string> -> list<string> {
      each {|p| $env.HOME | path join $p }
    }

    def remove-all []: list<string> -> nothing {
      where {|p| $p | path exists }
      | each {|p|
          print $"  removing ($p)"
          rm --recursive --force $p
        }
      | ignore
    }

    def installed [name: string]: nothing -> bool {
      which $name | is-not-empty
    }

    # Available bytes on the volume that holds the home directory
    def free-bytes []: nothing -> int {
      (^df -k $env.HOME | lines | last | split row --regex '\s+' | get 3 | into int) * 1024
    }

    # Is the Docker daemon up and reachable?
    def docker-running []: nothing -> bool {
      (installed docker) and ((docker info | complete | get exit_code) == 0)
    }
  '')

  (nu "rex-toast-demo" ''
    # An example of a long-running script that shows its progress in a Rex toast: a floating
    # block in the top right of the active window, which says "Done" at the end and closes 5
    # seconds later. The toast reads the state file; see home-manager/config/rex/toast/init.lua.
    def main [
      --seconds: int = 60, # How long the pretend work takes
      --title: string = "Example task", # What the toast calls it
    ] {
      let state = ($env.XDG_CACHE_HOME? | default ($env.HOME | path join .cache) | path join rex-toast state.json)
      mkdir ($state | path dirname)
      report $state $title 0 false

      # The Lua runs in Rex, which fills in the session. Outside Rex there's nowhere to show
      # a toast, so the work goes ahead without one.
      let opened = (^rex do -e '
        local result, err = rex.session.new_layer {
          bounds = { 0.66, 0.02, 0.32, 0.12 },
          layout = rex.layout.block { flavor = "dev.toast.progress", label = "toast" },
          focus = false,
        }
        if err ~= nil then error(err, 0) end
        return result
      ' | complete)
      if $opened.exit_code != 0 {
        print --stderr $"Couldn't open the toast, so carrying on without it: ($opened.stderr | str trim)"
      }

      let steps = 100
      for step in 1..$steps {
        sleep ($seconds * 1sec / $steps)
        report $state $title $step false
      }
      report $state $title 100 true
      print $"($title) done"
    }

    # Writes the toast's state in one rename, so the toast never reads half a file
    def report [state: path, title: string, percent: int, done: bool] {
      let tmp = $"($state).tmp"
      { title: $title, percent: $percent, done: $done, updated: ((date now | into int) // 1_000_000_000) }
      | to json
      | save --force $tmp
      mv --force $tmp $state
    }
  '')

  (nu "weather" ''
    # Show the weather forecast from wttr.in
    def main [
      ...location: string, # Where to look; defaults to your current location
      --now (-n), # Show only the current conditions
      --short (-s), # Show a one-line summary
    ] {
      let place = if ($location | is-empty) { here } else { $location | str join " " }
      let query = if $short { "format=3" } else if $now { "F0" } else { "F" }
      let url = $"https://wttr.in/($place | str replace --all " " "+")?($query)"
      ^${pkgs.curl}/bin/curl --silent --show-error --fail-with-body $url
    }

    # Your location from macOS Location Services, or an empty string so that
    # wttr.in falls back to guessing from your IP address
    def here []: nothing -> string {
      let result = (^${pkgs.corelocationcli}/bin/CoreLocationCLI --json | complete)
      if $result.exit_code != 0 {
        print --stderr "Couldn't get your location from Location Services, so guessing from your IP address"
        return ""
      }

      let loc = ($result.stdout | from json)
      let city = ($loc | get --optional locality)
      if ($city | is-empty) {
        $"($loc.latitude),($loc.longitude)"
      } else {
        [$city ($loc | get --optional administrativeArea)] | compact --empty | str join ", "
      }
    }
  '')

  (nu "docker-cleanup" ''
    docker system prune -af
    docker volume prune -f
    docker image prune -af
  '')

  # Open up this directory in VS Code for editing
  (nu "cfg" ''
    code ${pkgs.lib.homeDirectory}/the-nix-way/nome
  '')
]

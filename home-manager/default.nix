{
  pkgs,
  stateVersion,
  username,
  imports,
}:

{
  home-manager = {
    backupFileExtension = "bak";
    useGlobalPkgs = true;
    useUserPackages = true;
    users.${username} =
      { lib, pkgs, ... }:
      {
        home = {
          activation = {
            createScreenshotsDir = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              run mkdir -p "$HOME/Pictures/Screenshots"
            '';

            # A writable copy rather than a link, since Leaf rewrites a line of it; see nix/rex-init.nix
            rexConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              run mkdir -p "$HOME/.config/rex"
              run rm -f "$HOME/.config/rex/init.lua"
              run install -m 644 ${pkgs.rex-init} "$HOME/.config/rex/init.lua"
            '';

            # Has a running Rex server pick up the new config, including the block plugins that
            # linkGeneration links. Without --autostart=false, rex would start a server that isn't running.
            rexConfigReload =
              lib.hm.dag.entryAfter
                [
                  "linkGeneration"
                  "rexConfig"
                ]
                ''
                  run "${pkgs.lib.homeDirectory}/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex" \
                    --autostart=false --timeout 5s config reload \
                    || echo "Couldn't reload the Rex config (is the Rex server running?); continuing"
                '';

            # macOS reverts wallpapers that live in the Nix store after a few seconds, so use a copy.
            # The store hash in the filename gives new content a new path, which macOS needs to reload it.
            setWallpaper =
              let
                name = baseNameOf "${pkgs.wallpaper}";
              in
              lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                wallpaper_dir="$HOME/Pictures/nome-wallpaper"
                run mkdir -p "$wallpaper_dir"
                run install -m 644 ${pkgs.wallpaper} "$wallpaper_dir/${name}"
                run ${pkgs.desktoppr}/bin/desktoppr "$wallpaper_dir/${name}" \
                  || echo "Couldn't set the wallpaper; continuing"
                run find "$wallpaper_dir" -type f ! -name "${name}" -delete
              '';
          };

          # For repos like Nixpkgs
          file.".config/starship-no-jj.toml".text = ''
            "$schema" = 'https://starship.rs/config-schema.json'

            [custom.jj-starship]
            disabled = true

            [git_commit]
            commit_hash_length = 4
            tag_symbol = "🔖 "

            [git_state]
            cherry_pick = "[🍒 PICKING](bold red)"
            format = "[($state($progress_current of $progress_total))]($style) "

            [git_status]
            ahead = "🏎💨"
            behind = "😰"
            conflicted = "🏳"
            deleted = "🗑"
            diverged = "😵"
            modified = "📝"
            renamed = "👅"
            staged = "[++($count)](green)"
            stashed = "📦"
            untracked = "🤷"
          '';

          inherit (pkgs.lib) homeDirectory;
          packages = import ./packages.nix { inherit pkgs; };
          sessionPath = [
            "$HOME/go/bin"
            "${pkgs.uutils-coreutils}/bin" # Use Rust coreutils
            "/etc/profiles/per-user/${username}/bin"
            "/run/current-system/sw/bin"
            "$HOME/.cargo/bin"
          ];
          sessionVariables = import ./env.nix { inherit pkgs username; };
          shellAliases = (import ./aliases.nix { inherit pkgs; }).shell;
          inherit stateVersion username;

          file = {
            # Ghostty config
            ".config/ghostty/config" = {
              text = ''
                theme = ${pkgs.themes.ghostty}
              '';
              executable = false;
            };

            # Rex config (init.lua is copied by activation.rexConfig)
            ".config/rex/autoname.lua".source = ./config/rex/autoname.lua;
            # Block plugins, which init.lua declares with rex.plugin
            ".config/rex/prem/init.lua".source = ./config/rex/prem/init.lua;
            ".config/rex/disk/init.lua".source = ./config/rex/disk/init.lua;
            ".config/rex/toast/init.lua".source = ./config/rex/toast/init.lua;

            # SwiftBar plugin: free disk space in the menu bar, refreshed every 5 minutes
            "SwiftBar/disk.5m.sh" = {
              text = ''
                #!/bin/sh
                echo "$(/bin/df -H / | /usr/bin/awk 'NR==2 {print $4}') free"
              '';
              executable = true;
            };
          };
        };
        launchd.agents = {
          clean-rust-targets = {
            enable = true;
            config = {
              LowPriorityIO = true;
              ProcessType = "Background";
              ProgramArguments = [
                (pkgs.lib.getExe (pkgs.callPackage ../nix/clean-rust-targets.nix { }))
              ];
              StandardErrorPath = "/tmp/clean-rust-targets.log";
              StandardOutPath = "/tmp/clean-rust-targets.log";
              StartInterval = 3600;
            };
          };
          # Measures the folders in my home folder for Rex's disk block, hourly and when the block
          # asks with launchctl kickstart, so that the block never waits for du; see nix/disk-scan.sh
          disk-scan = {
            enable = true;
            config = {
              LowPriorityIO = true;
              ProcessType = "Background";
              ProgramArguments = [
                (pkgs.lib.getExe (pkgs.callPackage ../nix/disk-scan.nix { }))
              ];
              RunAtLoad = true;
              StandardErrorPath = "/tmp/disk-scan.log";
              StandardOutPath = "/tmp/disk-scan.log";
              StartInterval = 3600;
            };
          };
          # Names Rex tabs and panes after their directories. It's a watcher rather than part of
          # init.lua; see the comment at the top of autoname.lua. The script's store path is used
          # so that editing it changes the agent and Home Manager restarts it.
          rex-autoname = {
            enable = true;
            config = {
              # Rex installs itself as an app, not through Nix
              ProgramArguments = [
                "${pkgs.lib.homeDirectory}/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
                "do"
                "${./config/rex/autoname.lua}"
                "--all"
              ];
              # Restart it if it exits, such as when the Rex server restarts
              KeepAlive = true;
              ProcessType = "Background";
              RunAtLoad = true;
              StandardErrorPath = "/tmp/rex-autoname.log";
              StandardOutPath = "/tmp/rex-autoname.log";
              ThrottleInterval = 30;
            };
          };
        };
        nix.package = null; # Make sure Home Manager doesn't overwrite my Nix
        imports = imports ++ [ ./claude-accounts.nix ];
        programs = import ./programs.nix { inherit pkgs; };
        services.ssh-agent.enable = true;
      };
  };
}

# Several Claude Code accounts side by side. Claude Code keeps its settings, history, and login
# in CLAUDE_CONFIG_DIR (~/.claude when unset), so each account gets its own directory, and a zsh
# hook sets the variable from the working directory on every cd. The default account keeps
# ~/.claude with the variable unset, exactly as if this module weren't there.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.claude-accounts;
  home = config.home.homeDirectory;

  account =
    { name, ... }:
    {
      options = {
        configDir = lib.mkOption {
          type = lib.types.str;
          default = "${home}/.claude-${name}";
          defaultText = lib.literalExpression ''"''${config.home.homeDirectory}/.claude-<name>"'';
          description = "Claude Code's config directory for this account. Ignored for the default account, which uses ~/.claude.";
        };

        directories = lib.mkOption {
          type = with lib.types; listOf str;
          default = [ ];
          example = [
            "oss"
            "/Volumes/code/personal"
          ];
          description = "Directories, and everything under them, that use this account. Relative paths are relative to the home directory.";
        };

        sharedPaths = lib.mkOption {
          type = with lib.types; listOf str;
          default = [ ];
          example = [
            "settings.json"
            "skills"
          ];
          description = "Paths in ~/.claude to link into this account's config directory, so both accounts use them. A path that already exists there as a real file is left alone.";
        };
      };
    };

  isDefault = name: name == cfg.default;
  others = lib.filterAttrs (name: _: !isDefault name) cfg.accounts;

  absolute = dir: if lib.hasPrefix "/" dir then dir else "${home}/${dir}";

  # The account for a directory: one case branch per account that lists directories
  dirBranches = lib.concatStrings (
    lib.mapAttrsToList (
      name: acct:
      lib.optionalString (acct.directories != [ ]) ''
        ${
          lib.concatMapStringsSep "|" (
            dir:
            let
              d = lib.escapeShellArg (absolute dir);
            in
            "${d}|${d}/*"
          ) acct.directories
        }) echo ${lib.escapeShellArg name} ;;
      ''
    ) cfg.accounts
  );

  # Points CLAUDE_CONFIG_DIR at an account's directory
  setBranches = lib.concatStrings (
    lib.mapAttrsToList (name: acct: ''
      ${lib.escapeShellArg name}) ${
        if isDefault name then
          "unset CLAUDE_CONFIG_DIR"
        else
          "export CLAUDE_CONFIG_DIR=${lib.escapeShellArg acct.configDir}"
      } ;;
    '') cfg.accounts
  );

  names = lib.concatMapStringsSep " " lib.escapeShellArg (lib.attrNames cfg.accounts);

  # `claude-<name>` runs Claude Code as that account, wherever you are
  commands = lib.mapAttrsToList (
    name: acct:
    pkgs.writeShellScriptBin "claude-${name}" (
      if isDefault name then
        ''
          unset CLAUDE_CONFIG_DIR
          exec claude "$@"
        ''
      else
        ''
          export CLAUDE_CONFIG_DIR=${lib.escapeShellArg acct.configDir}
          exec claude "$@"
        ''
    )
  ) cfg.accounts;

  # Names the account Claude Code would use here
  whichAccount = pkgs.writeShellScriptBin "claude-account" ''
    case "''${CLAUDE_CONFIG_DIR:-}" in
      "") echo ${lib.escapeShellArg cfg.default} ;;
    ${
      lib.concatStrings (
        lib.mapAttrsToList (name: acct: ''
          ${lib.escapeShellArg acct.configDir}) echo ${lib.escapeShellArg name} ;;
        '') others
      )
    }  *) echo "unknown ($CLAUDE_CONFIG_DIR)" ;;
    esac
  '';
in
{
  options.programs.claude-accounts = {
    enable = lib.mkEnableOption "switching Claude Code accounts by directory";

    prompt = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether plain `claude` in an interactive zsh asks which account to run as, with the
        directory's account preselected. It doesn't ask in a shell `claude-use` pinned, when
        input or output isn't a terminal, or for `-p`, `--version`, and `--help`.
      '';
    };

    default = lib.mkOption {
      type = lib.types.str;
      description = "The account used outside every listed directory. It keeps ~/.claude.";
    };

    accounts = lib.mkOption {
      type = with lib.types; attrsOf (submodule account);
      default = { };
      description = "Claude Code accounts by name. Each gets a `claude-<name>` command.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.accounts ? ${cfg.default};
        message = "programs.claude-accounts.default (${cfg.default}) must name one of programs.claude-accounts.accounts.";
      }
    ];

    home.packages = commands ++ [ whichAccount ];

    # A function, since a script can't change its shell's environment
    programs.zsh.initContent = ''
      # Claude Code accounts (see home-manager/claude-accounts.nix)
      _claude_account_for_dir() {
        case "$1" in
      ${dirBranches}    *) echo ${lib.escapeShellArg cfg.default} ;;
        esac
      }

      _claude_account_set() {
        case "$1" in
      ${setBranches}    *) return 1 ;;
        esac
      }

      # Follows the working directory unless `claude-use` pinned an account
      _claude_account() {
        [ -n "''${CLAUDE_ACCOUNT_PIN:-}" ] && return
        _claude_account_set "$(_claude_account_for_dir "$PWD")"
      }

      claude-use() {
        case "''${1:-}" in
          "")
            if [ -n "''${CLAUDE_ACCOUNT_PIN:-}" ]; then
              echo "$CLAUDE_ACCOUNT_PIN (pinned in this shell; \`claude-use auto\` to follow directories)"
            else
              echo "$(_claude_account_for_dir "$PWD") (from this directory)"
            fi
            ;;
          auto)
            unset CLAUDE_ACCOUNT_PIN
            _claude_account
            echo "$(_claude_account_for_dir "$PWD") (from this directory)"
            ;;
          -h|--help)
            echo "usage: claude-use [auto|${lib.concatStringsSep "|" (lib.attrNames cfg.accounts)}]"
            ;;
          *)
            if ! _claude_account_set "$1"; then
              echo "claude-use: no account named '$1'; accounts: ${lib.concatStringsSep ", " (lib.attrNames cfg.accounts)}" >&2
              return 1
            fi
            export CLAUDE_ACCOUNT_PIN="$1"
            echo "$1 (pinned in this shell)"
            ;;
        esac
      }

      _claude_use() { compadd auto ${names} }
      (( $+functions[compdef] )) && compdef _claude_use claude-use

      ${lib.optionalString cfg.prompt ''
        # Plain `claude` asks which account to run as; Enter takes this directory's
        claude() {
          case "''${1:-}" in
            -p|--print|-v|--version|-h|--help) command claude "$@"; return ;;
          esac
          if [ -n "''${CLAUDE_ACCOUNT_PIN:-}" ] || [ ! -t 0 ] || [ ! -t 1 ]; then
            command claude "$@"
            return
          fi

          local -a accounts=(${names})
          local default=$(_claude_account_for_dir "$PWD")
          local i choice key
          print "Claude Code account:"
          for i in {1..$#accounts}; do
            if [[ $accounts[i] == $default ]]; then
              print -P "  %B$i) $accounts[i]%b (Enter)"
            else
              print "  $i) $accounts[i]"
            fi
          done
          while [ -z "$choice" ]; do
            read -rsk1 key
            case "$key" in
              $'\n'|$'\r') choice=$default ;;
              q|$'\e') return 130 ;;
              <->) (( key >= 1 && key <= $#accounts )) && choice=$accounts[key] ;;
              *)
                # The first letter of an account's name, if only one starts with it
                local -a matches=(''${(M)accounts:#$key*})
                (( $#matches == 1 )) && choice=$matches[1]
                ;;
            esac
          done
          print "→ $choice"
          (_claude_account_set "$choice" && command claude "$@")
        }
      ''}
      autoload -Uz add-zsh-hook
      add-zsh-hook chpwd _claude_account
      _claude_account
    '';

    # Real directories, so Claude Code can write its state; only the shared paths are links
    home.activation.claudeAccounts = lib.hm.dag.entryAfter [ "writeBoundary" ] (
      lib.concatStrings (
        lib.mapAttrsToList (_: acct: ''
          run mkdir -p ${lib.escapeShellArg acct.configDir}
          ${lib.concatMapStrings (path: ''
            if [ ! -e ${lib.escapeShellArg "${acct.configDir}/${path}"} ] || [ -L ${lib.escapeShellArg "${acct.configDir}/${path}"} ]; then
              run ln -sfn ${lib.escapeShellArg "${home}/.claude/${path}"} ${lib.escapeShellArg "${acct.configDir}/${path}"}
            fi
          '') acct.sharedPaths}
        '') others
      )
    );
  };
}

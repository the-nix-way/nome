# Run the env.sh script (if it exists). That script is meant to contain secrets, tokens, and
# other things you don't want to put in your Nix config. This is quite "impure" but a
# reasonable workaround.
if [ -e ~/.env.sh ]; then
  . ~/.env.sh
fi

if [ -n "${REX_BIN_DIR:-}" ]; then
  export PATH="$REX_BIN_DIR:$PATH"
fi

# Rex comes from outside Nix, so its completion is generated at shell startup rather than
# installed into fpath. This runs after Home Manager's compinit, so compdef is available.
if command -v rex >/dev/null 2>&1; then
  source <(rex completion zsh)
fi

bindkey '\e[3~' delete-char

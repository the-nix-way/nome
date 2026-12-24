{ pkgs }:

let
  ai = with pkgs; [ antigravity-cli ];

  basic = with pkgs; [
    findutils
    tree
    unzip
    wget
    zstd
  ];

  bin = import ./bin.nix { inherit pkgs; };

  buildTools = with pkgs; [ cmake ];

  databaseTools = with pkgs; [
    postgresql_18
    redis
    sqlfluff
  ];

  devOpsTools = with pkgs; [
    dive
    flyctl
    kubectl
    kubectx
  ];

  versionControlTools = with pkgs; [
    difftastic
    git-crypt
    diff-so-fancy
    gitflow
  ];

  jsTools = with pkgs; [
    biome
    bun
    nodejs
    oxlint
    pnpm
  ];

  docsTools = with pkgs; [ zensical ];

  misc = with pkgs; [
    amber
    asciinema
    bottom
    btop
    buf
    cue
    curl
    doctl
    duckdb
    duf
    dust
    easy-template
    fastfetch
    ffmpeg
    gleam
    glow
    hugo
    hyperfine
    jid
    jj-starship
    jq
    leaf
    mprocs
    netlify-cli
    ngrok
    opa
    pinact
    pkg-config
    process-compose
    protobuf
    qemu
    rumdl
    static-web-server
    swiftbar
    tailwindcss_4
    typst
    uutils-coreutils
    vhs
    watchexec
    worker-build
    wrk
    xh
    yq
    yt-dlp
    zizmor
  ];

  nixTools = with pkgs; [
    dvt
    fh
    flakeaudit
    flakebom
    flake-checker
    flake-iter
    nh
    nixfmt
    nvd
    statix
  ];

  pythonTools = with pkgs; [
    python315
    uv
  ];

  rustTools = with pkgs; [
    rustToolchain
    bacon
    cargo-edit
    cargo-generate
    cargo-machete
    cargo-watch
  ];

  scripts = with pkgs; [
    (writeScriptBin "pk" ''
      if [ $# -eq 0 ]; then
        echo "No process name supplied"
      fi

      for proc in $1; do
        pgrep -f $proc | xargs kill -9
      done
    '')
  ];

  security = with pkgs; [
    certstrap
    cosign
    grype
    pinentry_mac
    syft
  ];
in
ai
++ basic
++ bin
++ buildTools
++ databaseTools
++ devOpsTools
++ docsTools
++ jsTools
++ misc
++ nixTools
++ pythonTools
++ rustTools
++ scripts
++ security
++ versionControlTools

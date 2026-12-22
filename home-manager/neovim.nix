{ pkgs }:

{
  enable = true;
  # Sets alias vim=nvim
  vimAlias = true;

  extraConfig = builtins.readFile ./config/.vimrc;

  # Neovim plugins
  plugins = with pkgs.vimPlugins; [
    ctrlp-vim
    gruvbox
    nerdtree
    tabular
    tokyonight-nvim
    vim-cpp-enhanced-highlight
    vim-nix
    # Finagle/Linkerd delegation tables (no published plugin exists)
    (pkgs.vimUtils.buildVimPlugin {
      pname = "dtab-vim";
      version = "local";
      src = ./config/dtab/vim;
    })
    {
      # Tree-sitter parsers and queries; highlighting is enabled per filetype
      plugin = nvim-treesitter.withPlugins (p: [
        p.meson
        p.nu
      ]);
      type = "lua";
      config = ''
        -- Neovim doesn't detect MDX, so treat it as Markdown for highlighting
        vim.filetype.add({ extension = { mdx = "mdx" } })
        vim.treesitter.language.register("markdown", "mdx")

        vim.api.nvim_create_autocmd("FileType", {
          pattern = { "mdx", "meson", "nu" },
          callback = function() vim.treesitter.start() end,
        })
      '';
    }
  ];
}

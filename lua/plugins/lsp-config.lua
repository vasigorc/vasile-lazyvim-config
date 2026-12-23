return {
  {
    "neovim/nvim-lspconfig",
    opts = {
      servers = {
        -- Configure protols to only handle .proto files
        protols = {
          filetypes = { "proto" },
        },
        clangd = {
          filetypes = { "c", "cpp", "objc", "objcpp" },
        },
        nil_ls = {},
        ruby_lsp = {
          mason = false,
        },
        -- rubocop and sorbet go through Bundler to run the versions in the
        -- project's Gemfile.lock, not the newest ones in GEM_HOME.
        -- ruby_lsp doesn't need this: it builds its own bundle.
        rubocop = {
          mason = false,
          cmd = { "bundle", "exec", "rubocop", "--lsp" },
        },
        sorbet = {
          mason = false,
          cmd = { "bundle", "exec", "srb", "tc", "--lsp" },
          handlers = {
            ["textDocument/publishDiagnostics"] = function(err, result, ctx, config)
              if result and result.uri and not result.uri:match("^%w+://") then
                result.uri = "file://" .. vim.fn.getcwd() .. "/" .. result.uri
              end
              return vim.lsp.diagnostic.on_publish_diagnostics(err, result, ctx, config)
            end,
          },
        },
      },
    },
  },

  -- Ensure the necessary tools are installed through Mason
  {
    "mason-org/mason.nvim",
    opts = function(_, opts)
      -- Put Mason's bin dir last on PATH, so tool versions that the project
      -- environment provides win. Mason's copies are only a fallback.
      opts.PATH = "append"
      opts.ensure_installed = opts.ensure_installed or {}
      vim.list_extend(opts.ensure_installed, {
        "eslint-lsp",
        "prettier",
        "protols",
      })
    end,
  },
}

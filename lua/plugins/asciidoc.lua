return {
  -- AsciiDoc Preview plugin
  {
    "tigion/nvim-asciidoc-preview",
    ft = { "asciidoc" },
    build = "cd server && pnpm install",
    config = function()
      require("asciidoc-preview").setup({
        server = {
          converter = "js",
          port = 11235,
        },
        preview = {
          position = "current",
        },
      })
    end,
    keys = {
      { "<leader>ap", "<cmd>AsciiDocPreview<cr>", desc = "Preview AsciiDoc" },
      { "<leader>as", "<cmd>AsciiDocPreviewStop<cr>", desc = "Stop AsciiDoc Preview" },
      { "<leader>ao", "<cmd>AsciiDocPreviewOpen<cr>", desc = "Open AsciiDoc Preview" },
    },
  },
  -- TreeSitter configuration for AsciiDoc
  {
    "nvim-treesitter/nvim-treesitter",
    opts = function(_, opts)
      opts.ensure_installed = opts.ensure_installed or {}
      vim.list_extend(opts.ensure_installed, { "asciidoc", "asciidoc_inline" })
    end,
    init = function()
      -- nvim-treesitter doesn't ship AsciiDoc, so register its parsers here.
      -- Block and inline markup are separate grammars in the same repo.
      vim.api.nvim_create_autocmd("User", {
        group = vim.api.nvim_create_augroup("asciidoc_parsers", { clear = true }),
        pattern = "TSUpdate",
        callback = function()
          local parsers = require("nvim-treesitter.parsers")
          for _, lang in ipairs({ "asciidoc", "asciidoc_inline" }) do
            local dir = "tree-sitter-" .. lang
            parsers[lang] = {
              install_info = {
                url = "https://github.com/cathaysia/tree-sitter-asciidoc",
                revision = "882e43173427b831cd0d98ab3525501bed6ea214",
                location = dir,
                queries = dir .. "/queries",
              },
            }
          end
        end,
      })

      -- File type detection
      vim.filetype.add({
        extension = {
          adoc = "asciidoc",
          asciidoc = "asciidoc",
        },
      })

      -- AsciiDoc-specific settings
      vim.api.nvim_create_autocmd("FileType", {
        pattern = { "asciidoc" },
        callback = function()
          vim.opt_local.wrap = true
          vim.opt_local.spell = true
          vim.opt_local.conceallevel = 2
          -- Add syntax settings
          vim.opt_local.syntax = "asciidoc"
          -- Set textwidth for better formatting
          vim.opt_local.textwidth = 100
          -- Enable auto-formatting
          vim.opt_local.formatoptions:append("tcqn")
          -- Set comment format
          vim.opt_local.comments = "fb:*,fb:-,fb:.,n:>"
        end,
      })
    end,
  },
}

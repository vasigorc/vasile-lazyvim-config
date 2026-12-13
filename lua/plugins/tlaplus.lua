-- TLA+ support: tree-sitter highlighting, tla.nvim integration, optional
-- external model checking via NVIM_TLA_CHECK_CMD, and opt-in Unicode support
-- via NVIM_TLA_UNICODE=1.
-- Machine-specific values come from NVIM_TLA_JAVA, NVIM_TLA_TOOLS_JAR,
-- NVIM_TLA_UNICODE, and NVIM_TLA_CHECK_CMD; unset or empty values fall back
-- to plugin defaults.
-- tla2tools.jar is never auto-downloaded on buffer open; use explicit :TlaInstall.

local install_attempted = false

local function warn_missing_parser()
  vim.notify(
    "TLA+ tree-sitter parser is not installed. Run :TSInstall tlaplus.",
    vim.log.levels.WARN,
    { title = "TLA+" }
  )
end

local specs = {
  {
    "nvim-treesitter/nvim-treesitter",
    opts = function(_, opts)
      if type(opts.ensure_installed) == "table" and not vim.tbl_contains(opts.ensure_installed, "tlaplus") then
        table.insert(opts.ensure_installed, "tlaplus")
      end
      return opts
    end,
  },
  {
    "susliko/tla.nvim",
    ft = { "tla" },
    dependencies = { "nvim-lua/plenary.nvim" },
    init = function()
      vim.treesitter.language.register("tlaplus", "tla")

      vim.api.nvim_create_user_command("TlaCheckCmd", function()
        require("config.tlaplus").run_external_check()
      end, { desc = "Check TLA+ model with NVIM_TLA_CHECK_CMD" })

      vim.api.nvim_create_user_command("TlaInitCfg", function(cmd_opts)
        require("config.tlaplus").init_cfg(0, { force = cmd_opts.bang })
      end, { bang = true, desc = "Create (or open) sibling .cfg for current TLA+ spec" })

      vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("tlaplus_treesitter", { clear = true }),
        pattern = "tla",
        callback = function(ev)
          if pcall(vim.treesitter.start, ev.buf, "tlaplus") then
            return
          end
          if install_attempted then
            return
          end
          install_attempted = true

          local ok_ts, ts = pcall(require, "nvim-treesitter")
          if ok_ts and type(ts.install) == "function" then
            local ok_call, task = pcall(ts.install, { "tlaplus" })
            if ok_call and task and type(task.await) == "function" then
              task:await(function()
                vim.schedule(function()
                  local started_any = false
                  local had_tla_buf = false
                  for _, b in ipairs(vim.api.nvim_list_bufs()) do
                    if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].filetype == "tla" then
                      had_tla_buf = true
                      if pcall(vim.treesitter.start, b, "tlaplus") and vim.treesitter.highlighter.active[b] then
                        started_any = true
                      end
                    end
                  end
                  local ev_unhighlighted = vim.api.nvim_buf_is_valid(ev.buf)
                    and not vim.treesitter.highlighter.active[ev.buf]
                  if ev_unhighlighted or (had_tla_buf and not started_any) then
                    warn_missing_parser()
                  end
                end)
              end)
              return
            end
          end
          warn_missing_parser()
        end,
      })

      vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("tlaplus_keymaps", { clear = true }),
        pattern = "tla",
        callback = function(ev)
          vim.keymap.set("n", "<localleader>c", function()
            require("config.tlaplus").check_model(ev.buf)
          end, { buffer = ev.buf, desc = "Check TLA+ model" })

          vim.keymap.set("n", "<leader>ss", function()
            local ok_snacks, snacks = pcall(require, "snacks")
            if not ok_snacks or not snacks.picker or type(snacks.picker.treesitter) ~= "function" then
              vim.notify("snacks.picker.treesitter is not available.", vim.log.levels.WARN, { title = "TLA+" })
              return
            end
            snacks.picker.treesitter()
          end, { buffer = ev.buf, desc = "Goto Symbol (Treesitter)" })
        end,
      })
    end,
    opts = function()
      return require("config.tlaplus").build_tla_opts()
    end,
    config = function(_, opts)
      local tlaplus = require("config.tlaplus")
      local has_check_cmd = tlaplus.has_check_cmd()

      local ok_install, install = pcall(require, "tla.install")
      local orig_download = ok_install
          and type(install) == "table"
          and type(install.install_tla2tools) == "function"
          and install.install_tla2tools
        or nil
      if orig_download then
        install.install_tla2tools = function() end
      end

      local orig_notify = vim.notify
      if has_check_cmd then
        vim.notify = function(msg, level, notify_opts)
          if
            type(msg) == "string"
            and msg:find("Neither 'java_executable' config nor 'JAVA_HOME' variable are set", 1, true)
          then
            return
          end
          return orig_notify(msg, level, notify_opts)
        end
      end

      local ok, err = pcall(function()
        require("tla").setup(opts)
      end)

      vim.notify = orig_notify
      if orig_download then
        install.install_tla2tools = orig_download
      end

      tlaplus.wrap_tla_commands(opts, ok, err)

      if not ok then
        vim.notify(
          string.format(
            "tla.nvim setup failed (%s). Set NVIM_TLA_TOOLS_JAR to a local tla2tools.jar or run :TlaInstall.",
            tostring(err)
          ),
          vim.log.levels.WARN,
          { title = "TLA+" }
        )
        return
      end

      local effective_jar = tlaplus.resolve_jar(opts)
      if tlaplus.is_nonempty(opts.tla2tools) and vim.fn.filereadable(opts.tla2tools) == 0 then
        vim.notify(
          string.format("NVIM_TLA_TOOLS_JAR points to a missing or unreadable file: %s", opts.tla2tools),
          vim.log.levels.WARN,
          { title = "TLA+" }
        )
      elseif
        not tlaplus.is_nonempty(opts.tla2tools)
        and vim.fn.filereadable(effective_jar) == 0
        and not has_check_cmd
      then
        vim.notify(
          string.format(
            "tla2tools.jar is not installed (%s). Run :TlaInstall or set NVIM_TLA_TOOLS_JAR.",
            effective_jar
          ),
          vim.log.levels.WARN,
          { title = "TLA+" }
        )
      end
    end,
  },
  {
    "stevearc/conform.nvim",
    optional = true,
    opts = {
      formatters_by_ft = {
        tla = function()
          if vim.fn.executable("tlafmt") == 1 then
            return { "tlafmt", "tla_align_def" }
          end
          return { "tla_align_def" }
        end,
      },
      formatters = {
        tlafmt = {
          command = "tlafmt",
          args = { "--stdin" },
          stdin = true,
        },
        tla_align_def = {
          meta = {
            description = "Align TLA+ definitions (== / ≜), IF/THEN/ELSE, bullet lists, and =/\\in.",
          },
          format = function(_, _, lines, callback)
            callback(nil, require("config.tlaplus").align_definitions(lines))
          end,
        },
      },
    },
  },
}

if require("config.tlaplus").unicode_enabled() then
  table.insert(specs, {
    "tlaplus-community/tlaplus-nvim-plugin",
    ft = { "tla" },
    cmd = { "TlaMappingsAdd", "TlaMappingsRemove", "TlaMappingsEnable", "TlaMappingsDisable" },
    init = function()
      if vim.g.tlaplus_mappings_enable == nil then
        vim.g.tlaplus_mappings_enable = true
      end
      if vim.g.tlaplus_mappings_use_abbrev == nil then
        vim.g.tlaplus_mappings_use_abbrev = true
      end
    end,
    config = function()
      -- Lazy-loading on `ft = { "tla" }` runs after the initial BufRead/BufNewFile
      -- event, so apply mappings to any already-loaded `tla` buffers once.
      if not vim.g.tlaplus_mappings_enable then
        return
      end
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if
          vim.api.nvim_buf_is_loaded(buf)
          and vim.bo[buf].filetype == "tla"
          and not vim.b[buf].tlaplus_mappings_defined
        then
          vim.api.nvim_buf_call(buf, function()
            vim.cmd("TlaMappingsAdd")
          end)
        end
      end
    end,
  })
end

return specs

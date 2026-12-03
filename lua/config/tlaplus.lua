-- Helpers and commands for TLA+ model checking and tla.nvim integration.
-- Pure functions (is_nonempty, has_check_cmd, build_tla_opts, resolve_jar,
-- resolve_java, spec_paths, build_check_cmd) have no Neovim UI side effects
-- so headless unit tests can exercise them directly.

local M = {}

local active_terminal = nil

---@param val any
---@return boolean
function M.is_nonempty(val)
  return type(val) == "string" and vim.trim(val) ~= ""
end

---@param env? table<string, string|nil>
---@return boolean
function M.has_check_cmd(env)
  env = env or vim.env
  return M.is_nonempty(env.NVIM_TLA_CHECK_CMD)
end

---@param env? table<string, string|nil>
---@return boolean
function M.unicode_enabled(env)
  env = env or vim.env
  return env.NVIM_TLA_UNICODE == "1"
end

---@param env? table<string, string|nil>
---@return table<string, string>
function M.build_tla_opts(env)
  env = env or vim.env
  local opts = {}
  if M.is_nonempty(env.NVIM_TLA_JAVA) then
    opts.java_executable = vim.fs.normalize(vim.trim(env.NVIM_TLA_JAVA), { expand_env = false })
  end
  if M.is_nonempty(env.NVIM_TLA_TOOLS_JAR) then
    opts.tla2tools = vim.fs.normalize(vim.trim(env.NVIM_TLA_TOOLS_JAR), { expand_env = false })
  end
  return opts
end

---@param opts? table
---@param cache_dir? string
---@return string
function M.resolve_jar(opts, cache_dir)
  opts = opts or {}
  if M.is_nonempty(opts.tla2tools) then
    return opts.tla2tools
  end
  return vim.fs.joinpath(cache_dir or vim.fn.stdpath("cache"), "tla.nvim", "tla2tools.jar")
end

---@param opts? table
---@param env? table<string, string|nil>
---@return string|nil
function M.resolve_java(opts, env)
  opts = opts or {}
  env = env or vim.env
  if M.is_nonempty(opts.java_executable) then
    return opts.java_executable
  end
  if M.is_nonempty(env.JAVA_HOME) then
    return vim.fs.joinpath(vim.fs.normalize(vim.trim(env.JAVA_HOME), { expand_env = false }), "bin", "java")
  end
  return nil
end

---@param spec_path? string
---@return { spec: string, cfg: string, dir: string }|nil, string|nil
function M.spec_paths(spec_path)
  if not M.is_nonempty(spec_path) then
    return nil, "Current buffer is not a saved .tla file."
  end
  local abs = vim.fs.normalize(vim.fn.fnamemodify(vim.trim(spec_path), ":p"), { expand_env = false })
  if not abs:match("%.tla$") then
    return nil, string.format("Expected a .tla file, got: %s", abs)
  end
  return {
    spec = abs,
    cfg = abs:gsub("%.tla$", ".cfg"),
    dir = vim.fs.dirname(abs),
  }
end

---@param template? string
---@param spec_path? string
---@param escape_fn? fun(s: string): string
---@return string|nil, table|string
function M.build_check_cmd(template, spec_path, escape_fn)
  if not M.is_nonempty(template) then
    return nil, "NVIM_TLA_CHECK_CMD is not set."
  end
  local paths, err = M.spec_paths(spec_path)
  if not paths then
    return nil, err
  end

  local esc = escape_fn or vim.fn.shellescape
  local cmd = vim.trim(template)
  if not cmd:find("{spec}", 1, true) then
    cmd = cmd .. " -config {cfg} {spec}"
  end

  local values = {
    spec = esc(paths.spec),
    cfg = esc(paths.cfg),
    dir = esc(paths.dir),
  }
  local rendered = (cmd:gsub("{(%a+)}", function(key)
    return values[key]
  end))
  return rendered, paths
end

---@param cmd_name string
---@param fn function
---@param effective_jar string
---@param effective_java string|nil
---@param custom_jar boolean
---@param setup_ok boolean
---@param setup_err any
---@return function
local function guard_tla_command(cmd_name, fn, effective_jar, effective_java, custom_jar, setup_ok, setup_err)
  return function(...)
    if not setup_ok then
      vim.notify(
        string.format("%s unavailable: tla.nvim setup failed (%s).", cmd_name, tostring(setup_err)),
        vim.log.levels.ERROR,
        { title = "TLA+" }
      )
      return false
    end
    if vim.fn.filereadable(effective_jar) == 0 then
      local msg = custom_jar
          and string.format(
            "%s requires a readable tla2tools.jar, but NVIM_TLA_TOOLS_JAR points to a missing or unreadable file: %s. Fix NVIM_TLA_TOOLS_JAR.",
            cmd_name,
            effective_jar
          )
        or string.format(
          "%s requires tla2tools.jar (%s). Set NVIM_TLA_TOOLS_JAR or run :TlaInstall.",
          cmd_name,
          effective_jar
        )
      vim.notify(msg, vim.log.levels.ERROR, { title = "TLA+" })
      return false
    end
    if not effective_java or vim.fn.executable(effective_java) == 0 then
      vim.notify(
        string.format("%s requires an executable Java binary. Set NVIM_TLA_JAVA or JAVA_HOME.", cmd_name),
        vim.log.levels.ERROR,
        { title = "TLA+" }
      )
      return false
    end
    local res = fn(...)
    if res == nil then
      return true
    end
    return res
  end
end

---Idempotently wrap tla.nvim commands on the loaded module tables so
---`:Lazy reload tla.nvim` re-applies guards to fresh tables.
---@param opts? table
---@param setup_ok boolean
---@param setup_err any
function M.wrap_tla_commands(opts, setup_ok, setup_err)
  opts = opts or {}
  local effective_jar = M.resolve_jar(opts)
  local effective_java = M.resolve_java(opts)
  local custom_jar = M.is_nonempty(opts.tla2tools)

  local ok_tla, tla = pcall(require, "tla")
  if ok_tla and type(tla) == "table" and not tla._tlaplus_guarded then
    if type(tla.translate) == "function" then
      tla.translate = guard_tla_command(
        ":TlaTranslate",
        tla.translate,
        effective_jar,
        effective_java,
        custom_jar,
        setup_ok,
        setup_err
      )
    end
    if type(tla.check) == "function" then
      tla.check =
        guard_tla_command(":TlaCheck", tla.check, effective_jar, effective_java, custom_jar, setup_ok, setup_err)
    end
    tla._tlaplus_guarded = true
  end

  local ok_install, install = pcall(require, "tla.install")
  if
    ok_install
    and type(install) == "table"
    and type(install.install_tla2tools) == "function"
    and not install._tlaplus_guarded
  then
    local orig_install = install.install_tla2tools
    install.install_tla2tools = function(...)
      local ok, err = pcall(orig_install, ...)
      if not ok then
        vim.notify(
          string.format(
            ":TlaInstall failed (%s). Download tla2tools.jar manually and set NVIM_TLA_TOOLS_JAR.",
            tostring(err)
          ),
          vim.log.levels.ERROR,
          { title = "TLA+" }
        )
      end
    end
    install._tlaplus_guarded = true
  end
end

---@param bufnr? integer
---@return { spec: string, cfg: string, dir: string }|nil
local function prepare_spec(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local paths, err = M.spec_paths(vim.api.nvim_buf_get_name(bufnr))
  if not paths then
    vim.notify(err, vim.log.levels.ERROR, { title = "TLA+" })
    return nil
  end

  if vim.bo[bufnr].modified then
    local ok_save, save_err = pcall(vim.api.nvim_buf_call, bufnr, function()
      vim.cmd("silent update")
    end)
    if not ok_save then
      local err_msg = tostring(save_err):match("E%d+:[^\n]*") or tostring(save_err)
      vim.notify(string.format("Failed to save %s: %s", paths.spec, err_msg), vim.log.levels.ERROR, { title = "TLA+" })
      return nil
    end
    if vim.bo[bufnr].modified then
      vim.notify(
        string.format("Failed to save %s: buffer still has unsaved changes.", paths.spec),
        vim.log.levels.ERROR,
        { title = "TLA+" }
      )
      return nil
    end
  end

  if vim.fn.filereadable(paths.cfg) == 0 then
    vim.notify(
      string.format("Missing or unreadable model config file: %s", paths.cfg),
      vim.log.levels.ERROR,
      { title = "TLA+" }
    )
    return nil
  end

  return paths
end

local function close_active_terminal()
  if not active_terminal then
    return
  end
  local prev_buf = active_terminal.buf
  pcall(function()
    active_terminal:close({ buf = true })
  end)
  if prev_buf and vim.api.nvim_buf_is_valid(prev_buf) then
    pcall(vim.api.nvim_buf_delete, prev_buf, { force = true })
  end
  active_terminal = nil
end

---@param bufnr? integer
---@return boolean
function M.run_external_check(bufnr)
  if not M.has_check_cmd() then
    vim.notify(
      "NVIM_TLA_CHECK_CMD is not set. Set it to an external TLC command or use :TlaCheck.",
      vim.log.levels.WARN,
      { title = "TLA+" }
    )
    return false
  end

  local paths = prepare_spec(bufnr)
  if not paths then
    return false
  end

  local cmd, err = M.build_check_cmd(vim.env.NVIM_TLA_CHECK_CMD, paths.spec)
  if not cmd then
    vim.notify(tostring(err), vim.log.levels.ERROR, { title = "TLA+" })
    return false
  end

  local ok_snacks, snacks = pcall(require, "snacks")
  if not ok_snacks or not snacks.terminal or type(snacks.terminal.open) ~= "function" then
    vim.notify("snacks.terminal is not available to run NVIM_TLA_CHECK_CMD.", vim.log.levels.ERROR, { title = "TLA+" })
    return false
  end

  close_active_terminal()
  active_terminal = snacks.terminal.open(cmd, {
    cwd = paths.dir,
    interactive = false,
    auto_close = false,
    win = {
      position = "bottom",
      height = 0.35,
      enter = false,
    },
  })
  return true
end

---@param bufnr? integer
---@return boolean
function M.check_model(bufnr)
  if M.has_check_cmd() then
    return M.run_external_check(bufnr)
  end

  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local paths = prepare_spec(bufnr)
  if not paths then
    return false
  end

  local ok, res = pcall(vim.api.nvim_buf_call, bufnr, function()
    return require("tla").check()
  end)
  if not ok then
    local err_msg = tostring(res):match("E%d+:[^\n]*") or tostring(res)
    vim.notify(string.format(":TlaCheck failed: %s", err_msg), vim.log.levels.ERROR, { title = "TLA+" })
    return false
  end
  return res ~= false
end

return M

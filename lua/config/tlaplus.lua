-- Helpers and commands for TLA+ model checking and tla.nvim integration.
-- Pure functions (is_nonempty, has_check_cmd, build_tla_opts, resolve_jar,
-- resolve_java, spec_paths, build_check_cmd, generate_cfg) have no Neovim UI
-- side effects so headless unit tests can exercise them directly.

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

local TLA_SECTION_KEYWORDS = {
  ASSUME = true,
  ASSUMPTION = true,
  AXIOM = true,
  CONSTANT = true,
  CONSTANTS = true,
  COROLLARY = true,
  EXTENDS = true,
  HIDE = true,
  INSTANCE = true,
  LEMMA = true,
  LOCAL = true,
  PROOF = true,
  PROPOSITION = true,
  RECURSIVE = true,
  THEOREM = true,
  USE = true,
  VARIABLE = true,
  VARIABLES = true,
}

---@param lines string[]
---@return string[]
local function strip_tla_comments(lines)
  local start_idx = 1
  for i, line in ipairs(lines) do
    if line:match("^%s*----+.*MODULE%s+[%a_][%w_]*.*----+%s*$") then
      start_idx = i + 1
      break
    end
  end

  local cleaned = {}
  local depth = 0
  for i = start_idx, #lines do
    local line = lines[i]
    if depth == 0 and line:match("^%s*====+%s*$") then
      break
    end

    local out = {}
    local pos = 1
    local len = #line
    local in_string = false
    while pos <= len do
      local ch = line:sub(pos, pos)
      local two = line:sub(pos, pos + 1)
      if depth == 0 and in_string then
        if ch == "\\" and pos < len then
          table.insert(out, two)
          pos = pos + 2
        else
          if ch == '"' then
            in_string = false
          end
          table.insert(out, ch)
          pos = pos + 1
        end
      elseif depth == 0 and ch == '"' then
        in_string = true
        table.insert(out, ch)
        pos = pos + 1
      elseif depth == 0 and two == "\\*" then
        break
      elseif two == "(*" then
        depth = depth + 1
        pos = pos + 2
      elseif two == "*)" and depth > 0 then
        depth = depth - 1
        pos = pos + 2
      else
        if depth == 0 then
          table.insert(out, ch)
        end
        pos = pos + 1
      end
    end
    table.insert(cleaned, table.concat(out))
  end

  return cleaned
end

---@param text string
---@param constants string[]
---@param seen table<string, boolean>
local function collect_constants(text, constants, seen)
  local stripped = text:gsub("%b()", "")
  for part in stripped:gmatch("[^,]+") do
    local name = vim.trim(part)
    if name:match("^[%a_][%w_]*$") and not TLA_SECTION_KEYWORDS[name] and not seen[name] then
      seen[name] = true
      table.insert(constants, name)
    end
  end
end

---@param line string
---@param name string
---@return boolean
local function is_zero_arg_def(line, name)
  return line:match("^%s*" .. name .. "%s*==%s*$") ~= nil
    or line:match("^%s*" .. name .. "%s*==[^=]") ~= nil
    or line:match("^%s*" .. name .. "%s*≜") ~= nil
end

---@class TlaCfgMeta
---@field has_spec boolean
---@field has_init boolean
---@field has_next boolean
---@field constants string[]
---@field invariants string[]
---@field ready_to_check boolean

---Generate a starter TLC `.cfg` body from TLA+ module lines.
---@param lines string[]
---@return string, TlaCfgMeta
function M.generate_cfg(lines)
  local cleaned = strip_tla_comments(lines or {})
  local has_spec = false
  local has_init = false
  local has_next = false
  local constants = {}
  local seen_constants = {}
  local invariants = {}
  local seen_invariants = {}
  local collecting_constants = false

  for _, line in ipairs(cleaned) do
    local const_rest = line:match("^%s*CONSTANTS?%f[^%w_](.*)$")
    if const_rest then
      collecting_constants = true
      collect_constants(const_rest, constants, seen_constants)
    elseif collecting_constants then
      local first_word = line:match("^%s*([%a_][%w_]*)")
      if line:match("^%s*$") then
        -- Blank or comment-only line inside a CONSTANTS block; keep collecting.
      elseif
        line:match("^%s*----+.*$")
        or line:find("==", 1, true)
        or line:find("≜", 1, true)
        or (first_word and TLA_SECTION_KEYWORDS[first_word])
        or line:find("[^%w_,%s%(%)]")
      then
        collecting_constants = false
      else
        collect_constants(line, constants, seen_constants)
      end
    end

    if not collecting_constants then
      if not has_spec and is_zero_arg_def(line, "Spec") then
        has_spec = true
      end
      if not has_init and is_zero_arg_def(line, "Init") then
        has_init = true
      end
      if not has_next and is_zero_arg_def(line, "Next") then
        has_next = true
      end
      for _, inv in ipairs({ "TypeOK", "TypeInvariant" }) do
        if not seen_invariants[inv] and is_zero_arg_def(line, inv) then
          seen_invariants[inv] = true
          table.insert(invariants, inv)
        end
      end
    end
  end

  local out = {}
  if has_spec then
    table.insert(out, "SPECIFICATION Spec")
  elseif has_init or has_next then
    if has_init then
      table.insert(out, "INIT Init")
    end
    if has_next then
      table.insert(out, "NEXT Next")
    end
  else
    table.insert(out, "\\* SPECIFICATION Spec")
    table.insert(out, "INIT Init")
    table.insert(out, "NEXT Next")
  end

  if #constants > 0 then
    table.insert(out, "")
    table.insert(out, "\\* CONSTANTS")
    for _, name in ipairs(constants) do
      table.insert(out, string.format("\\*   %s = ...", name))
    end
  end

  if #invariants > 0 then
    table.insert(out, "")
    for _, inv in ipairs(invariants) do
      table.insert(out, string.format("\\* INVARIANT %s", inv))
    end
  end

  local meta = {
    has_spec = has_spec,
    has_init = has_init,
    has_next = has_next,
    constants = constants,
    invariants = invariants,
    ready_to_check = (#constants == 0) and (has_spec or (has_init and has_next)),
  }
  return table.concat(out, "\n"), meta
end

---Create (or open) the sibling `.cfg` file for a TLA+ buffer.
---@param bufnr? integer
---@param opts? { force?: boolean, open?: boolean, silent?: boolean }
---@return { spec: string, cfg: string, dir: string }|nil, TlaCfgMeta|nil
function M.init_cfg(bufnr, opts)
  opts = opts or {}
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local paths, err = M.spec_paths(vim.api.nvim_buf_get_name(bufnr))
  if not paths then
    vim.notify(err, vim.log.levels.ERROR, { title = "TLA+" })
    return nil, nil
  end

  local stat = vim.uv.fs_stat(paths.cfg)
  if stat and not opts.force then
    if not opts.silent then
      vim.notify(
        string.format("Model config already exists: %s (use :TlaInitCfg! to overwrite).", paths.cfg),
        vim.log.levels.INFO,
        { title = "TLA+" }
      )
    end
    if opts.open ~= false then
      vim.cmd.split(vim.fn.fnameescape(paths.cfg))
    end
    return paths, nil
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local content, meta = M.generate_cfg(lines)
  local ok_write, write_err = pcall(vim.fn.writefile, vim.split(content, "\n", { plain = true }), paths.cfg)
  if not ok_write or write_err ~= 0 then
    vim.notify(
      string.format("Failed to write model config %s: %s", paths.cfg, tostring(write_err)),
      vim.log.levels.ERROR,
      { title = "TLA+" }
    )
    return nil, nil
  end

  if not opts.silent then
    local suffix = meta.ready_to_check and "" or " Fill in constants/spec settings before checking."
    vim.notify(string.format("Created model config: %s.%s", paths.cfg, suffix), vim.log.levels.INFO, { title = "TLA+" })
  end
  if opts.open ~= false then
    vim.cmd.split(vim.fn.fnameescape(paths.cfg))
  end
  return paths, meta
end

---@param bufnr? integer
---@return { spec: string, cfg: string, dir: string }|nil, integer
local function save_spec_buffer(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local paths, err = M.spec_paths(vim.api.nvim_buf_get_name(bufnr))
  if not paths then
    vim.notify(err, vim.log.levels.ERROR, { title = "TLA+" })
    return nil, bufnr
  end

  if vim.bo[bufnr].modified then
    local ok_save, save_err = pcall(vim.api.nvim_buf_call, bufnr, function()
      vim.cmd("silent update")
    end)
    if not ok_save then
      local err_msg = tostring(save_err):match("E%d+:[^\n]*") or tostring(save_err)
      vim.notify(string.format("Failed to save %s: %s", paths.spec, err_msg), vim.log.levels.ERROR, { title = "TLA+" })
      return nil, bufnr
    end
    if vim.bo[bufnr].modified then
      vim.notify(
        string.format("Failed to save %s: buffer still has unsaved changes.", paths.spec),
        vim.log.levels.ERROR,
        { title = "TLA+" }
      )
      return nil, bufnr
    end
  end

  return paths, bufnr
end

---@param bufnr? integer
---@param on_ready fun(paths: { spec: string, cfg: string, dir: string }, target_buf: integer): boolean
---@param opts? { prompt?: fun(items: string[], select_opts: table, on_choice: fun(item: string|nil)) }
---@return boolean
local function prepare_or_scaffold_spec(bufnr, on_ready, opts)
  opts = opts or {}
  local paths, target_buf = save_spec_buffer(bufnr)
  if not paths then
    return false
  end

  if vim.fn.filereadable(paths.cfg) == 1 then
    return on_ready(paths, target_buf)
  end

  if vim.uv.fs_stat(paths.cfg) ~= nil then
    vim.notify(
      string.format("Missing or unreadable model config file: %s", paths.cfg),
      vim.log.levels.ERROR,
      { title = "TLA+" }
    )
    return false
  end

  local select_fn = opts.prompt
  if not select_fn and #vim.api.nvim_list_uis() == 0 then
    vim.notify(
      string.format("Missing or unreadable model config file: %s. Run :TlaInitCfg to create one.", paths.cfg),
      vim.log.levels.ERROR,
      { title = "TLA+" }
    )
    return false
  end
  select_fn = select_fn or vim.ui.select

  local _, meta = M.generate_cfg(vim.api.nvim_buf_get_lines(target_buf, 0, -1, false))
  local choice_run = "Create .cfg and run TLC"
  local choice_edit = "Create .cfg and open for editing"
  local choice_cancel = "Cancel"
  local choices = meta.ready_to_check and { choice_run, choice_edit, choice_cancel } or { choice_edit, choice_cancel }

  local ran = false
  select_fn(choices, {
    prompt = string.format("Missing %s — create starter model config?", vim.fs.basename(paths.cfg)),
  }, function(choice)
    if not choice or choice == choice_cancel then
      return
    end
    if not vim.api.nvim_buf_is_valid(target_buf) then
      return
    end
    if choice == choice_run then
      local created = M.init_cfg(target_buf, { open = false, silent = false })
      if created and vim.fn.filereadable(created.cfg) == 1 then
        ran = on_ready(created, target_buf)
      end
    elseif choice == choice_edit then
      M.init_cfg(target_buf, { open = true, silent = false })
    end
  end)

  return ran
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
---@param opts? { prompt?: fun(items: string[], select_opts: table, on_choice: fun(item: string|nil)) }
---@return boolean
function M.run_external_check(bufnr, opts)
  if not M.has_check_cmd() then
    vim.notify(
      "NVIM_TLA_CHECK_CMD is not set. Set it to an external TLC command or use :TlaCheck.",
      vim.log.levels.WARN,
      { title = "TLA+" }
    )
    return false
  end

  return prepare_or_scaffold_spec(bufnr, function(paths)
    local cmd, err = M.build_check_cmd(vim.env.NVIM_TLA_CHECK_CMD, paths.spec)
    if not cmd then
      vim.notify(tostring(err), vim.log.levels.ERROR, { title = "TLA+" })
      return false
    end

    local ok_snacks, snacks = pcall(require, "snacks")
    if not ok_snacks or not snacks.terminal or type(snacks.terminal.open) ~= "function" then
      vim.notify(
        "snacks.terminal is not available to run NVIM_TLA_CHECK_CMD.",
        vim.log.levels.ERROR,
        { title = "TLA+" }
      )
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
  end, opts)
end

---@param bufnr? integer
---@param opts? { prompt?: fun(items: string[], select_opts: table, on_choice: fun(item: string|nil)) }
---@return boolean
function M.check_model(bufnr, opts)
  if M.has_check_cmd() then
    return M.run_external_check(bufnr, opts)
  end

  return prepare_or_scaffold_spec(bufnr, function(_, target_buf)
    local ok, res = pcall(vim.api.nvim_buf_call, target_buf, function()
      return require("tla").check()
    end)
    if not ok then
      local err_msg = tostring(res):match("E%d+:[^\n]*") or tostring(res)
      vim.notify(string.format(":TlaCheck failed: %s", err_msg), vim.log.levels.ERROR, { title = "TLA+" })
      return false
    end
    return res ~= false
  end, opts)
end

return M

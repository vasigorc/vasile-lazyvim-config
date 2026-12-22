-- Headless unit tests for lua/config/tlaplus.lua and tla.nvim contract.
-- Run with: nvim --headless -u NONE -l tests/tlaplus_check_spec.lua

local script_path = debug.getinfo(1, "S").source:sub(2)
local repo_root = vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(script_path, ":p")))
package.path = table.concat({
  vim.fs.joinpath(repo_root, "lua", "?.lua"),
  vim.fs.joinpath(repo_root, "lua", "?", "init.lua"),
  package.path,
}, ";")

local tlaplus = require("config.tlaplus")

local passed = 0
local failed = 0

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
  else
    failed = failed + 1
    io.stderr:write(string.format("FAIL: %s\n  %s\n", name, tostring(err)))
  end
end

local function assert_eq(actual, expected, label)
  if actual ~= expected then
    error(
      string.format(
        "%s\n  expected: %s\n  actual:   %s",
        label or "mismatch",
        vim.inspect(expected),
        vim.inspect(actual)
      ),
      2
    )
  end
end

-- Helper deterministic escape function for pure tests.
local function bracket_escape(s)
  return "<" .. s .. ">"
end

-- 1. Pure helper tests
test("is_nonempty rejects nil, empty, whitespace, and non-strings", function()
  assert_eq(tlaplus.is_nonempty(nil), false)
  assert_eq(tlaplus.is_nonempty(""), false)
  assert_eq(tlaplus.is_nonempty("   "), false)
  assert_eq(tlaplus.is_nonempty("\t\n "), false)
  assert_eq(tlaplus.is_nonempty(123), false)
  assert_eq(tlaplus.is_nonempty("a"), true)
  assert_eq(tlaplus.is_nonempty("  tlc  "), true)
end)

test("has_check_cmd treats unset, empty, and whitespace-only as false", function()
  assert_eq(tlaplus.has_check_cmd({}), false)
  assert_eq(tlaplus.has_check_cmd({ NVIM_TLA_CHECK_CMD = "" }), false)
  assert_eq(tlaplus.has_check_cmd({ NVIM_TLA_CHECK_CMD = "   \t  " }), false)
  assert_eq(tlaplus.has_check_cmd({ NVIM_TLA_CHECK_CMD = "tlc" }), true)
end)

test("unicode_enabled is true only for exact '1'", function()
  assert_eq(tlaplus.unicode_enabled({}), false)
  assert_eq(tlaplus.unicode_enabled({ NVIM_TLA_UNICODE = "" }), false)
  assert_eq(tlaplus.unicode_enabled({ NVIM_TLA_UNICODE = "0" }), false)
  assert_eq(tlaplus.unicode_enabled({ NVIM_TLA_UNICODE = "false" }), false)
  assert_eq(tlaplus.unicode_enabled({ NVIM_TLA_UNICODE = "true" }), false)
  assert_eq(tlaplus.unicode_enabled({ NVIM_TLA_UNICODE = "2" }), false)
  assert_eq(tlaplus.unicode_enabled({ NVIM_TLA_UNICODE = " 1 " }), false)
  assert_eq(tlaplus.unicode_enabled({ NVIM_TLA_UNICODE = "1" }), true)
end)

test("build_tla_opts omits unset, empty, and whitespace values", function()
  local opts = tlaplus.build_tla_opts({
    NVIM_TLA_JAVA = "   ",
    NVIM_TLA_TOOLS_JAR = "",
  })
  assert_eq(next(opts), nil)
end)

test("build_tla_opts normalizes paths and expands tilde", function()
  local opts = tlaplus.build_tla_opts({
    NVIM_TLA_JAVA = "  ~/bin/java  ",
    NVIM_TLA_TOOLS_JAR = "~/tools/tla2tools.jar",
  })
  assert_eq(opts.java_executable, vim.env.HOME .. "/bin/java")
  assert_eq(opts.tla2tools, vim.env.HOME .. "/tools/tla2tools.jar")
end)

test("resolve_jar uses explicit tla2tools or cache default", function()
  assert_eq(tlaplus.resolve_jar({ tla2tools = "/opt/tla2tools.jar" }, "/cache"), "/opt/tla2tools.jar")
  assert_eq(tlaplus.resolve_jar({}, "/cache"), "/cache/tla.nvim/tla2tools.jar")
end)

test("resolve_java prefers opts.java_executable, then JAVA_HOME, then nil", function()
  assert_eq(tlaplus.resolve_java({ java_executable = "/usr/bin/java" }, { JAVA_HOME = "/opt/jdk" }), "/usr/bin/java")
  assert_eq(tlaplus.resolve_java({}, { JAVA_HOME = "~/jdk" }), vim.env.HOME .. "/jdk/bin/java")
  assert_eq(tlaplus.resolve_java({}, { JAVA_HOME = "   " }), nil)
  assert_eq(tlaplus.resolve_java({}, {}), nil)
end)

-- 2. Pure build_check_cmd tests
test("build_check_cmd appends -config {cfg} {spec} when {spec} is absent", function()
  local cmd, paths =
    tlaplus.build_check_cmd("java -cp /path/to/tla2tools.jar tlc2.TLC", "/tmp/specs/Foo.tla", bracket_escape)
  assert_eq(cmd, "java -cp /path/to/tla2tools.jar tlc2.TLC -config </tmp/specs/Foo.cfg> </tmp/specs/Foo.tla>")
  assert_eq(paths.spec, "/tmp/specs/Foo.tla")
  assert_eq(paths.cfg, "/tmp/specs/Foo.cfg")
  assert_eq(paths.dir, "/tmp/specs")
end)

test("build_check_cmd substitutes explicit {spec}, {cfg}, and {dir}", function()
  local cmd = tlaplus.build_check_cmd("run --dir {dir} --cfg {cfg} {spec}", "/tmp/specs/DieHard.tla", bracket_escape)
  assert_eq(cmd, "run --dir </tmp/specs> --cfg </tmp/specs/DieHard.cfg> </tmp/specs/DieHard.tla>")
end)

test("build_check_cmd does not append -config when {spec} is present without {cfg}", function()
  local cmd = tlaplus.build_check_cmd("check-tool {spec}", "/tmp/specs/DieHard.tla", bracket_escape)
  assert_eq(cmd, "check-tool </tmp/specs/DieHard.tla>")
end)

test("build_check_cmd replaces repeated placeholders", function()
  local cmd = tlaplus.build_check_cmd("echo {spec} {spec} {cfg} {cfg}", "/tmp/a/M.tla", bracket_escape)
  assert_eq(cmd, "echo </tmp/a/M.tla> </tmp/a/M.tla> </tmp/a/M.cfg> </tmp/a/M.cfg>")
end)

test("build_check_cmd preserves unknown braces and trims template whitespace", function()
  local cmd = tlaplus.build_check_cmd("  tlc {spec} | awk '{print $1}' # {foo}  ", "/tmp/a/M.tla", bracket_escape)
  assert_eq(cmd, "tlc </tmp/a/M.tla> | awk '{print $1}' # {foo}")
end)

test("build_check_cmd rejects unset, empty, or whitespace-only template", function()
  for _, tpl in ipairs({ false, "", "   \t\n " }) do
    local val = tpl == false and nil or tpl
    local cmd, err = tlaplus.build_check_cmd(val, "/tmp/a/M.tla", bracket_escape)
    assert_eq(cmd, nil)
    assert(type(err) == "string" and err:find("NVIM_TLA_CHECK_CMD", 1, true), "expected clear error")
  end
end)

test("build_check_cmd rejects empty or non-.tla paths", function()
  for _, bad in ipairs({ "", "   ", "/tmp/a/M.txt", "/tmp/a/M.tla.bak" }) do
    local cmd, err = tlaplus.build_check_cmd("tlc", bad, bracket_escape)
    assert_eq(cmd, nil)
    assert(type(err) == "string" and #err > 0, "expected error message for " .. vim.inspect(bad))
  end
end)

test("build_check_cmd single-pass replacement handles special chars without double substitution", function()
  local tricky_dir = "/tmp/dir with spaces 'q' \"dq\" $HOME %s {cfg} {spec} {dir}"
  local tricky_spec = tricky_dir .. "/My Spec.tla"
  local tricky_cfg = tricky_dir .. "/My Spec.cfg"
  local cmd, paths = tlaplus.build_check_cmd("tool {dir} {cfg} {spec}", tricky_spec, bracket_escape)
  assert_eq(paths.dir, tricky_dir)
  assert_eq(paths.cfg, tricky_cfg)
  assert_eq(paths.spec, tricky_spec)
  assert_eq(cmd, string.format("tool <%s> <%s> <%s>", tricky_dir, tricky_cfg, tricky_spec))
end)

-- 3. Real /bin/sh -c round-trip tests
local function with_sh(fn)
  local prev_shell = vim.o.shell
  vim.o.shell = "/bin/sh"
  local ok, err = pcall(fn)
  vim.o.shell = prev_shell
  if not ok then
    error(err, 0)
  end
end

test("/bin/sh round-trip preserves tricky paths with explicit placeholders", function()
  with_sh(function()
    local tricky_dir = "/tmp/tla space 'single' \"double\" `bt` %s $HOME {cfg}"
    local tricky_spec = tricky_dir .. "/Foo.bar.tla"
    local tricky_cfg = tricky_dir .. "/Foo.bar.cfg"
    local cmd = tlaplus.build_check_cmd("printf '%s\\n%s\\n%s\\n' {dir} {cfg} {spec}", tricky_spec)
    local res = vim.system({ "/bin/sh", "-c", cmd }, { text = true }):wait()
    assert_eq(res.code, 0, "sh exit code")
    assert_eq(res.stdout, table.concat({ tricky_dir, tricky_cfg, tricky_spec }, "\n") .. "\n")
  end)
end)

test("/bin/sh round-trip preserves tricky paths with auto-appended -config {cfg} {spec}", function()
  with_sh(function()
    local tricky_dir = "/tmp/tla space 'single' \"double\" `bt` %s $HOME {cfg}"
    local tricky_spec = tricky_dir .. "/Foo.bar.tla"
    local tricky_cfg = tricky_dir .. "/Foo.bar.cfg"
    local cmd = tlaplus.build_check_cmd("printf '%s\\n'", tricky_spec)
    local res = vim.system({ "/bin/sh", "-c", cmd }, { text = true }):wait()
    assert_eq(res.code, 0, "sh exit code")
    assert_eq(res.stdout, table.concat({ "-config", tricky_cfg, tricky_spec }, "\n") .. "\n")
  end)
end)

test("/bin/sh round-trip resolves relative path and dotted filename", function()
  with_sh(function()
    local expected_spec = vim.fs.normalize(vim.fn.fnamemodify("specs/Foo.tla", ":p"), { expand_env = false })
    local expected_cfg = expected_spec:gsub("%.tla$", ".cfg")
    local cmd = tlaplus.build_check_cmd("printf '%s\\n%s\\n' {cfg} {spec}", "specs/Foo.tla")
    local res = vim.system({ "/bin/sh", "-c", cmd }, { text = true }):wait()
    assert_eq(res.code, 0, "sh exit code")
    assert_eq(res.stdout, expected_cfg .. "\n" .. expected_spec .. "\n")
  end)
end)

-- 4. wrap_tla_commands unit tests (fake package.loaded modules, restored after)
local function with_fake_tla(fn)
  local prev_tla = package.loaded["tla"]
  local prev_install = package.loaded["tla.install"]
  local prev_notify = vim.notify
  local notifs = {}
  vim.notify = function(msg, lvl, o)
    table.insert(notifs, { msg = msg, lvl = lvl, o = o })
  end
  local ok, err = pcall(fn, notifs)
  package.loaded["tla"] = prev_tla
  package.loaded["tla.install"] = prev_install
  vim.notify = prev_notify
  if not ok then
    error(err, 0)
  end
end

test("wrap_tla_commands guards setup failure, missing custom/default jar, missing java, and reload", function()
  local readable_file = vim.fn.fnamemodify(script_path, ":p")

  -- 4a. Setup failure returns false and notifies ERROR
  with_fake_tla(function(notifs)
    local called = false
    local fake_tla = {
      check = function()
        called = true
      end,
      translate = function()
        called = true
      end,
    }
    package.loaded["tla"] = fake_tla
    package.loaded["tla.install"] = {
      install_tla2tools = function()
        error("HTTP 403")
      end,
    }
    tlaplus.wrap_tla_commands({}, false, "boom")
    assert_eq(fake_tla.check(), false)
    assert_eq(fake_tla.translate(), false)
    assert_eq(called, false)
    assert_eq(#notifs, 2)
    assert(notifs[1].msg:find("setup failed (boom)", 1, true), notifs[1].msg)
    assert_eq(notifs[1].lvl, vim.log.levels.ERROR)
    assert(notifs[2].msg:find(":TlaTranslate unavailable", 1, true), notifs[2].msg)

    -- tla.install failure is caught and reported cleanly
    package.loaded["tla.install"].install_tla2tools()
    assert_eq(#notifs, 3)
    assert(notifs[3].msg:find(":TlaInstall failed", 1, true), notifs[3].msg)
    assert(notifs[3].msg:find("NVIM_TLA_TOOLS_JAR", 1, true), notifs[3].msg)
  end)

  -- 4b. Custom missing jar advises fixing NVIM_TLA_TOOLS_JAR (NOT :TlaInstall)
  with_fake_tla(function(notifs)
    local fake_tla = {
      check = function() end,
      translate = function() end,
    }
    package.loaded["tla"] = fake_tla
    package.loaded["tla.install"] = { install_tla2tools = function() end }
    tlaplus.wrap_tla_commands({ tla2tools = "/nonexistent/custom.jar", java_executable = "/bin/sh" }, true, nil)
    assert_eq(fake_tla.translate(), false)
    assert_eq(#notifs, 1)
    assert(notifs[1].msg:find("Fix NVIM_TLA_TOOLS_JAR", 1, true), notifs[1].msg)
    assert(not notifs[1].msg:find(":TlaInstall", 1, true), notifs[1].msg)
  end)

  -- 4c. Default missing jar suggests :TlaInstall
  with_fake_tla(function(notifs)
    local fake_tla = {
      check = function() end,
      translate = function() end,
    }
    package.loaded["tla"] = fake_tla
    package.loaded["tla.install"] = { install_tla2tools = function() end }
    local orig_stdpath = vim.fn.stdpath
    vim.fn.stdpath = function(what)
      if what == "cache" then
        return "/nonexistent/cache"
      end
      return orig_stdpath(what)
    end
    local ok, err = pcall(function()
      tlaplus.wrap_tla_commands({ java_executable = "/bin/sh" }, true, nil)
      assert_eq(fake_tla.check(), false)
    end)
    vim.fn.stdpath = orig_stdpath
    if not ok then
      error(err, 0)
    end
    assert_eq(#notifs, 1)
    assert(notifs[1].msg:find("run :TlaInstall", 1, true), notifs[1].msg)
  end)

  -- 4d. Missing Java with readable jar emits ERROR naming NVIM_TLA_JAVA and JAVA_HOME
  with_fake_tla(function(notifs)
    local fake_tla = {
      check = function() end,
      translate = function() end,
    }
    package.loaded["tla"] = fake_tla
    package.loaded["tla.install"] = { install_tla2tools = function() end }
    tlaplus.wrap_tla_commands({ tla2tools = readable_file, java_executable = "/nonexistent/java" }, true, nil)
    assert_eq(fake_tla.check(), false)
    assert_eq(#notifs, 1)
    assert(notifs[1].msg:find("NVIM_TLA_JAVA", 1, true), notifs[1].msg)
    assert(notifs[1].msg:find("JAVA_HOME", 1, true), notifs[1].msg)
  end)

  -- 4e. Idempotent on same table, re-wraps fresh table after reload, passes through when valid
  with_fake_tla(function(notifs)
    local calls = 0
    local fake_tla = {
      check = function()
        calls = calls + 1
        return true
      end,
      translate = function() end,
    }
    package.loaded["tla"] = fake_tla
    package.loaded["tla.install"] = { install_tla2tools = function() end }
    tlaplus.wrap_tla_commands({ tla2tools = readable_file, java_executable = "/bin/sh" }, true, nil)
    local wrapped_fn = fake_tla.check
    tlaplus.wrap_tla_commands({ tla2tools = readable_file, java_executable = "/bin/sh" }, true, nil)
    assert_eq(fake_tla.check, wrapped_fn, "must not double-wrap same table")
    assert_eq(fake_tla.check(), true)
    assert_eq(calls, 1)
    assert_eq(#notifs, 0)

    -- Simulate :Lazy reload tla.nvim with a fresh module table
    local fresh_tla = {
      check = function() end,
      translate = function() end,
    }
    package.loaded["tla"] = fresh_tla
    tlaplus.wrap_tla_commands({ tla2tools = "/nonexistent/reloaded.jar", java_executable = "/bin/sh" }, true, nil)
    assert_eq(fresh_tla._tlaplus_guarded, true)
    assert_eq(fresh_tla.check(), false)
    assert_eq(#notifs, 1)
  end)
end)

-- 5. Plugin spec gate test
test("lua/plugins/tlaplus.lua gates tlaplus-nvim-plugin on NVIM_TLA_UNICODE == '1' and configures conform", function()
  local plugin_spec_path = vim.fs.joinpath(repo_root, "lua", "plugins", "tlaplus.lua")
  local prev_unicode = vim.env.NVIM_TLA_UNICODE
  local prev_enable = vim.g.tlaplus_mappings_enable
  local prev_abbrev = vim.g.tlaplus_mappings_use_abbrev

  local function find_spec(specs, name)
    for _, s in ipairs(specs) do
      if s[1] == name then
        return s
      end
    end
    return nil
  end

  local ok, err = pcall(function()
    vim.env.NVIM_TLA_UNICODE = nil
    local specs_unset = dofile(plugin_spec_path)
    assert_eq(#specs_unset, 3, "expected 3 specs when unset")
    assert_eq(
      find_spec(specs_unset, "tlaplus-community/tlaplus-nvim-plugin"),
      nil,
      "unicode plugin must be absent when unset"
    )

    local conform_spec = find_spec(specs_unset, "stevearc/conform.nvim")
    assert(conform_spec ~= nil, "conform.nvim spec must be present")
    assert_eq(conform_spec.optional, true, "conform.nvim spec must be optional")
    assert_eq(type(conform_spec.opts.formatters_by_ft.tla), "function", "tla formatter must check PATH dynamically")
    assert_eq(conform_spec.opts.formatters.tlafmt.command, "tlafmt")
    assert_eq(conform_spec.opts.formatters.tlafmt.stdin, true)
    assert_eq(conform_spec.opts.formatters.tlafmt.args[1], "--stdin")
    assert_eq(type(conform_spec.opts.formatters.tla_align_def), "table", "tla_align_def formatter must be defined")
    assert_eq(type(conform_spec.opts.formatters.tla_align_def.format), "function")
    local fmt_list = conform_spec.opts.formatters_by_ft.tla()
    assert_eq(fmt_list[#fmt_list], "tla_align_def", "tla_align_def must run last for tla buffers")

    vim.env.NVIM_TLA_UNICODE = "0"
    local specs_zero = dofile(plugin_spec_path)
    assert_eq(#specs_zero, 3, "expected 3 specs when '0'")
    assert_eq(
      find_spec(specs_zero, "tlaplus-community/tlaplus-nvim-plugin"),
      nil,
      "unicode plugin must be absent when '0'"
    )

    vim.env.NVIM_TLA_UNICODE = "1"
    local specs_on = dofile(plugin_spec_path)
    assert_eq(#specs_on, 4, "expected 4 specs when '1'")
    local unicode_spec = find_spec(specs_on, "tlaplus-community/tlaplus-nvim-plugin")
    assert(unicode_spec ~= nil, "unicode plugin must be present when '1'")

    vim.g.tlaplus_mappings_enable = false
    vim.g.tlaplus_mappings_use_abbrev = false
    unicode_spec.init()
    assert_eq(vim.g.tlaplus_mappings_enable, false, "init must not overwrite explicit false")
    assert_eq(vim.g.tlaplus_mappings_use_abbrev, false, "init must not overwrite explicit abbrev false")

    vim.g.tlaplus_mappings_enable = nil
    vim.g.tlaplus_mappings_use_abbrev = nil
    unicode_spec.init()
    assert_eq(vim.g.tlaplus_mappings_enable, true, "init must default nil enable to true")
    assert_eq(vim.g.tlaplus_mappings_use_abbrev, true, "init must default nil abbrev to true")
  end)

  vim.env.NVIM_TLA_UNICODE = prev_unicode
  vim.g.tlaplus_mappings_enable = prev_enable
  vim.g.tlaplus_mappings_use_abbrev = prev_abbrev
  if not ok then
    error(err, 0)
  end
end)

-- 6. Regression test: canceled/incomplete save must not run checker on stale file
test("run_external_check aborts when silent update leaves buffer modified", function()
  local tmp_dir = vim.fn.tempname()
  vim.fn.mkdir(tmp_dir, "p")
  local spec_file = vim.fs.joinpath(tmp_dir, "Sample.tla")
  local cfg_file = vim.fs.joinpath(tmp_dir, "Sample.cfg")
  vim.fn.writefile({ "---- MODULE Sample ----", "====" }, spec_file)
  vim.fn.writefile({ "INIT Init", "NEXT Next" }, cfg_file)

  local prev_check_cmd = vim.env.NVIM_TLA_CHECK_CMD
  local prev_snacks = package.loaded["snacks"]
  local prev_notify = vim.notify
  local notifs = {}
  local open_calls = 0
  local buf = nil

  local ok, err = pcall(function()
    vim.env.NVIM_TLA_CHECK_CMD = "echo should-not-run"
    vim.notify = function(msg, lvl, o)
      table.insert(notifs, { msg = msg, lvl = lvl, o = o })
    end
    package.loaded["snacks"] = {
      terminal = {
        open = function()
          open_calls = open_calls + 1
          return {}
        end,
      },
    }

    vim.cmd("silent edit " .. vim.fn.fnameescape(spec_file))
    buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { "\\* dirty" })
    assert_eq(vim.bo[buf].modified, true, "buffer should be modified before check")

    -- Simulate a canceled confirm prompt or aborted write that does not throw
    -- an error but leaves the buffer modified.
    vim.api.nvim_create_autocmd("BufWriteCmd", {
      buffer = buf,
      callback = function() end,
    })

    local ran = tlaplus.run_external_check(buf)
    assert_eq(ran, false, "run_external_check must return false when save leaves buffer modified")
    assert_eq(open_calls, 0, "snacks.terminal.open must not be called on stale file")
    assert_eq(#notifs, 1, "expected 1 ERROR notification")
    assert_eq(notifs[1].lvl, vim.log.levels.ERROR)
    assert(notifs[1].msg:find("Failed to save", 1, true), notifs[1].msg)
    assert(notifs[1].msg:find("unsaved changes", 1, true), notifs[1].msg)
  end)

  if buf and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
  vim.env.NVIM_TLA_CHECK_CMD = prev_check_cmd
  package.loaded["snacks"] = prev_snacks
  vim.notify = prev_notify
  vim.fn.delete(tmp_dir, "rf")

  if not ok then
    error(err, 0)
  end
end)

local function has_tlaplus_parser()
  return pcall(vim.treesitter.get_string_parser, "---- MODULE P ----\n====", "tlaplus")
end

-- Every generated cfg ends with this commented hint, after a blank line.
local DEADLOCK_HINT = "\\* CHECK_DEADLOCK FALSE   \\* uncomment if the spec terminates on purpose"

local PLAIN_CONSTANT_HINT = "   \\* e.g. a small set of model values: {n1, n2, n3}"
local OPERATOR_CONSTANT_HINT = "   \\* operator constant: define an operator in the model and substitute it"

local function with_hint(body)
  return body .. "\n\n" .. DEADLOCK_HINT
end

-- Run `fn` under a VM instruction budget, so that a runaway loop (for example
-- a missing cycle guard on cyclic definitions) fails an assertion instead of
-- hanging the suite. JIT is off during the call because LuaJIT does not call
-- count hooks from compiled loops. A normal generate_cfg call on these small
-- modules needs about 15 thousand instructions.
local STEP_LIMIT = 5000000

local function bounded(fn, ...)
  local jit_was_on = jit.status()
  local function finish(ok, ...)
    debug.sethook()
    if jit_was_on then
      jit.on()
    end
    assert_eq(ok, true, "call must finish within " .. STEP_LIMIT .. " VM instructions: " .. tostring((...)))
    return ...
  end
  jit.off()
  jit.flush()
  debug.sethook(function()
    error("step limit exceeded", 0)
  end, "", STEP_LIMIT)
  return finish(pcall(fn, ...))
end

local function count_plain(body, needle)
  return select(2, body:gsub(vim.pesc(needle), ""))
end

-- 6b. Model config scaffolding tests (generate_cfg, init_cfg, missing .cfg prompt)
test("generate_cfg detects Init/Next without Spec", function()
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Simple ----",
    "EXTENDS Integers",
    "VARIABLES i, pc",
    'Init == (pc = "start") /\\ (i = 0)',
    "Next == i' = i + 1",
    "====",
  })
  assert_eq(body, with_hint("INIT Init\nNEXT Next"))
  assert_eq(meta.has_spec, false)
  assert_eq(meta.has_init, true)
  assert_eq(meta.has_next, true)
  assert_eq(#meta.constants, 0)
  assert_eq(meta.ready_to_check, true)
end)

test("generate_cfg prefers Spec, supports Unicode defs, constants, invariants, and ignores comments", function()
  local body, meta = tlaplus.generate_cfg({
    "Preamble ignored before MODULE header: Init == bogus",
    "---- MODULE Counter ----",
    "EXTENDS Naturals",
    "(* (* nested comment CONSTANT Ignored *)",
    "   --algorithm Foo { Init == fake }",
    "*)",
    "CONSTANTS",
    "  \\* number of steps",
    "  Max,",
    "  Op(_, _)",
    "CONSTANT Extra, Max",
    "VARIABLES count",
    "LOCAL Spec == ignored",
    "Init ≜ count = 0",
    "Next ==",
    "  count' = count + 1",
    "TypeOK ≜ count ∈ 0..Max",
    "Spec ≜ Init ∧ □[Next]_count",
    "====",
    "CONSTANT AfterModuleEnd",
  })
  assert_eq(meta.has_spec, true)
  assert_eq(meta.has_init, true)
  assert_eq(meta.has_next, true)
  assert_eq(#meta.constants, 3)
  assert_eq(meta.constants[1], "Max")
  assert_eq(meta.constants[2], "Op")
  assert_eq(meta.constants[3], "Extra")
  assert_eq(#meta.invariants, 1)
  assert_eq(meta.invariants[1], "TypeOK")
  assert_eq(meta.ready_to_check, false)
  assert_eq(
    body,
    table.concat({
      "SPECIFICATION Spec",
      "",
      "\\* CONSTANTS",
      "\\*   Max = ...",
      "\\*   Op = ...",
      "\\*   Extra = ...",
      "",
      "INVARIANT TypeOK",
      "",
      DEADLOCK_HINT,
    }, "\n")
  )
end)

test("generate_cfg marks empty or custom-named specs as not ready_to_check", function()
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Empty ----",
    "====",
  })
  assert_eq(meta.has_spec, false)
  assert_eq(meta.has_init, false)
  assert_eq(meta.has_next, false)
  assert_eq(meta.ready_to_check, false)
  assert_eq(body, with_hint("\\* SPECIFICATION Spec\n\\* INIT Init\n\\* NEXT Next"))
end)

local tcommit_lines = {
  "---- MODULE TCommit ----",
  "CONSTANT RM",
  "VARIABLE rmState",
  'TCTypeOK == rmState \\in [RM -> {"working", "prepared"}]',
  'TCInit == rmState = [r \\in RM |-> "working"]',
  "TCNext == \\E r \\in RM : rmState' = [rmState EXCEPT ![r] = \"prepared\"]",
  "TCSpec == TCInit /\\ [][TCNext]_rmState",
  "====",
}

local function without_line(lines, prefix)
  return vim.tbl_filter(function(line)
    return line:sub(1, #prefix) ~= prefix
  end, lines)
end

test("generate_cfg finds custom-named Spec, Init and Next by formula shape", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(tcommit_lines)
  assert_eq(vim.split(body, "\n", { plain = true })[1], "SPECIFICATION TCSpec")
  assert_eq(meta.spec_name, "TCSpec")
  assert_eq(meta.init_name, "TCInit")
  assert_eq(meta.next_name, "TCNext")
  assert_eq(meta.has_spec, true)
  assert_eq(meta.has_init, true)
  assert_eq(meta.has_next, true)
end)

test("generate_cfg falls back to name suffix for INIT/NEXT when no spec formula exists", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(without_line(tcommit_lines, "TCSpec"))
  assert_eq(vim.split(body, "\n", { plain = true })[1], "INIT TCInit")
  assert_eq(vim.split(body, "\n", { plain = true })[2], "NEXT TCNext")
  assert_eq(meta.has_spec, false)
  assert_eq(meta.spec_name, nil)
  assert_eq(meta.init_name, "TCInit")
  assert_eq(meta.next_name, "TCNext")
end)

test("generate_cfg prefers exact Init/Next over suffix matches", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE M ----",
    "VARIABLE x",
    "AInit == x = 1",
    "ANext == x' = x",
    "Init == x = 0",
    "Next == x' = x + 1",
    "====",
  })
  assert_eq(body, with_hint("INIT Init\nNEXT Next"))
  assert_eq(meta.init_name, "Init")
  assert_eq(meta.next_name, "Next")
end)

test("generate_cfg finds a spec with a vars tuple and fairness", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Live ----",
    "VARIABLES x, y",
    "vars == <<x, y>>",
    "Start == x = 0 /\\ y = 0",
    "Step == x' = x + 1 /\\ y' = y",
    "Behavior == Start /\\ [][Step]_vars /\\ WF_vars(Step)",
    "====",
  })
  assert_eq(body, with_hint("SPECIFICATION Behavior"))
  assert_eq(meta.spec_name, "Behavior")
  assert_eq(meta.init_name, "Start")
  assert_eq(meta.next_name, "Step")
  assert_eq(meta.ready_to_check, true)
end)

test("generate_cfg reads a bulleted spec formula", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE B ----",
    "VARIABLE x",
    "Begin == x = 0",
    "Move == x' = x + 1",
    "Beh ==",
    "  /\\ Begin",
    "  /\\ [][Move]_x",
    "====",
  })
  assert_eq(body, with_hint("SPECIFICATION Beh"))
  assert_eq(meta.init_name, "Begin")
  assert_eq(meta.next_name, "Move")
end)

test("generate_cfg leaves Init unknown when the spec has an inline initial formula", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Inline ----",
    "VARIABLE x",
    "Step == x' = x + 1",
    "Beh == (x = 0) /\\ [][Step]_x",
    "====",
  })
  assert_eq(body, with_hint("SPECIFICATION Beh"))
  assert_eq(meta.spec_name, "Beh")
  assert_eq(meta.init_name, nil)
  assert_eq(meta.has_init, false)
  assert_eq(meta.next_name, "Step")
end)

test("generate_cfg leaves Next unknown when the step is an inline formula", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Inline2 ----",
    "VARIABLE x",
    "Start == x = 0",
    "Beh == Start /\\ [][x' = x + 1]_x",
    "====",
  })
  assert_eq(body, with_hint("SPECIFICATION Beh"))
  assert_eq(meta.init_name, "Start")
  assert_eq(meta.next_name, nil)
  assert_eq(meta.has_next, false)
end)

test("generate_cfg prefers the spec named Spec over earlier spec-shaped definitions", function()
  if not has_tlaplus_parser() then
    return
  end
  local lines = {
    "---- MODULE Two ----",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = x + 1",
    "Alt == Init /\\ [][Next]_x",
    "Spec == Init /\\ [][Next]_x",
    "====",
  }
  local body, meta = tlaplus.generate_cfg(lines)
  assert_eq(body, with_hint("SPECIFICATION Spec"))
  assert_eq(meta.spec_name, "Spec")

  local first_body, first_meta = tlaplus.generate_cfg(without_line(lines, "Spec"))
  assert_eq(first_body, with_hint("SPECIFICATION Alt"))
  assert_eq(first_meta.spec_name, "Alt")
end)

test("generate_cfg ignores temporal-looking definitions without a [][N]_v step and LOCAL definitions", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE NoSpec ----",
    "VARIABLE x",
    "MyInit == x = 0",
    "MyNext == x' = x + 1",
    "Safe == [](x >= 0)",
    "Maybe == MyInit /\\ <>[MyNext]_x",
    "LOCAL Hidden == MyInit /\\ [][MyNext]_x",
    "Param(a) == MyInit /\\ [][MyNext]_a",
    "====",
  })
  assert_eq(body, with_hint("INIT MyInit\nNEXT MyNext"))
  assert_eq(meta.spec_name, nil)
end)

-- Properties and monotonicity claims contain [][N]_v but are not specs.
local non_spec_definitions = {
  "Monotonic == [][x' >= x]_x",
  "TempProp == []Safe /\\ [][x' >= x]_x",
  "SafetyProp == (MyInit /\\ [][MyNext]_x) => []Safe",
  "NotStep == ~[][MyNext]_x",
  "Either == (x = 0) \\/ [][MyNext]_x",
  "OnlyTemporal == Safe /\\ [][MyNext]_x",
}

for _, def in ipairs(non_spec_definitions) do
  test("generate_cfg does not treat '" .. def .. "' as a spec", function()
    if not has_tlaplus_parser() then
      return
    end
    local body, meta = tlaplus.generate_cfg({
      "---- MODULE Props ----",
      "VARIABLE x",
      "MyInit == x = 0",
      "MyNext == x' = x + 1",
      "Safe == [](x >= 0)",
      def,
      "====",
    })
    assert_eq(body, with_hint("INIT MyInit\nNEXT MyNext"))
    assert_eq(meta.spec_name, nil)
  end)
end

test("generate_cfg picks the real spec over an earlier property with a [][N]_v step", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Props2 ----",
    "VARIABLE x",
    "MyInit == x = 0",
    "MyNext == x' = x + 1",
    "Monotonic == [][x' >= x]_x",
    "MySpec == MyInit /\\ [][MyNext]_x",
    "====",
  })
  assert_eq(body, with_hint("SPECIFICATION MySpec"))
  assert_eq(meta.init_name, "MyInit")
  assert_eq(meta.next_name, "MyNext")
end)

test("generate_cfg reads specs that contain comments in every position", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Commented ----",
    "VARIABLE x",
    "Start == x = 0",
    "Step == x' = x + 1",
    "Beh == \\* after def_eq",
    "  (* b1 *) (Start) (* b2 *) /\\ \\* c2",
    "  [] (* b3 *) [ (* b4 *) Step (* b5 *) ]_x",
    "====",
  })
  assert_eq(body, with_hint("SPECIFICATION Beh"))
  assert_eq(meta.init_name, "Start")
  assert_eq(meta.next_name, "Step")

  local bul_body, bul_meta = tlaplus.generate_cfg({
    "---- MODULE Commented2 ----",
    "VARIABLE x",
    "Start == x = 0",
    "Step == x' = x + 1",
    "Bul ==",
    "  /\\ (* lead *) Start \\* trailing",
    "  \\* between items",
    "  /\\ [][ \\* inner",
    "       Step]_x",
    "====",
  })
  assert_eq(bul_body, with_hint("SPECIFICATION Bul"))
  assert_eq(bul_meta.init_name, "Start")
  assert_eq(bul_meta.next_name, "Step")
end)

test("generate_cfg skips named temporal and fairness conjuncts when looking for Init", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Named ----",
    "VARIABLE x",
    "Start == x = 0",
    "Step == x' = x + 1",
    "Liveness == WF_x(Step)",
    "Fair == Liveness",
    "Beh == Fair /\\ Start /\\ [][Step]_x",
    "====",
  })
  assert_eq(body, with_hint("SPECIFICATION Beh"))
  assert_eq(meta.init_name, "Start")
  assert_eq(meta.next_name, "Step")
end)

test("generate_cfg needs a non-temporal conjunct, and a named temporal one does not count", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Named2 ----",
    "VARIABLE x",
    "MyInit == x = 0",
    "MyNext == x' = x + 1",
    "Liveness == WF_x(MyNext)",
    "Beh == Liveness /\\ [][MyNext]_x",
    "====",
  })
  assert_eq(
    body,
    with_hint(
      "INIT MyInit\nNEXT MyNext\n\\* fairness in Liveness: INIT/NEXT drops fairness; use SPECIFICATION"
    )
  )
  assert_eq(meta.spec_name, nil)
end)

test("generate_cfg treats unknown and cyclic names as non-temporal", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = bounded(tlaplus.generate_cfg, {
    "---- MODULE Cyc ----",
    "EXTENDS Naturals",
    "VARIABLE x",
    "Step == x' = x + 1",
    "RECURSIVE A, B",
    "A == B",
    "B == A",
    "Beh == A /\\ [][Step]_x",
    "====",
  })
  assert_eq(body, with_hint("SPECIFICATION Beh"))
  assert_eq(meta.init_name, "A")

  local ext_body, ext_meta = tlaplus.generate_cfg({
    "---- MODULE Ext ----",
    "EXTENDS Naturals",
    "VARIABLE x",
    "Step == x' = x + 1",
    "Ext == Zero /\\ [][Step]_x",
    "====",
  })
  assert_eq(ext_body, with_hint("SPECIFICATION Ext"))
  assert_eq(ext_meta.init_name, "Zero")
end)

test("generate_cfg unwraps parentheses around spec conjuncts", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Parens ----",
    "VARIABLE x",
    "Start == x = 0",
    "Step == x' = x + 1",
    "Grouped == (Start /\\ [][Step]_x) /\\ WF_x(Step)",
    "====",
  })
  assert_eq(body, with_hint("SPECIFICATION Grouped"))
  assert_eq(meta.init_name, "Start")
  assert_eq(meta.next_name, "Step")

  local body2, meta2 = tlaplus.generate_cfg({
    "---- MODULE Parens2 ----",
    "VARIABLE x",
    "Start == x = 0",
    "Step == x' = x + 1",
    "Wrapped == (Start) /\\ [][Step]_x",
    "====",
  })
  assert_eq(body2, with_hint("SPECIFICATION Wrapped"))
  assert_eq(meta2.init_name, "Start")
end)

test("generate_cfg uses the regex fallback when the module has a syntax error", function()
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Broken ----",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = /\\ +",
    "Beh == Init /\\ [][Next]_x",
    "====",
  })
  assert_eq(body, with_hint("INIT Init\nNEXT Next"))
  assert_eq(meta.has_spec, false)
  assert_eq(meta.spec_name, nil)
  assert_eq(meta.init_name, "Init")
  assert_eq(meta.next_name, "Next")
end)

-- Module with a detectable Spec, plus `extra` definitions and theorems.
local function spec_module(extra)
  local lines = {
    "---- MODULE M ----",
    "EXTENDS Naturals",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = x + 1",
    "Spec == Init /\\ [][Next]_x",
  }
  vim.list_extend(lines, extra)
  table.insert(lines, "====")
  return lines
end

test("generate_cfg writes INVARIANT lines for THEOREM Spec => [](A /\\ B)", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE TCommit ----",
    "CONSTANT RM",
    "VARIABLE rmState",
    'TCTypeOK == rmState \\in [RM -> {"working", "prepared"}]',
    'TCConsistent == \\A r \\in RM : rmState[r] # "bad"',
    'TCInit == rmState = [r \\in RM |-> "working"]',
    "TCNext == \\E r \\in RM : rmState' = [rmState EXCEPT ![r] = \"prepared\"]",
    "TCSpec == TCInit /\\ [][TCNext]_rmState",
    "THEOREM TCSpec => [](TCTypeOK /\\ TCConsistent)",
    "====",
  })
  assert_eq(
    body,
    table.concat({
      "SPECIFICATION TCSpec",
      "",
      "\\* CONSTANTS",
      "\\*   RM = ..." .. PLAIN_CONSTANT_HINT,
      "",
      "INVARIANT TCTypeOK",
      "INVARIANT TCConsistent",
      "",
      DEADLOCK_HINT,
    }, "\n")
  )
  assert_eq(table.concat(meta.invariants, ","), "TCTypeOK,TCConsistent")
end)

test("generate_cfg does not require the theorem's left side to be the detected spec", function()
  if not has_tlaplus_parser() then
    return
  end
  local _, meta = tlaplus.generate_cfg(spec_module({
    "Inv == x >= 0",
    "Other == x < 100",
    "Hidden == x < 50",
    "THEOREM Foo => [](Inv)",
    "THEOREM (x = 0) => [](Hidden)",
    "THEOREM Foo => (* c1 *) [] (* c2 *) (Inv (* c3 *) /\\ (* c4 *) Other)",
  }))
  assert_eq(table.concat(meta.invariants, ","), "Inv,Other")
end)

for _, keyword in ipairs({ "LEMMA", "COROLLARY", "PROPOSITION" }) do
  test("generate_cfg treats " .. keyword .. " like THEOREM", function()
    if not has_tlaplus_parser() then
      return
    end
    local _, meta = tlaplus.generate_cfg(spec_module({
      "Inv == x >= 0",
      keyword .. " Spec => []Inv",
    }))
    assert_eq(table.concat(meta.invariants, ","), "Inv")
  end)
end

test("generate_cfg writes a hint, not a live line, for an inline [] formula", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(spec_module({ "THEOREM Spec => [](x >= 0)" }))
  assert_eq(
    body,
    table.concat({
      "SPECIFICATION Spec",
      "",
      "\\* THEOREM claims [](x >= 0): define an operator to check it as INVARIANT",
      "",
      DEADLOCK_HINT,
    }, "\n")
  )
  assert_eq(#meta.invariants, 0)
end)

test("generate_cfg truncates and flattens long inline hints onto one line", function()
  if not has_tlaplus_parser() then
    return
  end
  local body = tlaplus.generate_cfg(spec_module({
    "THEOREM Spec => [](\\A i \\in 1..10 :",
    "                     /\\ x + i >= 0",
    "                     /\\ x + i < 1000000)",
  }))
  local hints = vim.tbl_filter(function(line)
    return vim.startswith(line, "\\* THEOREM")
  end, vim.split(body, "\n", { plain = true }))
  assert_eq(#hints, 1)
  assert_eq(hints[1]:find("...", 1, true) ~= nil, true, "hint is truncated")
  assert_eq(#hints[1] < 120, true, "hint is short")
end)

test("generate_cfg hints for a temporal or unknown name inside []", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(spec_module({
    "Inv == x >= 0",
    "Live == <>(x = 3)",
    "THEOREM Spec => [](Inv /\\ Live /\\ Missing)",
  }))
  assert_eq(
    body,
    table.concat({
      "SPECIFICATION Spec",
      "",
      "INVARIANT Inv",
      "\\* THEOREM claims [](Live): Live is temporal, so it is not an INVARIANT",
      "\\* THEOREM claims [](Missing): Missing is not defined here, check it by hand",
      "",
      DEADLOCK_HINT,
    }, "\n")
  )
  assert_eq(table.concat(meta.invariants, ","), "Inv")
end)

test("generate_cfg looks through a named []P claim", function()
  if not has_tlaplus_parser() then
    return
  end
  local _, meta = tlaplus.generate_cfg(spec_module({
    "Inv == x >= 0",
    "Bound == x < 100",
    "Safe == [](Inv /\\ Bound)",
    "THEOREM Spec => Safe",
  }))
  assert_eq(table.concat(meta.invariants, ","), "Inv,Bound")

  local body, single = tlaplus.generate_cfg(spec_module({
    "Inv == x >= 0",
    "Safe == []Inv",
    "THEOREM Spec => Safe",
  }))
  assert_eq(body, with_hint("SPECIFICATION Spec\n\nINVARIANT Inv"))
  assert_eq(table.concat(single.invariants, ","), "Inv")
end)

test("generate_cfg lists named temporal claims as PROPERTY, never as INVARIANT", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(spec_module({
    "Done == x = 3",
    "Live == <>Done",
    "Stable == [](<>Done)",
    "Step == [][x' >= x]_x",
    "THEOREM Spec => Live",
    "THEOREM Spec => Stable",
    "THEOREM Spec => Step",
    "THEOREM Spec => [][x' >= x]_x",
    "THEOREM Spec => <>Done",
  }))
  assert_eq(
    body,
    with_hint(table.concat({
      "SPECIFICATION Spec",
      "",
      "\\* THEOREM claims [][x' >= x]_x: define an operator and list it under PROPERTY",
      "\\* THEOREM claims <>Done: define an operator and list it under PROPERTY",
      "PROPERTY Live",
      "PROPERTY Stable",
      "PROPERTY Step",
    }, "\n"))
  )
  assert_eq(#meta.invariants, 0)
  assert_eq(table.concat(meta.properties, ","), "Live,Stable,Step")
end)

test("generate_cfg adds INVARIANT for *TypeOK and TypeInvariant definitions without a theorem", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(spec_module({
    "PTypeOK == x \\in Nat",
    "TypeInvariant == x >= 0",
    "TypeOKish == x >= 0",
    "BadTypeOK == <>(x = 1)",
    "ParamTypeOK(a) == a \\in Nat",
    "LOCAL HiddenTypeOK == x \\in Nat",
  }))
  assert_eq(body, with_hint("SPECIFICATION Spec\n\nINVARIANT PTypeOK\nINVARIANT TypeInvariant"))
  assert_eq(table.concat(meta.invariants, ","), "PTypeOK,TypeInvariant")
end)

test("generate_cfg lists theorem invariants first, then heuristic ones, without duplicates", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(spec_module({
    "ATypeOK == x \\in Nat",
    "BTypeOK == x >= 0",
    "Consistent == x < 100",
    "THEOREM Spec => [](Consistent /\\ BTypeOK)",
    "THEOREM Spec => []Consistent",
  }))
  assert_eq(body, with_hint("SPECIFICATION Spec\n\nINVARIANT Consistent\nINVARIANT BTypeOK\nINVARIANT ATypeOK"))
  assert_eq(table.concat(meta.invariants, ","), "Consistent,BTypeOK,ATypeOK")
end)

test("generate_cfg never writes an action-level definition as INVARIANT", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(spec_module({
    "PrimeTypeOK == x' >= 0",
    "StutTypeOK == UNCHANGED x",
    "ViaTypeOK == Next",
    "CanStep == ENABLED Next",
    "CanTypeOK == ENABLED Next",
    "ViaCanTypeOK == CanTypeOK",
    "Mono == x' >= x",
    "Safe == [](x' >= x)",
    "THEOREM Spec => [](x' >= x)",
    "THEOREM Spec => [](Mono /\\ CanStep)",
    "THEOREM Spec => Safe",
  }))
  assert_eq(
    body,
    table.concat({
      "SPECIFICATION Spec",
      "",
      "INVARIANT CanStep",
      "INVARIANT CanTypeOK",
      "INVARIANT ViaCanTypeOK",
      "\\* THEOREM claims [](x' >= x): it is an action formula, not an INVARIANT",
      "\\* THEOREM claims [](Mono): Mono is an action formula, not an INVARIANT",
      "PROPERTY Safe",
      "",
      DEADLOCK_HINT,
    }, "\n")
  )
  assert_eq(table.concat(meta.invariants, ","), "CanStep,CanTypeOK,ViaCanTypeOK")
end)

test("generate_cfg does not take an action-level conjunct as Init or as the state part of a spec", function()
  if not has_tlaplus_parser() then
    return
  end
  local _, meta = tlaplus.generate_cfg({
    "---- MODULE ActInit ----",
    "VARIABLE x",
    "Start == x = 0",
    "Step == x' = x + 1",
    "Same == UNCHANGED x",
    "Beh == Same /\\ Start /\\ [][Step]_x",
    "====",
  })
  assert_eq(meta.spec_name, "Beh")
  assert_eq(meta.init_name, "Start")

  local body, only_action = tlaplus.generate_cfg({
    "---- MODULE ActOnly ----",
    "VARIABLE x",
    "MyInit == x = 0",
    "MyNext == x' = x + 1",
    "Same == UNCHANGED x",
    "Beh == Same /\\ [][MyNext]_x",
    "====",
  })
  assert_eq(body, with_hint("INIT MyInit\nNEXT MyNext"))
  assert_eq(only_action.spec_name, nil)
end)

test("generate_cfg hints when a claimed operator takes arguments", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(spec_module({
    "Param(a) == a > 0",
    "THEOREM Spec => [](Param)",
  }))
  assert_eq(
    body,
    with_hint("SPECIFICATION Spec\n\n\\* THEOREM claims [](Param): Param takes arguments, so it is not an INVARIANT")
  )
  assert_eq(#meta.invariants, 0)
end)

test("generate_cfg truncates hint excerpts by characters, keeping Unicode valid", function()
  if not has_tlaplus_parser() then
    return
  end
  local formula = "∀ i ∈ 1..10 : ∀ j ∈ 1..10 : x + i + j ≥ 0 ∧ x ≤ 1000000"
  local body = tlaplus.generate_cfg(spec_module({ "THEOREM Spec => [](" .. formula .. ")" }))
  local hint = vim.split(body, "\n", { plain = true })[3]
  local excerpt = hint:match("%[%]%((.*)%): define an operator")
  assert_eq(excerpt, vim.fn.strcharpart(formula, 0, 37) .. "...")
  assert_eq(vim.fn.strchars(excerpt), 40)
end)

local function constants_block(lines)
  local out = { "", "\\* CONSTANTS" }
  vim.list_extend(out, lines)
  return table.concat(out, "\n")
end

test("generate_cfg lists constants from every declaration in source order without duplicates", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Consts ----",
    "CONSTANTS A, B",
    "CONSTANT C",
    "CONSTANT",
    "  D,",
    "  A",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = x",
    "====",
  })
  assert_eq(table.concat(meta.constants, ","), "A,B,C,D")
  assert_eq(#meta.operator_constants, 0)
  assert_eq(
    body,
    with_hint("INIT Init\nNEXT Next\n"
      .. constants_block({
        "\\*   A = ..." .. PLAIN_CONSTANT_HINT,
        "\\*   B = ..." .. PLAIN_CONSTANT_HINT,
        "\\*   C = ..." .. PLAIN_CONSTANT_HINT,
        "\\*   D = ..." .. PLAIN_CONSTANT_HINT,
      }))
  )
  assert_eq(meta.ready_to_check, false)
end)

test("generate_cfg reads constants across comments and ignores INSTANCE and commented declarations", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Consts2 ----",
    "EXTENDS Naturals",
    "\\* CONSTANT Hidden",
    "(* CONSTANT AlsoHidden *)",
    "CONSTANTS (* first *) A, \\* line comment",
    "  (* second *) B \\* trailing",
    "I == INSTANCE Naturals",
    "VARIABLE x",
    "====",
  })
  assert_eq(table.concat(meta.constants, ","), "A,B")
  assert_eq(
    body,
    with_hint("\\* SPECIFICATION Spec\n\\* INIT Init\n\\* NEXT Next\n"
      .. constants_block({
        "\\*   A = ..." .. PLAIN_CONSTANT_HINT,
        "\\*   B = ..." .. PLAIN_CONSTANT_HINT,
      }))
  )
end)

test("generate_cfg writes operator constants with <- and records them in meta", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE OpConsts ----",
    "CONSTANTS N, F(_), (* c *) G(_, _)",
    "CONSTANT H(_), M",
    "VARIABLE x",
    "====",
  })
  assert_eq(table.concat(meta.constants, ","), "N,F,G,H,M")
  assert_eq(table.concat(meta.operator_constants, ","), "F,G,H")
  assert_eq(
    body,
    with_hint("\\* SPECIFICATION Spec\n\\* INIT Init\n\\* NEXT Next\n"
      .. constants_block({
        "\\*   N = ..." .. PLAIN_CONSTANT_HINT,
        "\\*   F <- ..." .. OPERATOR_CONSTANT_HINT,
        "\\*   G <- ..." .. OPERATOR_CONSTANT_HINT,
        "\\*   H <- ..." .. OPERATOR_CONSTANT_HINT,
        "\\*   M = ..." .. PLAIN_CONSTANT_HINT,
      }))
  )
  assert_eq(meta.ready_to_check, false)
end)

test("generate_cfg regex fallback keeps the plain constant lines", function()
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Broken ----",
    "CONSTANTS N, F(_)",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = /\\ +",
    "TypeInvariant == x = 0",
    "====",
  })
  assert_eq(table.concat(meta.constants, ","), "N,F")
  assert_eq(#meta.operator_constants, 0)
  assert_eq(table.concat(meta.invariants, ","), "TypeInvariant")
  assert_eq(
    body,
    with_hint(
      "INIT Init\nNEXT Next\n"
        .. constants_block({ "\\*   N = ...", "\\*   F = ..." })
        .. "\n\nINVARIANT TypeInvariant"
    )
  )
end)

local function live_entry_lines(body)
  return vim.tbl_filter(function(line)
    return line:match("^SPECIFICATION ") or line:match("^INIT ") or line:match("^NEXT ")
  end, vim.split(body, "\n", { plain = true }))
end

test("generate_cfg comments out every entry line when nothing is defined", function()
  local body, meta = tlaplus.generate_cfg({ "---- MODULE Empty ----", "====" })
  assert_eq(#live_entry_lines(body), 0, "no live SPECIFICATION/INIT/NEXT line")
  assert_eq(body, with_hint("\\* SPECIFICATION Spec\n\\* INIT Init\n\\* NEXT Next"))
  assert_eq(meta.ready_to_check, false)
end)

test("generate_cfg comments both lines and names Init when Next is missing", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE OnlyInit ----",
    "VARIABLE x",
    "MyInit == x = 0",
    "====",
  })
  assert_eq(
    body,
    with_hint("\\* INIT MyInit\n\\* NEXT Next   \\* not found: name your next-state operator")
  )
  assert_eq(#live_entry_lines(body), 0)
  assert_eq(meta.init_name, "MyInit")
  assert_eq(meta.next_name, nil)
  assert_eq(meta.ready_to_check, false)
end)

test("generate_cfg comments both lines and names Next when Init is missing", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE OnlyNext ----",
    "VARIABLE x",
    "MyNext == x' = x + 1",
    "====",
  })
  assert_eq(
    body,
    with_hint("\\* INIT Init   \\* not found: name your initial-state operator\n\\* NEXT MyNext")
  )
  assert_eq(#live_entry_lines(body), 0)
  assert_eq(meta.next_name, "MyNext")
  assert_eq(meta.init_name, nil)
  assert_eq(meta.ready_to_check, false)
end)

test("generate_cfg regex fallback also avoids a half pair and a live placeholder", function()
  local broken_tail = { "Oops == x' = /\\ +", "====" }
  local only_init = tlaplus.generate_cfg(vim.list_extend({ "---- MODULE B ----", "VARIABLE x", "Init == x = 0" }, broken_tail))
  assert_eq(
    only_init,
    with_hint("\\* INIT Init\n\\* NEXT Next   \\* not found: name your next-state operator")
  )
  local only_next = tlaplus.generate_cfg(vim.list_extend({ "---- MODULE B ----", "VARIABLE x", "Next == x' = x" }, broken_tail))
  assert_eq(
    only_next,
    with_hint("\\* INIT Init   \\* not found: name your initial-state operator\n\\* NEXT Next")
  )
  local nothing = tlaplus.generate_cfg(vim.list_extend({ "---- MODULE B ----", "VARIABLE x" }, broken_tail))
  assert_eq(nothing, with_hint("\\* SPECIFICATION Spec\n\\* INIT Init\n\\* NEXT Next"))
end)

test("generate_cfg adds one deadlock hint at the end of every shape without changing ready_to_check", function()
  local shapes = {
    { name = "SPECIFICATION", lines = spec_module({}), ready = true, parser = true },
    {
      name = "INIT/NEXT",
      lines = { "---- MODULE M ----", "VARIABLE x", "Init == x = 0", "Next == x' = x", "====" },
      ready = true,
      parser = false,
    },
    { name = "placeholder", lines = { "---- MODULE M ----", "====" }, ready = false, parser = false },
    {
      name = "regex fallback",
      lines = { "---- MODULE M ----", "VARIABLE x", "Init == x = 0", "Next == x' = /\\ +", "====" },
      ready = true,
      parser = false,
    },
    {
      name = "constants and invariants",
      lines = { "---- MODULE M ----", "CONSTANT N", "VARIABLE x", "Init == x = 0", "Next == x' = x", "TypeOK == x = 0", "====" },
      ready = false,
      parser = false,
    },
  }
  for _, shape in ipairs(shapes) do
    if not shape.parser or has_tlaplus_parser() then
      local body, meta = tlaplus.generate_cfg(shape.lines)
      assert_eq(count_plain(body, "CHECK_DEADLOCK"), 1, shape.name .. ": hint count")
      assert_eq(vim.endswith(body, "\n\n" .. DEADLOCK_HINT), true, shape.name .. ": hint is last")
      assert_eq(meta.ready_to_check, shape.ready, shape.name .. ": ready_to_check")
      local again = tlaplus.generate_cfg(shape.lines)
      assert_eq(again, body, shape.name .. ": regeneration is identical")
    end
  end
end)

test("generate_cfg writes PROPERTY for named temporal conjuncts and keeps INVARIANT for []P", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(spec_module({
    "Inv == x >= 0",
    "Done == x = 2",
    "Reaches == <>Done",
    "Resp == Inv ~> Done",
    "Mono == [][x' >= x]_x",
    "FairProp == WF_x(Next)",
    "Safe == []Inv",
    "THEOREM Spec => (Reaches /\\ Resp)",
    "THEOREM Spec => Safe /\\ Mono",
    "THEOREM Spec => FairProp",
    "THEOREM Spec => []Inv",
    "THEOREM Spec => Reaches",
  }))
  assert_eq(
    body,
    with_hint(table.concat({
      "SPECIFICATION Spec",
      "",
      "INVARIANT Inv",
      "PROPERTY Reaches",
      "PROPERTY Resp",
      "PROPERTY Mono",
      "PROPERTY FairProp",
    }, "\n"))
  )
  assert_eq(table.concat(meta.invariants, ","), "Inv")
  assert_eq(table.concat(meta.properties, ","), "Reaches,Resp,Mono,FairProp")
end)

test("generate_cfg writes a hint for an inline temporal claim and none for state or action names", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(spec_module({
    "Inv == x >= 0",
    "Act == x' >= x",
    "THEOREM Spec => <>(x = 2)",
    "THEOREM Spec => [](<>(x = 2))",
    "THEOREM Spec => Inv",
    "THEOREM Spec => Act",
    "THEOREM Spec => [](Act)",
  }))
  assert_eq(
    body,
    with_hint(table.concat({
      "SPECIFICATION Spec",
      "",
      "\\* THEOREM claims <>(x = 2): define an operator and list it under PROPERTY",
      "\\* THEOREM claims [](<>(x = 2)): define an operator and list it under PROPERTY",
      "\\* THEOREM claims [](Act): Act is an action formula, not an INVARIANT",
    }, "\n"))
  )
  assert_eq(#meta.properties, 0)
  assert_eq(#meta.invariants, 0)
end)

test("generate_cfg orders INVARIANT, hints, then PROPERTY without duplicates", function()
  if not has_tlaplus_parser() then
    return
  end
  local body = tlaplus.generate_cfg(spec_module({
    "Inv == x >= 0",
    "Live == <>(x = 2)",
    "THEOREM Spec => Live",
    "THEOREM Spec => [](Inv /\\ (x < 9))",
    "THEOREM Spec => Live /\\ []Inv",
  }))
  assert_eq(
    body,
    with_hint(table.concat({
      "SPECIFICATION Spec",
      "",
      "INVARIANT Inv",
      "\\* THEOREM claims [](x < 9): define an operator to check it as INVARIANT",
      "PROPERTY Live",
    }, "\n"))
  )
end)

-- A composed spec adds fairness to a safety spec defined elsewhere.
local function fair_module(extra)
  local lines = {
    "---- MODULE Fair ----",
    "VARIABLE x",
    "vars == <<x>>",
    "Init == x = 0",
    "Next == x' = (x + 1) % 3",
    "Safety == Init /\\ [][Next]_vars",
  }
  vim.list_extend(lines, extra)
  table.insert(lines, "====")
  return lines
end

test("generate_cfg picks a composed spec that adds fairness to a safety spec", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(fair_module({ "FairSpec == Safety /\\ WF_vars(Next)" }))
  assert_eq(body, with_hint("SPECIFICATION FairSpec"))
  assert_eq(meta.spec_name, "FairSpec")
  assert_eq(meta.init_name, "Init")
  assert_eq(meta.next_name, "Next")

  local chain = tlaplus.generate_cfg(fair_module({
    "FairSpec == Safety /\\ WF_vars(Next)",
    "Stronger == FairSpec /\\ []<>(x = 2)",
  }))
  assert_eq(chain, with_hint("SPECIFICATION Stronger"))
end)

test("generate_cfg composed spec needs a spec name and otherwise only temporal conjuncts", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(fair_module({
    "Plain == Safety /\\ (x = 0)",
    "Other == Init /\\ WF_vars(Next)",
  }))
  assert_eq(body, with_hint("SPECIFICATION Safety"))
  assert_eq(meta.spec_name, "Safety")
end)

test("generate_cfg prefers a spec nothing else builds on, then Spec by name, then file order", function()
  if not has_tlaplus_parser() then
    return
  end
  -- Spec is the base of FairSpec, so FairSpec wins even though it is not named Spec.
  local built_on = tlaplus.generate_cfg({
    "---- MODULE B ----",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = x",
    "Spec == Init /\\ [][Next]_x",
    "FairSpec == Spec /\\ WF_x(Next)",
    "====",
  })
  assert_eq(built_on, with_hint("SPECIFICATION FairSpec"))

  -- FairSpec builds on Safety2, not on Spec: both are tops, so Spec wins by name.
  local unrelated, unrelated_meta = tlaplus.generate_cfg({
    "---- MODULE U ----",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = x",
    "Init2 == x = 1",
    "Next2 == x' = x + 1",
    "Safety2 == Init2 /\\ [][Next2]_x",
    "FairSpec == Safety2 /\\ WF_x(Next2)",
    "Spec == Init /\\ [][Next]_x",
    "====",
  })
  assert_eq(unrelated, with_hint("SPECIFICATION Spec"))
  assert_eq(unrelated_meta.init_name, "Init")

  -- No Spec and two unrelated tops: file order.
  local first = tlaplus.generate_cfg({
    "---- MODULE F ----",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = x",
    "Init2 == x = 1",
    "Next2 == x' = x + 1",
    "AlphaSpec == Init /\\ [][Next]_x",
    "Safety2 == Init2 /\\ [][Next2]_x",
    "BetaSpec == Safety2 /\\ WF_x(Next2)",
    "====",
  })
  assert_eq(first, with_hint("SPECIFICATION AlphaSpec"))
end)

test("generate_cfg keeps SPECIFICATION, never INIT/NEXT, when PROPERTY relies on fairness", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(fair_module({
    "FairSpec == Safety /\\ WF_vars(Next)",
    "Reaches2 == <>(x = 2)",
    "THEOREM FairSpec => Reaches2",
  }))
  assert_eq(live_entry_lines(body)[1], "SPECIFICATION FairSpec")
  assert_eq(#live_entry_lines(body), 1)
  assert_eq(count_plain(body, "INIT "), 0)
  assert_eq(count_plain(body, "NEXT "), 0)
  assert_eq(table.concat(meta.properties, ","), "Reaches2")
end)

test("generate_cfg hints about dropped fairness only when the output is INIT/NEXT", function()
  if not has_tlaplus_parser() then
    return
  end
  local body = tlaplus.generate_cfg({
    "---- MODULE NoSpec ----",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = x",
    "Fair == WF_x(Next)",
    "Other == SF_x(Next)",
    "====",
  })
  assert_eq(
    body,
    with_hint(
      "INIT Init\nNEXT Next\n\\* fairness in Fair: INIT/NEXT drops fairness; use SPECIFICATION"
    )
  )
  local with_spec = tlaplus.generate_cfg(spec_module({ "Fair == WF_x(Next)" }))
  assert_eq(count_plain(with_spec, "fairness in"), 0)
  local no_fairness = tlaplus.generate_cfg({
    "---- MODULE Plain ----",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = x",
    "====",
  })
  assert_eq(count_plain(no_fairness, "fairness in"), 0)
end)

test("generate_cfg composes on a LOCAL base spec but never writes a LOCAL spec", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE L ----",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = x",
    "LOCAL Safety == Init /\\ [][Next]_x",
    "Spec == Safety /\\ WF_x(Next)",
    "====",
  })
  assert_eq(body, with_hint("SPECIFICATION Spec"))
  assert_eq(meta.init_name, "Init")
  assert_eq(meta.next_name, "Next")

  local only_local = tlaplus.generate_cfg({
    "---- MODULE L2 ----",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = x",
    "LOCAL Safety == Init /\\ [][Next]_x",
    "====",
  })
  assert_eq(only_local, with_hint("INIT Init\nNEXT Next"))
end)

test("generate_cfg keeps a public spec selectable when only a LOCAL spec builds on it", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(fair_module({ "LOCAL InternalFair == Safety /\\ WF_vars(Next)" }))
  assert_eq(body, with_hint("SPECIFICATION Safety"))
  assert_eq(meta.spec_name, "Safety")

  -- Safety -> LOCAL Mid -> FairSpec (public): FairSpec is still the top.
  local chain = tlaplus.generate_cfg(fair_module({
    "LOCAL Mid == Safety /\\ WF_vars(Next)",
    "FairSpec == Mid /\\ SF_vars(Next)",
  }))
  assert_eq(chain, with_hint("SPECIFICATION FairSpec"))
end)

test("generate_cfg does not write a spec that has a safety box as an extra conjunct", function()
  if not has_tlaplus_parser() then
    return
  end
  local module = {
    "---- MODULE Boxed ----",
    "EXTENDS Naturals",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = (x + 1) % 3",
    "TypeOK == x \\in 0..2",
    "Spec == Init /\\ [][Next]_x /\\ []TypeOK",
    "====",
  }
  local body, meta = tlaplus.generate_cfg(module)
  assert_eq(body, with_hint("INIT Init\nNEXT Next\n\nINVARIANT TypeOK"))
  assert_eq(meta.spec_name, nil)

  -- Another valid spec in the module is used instead.
  local alt = vim.list_extend(vim.list_slice(module, 1, #module - 1), { "Alt == Init /\\ [][Next]_x", "====" })
  assert_eq(tlaplus.generate_cfg(alt), with_hint("SPECIFICATION Alt\n\nINVARIANT TypeOK"))

  -- A named conjunct that is a conjunction of safety boxes counts too.
  local named = tlaplus.generate_cfg({
    "---- MODULE Boxed2 ----",
    "EXTENDS Naturals",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = (x + 1) % 3",
    "Inv1 == x >= 0",
    "Inv2 == x < 3",
    "BothBox == []Inv1 /\\ []Inv2",
    "Spec == Init /\\ [][Next]_x /\\ BothBox",
    "====",
  })
  assert_eq(named, with_hint("INIT Init\nNEXT Next"))

  local composed = tlaplus.generate_cfg(fair_module({
    "Inv1 == x >= 0",
    "Inv2 == x < 3",
    "BothBox == []Inv1 /\\ []Inv2",
    "WithBoxes == Safety /\\ BothBox",
  }))
  assert_eq(composed, with_hint("SPECIFICATION Safety"))
end)

test("generate_cfg does not list an operator that takes arguments under PROPERTY", function()
  if not has_tlaplus_parser() then
    return
  end
  local body, meta = tlaplus.generate_cfg(spec_module({
    "P(a) == <>(x = a)",
    "THEOREM Spec => P",
  }))
  assert_eq(count_plain(body, "PROPERTY"), 0, "no live PROPERTY line")
  assert_eq(body, with_hint("SPECIFICATION Spec"))
  assert_eq(#meta.properties, 0)
end)

test("generate_cfg does not blame a PROPERTY for dropped fairness", function()
  if not has_tlaplus_parser() then
    return
  end
  local module = {
    "---- MODULE P ----",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = x",
    "RECURSIVE Loop1, Loop2",
    "Loop1 == Loop2",
    "Loop2 == Loop1",
    "FairProp == WF_x(Next)",
    "Wrapper == FairProp /\\ Loop1 /\\ <>(x = 1)",
    "THEOREM Spec => Wrapper",
    "====",
  }
  local body, meta = bounded(tlaplus.generate_cfg, module)
  assert_eq(body, with_hint("INIT Init\nNEXT Next\n\nPROPERTY Wrapper"))
  assert_eq(table.concat(meta.properties, ","), "Wrapper")

  -- A fairness definition that no claim reaches is still reported.
  local other = vim.list_extend(vim.list_slice(module, 1, #module - 1), { "Assume == SF_x(Next)", "====" })
  assert_eq(
    bounded(tlaplus.generate_cfg, other),
    with_hint(
      "INIT Init\nNEXT Next\n\\* fairness in Assume: INIT/NEXT drops fairness; use SPECIFICATION\n\nPROPERTY Wrapper"
    )
  )
end)

test("generate_cfg does not compose a spec with a safety box such as []TypeOK", function()
  if not has_tlaplus_parser() then
    return
  end
  local boxed = tlaplus.generate_cfg(fair_module({
    "TypeOK == x \\in 0..2",
    "SafeSpec == Safety /\\ []TypeOK",
  }))
  assert_eq(boxed, with_hint("SPECIFICATION Safety\n\nINVARIANT TypeOK"))

  local through_name = tlaplus.generate_cfg(fair_module({
    "TypeOK == x \\in 0..2",
    "Boxed == [](TypeOK /\\ x >= 0)",
    "ViaName == Safety /\\ Boxed",
  }))
  assert_eq(through_name, with_hint("SPECIFICATION Safety\n\nINVARIANT TypeOK"))

  local mixed = tlaplus.generate_cfg(fair_module({
    "TypeOK == x \\in 0..2",
    "FairBoxed == Safety /\\ WF_vars(Next) /\\ []TypeOK",
  }))
  assert_eq(mixed, with_hint("SPECIFICATION Safety\n\nINVARIANT TypeOK"))
end)

test("generate_cfg still composes fairness and liveness conjuncts", function()
  if not has_tlaplus_parser() then
    return
  end
  for _, extra in ipairs({
    "WF_vars(Next)",
    "SF_vars(Next) /\\ WF_vars(Next)",
    "[]<>(x = 2)",
    "<>(x = 2)",
    "((x = 0) ~> (x = 2))",
    "\\A i \\in {1} : WF_vars(Next)",
  }) do
    local body = tlaplus.generate_cfg(fair_module({ "Composed == Safety /\\ " .. extra }))
    assert_eq(body, with_hint("SPECIFICATION Composed"), extra)
  end
end)

test("generate_cfg regex fallback does not write PROPERTY lines", function()
  local body, meta = tlaplus.generate_cfg({
    "---- MODULE Broken ----",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = /\\ +",
    "Spec == Init /\\ [][Next]_x",
    "Live == <>(x = 2)",
    "THEOREM Spec => Live",
    "====",
  })
  assert_eq(body, with_hint("SPECIFICATION Spec"))
  assert_eq(#meta.properties, 0)
end)

test("init_cfg creates sibling .cfg, respects existing file unless force=true", function()
  local tmp_dir = vim.fn.tempname()
  vim.fn.mkdir(tmp_dir, "p")
  local spec_file = vim.fs.joinpath(tmp_dir, "Demo.tla")
  local cfg_file = vim.fs.joinpath(tmp_dir, "Demo.cfg")
  vim.fn.writefile({
    "---- MODULE Demo ----",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = x",
    "====",
  }, spec_file)

  local prev_notify = vim.notify
  local notifs = {}
  local buf = nil

  local ok, err = pcall(function()
    vim.notify = function(msg, lvl, o)
      table.insert(notifs, { msg = msg, lvl = lvl, o = o })
    end

    vim.cmd("silent edit " .. vim.fn.fnameescape(spec_file))
    buf = vim.api.nvim_get_current_buf()

    local paths, meta = tlaplus.init_cfg(buf, { open = false })
    assert(paths ~= nil, "init_cfg should return paths")
    assert(meta ~= nil and meta.ready_to_check == true, "Demo.tla should be ready_to_check")
    assert_eq(vim.fn.filereadable(cfg_file), 1, "Demo.cfg should be created")
    assert_eq(table.concat(vim.fn.readfile(cfg_file), "\n"), with_hint("INIT Init\nNEXT Next"))

    -- Modify cfg and verify force=false preserves it
    vim.fn.writefile({ "INIT CustomInit", "NEXT CustomNext" }, cfg_file)
    local paths2, meta2 = tlaplus.init_cfg(buf, { open = false, force = false })
    assert(paths2 ~= nil, "existing cfg should still return paths")
    assert_eq(meta2, nil, "existing cfg without force should not rewrite")
    assert_eq(table.concat(vim.fn.readfile(cfg_file), "\n"), "INIT CustomInit\nNEXT CustomNext")

    -- Verify force=true overwrites it
    local paths3, meta3 = tlaplus.init_cfg(buf, { open = false, force = true })
    assert(paths3 ~= nil and meta3 ~= nil, "force=true should regenerate cfg")
    assert_eq(table.concat(vim.fn.readfile(cfg_file), "\n"), with_hint("INIT Init\nNEXT Next"))
  end)

  if buf and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
  vim.notify = prev_notify
  vim.fn.delete(tmp_dir, "rf")

  if not ok then
    error(err, 0)
  end
end)

test("run_external_check prompts on missing .cfg and can scaffold+run or cancel", function()
  local tmp_dir = vim.fn.tempname()
  vim.fn.mkdir(tmp_dir, "p")
  local spec_file = vim.fs.joinpath(tmp_dir, "Prompted.tla")
  local cfg_file = vim.fs.joinpath(tmp_dir, "Prompted.cfg")
  vim.fn.writefile({
    "---- MODULE Prompted ----",
    "VARIABLE x",
    "Init == x = 0",
    "Next == x' = x",
    "====",
  }, spec_file)

  local prev_check_cmd = vim.env.NVIM_TLA_CHECK_CMD
  local prev_snacks = package.loaded["snacks"]
  local prev_notify = vim.notify
  local notifs = {}
  local open_calls = 0
  local buf = nil

  local ok, err = pcall(function()
    vim.env.NVIM_TLA_CHECK_CMD = "echo fake-tlc"
    vim.notify = function(msg, lvl, o)
      table.insert(notifs, { msg = msg, lvl = lvl, o = o })
    end
    package.loaded["snacks"] = {
      terminal = {
        open = function()
          open_calls = open_calls + 1
          return {}
        end,
      },
    }

    vim.cmd("silent edit " .. vim.fn.fnameescape(spec_file))
    buf = vim.api.nvim_get_current_buf()

    -- Headless fallback (no UI, no prompt): errors and mentions :TlaInitCfg
    local headless_ran = tlaplus.run_external_check(buf)
    assert_eq(headless_ran, false)
    assert_eq(open_calls, 0)
    assert_eq(vim.fn.filereadable(cfg_file), 0)
    assert(notifs[#notifs].msg:find(":TlaInitCfg", 1, true), notifs[#notifs].msg)

    -- Cancel choice creates nothing and runs nothing
    local cancel_ran = tlaplus.run_external_check(buf, {
      prompt = function(items, _, on_choice)
        assert_eq(items[1], "Create .cfg and run TLC")
        on_choice("Cancel")
      end,
    })
    assert_eq(cancel_ran, false)
    assert_eq(open_calls, 0)
    assert_eq(vim.fn.filereadable(cfg_file), 0)

    -- Create + run choice writes cfg and launches TLC
    local created_ran = tlaplus.run_external_check(buf, {
      prompt = function(items, _, on_choice)
        assert_eq(items[1], "Create .cfg and run TLC")
        on_choice(items[1])
      end,
    })
    assert_eq(created_ran, true)
    assert_eq(open_calls, 1)
    assert_eq(vim.fn.filereadable(cfg_file), 1)
  end)

  if buf and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
  vim.env.NVIM_TLA_CHECK_CMD = prev_check_cmd
  package.loaded["snacks"] = prev_snacks
  vim.notify = prev_notify
  vim.fn.delete(tmp_dir, "rf")

  if not ok then
    error(err, 0)
  end
end)

test(
  "run_external_check only offers edit (not run) when spec has CONSTANTS, and never overwrites unreadable cfg",
  function()
    local tmp_dir = vim.fn.tempname()
    vim.fn.mkdir(tmp_dir, "p")
    local spec_file = vim.fs.joinpath(tmp_dir, "WithConst.tla")
    local cfg_file = vim.fs.joinpath(tmp_dir, "WithConst.cfg")
    vim.fn.writefile({
      "---- MODULE WithConst ----",
      "CONSTANT N",
      "VARIABLE x",
      "Init == x = 0",
      "Next == x' = (x + 1) % N",
      "====",
    }, spec_file)

    local prev_check_cmd = vim.env.NVIM_TLA_CHECK_CMD
    local prev_snacks = package.loaded["snacks"]
    local prev_notify = vim.notify
    local notifs = {}
    local open_calls = 0
    local buf = nil

    local ok, err = pcall(function()
      vim.env.NVIM_TLA_CHECK_CMD = "echo fake-tlc"
      vim.notify = function(msg, lvl, o)
        table.insert(notifs, { msg = msg, lvl = lvl, o = o })
      end
      package.loaded["snacks"] = {
        terminal = {
          open = function()
            open_calls = open_calls + 1
            return {}
          end,
        },
      }

      vim.cmd("silent edit " .. vim.fn.fnameescape(spec_file))
      buf = vim.api.nvim_get_current_buf()

      -- With CONSTANT present, prompt omits "Create .cfg and run TLC"
      local seen_items = nil
      local ran = tlaplus.run_external_check(buf, {
        prompt = function(items, _, on_choice)
          seen_items = items
          on_choice("Cancel")
        end,
      })
      assert_eq(ran, false)
      assert_eq(open_calls, 0)
      assert(seen_items ~= nil)
      assert_eq(#seen_items, 2)
      assert_eq(seen_items[1], "Create .cfg and open for editing")
      assert_eq(seen_items[2], "Cancel")

      -- If cfg path exists as a directory (unreadable), fail without prompting
      vim.fn.mkdir(cfg_file, "p")
      local prompted = false
      local dir_ran = tlaplus.run_external_check(buf, {
        prompt = function()
          prompted = true
        end,
      })
      assert_eq(dir_ran, false)
      assert_eq(prompted, false, "must not prompt when cfg path already exists but is unreadable")
      assert_eq(notifs[#notifs].lvl, vim.log.levels.ERROR)
    end)

    if buf and vim.api.nvim_buf_is_valid(buf) then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
    vim.env.NVIM_TLA_CHECK_CMD = prev_check_cmd
    package.loaded["snacks"] = prev_snacks
    vim.notify = prev_notify
    vim.fn.delete(tmp_dir, "rf")

    if not ok then
      error(err, 0)
    end
  end
)

-- 7. Upstream contract test (User decision S-6)
local contract_status = "skipped (tla.nvim not installed)"
test("tla.nvim contract: require('tla.install').install_tla2tools is a function", function()
  local lazy_dir = vim.fs.joinpath(vim.fn.stdpath("data"), "lazy")
  local tla_lua = vim.fs.joinpath(lazy_dir, "tla.nvim", "lua")
  local plenary_lua = vim.fs.joinpath(lazy_dir, "plenary.nvim", "lua")
  if vim.fn.isdirectory(tla_lua) == 0 then
    return
  end
  package.path = table.concat({
    vim.fs.joinpath(tla_lua, "?.lua"),
    vim.fs.joinpath(tla_lua, "?", "init.lua"),
    vim.fs.joinpath(plenary_lua, "?.lua"),
    vim.fs.joinpath(plenary_lua, "?", "init.lua"),
    package.path,
  }, ";")
  local ok, install = pcall(require, "tla.install")
  assert(ok, "failed to require tla.install: " .. tostring(install))
  assert_eq(type(install), "table", "tla.install must be a table")
  assert_eq(type(install.install_tla2tools), "function", "tla.install.install_tla2tools must be a function")
  contract_status = "verified (require('tla.install').install_tla2tools == function)"
end)

-- 8. Definition alignment formatter tests (align_definitions)
test("align_definitions handles nil, empty, and definition-free input", function()
  assert_eq(#tlaplus.align_definitions(nil), 0)
  assert_eq(#tlaplus.align_definitions({}), 0)
  local no_defs = { "---- MODULE Empty ----", "EXTENDS Integers", "====" }
  assert_eq(table.concat(tlaplus.align_definitions(no_defs), "\n"), table.concat(no_defs, "\n"))
end)

test("align_definitions aligns whole module, inlines bullet lists, and ignores strings/comments", function()
  if not has_tlaplus_parser() then
    return
  end
  local input = {
    "---- MODULE Sample ----",
    "EXTENDS Integers",
    "VARIABLES x, y",
    "",
    'Init == (x = 0) /\\ (y = 0)',
    "",
    "LongerName(a, b) == a + b",
    "",
    "Pick ==",
    "    /\\ x' = 1",
    "    /\\ y' = 2",
    "",
    "LOCAL Helper == 42",
    "M == INSTANCE Integers",
    "THEOREM T == x = x",
    '\\* comment == not a def',
    'Str == "a == b"',
    "====",
  }
  local expected = {
    "---- MODULE Sample ----",
    "EXTENDS Integers",
    "VARIABLES x, y",
    "",
    'Init             == (x = 0) /\\ (y = 0)',
    "",
    "LongerName(a, b) == a + b",
    "",
    "Pick             == /\\ x' = 1",
    "                    /\\ y' = 2",
    "",
    "LOCAL Helper     == 42",
    "M                == INSTANCE Integers",
    "THEOREM T        == x = x",
    '\\* comment == not a def',
    'Str              == "a == b"',
    "====",
  }
  local once = tlaplus.align_definitions(input)
  assert_eq(table.concat(once, "\n"), table.concat(expected, "\n"), "first pass mismatch")
  local twice = tlaplus.align_definitions(once)
  assert_eq(table.concat(twice, "\n"), table.concat(expected, "\n"), "must be idempotent")
end)

test("align_definitions collapses excess spaces before ==", function()
  if not has_tlaplus_parser() then
    return
  end
  local input = {
    "---- MODULE Shrink ----",
    "Init        == 1",
    "Next        == 2",
    "====",
  }
  local expected = {
    "---- MODULE Shrink ----",
    "Init == 1",
    "Next == 2",
    "====",
  }
  assert_eq(table.concat(tlaplus.align_definitions(input), "\n"), table.concat(expected, "\n"))
end)

test("align_definitions shifts same-line conj_list/disj_list continuations (multiline & nested)", function()
  if not has_tlaplus_parser() then
    return
  end
  local input = {
    "---- MODULE Lists ----",
    "Init == /\\ x = 0",
    "        /\\ IF y = 0",
    "           THEN z = 1",
    "           ELSE z = 2",
    "",
    "Foo == \\/ /\\ a = 1",
    "          /\\ b = 2",
    "       \\/ c = 3",
    "",
    "LongerAction == x = 1",
    "====",
  }
  local expected = {
    "---- MODULE Lists ----",
    "Init         == /\\ x = 0",
    "                /\\ IF y = 0",
    "                   THEN z = 1",
    "                   ELSE z = 2",
    "",
    "Foo          == \\/ /\\ a = 1",
    "                   /\\ b = 2",
    "                \\/ c = 3",
    "",
    "LongerAction == x = 1",
    "====",
  }
  local once = tlaplus.align_definitions(input)
  assert_eq(table.concat(once, "\n"), table.concat(expected, "\n"), "list continuation alignment mismatch")
  local twice = tlaplus.align_definitions(once)
  assert_eq(table.concat(twice, "\n"), table.concat(expected, "\n"), "list continuation must be idempotent")
end)

test("align_definitions preserves Unicode ≜ and aligns Unicode bullet lists by display width", function()
  if not has_tlaplus_parser() then
    return
  end
  local input = {
    "---- MODULE Uni ----",
    "Init ≜ ∧ big = 0",
    "       ∧ small = 0",
    "",
    "FillBig ≜ big' = 5",
    "====",
  }
  local expected = {
    "---- MODULE Uni ----",
    "Init    ≜ ∧ big   = 0",
    "          ∧ small = 0",
    "",
    "FillBig ≜ big' = 5",
    "====",
  }
  local once = tlaplus.align_definitions(input)
  assert_eq(table.concat(once, "\n"), table.concat(expected, "\n"))
  local twice = tlaplus.align_definitions(once)
  assert_eq(table.concat(twice, "\n"), table.concat(expected, "\n"))
end)

test("align_definitions aligns LET and submodule scopes independently and composes with outer shifts", function()
  if not has_tlaplus_parser() then
    return
  end
  local input = {
    "---- MODULE Outer ----",
    "Init == /\\ x = 0",
    "        /\\ LET",
    "               k == 1",
    "               longer_k == 2",
    "           IN k + longer_k = 3",
    "",
    "VeryLongOperatorName == 1",
    "",
    "---- MODULE Inner ----",
    "A == 1",
    "BB == 2",
    "====",
    "====",
  }
  local expected = {
    "---- MODULE Outer ----",
    "Init                 == /\\ x = 0",
    "                        /\\ LET",
    "                               k        == 1",
    "                               longer_k == 2",
    "                           IN k + longer_k = 3",
    "",
    "VeryLongOperatorName == 1",
    "",
    "---- MODULE Inner ----",
    "A  == 1",
    "BB == 2",
    "====",
    "====",
  }
  local once = tlaplus.align_definitions(input)
  assert_eq(table.concat(once, "\n"), table.concat(expected, "\n"))
  local twice = tlaplus.align_definitions(once)
  assert_eq(table.concat(twice, "\n"), table.concat(expected, "\n"))
end)

test("align_definitions aligns leftmost def_eq on inline LET lines and skips syntax errors", function()
  if not has_tlaplus_parser() then
    return
  end
  local multi = {
    "---- MODULE Multi ----",
    "X == LET a == 1 b == 2 IN a + b",
    "LongName == 3",
    "====",
  }
  local expected_multi = {
    "---- MODULE Multi ----",
    "X        == LET a == 1 b == 2 IN a + b",
    "LongName == 3",
    "====",
  }
  local once = tlaplus.align_definitions(multi)
  assert_eq(table.concat(once, "\n"), table.concat(expected_multi, "\n"))
  local twice = tlaplus.align_definitions(once)
  assert_eq(table.concat(twice, "\n"), table.concat(expected_multi, "\n"))

  local broken = {
    "---- MODULE Broken ----",
    "Init ==",
    "LongName == 1",
    "====",
  }
  assert_eq(table.concat(tlaplus.align_definitions(broken), "\n"), table.concat(broken, "\n"))
end)

test("align_definitions formats tlafmt DieHard-style IF/THEN/ELSE, bullet lists, and =/\\in", function()
  if not has_tlaplus_parser() then
    return
  end
  local input = {
    "---- MODULE DieHard ----",
    "EXTENDS Integers",
    "VARIABLES small, big",
    "",
    "TypeOK ==",
    "    /\\ small \\in 0..3",
    "    /\\ big \\in 0..5",
    "",
    "Init ==",
    "    /\\ big = 0",
    "    /\\ small = 0",
    "",
    "(* block comment *)",
    "SmallToBig == IF big + small <= 5",
    "THEN",
    "    /\\ big' = big + small",
    "    /\\ small' = 0",
    "ELSE",
    "    /\\ big' = 5",
    "    /\\ small' = small - (5 - big)",
    "",
    "\\* Possible actions",
    "Next ==",
    "    \\/ TypeOK",
    "    \\/ SmallToBig",
    "====",
  }
  local expected = {
    "---- MODULE DieHard ----",
    "EXTENDS Integers",
    "VARIABLES small, big",
    "",
    "TypeOK     == /\\ small \\in 0..3",
    "              /\\ big   \\in 0..5",
    "",
    "Init       == /\\ big   = 0",
    "              /\\ small = 0",
    "",
    "(* block comment *)",
    "SmallToBig == IF big + small <= 5",
    "              THEN /\\ big'   = big + small",
    "                   /\\ small' = 0",
    "              ELSE /\\ big'   = 5",
    "                   /\\ small' = small - (5 - big)",
    "",
    "\\* Possible actions",
    "Next       == \\/ TypeOK",
    "              \\/ SmallToBig",
    "====",
  }
  local once = tlaplus.align_definitions(input)
  assert_eq(table.concat(once, "\n"), table.concat(expected, "\n"), "DieHard layout mismatch")
  local twice = tlaplus.align_definitions(once)
  assert_eq(table.concat(twice, "\n"), table.concat(expected, "\n"), "DieHard layout must be idempotent")
end)

test("align_definitions handles nested lists, nested IFs, comments, and multiline RHS", function()
  if not has_tlaplus_parser() then
    return
  end
  local input = {
    "---- MODULE Nested ----",
    "EXTENDS Integers",
    "VARIABLES a, b, x, y, z, longVar",
    "",
    "Bar ==",
    "    \\/",
    "        /\\ x = 1",
    "        /\\ longVar = 2",
    "    \\/",
    "        /\\ a = 3",
    "        /\\ b = 4",
    "",
    "NestedIf == IF x = 0",
    "THEN IF y = 0",
    "    THEN z = 1",
    "    ELSE z = 2",
    "ELSE z = 3",
    "",
    "MultiRhs == /\\ x' = IF a = 0",
    "                    THEN 1",
    "                    ELSE 2",
    "            /\\ longVar' = 3",
    "",
    "Guard == /\\ a + b <= 5",
    "         /\\ x' = 1",
    "         /\\ longVar' = 2",
    "",
    "KeepComment == \\* trailing comment",
    "    /\\ x = 0",
    "    /\\ longVar = 1",
    "",
    "PlainBody ==",
    "    x + y",
    "====",
  }
  local expected = {
    "---- MODULE Nested ----",
    "EXTENDS Integers",
    "VARIABLES a, b, x, y, z, longVar",
    "",
    "Bar         == \\/ /\\ x       = 1",
    "                  /\\ longVar = 2",
    "               \\/ /\\ a = 3",
    "                  /\\ b = 4",
    "",
    "NestedIf    == IF x = 0",
    "               THEN IF y = 0",
    "                    THEN z = 1",
    "                    ELSE z = 2",
    "               ELSE z = 3",
    "",
    "MultiRhs    == /\\ x'       = IF a = 0",
    "                             THEN 1",
    "                             ELSE 2",
    "               /\\ longVar' = 3",
    "",
    "Guard       == /\\ a + b <= 5",
    "               /\\ x'       = 1",
    "               /\\ longVar' = 2",
    "",
    "KeepComment == \\* trailing comment",
    "    /\\ x       = 0",
    "    /\\ longVar = 1",
    "",
    "PlainBody   ==",
    "    x + y",
    "====",
  }
  local once = tlaplus.align_definitions(input)
  assert_eq(table.concat(once, "\n"), table.concat(expected, "\n"), "nested layout mismatch")
  local twice = tlaplus.align_definitions(once)
  assert_eq(table.concat(twice, "\n"), table.concat(expected, "\n"), "nested layout must be idempotent")
end)

test("align_definitions aligns multi-line block comments while preserving inner relative indent", function()
  local input = {
    "---- MODULE BlockComments ----",
    "VARIABLE rmState",
    "TCTypeOK ==",
    "    (*************************************************************************)",
    "  (* The type-correctness invariant                                        *)",
    "  (*************************************************************************)",
    '    rmState = "working"',
    "",
    'TCInit == rmState = "working"',
    "(*************************************************************************)",
    "  (* The initial predicate.                                                *)",
    "  (*************************************************************************)",
    "",
    "InList ==",
    '    /\\ rmState = "working"',
    "    (********)",
    "  (* middle *)",
    "  (********)",
    '    /\\ rmState\' = "prepared"',
    "",
    "ProseInOp ==",
    "    (*",
    "    First paragraph.",
    "      Indented bullet.",
    "",
    "    Second paragraph.",
    "  *)",
    '    rmState = "working"',
    "",
    "StarInOp ==",
    "    (*",
    "   * Star line 1",
    "   * Star line 2",
    "   *)",
    '    rmState = "working"',
    "",
    "(*",
    "  Already aligned prose.",
    "*)",
    "(*",
    "*)",
    "(*",
    " * Already aligned stars.",
    " *)",
    "(* Hanging line 1",
    "   Hanging line 2 *)",
    "Inline == 1 (* inline",
    "  continuation *)",
    "====",
  }
  local expected = {
    "---- MODULE BlockComments ----",
    "VARIABLE rmState",
    "TCTypeOK  ==",
    "    (*************************************************************************)",
    "    (* The type-correctness invariant                                        *)",
    "    (*************************************************************************)",
    '    rmState = "working"',
    "",
    'TCInit    == rmState = "working"',
    "(*************************************************************************)",
    "(* The initial predicate.                                                *)",
    "(*************************************************************************)",
    "",
    'InList    == /\\ rmState  = "working"',
    "             (********)",
    "             (* middle *)",
    "             (********)",
    '             /\\ rmState\' = "prepared"',
    "",
    "ProseInOp ==",
    "    (*",
    "      First paragraph.",
    "        Indented bullet.",
    "",
    "      Second paragraph.",
    "    *)",
    '    rmState = "working"',
    "",
    "StarInOp  ==",
    "    (*",
    "     * Star line 1",
    "     * Star line 2",
    "     *)",
    '    rmState = "working"',
    "",
    "(*",
    "  Already aligned prose.",
    "*)",
    "(*",
    "*)",
    "(*",
    " * Already aligned stars.",
    " *)",
    "(* Hanging line 1",
    "   Hanging line 2 *)",
    "Inline    == 1 (* inline",
    "  continuation *)",
    "====",
  }

  local once = tlaplus.align_definitions(input)
  assert_eq(table.concat(once, "\n"), table.concat(expected, "\n"), "block comment alignment mismatch")
  local twice = tlaplus.align_definitions(once)
  assert_eq(table.concat(twice, "\n"), table.concat(expected, "\n"), "block comment alignment must be idempotent")
end)

test("align_definitions aligns back-to-back boxed comments that start at different columns", function()
  if not has_tlaplus_parser() then
    return
  end
  -- Adjacent boxes with no blank line between them parse as one block_comment.
  local input = {
    "---- MODULE Adjacent ----",
    "VARIABLES x, y",
    "THEOREM x => y",
    "(*********)",
    "  (* one   *)",
    "  (*********)",
    "(***********)",
    "(* two     *)",
    "(***********)",
    "",
    "Init ==",
    "    /\\ x = 0",
    "    (*********)",
    "  (* three *)",
    "  (*********)",
    "(*********)",
    "    /\\ y = 0",
    "====",
  }
  local expected = {
    "---- MODULE Adjacent ----",
    "VARIABLES x, y",
    "THEOREM x => y",
    "(*********)",
    "(* one   *)",
    "(*********)",
    "(***********)",
    "(* two     *)",
    "(***********)",
    "",
    "Init == /\\ x = 0",
    "        (*********)",
    "        (* three *)",
    "        (*********)",
    "        (*********)",
    "        /\\ y = 0",
    "====",
  }
  local once = tlaplus.align_definitions(input)
  assert_eq(table.concat(once, "\n"), table.concat(expected, "\n"), "adjacent boxes mismatch")
  local twice = tlaplus.align_definitions(once)
  assert_eq(table.concat(twice, "\n"), table.concat(expected, "\n"), "adjacent boxes must be idempotent")
end)

test("align_definitions leaves block comments alone when code follows the closing delimiter", function()
  if not has_tlaplus_parser() then
    return
  end
  -- Moving these comments would move the first bullet out of its list's column.
  local input = {
    "---- MODULE Trailing ----",
    "VARIABLES a, b, c",
    "Boxed ==",
    "       (*********)",
    "  (* one   *) \\/ a",
    "              \\/ b /\\ c",
    "Prose ==",
    "       (*",
    "   two",
    "  *) \\/ a",
    "     \\/ b /\\ c",
    "====",
  }
  local function sexpr(lines)
    local source = table.concat(lines, "\n") .. "\n"
    return vim.treesitter.get_string_parser(source, "tlaplus"):parse()[1]:root():sexpr()
  end
  local once = tlaplus.align_definitions(input)
  assert_eq(sexpr(once), sexpr(input), "trailing code must keep its parse tree")
  assert_eq(table.concat(once, "\n"), table.concat(input, "\n"), "trailing code must not move")
end)

test("lua/plugins/tlaplus.lua binds buffer-local <leader>ss to snacks.picker.treesitter for tla only", function()
  local plugin_spec_path = vim.fs.joinpath(repo_root, "lua", "plugins", "tlaplus.lua")
  local specs = dofile(plugin_spec_path)
  local tla_spec = nil
  for _, s in ipairs(specs) do
    if s[1] == "susliko/tla.nvim" then
      tla_spec = s
      break
    end
  end
  assert(tla_spec ~= nil, "susliko/tla.nvim spec must be present")

  local prev_snacks = package.loaded["snacks"]
  local prev_preload = package.preload["snacks"]
  local prev_notify = vim.notify
  local notifs = {}
  local ts_calls = 0
  local tla_buf = vim.api.nvim_create_buf(false, true)
  local lua_buf = vim.api.nvim_create_buf(false, true)

  local ok, err = pcall(function()
    vim.notify = function(msg, level, opts)
      table.insert(notifs, { msg = msg, level = level, opts = opts })
    end

    tla_spec.init()

    vim.bo[tla_buf].filetype = "tla"
    vim.bo[lua_buf].filetype = "lua"

    local tla_map = vim.api.nvim_buf_call(tla_buf, function()
      return vim.fn.maparg("<leader>ss", "n", false, true)
    end)
    assert(type(tla_map) == "table" and tla_map.buffer == 1, "<leader>ss must be buffer-local on tla buffers")
    assert_eq(tla_map.desc, "Goto Symbol (Treesitter)")
    assert_eq(type(tla_map.callback), "function", "<leader>ss callback must be a function")

    local lua_map = vim.api.nvim_buf_call(lua_buf, function()
      return vim.fn.maparg("<leader>ss", "n", false, true)
    end)
    assert_eq(lua_map.buffer, nil, "<leader>ss must not be registered on non-tla buffers")

    package.loaded["snacks"] = {
      picker = {
        treesitter = function()
          ts_calls = ts_calls + 1
        end,
      },
    }
    tla_map.callback()
    assert_eq(ts_calls, 1, "<leader>ss must call snacks.picker.treesitter()")

    package.loaded["snacks"] = nil
    package.preload["snacks"] = function()
      error("snacks unavailable")
    end
    notifs = {}
    tla_map.callback()
    assert_eq(ts_calls, 1, "treesitter must not be called when snacks is unavailable")
    assert(#notifs >= 1, "expected warning notification when snacks is unavailable")
    assert(notifs[1].msg:find("snacks.picker.treesitter is not available", 1, true) ~= nil, "unexpected warning message")
  end)

  vim.notify = prev_notify
  package.loaded["snacks"] = prev_snacks
  package.preload["snacks"] = prev_preload
  pcall(vim.api.nvim_buf_delete, tla_buf, { force = true })
  pcall(vim.api.nvim_buf_delete, lua_buf, { force = true })
  pcall(vim.api.nvim_del_augroup_by_name, "tlaplus_keymaps")
  pcall(vim.api.nvim_del_augroup_by_name, "tlaplus_treesitter")

  if not ok then
    error(err, 0)
  end
end)

print(string.format("tlaplus_check_spec: %d passed, %d failed | contract: %s", passed, failed, contract_status))
if failed > 0 then
  vim.cmd("cq")
end

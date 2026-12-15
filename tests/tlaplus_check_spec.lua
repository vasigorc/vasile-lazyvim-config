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
  assert_eq(body, "INIT Init\nNEXT Next")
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
  assert_eq(body, "\\* SPECIFICATION Spec\nINIT Init\nNEXT Next")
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
    assert_eq(table.concat(vim.fn.readfile(cfg_file), "\n"), "INIT Init\nNEXT Next")

    -- Modify cfg and verify force=false preserves it
    vim.fn.writefile({ "INIT CustomInit", "NEXT CustomNext" }, cfg_file)
    local paths2, meta2 = tlaplus.init_cfg(buf, { open = false, force = false })
    assert(paths2 ~= nil, "existing cfg should still return paths")
    assert_eq(meta2, nil, "existing cfg without force should not rewrite")
    assert_eq(table.concat(vim.fn.readfile(cfg_file), "\n"), "INIT CustomInit\nNEXT CustomNext")

    -- Verify force=true overwrites it
    local paths3, meta3 = tlaplus.init_cfg(buf, { open = false, force = true })
    assert(paths3 ~= nil and meta3 ~= nil, "force=true should regenerate cfg")
    assert_eq(table.concat(vim.fn.readfile(cfg_file), "\n"), "INIT Init\nNEXT Next")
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

local function has_tlaplus_parser()
  return pcall(vim.treesitter.get_string_parser, "---- MODULE P ----\n====", "tlaplus")
end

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

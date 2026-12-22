-- Helpers and commands for TLA+ model checking and tla.nvim integration.
-- Pure functions (is_nonempty, has_check_cmd, build_tla_opts, resolve_jar,
-- resolve_java, spec_paths, build_check_cmd, generate_cfg, align_definitions)
-- have no Neovim UI side effects so headless unit tests can exercise them directly.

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

---@param text string
---@return TSNode|nil
local function parse_tla_text(text)
  local ok_parser, parser = pcall(vim.treesitter.get_string_parser, text, "tlaplus")
  if not ok_parser or not parser then
    return nil
  end
  local trees = parser:parse()
  if not trees or not trees[1] then
    return nil
  end
  local root = trees[1]:root()
  if not root or root:has_error() then
    return nil
  end
  return root
end

---@param lines string[]
---@return TSNode|nil
local function parse_tla_root(lines)
  return parse_tla_text(table.concat(lines, "\n"))
end

---@param node TSNode
---@return TSNode[]
local function children_of(node)
  local out = {}
  for child in node:iter_children() do
    table.insert(out, child)
  end
  return out
end

local COMMENT_NODE_TYPES = { comment = true, block_comment = true }

-- Node types that only occur in temporal (not state or action) formulas.
local TEMPORAL_NODE_TYPES = {
  always = true,
  eventually = true,
  leads_to = true,
  plus_arrow = true,
  fairness = true,
  step_expr_or_stutter = true,
  step_expr_no_stutter = true,
  temporal_forall = true,
  temporal_exists = true,
}

---Named children that are not comments.
---@param node TSNode
---@return TSNode[]
local function code_children(node)
  return vim.tbl_filter(function(kid)
    return kid:named() and not COMMENT_NODE_TYPES[kid:type()]
  end, children_of(node))
end

---@param node TSNode
---@param name string
---@return TSNode|nil
local function field_node(node, name)
  return node:field(name)[1]
end

---The operator node type and the two operands of an infix formula, or nil
---for any other node.
---@param node TSNode
---@return { op: string, lhs: TSNode, rhs: TSNode }|nil
local function infix_parts(node)
  if node:type() ~= "bound_infix_op" then
    return nil
  end
  local symbol, lhs, rhs = field_node(node, "symbol"), field_node(node, "lhs"), field_node(node, "rhs")
  return (symbol and lhs and rhs) and { op = symbol:type(), lhs = lhs, rhs = rhs } or nil
end

---The formula of a `conj_item`, without its bullet and comments.
---@param item TSNode
---@return TSNode|nil
local function conj_item_formula(item)
  local parts = vim.tbl_filter(function(kid)
    return kid:type() ~= "bullet_conj"
  end, code_children(item))
  return parts[#parts]
end

---The operands of a conjunction (or the inner formula of parentheses), or
---nil when `node` is neither.
---@param node TSNode
---@return TSNode[]|nil
local function conjunction_operands(node)
  local kind = node:type()
  local infix = infix_parts(node)
  if infix then
    return infix.op == "land" and { infix.lhs, infix.rhs } or nil
  elseif kind == "conj_list" then
    local items = vim.tbl_filter(function(kid)
      return kid:type() == "conj_item"
    end, children_of(node))
    return vim.iter(items):map(conj_item_formula):totable()
  elseif kind == "parentheses" then
    local inner = code_children(node)[1]
    return inner and { inner } or nil
  end
  return nil
end

---Flatten nested conjunctions and parentheses into leaf formulas, in source order.
---@param node TSNode
---@return TSNode[]
local function conjuncts_of(node)
  local out = {}
  local stack = { node }
  while #stack > 0 do
    local current = table.remove(stack)
    local operands = conjunction_operands(current)
    if operands then
      for i = #operands, 1, -1 do
        table.insert(stack, operands[i])
      end
    else
      table.insert(out, current)
    end
  end
  return out
end

---The operand of a `[]` formula, or nil for any other node.
---@param node TSNode
---@return TSNode|nil
local function always_rhs(node)
  if node:type() ~= "bound_prefix_op" then
    return nil
  end
  local symbol, rhs = field_node(node, "symbol"), field_node(node, "rhs")
  return (symbol and rhs and symbol:type() == "always") and rhs or nil
end

---The `step_expr_or_stutter` node of a `[][N]_v` formula, or nil for any other node.
---@param node TSNode
---@return TSNode|nil
local function always_step_of(node)
  local rhs = always_rhs(node)
  return (rhs and rhs:type() == "step_expr_or_stutter") and rhs or nil
end

---@param node TSNode|nil
---@param text string
---@return string|nil
local function identifier_ref_name(node, text)
  if node and node:type() == "identifier_ref" then
    return vim.treesitter.get_node_text(node, text)
  end
  return nil
end

---@class TlaDef
---@field name string
---@field body TSNode
---@field zero_arg boolean
---@field is_local boolean

---Top-level nodes of every module in the tree, in file order.
---@param root TSNode
---@return TSNode[]
local function module_items(root)
  local out = {}
  for _, module in ipairs(vim.tbl_filter(function(node)
    return node:type() == "module"
  end, children_of(root))) do
    vim.list_extend(out, children_of(module))
  end
  return out
end

---Top-level operator definitions (LOCAL ones included) in file order.
---@param items TSNode[]
---@param text string
---@return TlaDef[]
local function module_definitions(items, text)
  local out = {}
  for _, item in ipairs(items) do
    local is_local = item:type() == "local_definition"
    local def = is_local
        and vim.iter(children_of(item)):find(function(kid)
          return kid:type() == "operator_definition"
        end)
      or item
    local name, body = field_node(def, "name"), field_node(def, "definition")
    if def:type() == "operator_definition" and name and body then
      table.insert(out, {
        name = vim.treesitter.get_node_text(name, text),
        body = body,
        zero_arg = #def:field("parameter") == 0,
        is_local = is_local,
      })
    end
  end
  return out
end

---@class TlaModuleModel
---@field text string
---@field items TSNode[] top-level nodes
---@field by_name table<string, TlaDef> every top-level operator definition by name
---@field defs TlaDef[] zero-arg, non-LOCAL definitions
---@field zero_arg_defs TlaDef[] zero-arg definitions, LOCAL ones included

---@param root TSNode
---@param text string
---@return TlaModuleModel
local function module_model(root, text)
  local items = module_items(root)
  local all_defs = module_definitions(items, text)
  local by_name = {}
  for _, def in ipairs(all_defs) do
    by_name[def.name] = def
  end
  return {
    text = text,
    items = items,
    by_name = by_name,
    defs = vim.tbl_filter(function(def)
      return def.zero_arg and not def.is_local
    end, all_defs),
    zero_arg_defs = vim.tbl_filter(function(def)
      return def.zero_arg
    end, all_defs),
  }
end

local FAIRNESS_NODE_TYPES = { fairness = true }

-- Node types that make a formula an action (a relation on primed variables).
local ACTION_NODE_TYPES = { prime = true, unchanged = true, cdot = true }

---@param node TSNode
---@return boolean
local function is_enabled_expr(node)
  local symbol = node:type() == "bound_prefix_op" and field_node(node, "symbol") or nil
  return symbol ~= nil and symbol:type() == "enabled"
end

---True when `node`, or a definition it refers to (transitively), contains a
---node whose type is in `node_types`. Names without a definition here (for
---example from EXTENDS) do not match. With `skip_enabled`, the operand of
---ENABLED is not searched, because `ENABLED A` is a state predicate.
---@param node TSNode
---@param model TlaModuleModel
---@param node_types table<string, boolean>
---@param skip_enabled boolean
---@return boolean
local function reaches_node_type(node, model, node_types, skip_enabled)
  local seen = {}
  local pending = { node }
  while #pending > 0 do
    local stack = { table.remove(pending) }
    while #stack > 0 do
      local sub = table.remove(stack)
      local name = identifier_ref_name(sub, model.text)
      local def = name and model.by_name[name] or nil
      if node_types[sub:type()] then
        return true
      elseif def and not seen[name] then
        seen[name] = true
        table.insert(pending, def.body)
      elseif not (skip_enabled and is_enabled_expr(sub)) then
        vim.list_extend(stack, children_of(sub))
      end
    end
  end
  return false
end

---True when the formula (following names transitively) uses a temporal operator.
---@param node TSNode
---@param model TlaModuleModel
---@return boolean
local function is_temporal(node, model)
  return reaches_node_type(node, model, TEMPORAL_NODE_TYPES, false)
end

---True when the formula (following names transitively) uses primes, UNCHANGED
---or `\cdot`, outside any ENABLED.
---@param node TSNode
---@param model TlaModuleModel
---@return boolean
local function is_action_level(node, model)
  return reaches_node_type(node, model, ACTION_NODE_TYPES, true)
end

---True for a state predicate: neither temporal nor an action.
---@param node TSNode
---@param model TlaModuleModel
---@return boolean
local function is_state_level(node, model)
  return not is_temporal(node, model) and not is_action_level(node, model)
end

---@class TlaSpecCandidate
---@field conjuncts TSNode[]
---@field step TSNode

---A spec formula: a candidate itself, or a composed spec that adds temporal
---conjuncts (fairness and the like) to other specs.
---@class TlaSpec
---@field name string
---@field base TlaSpecCandidate the candidate that supplies Init and Next
---@field builds_on string[] names of the specs this one is composed from
---@field is_local boolean LOCAL specs can be built on but are never written

---The operand P of a `[]P` formula, or nil. `[][A]_v` is a property, not an invariant claim.
---@param node TSNode
---@return TSNode|nil
local function always_operand_of(node)
  local rhs = always_rhs(node)
  local is_step = rhs and (rhs:type() == "step_expr_or_stutter" or rhs:type() == "step_expr_no_stutter")
  return (rhs and not is_step) and rhs or nil
end

---The `P` of a claim `[]P`, directly or through a zero-arg operator whose
---body is `[]P` with a state-level P.
---@param node TSNode
---@param model TlaModuleModel
---@return TSNode|nil
local function boxed_operand(node, model)
  local direct = always_operand_of(node)
  if direct then
    return direct
  end
  local name = identifier_ref_name(node, model.text)
  local def = name and model.by_name[name] or nil
  local body_parts = (def and def.zero_arg) and conjuncts_of(def.body) or {}
  local named = #body_parts == 1 and always_operand_of(body_parts[1]) or nil
  return (named and is_state_level(named, model)) and named or nil
end

---True for a safety box `[]P` with a state-level P, written inline or
---through a name, also when a named definition is a conjunction that holds
---one. TLC cannot handle a spec that has one as an extra conjunct (the
---spec would need to be in the form Init /\ [][Next]_v /\ L).
---@param node TSNode
---@param model TlaModuleModel
---@return boolean
local function is_safety_box(node, model)
  local seen, pending = {}, { node }
  while #pending > 0 do
    local current = table.remove(pending)
    local operand = always_operand_of(current)
    if operand and is_state_level(operand, model) then
      return true
    end
    local name = identifier_ref_name(current, model.text)
    local def = name and model.by_name[name] or nil
    if def and def.zero_arg and not seen[name] then
      seen[name] = true
      vim.list_extend(pending, conjuncts_of(def.body))
    end
  end
  return false
end

---A definition is a spec when one top-level conjunct is `[][N]_v`, another
---conjunct is not temporal (the initial-state part), and no conjunct is a
---safety box.
---@param def TlaDef
---@param model TlaModuleModel
---@return TlaSpecCandidate|nil
local function spec_candidate(def, model)
  local conjuncts = conjuncts_of(def.body)
  for _, conjunct in ipairs(conjuncts) do
    local step = always_step_of(conjunct)
    if step then
      local has_state_part = vim.iter(conjuncts):any(function(other)
        return is_state_level(other, model)
      end)
      local has_safety_box = vim.iter(conjuncts):any(function(other)
        return is_safety_box(other, model)
      end)
      return (has_state_part and not has_safety_box) and { conjuncts = conjuncts, step = step } or nil
    end
  end
  return nil
end

---The spec names that a definition is composed of, or nil when it is not
---a composed spec: its conjuncts must be spec names or temporal formulas
---that are not safety boxes, with at least one spec name.
---@param def TlaDef
---@param model TlaModuleModel
---@param known table<string, TlaSpec>
---@return string[]|nil
local function composed_from(def, model, known)
  local names = {}
  for _, conjunct in ipairs(conjuncts_of(def.body)) do
    local name = identifier_ref_name(conjunct, model.text)
    if name and known[name] then
      table.insert(names, name)
    elseif is_safety_box(conjunct, model) or not is_temporal(conjunct, model) then
      return nil
    end
  end
  return #names > 0 and names or nil
end

---All spec formulas of the module in file order (LOCAL definitions
---included): candidates, then specs composed from them (also through other
---composed specs), and the same specs by name.
---@param model TlaModuleModel
---@return TlaSpec[], table<string, TlaSpec>
local function find_specs(model)
  local defs, known = model.zero_arg_defs, {}
  for _, def in ipairs(defs) do
    local candidate = spec_candidate(def, model)
    if candidate then
      known[def.name] = { name = def.name, base = candidate, builds_on = {}, is_local = def.is_local }
    end
  end
  local changed = true
  while changed do
    changed = false
    for _, def in ipairs(defs) do
      local builds_on = not known[def.name] and composed_from(def, model, known) or nil
      if builds_on then
        known[def.name] =
          { name = def.name, base = known[builds_on[1]].base, builds_on = builds_on, is_local = def.is_local }
        changed = true
      end
    end
  end
  local in_order = vim.iter(defs):map(function(def)
    return known[def.name]
  end):totable()
  return in_order, known
end

---Prefer a spec that no other public spec builds on (directly or through
---LOCAL specs), then the one named `Spec`, then file order.
---@param specs TlaSpec[]
---@param by_name table<string, TlaSpec>
---@return TlaSpec|nil
local function pick_spec(specs, by_name)
  local built_on = {}
  local pending = vim.tbl_filter(function(spec)
    return not spec.is_local
  end, specs)
  while #pending > 0 do
    for _, name in ipairs(table.remove(pending).builds_on) do
      if not built_on[name] then
        built_on[name] = true
        table.insert(pending, by_name[name])
      end
    end
  end
  local tops = vim.tbl_filter(function(spec)
    return not built_on[spec.name] and not spec.is_local
  end, specs)
  return vim.iter(tops):find(function(spec)
    return spec.name == "Spec"
  end) or tops[1]
end

---@param defs TlaDef[]
---@param suffix string
---@return string|nil
local function name_by_suffix(defs, suffix)
  local names = vim.tbl_map(function(def)
    return def.name
  end, defs)
  return vim.iter(names):find(function(name)
    return name == suffix
  end) or vim.iter(names):find(function(name)
    return vim.endswith(name, suffix)
  end)
end

---@class TlaEntryNames
---@field spec string|nil
---@field init string|nil
---@field next string|nil
---@field fairness_in string|nil first definition with WF/SF, only set when no spec was found

---The given operator names plus every operator they refer to, transitively.
---@param roots string[]
---@param model TlaModuleModel
---@return table<string, boolean>
local function reachable_names(roots, model)
  local seen, pending = {}, vim.list_extend({}, roots)
  while #pending > 0 do
    local name = table.remove(pending)
    local def = model.by_name[name]
    if def and not seen[name] then
      seen[name] = true
      local stack = { def.body }
      while #stack > 0 do
        local node = table.remove(stack)
        local ref = identifier_ref_name(node, model.text)
        if ref then
          table.insert(pending, ref)
        end
        vim.list_extend(stack, children_of(node))
      end
    end
  end
  return seen
end

---Find the Spec/Init/Next operator names by formula shape, then by name.
---`properties` are the operators already listed under PROPERTY: fairness
---in them (or in what they use) is a claim, not an assumption of the spec.
---@param model TlaModuleModel
---@param properties string[]
---@return TlaEntryNames
local function entry_names_from_tree(model, properties)
  local text = model.text
  local spec = pick_spec(find_specs(model))
  if not spec then
    local claimed = reachable_names(properties, model)
    local with_fairness = vim.iter(model.defs):find(function(def)
      return not claimed[def.name] and reaches_node_type(def.body, model, FAIRNESS_NODE_TYPES, false)
    end)
    return {
      init = name_by_suffix(model.defs, "Init"),
      next = name_by_suffix(model.defs, "Next"),
      fairness_in = with_fairness and with_fairness.name or nil,
    }
  end
  local base = spec.base
  local init_node = vim.iter(base.conjuncts):find(function(node)
    return node:type() == "identifier_ref" and is_state_level(node, model)
  end)
  return {
    spec = spec.name,
    init = identifier_ref_name(init_node, text),
    next = identifier_ref_name(code_children(base.step)[1], text),
  }
end

local HINT_EXCERPT_MAX = 40

---Single-line, shortened source text of a node, for a cfg comment.
---@param node TSNode
---@param text string
---@return string
local function excerpt_of(node, text)
  local flat = vim.trim((vim.treesitter.get_node_text(node, text):gsub("%s+", " ")))
  return vim.fn.strchars(flat) > HINT_EXCERPT_MAX and (vim.fn.strcharpart(flat, 0, HINT_EXCERPT_MAX - 3) .. "...")
    or flat
end

---What one conjunct under a theorem's `[]` contributes to the cfg.
---@alias TlaInvariantClaim { kind: "invariant", name: string }|{ kind: "hint", text: string }

---@param node TSNode
---@param model TlaModuleModel
---@return TlaInvariantClaim
local function classify_boxed_conjunct(node, model)
  local name = identifier_ref_name(node, model.text)
  local claim = string.format("THEOREM claims [](%s)", name or excerpt_of(node, model.text))
  local def = name and model.by_name[name] or nil
  local temporal = is_temporal(node, model)
  local action = is_action_level(node, model)
  if not name then
    local advice = (temporal and ": define an operator and list it under PROPERTY")
      or (action and ": it is an action formula, not an INVARIANT")
      or ": define an operator to check it as INVARIANT"
    return { kind = "hint", text = claim .. advice }
  elseif not def then
    return { kind = "hint", text = string.format("%s: %s is not defined here, check it by hand", claim, name) }
  elseif not def.zero_arg then
    return { kind = "hint", text = string.format("%s: %s takes arguments, so it is not an INVARIANT", claim, name) }
  elseif temporal then
    return { kind = "hint", text = string.format("%s: %s is temporal, so it is not an INVARIANT", claim, name) }
  elseif action then
    return { kind = "hint", text = string.format("%s: %s is an action formula, not an INVARIANT", claim, name) }
  end
  return { kind = "invariant", name = name }
end

---@class TlaInvariantClaims
---@field names string[] live INVARIANT operator names
---@field hints string[] comment lines (without the leading backslash-star)
---@field properties string[] live PROPERTY operator names

---What a theorem conjunct that is not a `[]P` claim contributes: a named
---temporal definition becomes a PROPERTY, an inline temporal formula a
---hint. State and action formulas contribute nothing.
---@param node TSNode
---@param model TlaModuleModel
---@return { kind: "property", name: string }|{ kind: "hint", text: string }|{ kind: "none" }
local function classify_property_conjunct(node, model)
  local name = identifier_ref_name(node, model.text)
  local def = name and model.by_name[name] or nil
  if not is_temporal(node, model) then
    return { kind = "none" }
  elseif not name then
    local text = string.format(
      "THEOREM claims %s: define an operator and list it under PROPERTY",
      excerpt_of(node, model.text)
    )
    return { kind = "hint", text = text }
  end
  return (def and def.zero_arg) and { kind = "property", name = name } or { kind = "none" }
end

---@param list string[]
---@param value string
local function push_unique(list, value)
  if not vim.tbl_contains(list, value) then
    table.insert(list, value)
  end
end

---Invariants from `THEOREM Spec => []Inv` style claims (source order), then
---non-temporal zero-arg definitions named `TypeOK`, `TypeInvariant` or `*TypeOK`.
---@param model TlaModuleModel
---@return TlaInvariantClaims
local function invariants_from_tree(model)
  local out = { names = {}, hints = {}, properties = {} }
  for _, item in ipairs(model.items) do
    local statement = item:type() == "theorem" and field_node(item, "statement") or nil
    local parts = statement and infix_parts(statement)
    local is_claim = parts and parts.op == "implies" and parts.lhs:type() == "identifier_ref"
    for _, claimed in ipairs(is_claim and conjuncts_of(parts.rhs) or {}) do
      local operand = boxed_operand(claimed, model)
      for _, conjunct in ipairs(operand and conjuncts_of(operand) or {}) do
        local claim = classify_boxed_conjunct(conjunct, model)
        if claim.kind == "invariant" then
          push_unique(out.names, claim.name)
        elseif claim.kind == "hint" then
          push_unique(out.hints, claim.text)
        end
      end
      local property = operand and { kind = "none" } or classify_property_conjunct(claimed, model)
      if property.kind == "property" then
        push_unique(out.properties, property.name)
      elseif property.kind == "hint" then
        push_unique(out.hints, property.text)
      end
    end
  end
  for _, def in ipairs(model.defs) do
    local is_type_invariant = def.name == "TypeInvariant" or vim.endswith(def.name, "TypeOK")
    if is_type_invariant and is_state_level(def.body, model) then
      push_unique(out.names, def.name)
    end
  end
  return out
end

---A declared constant. `unclassified` is what the regex scan finds: it
---cannot tell a plain constant from an operator constant.
---@class TlaConstant
---@field name string
---@field kind "plain"|"operator"|"unclassified"

---Constants declared at the top level of the module, in source order.
---@param model TlaModuleModel
---@return TlaConstant[]
local function constants_from_tree(model)
  local out, seen = {}, {}
  for _, item in ipairs(model.items) do
    for _, decl in ipairs(item:type() == "constant_declaration" and code_children(item) or {}) do
      local is_operator = decl:type() == "operator_declaration"
      local name_node = is_operator and field_node(decl, "name") or decl
      local name = name_node and vim.treesitter.get_node_text(name_node, model.text)
      if name and not seen[name] then
        seen[name] = true
        table.insert(out, { name = name, kind = is_operator and "operator" or "plain" })
      end
    end
  end
  return out
end

local CONSTANT_LINE_FORMATS = {
  plain = "\\*   %s = ...   \\* e.g. a small set of model values: {n1, n2, n3}",
  operator = "\\*   %s <- ...   \\* operator constant: define an operator in the model and substitute it",
  unclassified = "\\*   %s = ...",
}

---@param constant TlaConstant
---@return string
local function constant_line(constant)
  return string.format(CONSTANT_LINE_FORMATS[constant.kind], constant.name)
end

local DEADLOCK_HINT = "\\* CHECK_DEADLOCK FALSE   \\* uncomment if the spec terminates on purpose"

---The SPECIFICATION or INIT/NEXT lines. An operator that was not found is
---never written as a live line, and INIT and NEXT are only live as a pair.
---@param names TlaEntryNames
---@return string[]
local function entry_lines(names)
  if names.spec then
    return { "SPECIFICATION " .. names.spec }
  elseif names.init and names.next then
    local lines = { "INIT " .. names.init, "NEXT " .. names.next }
    if names.fairness_in then
      table.insert(lines, string.format("\\* fairness in %s: INIT/NEXT drops fairness; use SPECIFICATION", names.fairness_in))
    end
    return lines
  elseif names.init then
    return { "\\* INIT " .. names.init, "\\* NEXT Next   \\* not found: name your next-state operator" }
  elseif names.next then
    return { "\\* INIT Init   \\* not found: name your initial-state operator", "\\* NEXT " .. names.next }
  end
  return { "\\* SPECIFICATION Spec", "\\* INIT Init", "\\* NEXT Next" }
end

---@class TlaCfgMeta
---@field has_spec boolean
---@field has_init boolean
---@field has_next boolean
---@field spec_name string|nil
---@field init_name string|nil
---@field next_name string|nil
---@field constants string[] all declared constants, operator constants included
---@field operator_constants string[] the subset declared like `F(_)` (empty on the regex fallback)
---@field invariants string[]
---@field properties string[] live PROPERTY names (empty on the regex fallback)
---@field ready_to_check boolean

---@class TlaCfgAnalysis
---@field names TlaEntryNames
---@field constants TlaConstant[]
---@field claims TlaInvariantClaims

---Line-by-line scan for the exact names Spec, Init, Next, TypeOK and
---TypeInvariant and for CONSTANT declarations. This is the fallback when
---the module has no usable parse tree.
---@param lines string[]
---@return TlaCfgAnalysis
local function analyze_with_regex(lines)
  local cleaned = strip_tla_comments(lines)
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

  return {
    names = {
      spec = has_spec and "Spec" or nil,
      init = has_init and "Init" or nil,
      next = has_next and "Next" or nil,
    },
    constants = vim.tbl_map(function(name)
      return { name = name, kind = "unclassified" }
    end, constants),
    claims = { names = invariants, hints = {}, properties = {} },
  }
end

---@param model TlaModuleModel
---@return TlaCfgAnalysis
local function analyze_with_tree(model)
  local claims = invariants_from_tree(model)
  return {
    names = entry_names_from_tree(model, claims.properties),
    constants = constants_from_tree(model),
    claims = claims,
  }
end

---The cfg file lines: entry lines, constants, invariants with hints and
---properties, then the deadlock hint.
---@param analysis TlaCfgAnalysis
---@return string[]
local function cfg_lines(analysis)
  local claims = analysis.claims
  local out = entry_lines(analysis.names)

  if #analysis.constants > 0 then
    table.insert(out, "")
    table.insert(out, "\\* CONSTANTS")
    for _, constant in ipairs(analysis.constants) do
      table.insert(out, constant_line(constant))
    end
  end

  if #claims.names > 0 or #claims.hints > 0 or #claims.properties > 0 then
    table.insert(out, "")
    for _, inv in ipairs(claims.names) do
      table.insert(out, string.format("INVARIANT %s", inv))
    end
    for _, hint in ipairs(claims.hints) do
      table.insert(out, "\\* " .. hint)
    end
    for _, property in ipairs(claims.properties) do
      table.insert(out, string.format("PROPERTY %s", property))
    end
  end

  table.insert(out, "")
  table.insert(out, DEADLOCK_HINT)
  return out
end

---@param analysis TlaCfgAnalysis
---@return TlaCfgMeta
local function cfg_meta(analysis)
  local names = analysis.names
  local has_spec, has_init, has_next = names.spec ~= nil, names.init ~= nil, names.next ~= nil
  local declared = vim.tbl_map(function(constant)
    return constant.name
  end, analysis.constants)
  return {
    has_spec = has_spec,
    has_init = has_init,
    has_next = has_next,
    spec_name = names.spec,
    init_name = names.init,
    next_name = names.next,
    constants = declared,
    operator_constants = vim.tbl_map(function(constant)
      return constant.name
    end, vim.tbl_filter(function(constant)
      return constant.kind == "operator"
    end, analysis.constants)),
    invariants = analysis.claims.names,
    properties = analysis.claims.properties,
    ready_to_check = (#declared == 0) and (has_spec or (has_init and has_next)),
  }
end

---Generate a starter TLC `.cfg` body from TLA+ module lines.
---@param lines string[]
---@return string, TlaCfgMeta
function M.generate_cfg(lines)
  lines = lines or {}
  local text = table.concat(lines, "\n")
  local root = parse_tla_text(text)
  local analysis = root and analyze_with_tree(module_model(root, text)) or analyze_with_regex(lines)
  return table.concat(cfg_lines(analysis), "\n"), cfg_meta(analysis)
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

local ALIGN_SCOPE_TYPES = {
  module = true,
  let_in = true,
  define = true,
  source_file = true,
}

local ALIGN_LIST_OP_TYPES = {
  eq = true,
  neq = true,
  ["in"] = true,
  notin = true,
  subseteq = true,
}

local COMMENT_CONTAINER_TYPES = {
  conj_list = true,
  disj_list = true,
  conj_item = true,
  disj_item = true,
  if_then_else = true,
  let_in = true,
  operator_definition = true,
  function_definition = true,
  case = true,
  case_arm = true,
  other_arm = true,
}

---@param node TSNode
---@return integer
local function node_depth(node)
  local depth = 0
  local anc = node:parent()
  while anc do
    depth = depth + 1
    anc = anc:parent()
  end
  return depth
end

---@param node TSNode
---@return integer
local function node_last_code_row(node)
  local cur = node
  while cur do
    local last_child = nil
    for child in cur:iter_children() do
      local t = child:type()
      if t ~= "comment" and t ~= "block_comment" then
        last_child = child
      end
    end
    if not last_child then
      local _, _, er, ec = cur:range()
      return ec == 0 and (er - 1) or er
    end
    if COMMENT_CONTAINER_TYPES[last_child:type()] then
      cur = last_child
    else
      local _, _, er, ec = last_child:range()
      return ec == 0 and (er - 1) or er
    end
  end
  local _, _, er, ec = node:range()
  return ec == 0 and (er - 1) or er
end

---@param node TSNode
---@return TSNode|nil, integer
local function find_align_scope(node)
  local cur = node:parent()
  while cur do
    if ALIGN_SCOPE_TYPES[cur:type()] then
      return cur, node_depth(cur)
    end
    cur = cur:parent()
  end
  return nil, 0
end

---@param def_node TSNode
---@param def_row integer
---@param def_end_col integer
---@param rows table<integer, integer>
local function collect_same_line_list_rows(def_node, def_row, def_end_col, rows)
  local function walk(node)
    local sr, sc, er = node:range()
    if sr > def_row or er < def_row then
      return
    end
    local ntype = node:type()
    if (ntype == "conj_list" or ntype == "disj_list") and sr == def_row and sc >= def_end_col then
      local last_row = node_last_code_row(node)
      for r = def_row + 1, last_row do
        if not rows[r] or sc < rows[r] then
          rows[r] = sc
        end
      end
    end
    for child in node:iter_children() do
      walk(child)
    end
  end
  walk(def_node)
end

---@param line string
---@param delta integer
---@return string
local function shift_leading_spaces(line, delta)
  if delta == 0 or line:match("^%s*$") then
    return line
  end
  if delta > 0 then
    return string.rep(" ", delta) .. line
  end
  local leading_spaces = #(line:match("^( +)") or "")
  local actual_remove = math.min(-delta, leading_spaces)
  return line:sub(actual_remove + 1)
end

---@param lines string[]
---@param root TSNode
---@return string[]
local function pass_align_def_eq(lines, root)
  local out = vim.list_extend({}, lines)
  local row_first_sc = {}
  local raw_entries = {}

  local function walk(node)
    if node:type() == "def_eq" then
      local sr, sc, er, ec = node:range()
      if sr == er then
        if not row_first_sc[sr] or sc < row_first_sc[sr] then
          row_first_sc[sr] = sc
        end
        local def_node = node:parent()
        if def_node then
          local scope_node, depth = find_align_scope(def_node)
          if scope_node then
            table.insert(raw_entries, {
              sr = sr,
              sc = sc,
              ec = ec,
              def_node = def_node,
              scope_id = scope_node:id(),
              scope_depth = depth,
            })
          end
        end
      end
      return
    end
    for child in node:iter_children() do
      walk(child)
    end
  end
  walk(root)

  local scopes = {}
  local scope_order = {}
  for _, entry in ipairs(raw_entries) do
    if entry.sc == row_first_sc[entry.sr] then
      local scope = scopes[entry.scope_id]
      if not scope then
        scope = { depth = entry.scope_depth, entries = {} }
        scopes[entry.scope_id] = scope
        table.insert(scope_order, scope)
      end
      table.insert(scope.entries, entry)
    end
  end

  table.sort(scope_order, function(a, b)
    return a.depth < b.depth
  end)

  local row_shift = {}

  for _, scope in ipairs(scope_order) do
    local eligible = {}
    local max_prefix_width = 0

    for _, entry in ipairs(scope.entries) do
      local shift = row_shift[entry.sr] or 0
      local sc = entry.sc + shift
      local ec = entry.ec + shift
      local line = out[entry.sr + 1]
      local raw_prefix = line:sub(1, sc)
      local prefix = raw_prefix:gsub("[ \t]+$", "")
      if #prefix > 0 then
        local prefix_width = vim.fn.strdisplaywidth(prefix)
        local old_op_col = vim.fn.strdisplaywidth(raw_prefix)
        if prefix_width > max_prefix_width then
          max_prefix_width = prefix_width
        end
        table.insert(eligible, {
          sr = entry.sr,
          sc = sc,
          ec = ec,
          orig_ec = entry.ec,
          outer_shift = shift,
          def_node = entry.def_node,
          prefix = prefix,
          prefix_width = prefix_width,
          old_op_col = old_op_col,
          line = line,
        })
      end
    end

    if #eligible > 0 then
      local target_col = max_prefix_width + 1
      local cont_shifts = {}

      for _, item in ipairs(eligible) do
        local pad = target_col - item.prefix_width
        local op = item.line:sub(item.sc + 1, item.ec)
        local suffix = item.line:sub(item.ec + 1)
        out[item.sr + 1] = item.prefix .. string.rep(" ", pad) .. op .. suffix

        local delta = target_col - item.old_op_col
        if delta ~= 0 then
          local list_rows = {}
          collect_same_line_list_rows(item.def_node, item.sr, item.orig_ec, list_rows)
          for r, min_sc in pairs(list_rows) do
            local list_col = vim.fn.strdisplaywidth(item.line:sub(1, min_sc + item.outer_shift))
            local existing = cont_shifts[r]
            if not existing then
              cont_shifts[r] = { delta = delta, min_col = list_col }
            elseif list_col < existing.min_col then
              existing.min_col = list_col
            end
          end
        end
      end

      for r, info in pairs(cont_shifts) do
        local cur_line = out[r + 1]
        if cur_line and not cur_line:match("^%s*$") then
          local indent_width = vim.fn.strdisplaywidth(cur_line:match("^[ \t]*") or "")
          if indent_width >= info.min_col then
            local shifted = shift_leading_spaces(cur_line, info.delta)
            out[r + 1] = shifted
            row_shift[r] = (row_shift[r] or 0) + (#shifted - #cur_line)
          end
        end
      end
    end
  end

  return out
end

---@param lines string[]
---@param root TSNode
---@return string[]
local function pass_align_if_then_else(lines, root)
  local out = vim.list_extend({}, lines)
  local if_nodes = {}

  local function walk(node)
    if node:type() == "if_then_else" then
      local sr = node:range()
      table.insert(if_nodes, { node = node, depth = node_depth(node), sr = sr })
    end
    for child in node:iter_children() do
      walk(child)
    end
  end
  walk(root)

  table.sort(if_nodes, function(a, b)
    if a.depth ~= b.depth then
      return a.depth < b.depth
    end
    return a.sr < b.sr
  end)

  local row_shift = {}

  for _, item in ipairs(if_nodes) do
    local node = item.node
    local if_kw, then_kw, else_kw
    for child in node:iter_children() do
      local t = child:type()
      if t == "IF" then
        if_kw = child
      elseif t == "THEN" then
        then_kw = child
      elseif t == "ELSE" then
        else_kw = child
      end
    end

    if if_kw then
      local if_sr, if_sc = if_kw:range()
      local if_line = out[if_sr + 1]
      local cur_if_sc = if_sc + (row_shift[if_sr] or 0)
      local if_col = vim.fn.strdisplaywidth(if_line:sub(1, cur_if_sc))

      local branches = {
        { kw = then_kw, expr = (node:field("then") or {})[1] },
        { kw = else_kw, expr = (node:field("else") or {})[1] },
      }

      for _, branch in ipairs(branches) do
        if branch.kw then
          local kw_sr, kw_sc = branch.kw:range()
          local kw_line = out[kw_sr + 1]
          local cur_kw_sc = kw_sc + (row_shift[kw_sr] or 0)
          if kw_sr > if_sr and kw_line and kw_line:sub(1, cur_kw_sc):match("^[ \t]*$") then
            local kw_col = vim.fn.strdisplaywidth(kw_line:sub(1, cur_kw_sc))
            local delta = if_col - kw_col
            if delta ~= 0 then
              local shifted_kw = shift_leading_spaces(kw_line, delta)
              out[kw_sr + 1] = shifted_kw
              row_shift[kw_sr] = (row_shift[kw_sr] or 0) + (#shifted_kw - #kw_line)

              if branch.expr then
                local branch_last_row = node_last_code_row(branch.expr)
                for r = kw_sr + 1, branch_last_row do
                  local cur_line = out[r + 1]
                  if cur_line and not cur_line:match("^%s*$") then
                    local indent_width = vim.fn.strdisplaywidth(cur_line:match("^[ \t]*") or "")
                    if indent_width >= kw_col then
                      local shifted = shift_leading_spaces(cur_line, delta)
                      out[r + 1] = shifted
                      row_shift[r] = (row_shift[r] or 0) + (#shifted - #cur_line)
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  return out
end

---@param node TSNode
---@return boolean
local function is_bullet_list(node)
  if not node then
    return false
  end
  local t = node:type()
  return t == "conj_list" or t == "disj_list"
end

---@param lines string[]
---@return string[]
local function pass_inline_bullet_lists(lines)
  local out = vim.list_extend({}, lines)

  for _ = 1, 10 do
    local root = parse_tla_root(out)
    if not root then
      break
    end

    local candidates = {}
    local seen_header = {}

    local function consider(header_node, list_node)
      if not header_node or not is_bullet_list(list_node) then
        return
      end
      local hsr, _, her, hec = header_node:range()
      if hsr ~= her or seen_header[hsr] then
        return
      end
      local lsr, lsc = list_node:range()
      if lsr ~= hsr + 1 then
        return
      end
      local header_line = out[hsr + 1]
      local first_line = out[lsr + 1]
      if not header_line or not first_line then
        return
      end
      if not header_line:sub(hec + 1):match("^[ \t]*$") then
        return
      end
      if not first_line:sub(1, lsc):match("^[ \t]*$") then
        return
      end
      seen_header[hsr] = true
      table.insert(candidates, {
        header_sr = hsr,
        header_ec = hec,
        list_sr = lsr,
        list_sc = lsc,
        last_row = node_last_code_row(list_node),
      })
    end

    local function walk(node)
      local t = node:type()
      if t == "def_eq" or t == "bullet_conj" or t == "bullet_disj" then
        consider(node, node:next_named_sibling())
      elseif t == "if_then_else" then
        local then_expr = (node:field("then") or {})[1]
        local else_expr = (node:field("else") or {})[1]
        for child in node:iter_children() do
          local ct = child:type()
          if ct == "THEN" then
            consider(child, then_expr)
          elseif ct == "ELSE" then
            consider(child, else_expr)
          end
        end
      elseif t == "let_in" then
        local body_expr = (node:field("expression") or {})[1]
        for child in node:iter_children() do
          if child:type() == "IN" then
            consider(child, body_expr)
            break
          end
        end
      end
      for child in node:iter_children() do
        walk(child)
      end
    end
    walk(root)

    if #candidates == 0 then
      break
    end

    -- Apply only outermost non-overlapping pull-ups in this iteration; nested
    -- pull-ups are handled cleanly on the next re-parsed iteration.
    local top_level = {}
    for i, cand in ipairs(candidates) do
      local nested = false
      for j, other in ipairs(candidates) do
        if i ~= j and cand.header_sr >= other.header_sr and cand.header_sr <= other.last_row then
          nested = true
          break
        end
      end
      if not nested then
        table.insert(top_level, cand)
      end
    end

    table.sort(top_level, function(a, b)
      return a.header_sr > b.header_sr
    end)

    for _, cand in ipairs(top_level) do
      local header_line = out[cand.header_sr + 1]
      local first_line = out[cand.list_sr + 1]
      local header_prefix = header_line:sub(1, cand.header_ec):gsub("[ \t]+$", "")
      local old_bullet_col = vim.fn.strdisplaywidth(first_line:sub(1, cand.list_sc))
      local bullet_rest = first_line:sub(cand.list_sc + 1)
      local new_bullet_col = vim.fn.strdisplaywidth(header_prefix) + 1
      local delta = new_bullet_col - old_bullet_col

      if delta ~= 0 then
        for r = cand.list_sr + 1, cand.last_row do
          local cur_line = out[r + 1]
          if cur_line and not cur_line:match("^%s*$") then
            local indent_width = vim.fn.strdisplaywidth(cur_line:match("^[ \t]*") or "")
            if indent_width >= old_bullet_col then
              out[r + 1] = shift_leading_spaces(cur_line, delta)
            end
          end
        end
      end

      out[cand.header_sr + 1] = header_prefix .. " " .. bullet_rest
      table.remove(out, cand.list_sr + 1)
    end
  end

  return out
end

---@param lines string[]
---@param root TSNode
---@return string[]
local function pass_align_list_ops(lines, root)
  local out = vim.list_extend({}, lines)
  local lists = {}

  local function walk(node)
    if is_bullet_list(node) then
      local sr = node:range()
      table.insert(lists, { node = node, depth = node_depth(node), sr = sr })
    end
    for child in node:iter_children() do
      walk(child)
    end
  end
  walk(root)

  table.sort(lists, function(a, b)
    if a.depth ~= b.depth then
      return a.depth < b.depth
    end
    return a.sr < b.sr
  end)

  local row_shift = {}

  for _, list_info in ipairs(lists) do
    local eligible = {}
    local max_prefix_width = 0
    local seen_rows = {}

    for item in list_info.node:iter_children() do
      local itype = item:type()
      if itype == "conj_item" or itype == "disj_item" then
        local bullet = item:named_child(0)
        local expr = bullet and bullet:next_named_sibling()
        if expr and expr:type() == "bound_infix_op" then
          local lhs = (expr:field("lhs") or {})[1]
          local sym = (expr:field("symbol") or {})[1]
          local rhs = (expr:field("rhs") or {})[1]
          if lhs and sym and rhs and ALIGN_LIST_OP_TYPES[sym:type()] then
            local bsr = bullet:range()
            local lsr = lhs:range()
            local ssr, ssc, ser, sec = sym:range()
            local rsr, rsc = rhs:range()
            if bsr == lsr and lsr == ssr and ssr == ser and not seen_rows[ssr] then
              seen_rows[ssr] = true
              local shift = row_shift[ssr] or 0
              local sc = ssc + shift
              local ec = sec + shift
              local line = out[ssr + 1]
              local raw_prefix = line:sub(1, sc)
              local prefix = raw_prefix:gsub("[ \t]+$", "")
              if #prefix > 0 then
                local prefix_width = vim.fn.strdisplaywidth(prefix)
                local old_op_col = vim.fn.strdisplaywidth(raw_prefix)
                if prefix_width > max_prefix_width then
                  max_prefix_width = prefix_width
                end
                table.insert(eligible, {
                  sr = ssr,
                  sc = sc,
                  ec = ec,
                  outer_shift = shift,
                  rhs_sr = rsr,
                  rhs_sc = rsc,
                  last_row = node_last_code_row(item),
                  prefix = prefix,
                  prefix_width = prefix_width,
                  old_op_col = old_op_col,
                  line = line,
                })
              end
            end
          end
        end
      end
    end

    if #eligible > 0 then
      local target_col = max_prefix_width + 1
      for _, item in ipairs(eligible) do
        local pad = target_col - item.prefix_width
        local op = item.line:sub(item.sc + 1, item.ec)
        local suffix = item.line:sub(item.ec + 1)
        local new_line = item.prefix .. string.rep(" ", pad) .. op .. suffix
        out[item.sr + 1] = new_line

        local delta = target_col - item.old_op_col
        if delta ~= 0 then
          row_shift[item.sr] = (row_shift[item.sr] or 0) + (#new_line - #item.line)
          if item.rhs_sr == item.sr and item.last_row > item.sr then
            local rhs_col = vim.fn.strdisplaywidth(item.line:sub(1, item.rhs_sc + item.outer_shift))
            for r = item.sr + 1, item.last_row do
              local cur_line = out[r + 1]
              if cur_line and not cur_line:match("^%s*$") then
                local indent_width = vim.fn.strdisplaywidth(cur_line:match("^[ \t]*") or "")
                if indent_width >= rhs_col then
                  local shifted = shift_leading_spaces(cur_line, delta)
                  out[r + 1] = shifted
                  row_shift[r] = (row_shift[r] or 0) + (#shifted - #cur_line)
                end
              end
            end
          end
        end
      end
    end
  end

  return out
end

---@param lines string[]
---@param root TSNode
---@return string[]
local function pass_align_block_comments(lines, root)
  local out = vim.list_extend({}, lines)

  local function align_comment(node)
    local sr, sc, er, ec = node:range()
    local last_row = ec == 0 and (er - 1) or er
    if last_row <= sr then
      return
    end

    local first_line = out[sr + 1]
    if not first_line then
      return
    end
    local open_prefix = first_line:sub(1, sc)
    if not open_prefix:match("^ *$") then
      return
    end
    local open_col = #open_prefix

    -- Code after the closing delimiter would move along with the comment, and
    -- TLA+ groups bulleted lists by column.
    if ec > 0 and not (out[last_row + 1] or ""):sub(ec + 1):match("^%s*$") then
      return
    end

    local cont_rows = {}
    local min_indent = math.huge
    local all_boxed = true
    local all_starred = true
    local has_star_body = false
    local last_indent = 0
    local last_trimmed = ""

    for r = sr + 1, last_row do
      local line = out[r + 1]
      if line and not line:match("^%s*$") then
        local leading = line:match("^([ \t]*)") or ""
        if leading:find("\t", 1, true) then
          return
        end
        local indent = #leading
        local trimmed = line:sub(indent + 1)
        if indent < min_indent then
          min_indent = indent
        end
        if trimmed:sub(1, 2) ~= "(*" then
          all_boxed = false
        end
        if trimmed:sub(1, 1) ~= "*" then
          all_starred = false
        elseif trimmed:sub(1, 2) ~= "*)" then
          has_star_body = true
        end
        last_indent = indent
        last_trimmed = trimmed
        table.insert(cont_rows, r)
      end
    end

    if #cont_rows == 0 then
      return
    end

    -- Back-to-back boxes parse as one block_comment and can start at different
    -- columns, so align each row on its own instead of shifting them together.
    if all_boxed then
      for _, r in ipairs(cont_rows) do
        out[r + 1] = open_prefix .. out[r + 1]:gsub("^ +", "")
      end
      return
    end

    local delta = 0
    if all_starred and has_star_body then
      delta = (open_col + 1) - min_indent
    elseif last_trimmed:match("^%*%)%s*$") then
      delta = open_col - last_indent
    end

    if delta == 0 then
      return
    end

    for _, r in ipairs(cont_rows) do
      out[r + 1] = shift_leading_spaces(out[r + 1], delta)
    end
  end

  local function walk(node)
    if node:type() == "block_comment" then
      align_comment(node)
      return
    end
    for child in node:iter_children() do
      walk(child)
    end
  end
  walk(root)

  return out
end

---@param lines? string[]
---@return string[]
function M.align_definitions(lines)
  if type(lines) ~= "table" or #lines == 0 then
    return {}
  end

  local out = vim.list_extend({}, lines)
  local root = parse_tla_root(out)
  if not root then
    return out
  end

  local function apply_pass(fn)
    local next_lines = fn(out, root)
    local next_root = parse_tla_root(next_lines)
    if next_root then
      out = next_lines
      root = next_root
    end
  end

  apply_pass(pass_align_block_comments)
  apply_pass(pass_align_def_eq)
  apply_pass(pass_align_if_then_else)
  apply_pass(function(cur_lines)
    return pass_inline_bullet_lists(cur_lines)
  end)
  apply_pass(pass_align_list_ops)

  return out
end

return M

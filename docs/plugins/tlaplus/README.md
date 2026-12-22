# TLA+ support

Plugin specs live in [`lua/plugins/tlaplus.lua`](../../../lua/plugins/tlaplus.lua),
helpers and check commands live in [`lua/config/tlaplus.lua`](../../../lua/config/tlaplus.lua),
and headless unit tests live in [`tests/tlaplus_check_spec.lua`](../../../tests/tlaplus_check_spec.lua).
See also [`docs/env-vars.md`](../../env-vars.md) and [`.env.sample`](../../../.env.sample).

## What is installed

- **`nvim-treesitter` `tlaplus` parser** — registered for Neovim filetype `tla`.
  Opening a `.tla` buffer starts tree-sitter highlighting; if the parser is
  missing, a one-shot install is attempted automatically (or run
  `:TSInstall tlaplus`).
- **`susliko/tla.nvim`** (with `nvim-lua/plenary.nvim`) — lazy-loaded on
  filetype `tla`. `tla2tools.jar` is **never** auto-downloaded on buffer open;
  install it explicitly with `:TlaInstall` or point `NVIM_TLA_TOOLS_JAR` /
  `NVIM_TLA_CHECK_CMD` at a local copy.
- **`tlaplus-community/tlaplus-nvim-plugin`** — opt-in only when
  `NVIM_TLA_UNICODE=1`, lazy-loaded on filetype `tla`. Adds buffer-local insert
  mappings for around 80 Unicode TLA+ symbols (such as `\in` → `∈`, `\A` → `∀`,
  `<=>` → `⇔`, `==` → `≜`).
  Defaults to Vim insert-mode abbreviations (`vim.g.tlaplus_mappings_use_abbrev = true`),
  so symbols expand on Space or Enter instead of racing against `timeoutlen`.
- **`conform.nvim` + `tlafmt` + `tla_align_def`** — formats `tla` buffers via
  `tlafmt --stdin` whenever `tlafmt` is found on `PATH`, followed by an
  in-process Lua post-pass (`tla_align_def`) using the `tlaplus` tree-sitter
  parser: aligns multi-line `(* ... *)` block comment continuations under their
  opening line (unless code follows the closing `*)`), aligns `==` / `≜` across
  each module and `LET` scope, aligns `THEN` / `ELSE` under `IF`, pulls
  next-line `/\` and `\/` bullet lists onto `==` / `THEN` / `ELSE` / `IN` /
  nested bullets, and aligns `=` / `\in` / `/=` / `\notin` / `\subseteq`
  within each bullet list.

## Prerequisites

- **Java**: **Java 21+** recommended (**Java 11** minimum for `tla2tools.jar` /
  TLC).
- **`tla2tools.jar`**: run `:TlaInstall` to download into
  `~/.cache/nvim/tla.nvim/tla2tools.jar`, or point `NVIM_TLA_TOOLS_JAR` /
  `NVIM_TLA_CHECK_CMD` at an existing jar.
  - **Manual fallback**: on a blocked or rate-limited network (for example,
    GitHub API HTTP 403), `:TlaInstall` may pause for ~10 seconds and display a
    plenary error/traceback before returning. Download `tla2tools.jar` manually
    from <https://github.com/tlaplus/tlaplus/releases> and place it at
    `~/.cache/nvim/tla.nvim/tla2tools.jar` (or set `NVIM_TLA_TOOLS_JAR`).
- **`tree-sitter` CLI and a C compiler** (`cc`, `clang`, or `gcc`): needed to
  compile the `tlaplus` parser (`:TSInstall tlaplus`).
- **`tlauc` (optional)**: <https://github.com/tlaplus-community/tlauc>. Not
  needed by `tlaplus-nvim-plugin` itself, and not needed if you check Unicode
  specs directly with a Unicode-capable `tla2tools.jar` (1.8.0 pre-release /
  nightly or newer — download manually from
  <https://github.com/tlaplus/tlaplus/releases> and point `NVIM_TLA_TOOLS_JAR`
  or `NVIM_TLA_CHECK_CMD` at it, since `:TlaInstall` fetches `releases/latest`,
  which is ASCII-only prior to 1.8.0). Otherwise, install `tlauc` to convert
  Unicode specs back to ASCII before checking.
- **`tlafmt` (optional)**: <https://github.com/domodwyer/tlafmt> (install with
  `cargo install tlafmt`). When on `PATH`, `conform.nvim` formats `.tla`
  buffers automatically on save / `<leader>cf`.

## Environment variables

All four variables are optional and live in your shell startup file or
gitignored `.env` (see [`.env.sample`](../../../.env.sample)). Unset or empty
values fall back to plugin defaults.

| Variable             | Meaning                                                            | When unset / empty                           |
| -------------------- | ------------------------------------------------------------------ | -------------------------------------------- |
| `NVIM_TLA_JAVA`      | Path to the `java` binary for `tla.nvim`                           | Falls back to `JAVA_HOME/bin/java`           |
| `NVIM_TLA_TOOLS_JAR` | Path to `tla2tools.jar` for `tla.nvim`                             | `~/.cache/nvim/tla.nvim/tla2tools.jar`       |
| `NVIM_TLA_UNICODE`   | Exact `1` enables `tlaplus-nvim-plugin`                            | Plugin is omitted, not installed, not loaded |
| `NVIM_TLA_CHECK_CMD` | External shell command line for `<localleader>c` / `:TlaCheckCmd`  | `<localleader>c` runs `:TlaCheck`            |

Notes:

- **`NVIM_TLA_JAVA`** must point to the `java` executable itself (for example
  `/usr/bin/java`), not `JAVA_HOME` and not a `bin/` directory. When neither
  `NVIM_TLA_JAVA` nor `JAVA_HOME` is set, `tla.nvim` does **not** fall back to
  `java` on `PATH`, and `:TlaCheck` / `:TlaTranslate` report an error until one
  is set.
- **`NVIM_TLA_JAVA` and `NVIM_TLA_TOOLS_JAR`** expand a leading `~`, but do
  **not** expand `$VAR` references — use absolute or `~` paths.
- **`NVIM_TLA_CHECK_CMD`** replaces what `<localleader>c` runs (while
  `:TlaCheck` itself remains available). It is executed via `&shell` with `cwd`
  set to the spec's directory:
  - Supported placeholders: `{spec}` (absolute `.tla` path), `{cfg}` (sibling
    `.cfg` path), and `{dir}` (directory of the spec). Each value is
    shell-escaped in a single pass.
  - If `{spec}` does not appear in the command, ` -config {cfg} {spec}` is
    appended automatically, so a plain TLC command runs with no placeholders.
  - Quoting: quotes are required in shell startup files for values with spaces,
    whereas unquoted values with spaces are accepted in `.env`. Note that
    [`lua/config/env.lua`](../../../lua/config/env.lua) strips one layer of
    matching outer `"` or `'` and does not process backslash escapes — so if a
    command itself starts and ends with `"`, wrap the whole value in single
    quotes in `.env` (for example,
    `NVIM_TLA_CHECK_CMD='"/path with spaces/java" -jar "/path/tla2tools.jar"'`).

  Examples:

  ```sh
  # Plain TLC command (auto-appends: -config <cfg> <spec>)
  NVIM_TLA_CHECK_CMD="java -cp /path/to/tla2tools.jar tlc2.TLC"

  # Explicit placeholders
  NVIM_TLA_CHECK_CMD="java -cp /path/to/tla2tools.jar tlc2.TLC -workers auto -config {cfg} {spec}"
  ```

- **`NVIM_TLA_UNICODE`** must be exact `1` (any other value such as `0`, `true`,
  or whitespace keeps the plugin off). Notes and caveats:
  1. Checking Unicode specs directly requires a `tla2tools.jar` with Unicode
     SANY support (1.8.0 pre-release / nightly or newer; download manually from
     <https://github.com/tlaplus/tlaplus/releases> and set `NVIM_TLA_TOOLS_JAR`
     or `NVIM_TLA_CHECK_CMD`, since `:TlaInstall` fetches `releases/latest`,
     which is ASCII-only prior to 1.8.0). Otherwise, install `tlauc`
     (<https://github.com/tlaplus-community/tlauc>) to convert Unicode specs
     back to ASCII before checking.
  2. If you previously installed `tlaplus-nvim-plugin` with
     `NVIM_TLA_UNICODE=1` and later launch Neovim without it, `:Lazy` lists the
     plugin under **Clean**, and `:Lazy clean` or `:Lazy sync` removes it.
  3. When `NVIM_TLA_UNICODE=1`, the `:TlaMappings*` commands are registered
     globally as lazy stubs (upstream behavior: running `:TlaMappingsAdd` in a
     non-`.tla` buffer loads the plugin and adds mappings to that buffer).

## Commands and keymaps

| Key / Command         | Scope         | Behavior                                                                                                                                                              |
| --------------------- | ------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `<localleader>c`      | `tla` buffers | Saves the buffer if modified, ensures the sibling `.cfg` file exists (prompting to scaffold one if missing), then runs `NVIM_TLA_CHECK_CMD` when set or `:TlaCheck` otherwise (`<localleader>` is `\`). |
| `<leader>ss`          | `tla` buffers | Opens `snacks.picker.treesitter()` to jump to TLA+ symbols (`operator_definition`, `function_definition`, module imports) without requiring an LSP server.            |
| `:TlaCheckCmd`        | Global        | Saves the buffer if modified, ensures the sibling `.cfg` file exists (prompting to scaffold one if missing), and runs `NVIM_TLA_CHECK_CMD` in a bottom `Snacks.terminal` split (`cwd` = spec dir, replaces any previous check terminal, keeps focus in the spec buffer). Warns and exits early if `NVIM_TLA_CHECK_CMD` is unset. |
| `:TlaInitCfg[!]`      | Global        | Generates a starter sibling `<Module>.cfg` from the current `.tla` buffer (`SPECIFICATION <spec>` or `INIT` / `NEXT` found by formula shape or name, `INVARIANT` and `PROPERTY` lines from `THEOREM` claims and `TypeOK` names, commented `CONSTANTS` and hints, and a commented `CHECK_DEADLOCK FALSE`) and opens it in a split. If `.cfg` already exists, opens it without overwriting unless `!` is passed. |
| `:TlaCheck`           | `tla.nvim`    | Runs TLC via `tla.nvim` directly (does not auto-save or pre-check `.cfg`). Reports a clear error if Java or `tla2tools.jar` is missing.                               |
| `:TlaTranslate`       | `tla.nvim`    | Translates PlusCal in the current `.tla` file. Reports a clear error if Java or `tla2tools.jar` is missing.                                                           |
| `:TlaInstall`         | `tla.nvim`    | Downloads `tla2tools.jar` into `~/.cache/nvim/tla.nvim/tla2tools.jar`.                                                                                                |
| `:TlaMappingsAdd`     | Unicode only  | Adds Unicode insert mappings to the current buffer (available when `NVIM_TLA_UNICODE=1`).                                                                             |
| `:TlaMappingsRemove`  | Unicode only  | Removes Unicode insert mappings from the current buffer.                                                                                                              |
| `:TlaMappingsEnable`  | Unicode only  | Enables automatic Unicode mappings for newly opened `.tla` files.                                                                                                     |
| `:TlaMappingsDisable` | Unicode only  | Disables automatic Unicode mappings for newly opened `.tla` files.                                                                                                    |

Unicode globals (when `NVIM_TLA_UNICODE=1`):

- `vim.g.tlaplus_mappings_enable` defaults to `true` (if unset) so newly opened
  `.tla` files receive mappings automatically.
- `vim.g.tlaplus_mappings_use_abbrev` defaults to `true` (if unset), using Vim
  insert abbreviations (`iabbrev`) that expand on Space or Enter instead of
  immediate insert-mode keymaps (which otherwise race against LazyVim's
  `timeoutlen = 300`). In abbreviation mode, use `\lor` for `∨` (`\/` does not
  expand under Vim's `iskeyword` rules) and note that `mini.pairs` intercepts
  `[]`; set `vim.g.tlaplus_mappings_use_abbrev = false` before plugins load if
  you prefer immediate insert-mode mappings.

## Checking a model without the TLA+ Toolbox

Run `:TlaInitCfg` (or press `<localleader>c` and accept the missing-`.cfg`
prompt) to scaffold a sibling `.cfg` file next to your `.tla` module, or create
one manually with `INIT`, `NEXT`, and optional `INVARIANT` lines.

What the scaffold detects:

- With the `tlaplus` tree-sitter parser (and a module that parses without
  errors), the spec is the zero-argument operator whose body has a state part
  and a `[][N]_v` step (`Spec` wins if there are several, otherwise the first).
  Its initial-state and next-state operators are read from that formula, so
  names like `TCSpec`, `TCInit` and `TCNext` work. Without a spec formula, it
  looks for `Init` / `Next`, then for names ending in `Init` / `Next`.
- A definition that only adds temporal conjuncts (fairness and the like) to
  another spec, such as `FairSpec == Safety /\ WF_vars(Next)`, is a composed
  spec. When there are several specs, the one that no other spec builds on
  wins, then the one named `Spec`, then the first in file order. So
  `SPECIFICATION FairSpec` keeps fairness that `INIT` / `NEXT` would drop.
  If a module has `WF_` / `SF_` but the output is `INIT` / `NEXT`, a comment
  line says so.
- Without the parser, or when the module has a syntax error, it falls back to
  looking for the exact names `Spec`, `Init`, `Next`, `TypeOK` and
  `TypeInvariant` line by line.
- `SPECIFICATION` is written when a spec is found, otherwise `INIT` and `NEXT`
  together. Nothing is written live for an operator that is not defined: when
  nothing (or only one of `INIT` / `NEXT`) is found, the entry lines are
  commented placeholders and the file is not treated as ready to run.
- `INVARIANT` lines come from `THEOREM Spec => []Inv` claims (also `LEMMA`,
  `COROLLARY`, `PROPOSITION`; `[](A /\ B)` gives one line per conjunct) and from
  state predicates named `TypeOK`, `TypeInvariant` or `*TypeOK`. A claim that
  cannot be an invariant (inline formula, action formula, temporal or unknown
  name) becomes a one-line comment hint instead.
- `PROPERTY` lines come from theorem claims that name a temporal operator
  (`THEOREM Spec => Reaches` with `Reaches == <>(x = 2)`, `P ~> Q`, `WF_`/`SF_`,
  `[][A]_v`). They follow the `INVARIANT` lines and hints. An inline temporal
  formula gets a hint to define an operator first. Properties that need
  fairness only hold under `SPECIFICATION`, which is why a composed spec is
  preferred.
- `CONSTANT` names are listed as comments to fill in (`N = ...`). An operator
  constant such as `F(_)` is listed as `F <- ...`, because TLC needs an
  operator substituted for it, not a value. The regex fallback lists every
  constant as `= ...` and cannot tell the two apart.
- A commented `CHECK_DEADLOCK FALSE` line ends the file; uncomment it if the
  spec terminates on purpose.

`Counter.tla`:

```tla
---- MODULE Counter ----
EXTENDS Naturals
VARIABLE count

Init == count = 0
Next == count' = (count + 1) % 3
TypeOK == count \in 0..2
====
```

`Counter.cfg`:

```text
INIT Init
NEXT Next

INVARIANT TypeOK

\* CHECK_DEADLOCK FALSE   \* uncomment if the spec terminates on purpose
```

Open `Counter.tla` in Neovim and press `<localleader>c` (`\c`).

## Tests

Run the headless unit and contract test suite:

```sh
nvim --headless -u NONE -l tests/tlaplus_check_spec.lua
```

The `tla.install.install_tla2tools` contract check runs automatically when
`tla.nvim` is installed under Neovim's lazy plugin directory and skips cleanly
when it is not installed locally.

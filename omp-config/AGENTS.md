---
owner: dotfiles
slug: mise-omp-config
about: "mise settings plugin that applies omp (oh-my-pi) settings from [bootstrap.settings.omp-config]"
---

# mise-omp-config

A mise settings plugin. Installed under the name `omp-config`; it reads and writes omp's
global `config.yml` through `omp config list --json --scope global` and `omp config set`.
Its package-manager sibling is the `omp/` plugin in this repo (a plugin directory can be one kind only).

- Hooks: `hooks/settings_read.lua`, `hooks/settings_write.lua`. Shared code: `lib/omp_config.lua`.
- Types: `types/` (LuaCATS; `mise-plugin.lua` is jdx's template, `mise-settings-plugin.lua` is ours).
- Lua 5.1. Hook files and `metadata.lua` run on every load: top level is definitions only.
- Test: `mise run //omp-config:test` from the repository root (isolated mise, `test/fake-omp` as `omp`, runs in about a second).
- Check: `mise run check` from the repository root (hk: selene, lua-language-server, stylua; then every plugin's suite). `mise run //omp-config:format` fixes style.
- `selene.toml` uses the std file `mise-plugin.yml`, not `mise.yml`: selene would try to read `mise.toml` for `std = "mise"`.

## Safety

Never run `omp config set` or `omp config reset` against the real omp: its config is the user's.
Tests put the fake `omp` first on PATH and point `PI_CODING_AGENT_DIR` at an empty directory.
To try the real CLI, export both `HOME` and `PI_CODING_AGENT_DIR` to a temp directory first
(in a subshell). Read-only commands (`omp config list/get/path`) are fine.

The plugin runs omp with `cwd` = `$HOME` so no project `.omp` layer is read or written.

---
owner: dotfiles
slug: mise-omp
about: "mise package manager plugin: declare omp marketplace plugins under [bootstrap.packages]"
---

# mise-omp

A mise package manager plugin (Lua 5.1) for omp marketplace plugins. Installed as `omp`;
packages are `"omp:<plugin>@<owner/repo>"`. The settings half lives in a separate repo,
`mise-omp-config`: one directory cannot be both kinds of plugin.

- `hooks/` the four package hooks; `lib/omp_parse.lua` parsing (pure), `lib/omp_cli.lua` runs omp.
- `types/` LuaCATS types (`mise-plugin.lua` is the jdx template verbatim, plus one timeout comment).
- `mise.toml` pins stylua and selene (hk comes from the global tools). `mise.lock` is committed.

## Test

- `mise run test`: isolated mise + `test/fake-omp`, a few seconds. `test/run.sh <case>...` runs named cases.
- `mise run check`: `hk check --all` (LuaLS, selene, stylua), then the suite. `mise run fix` formats.

## Safety

The real omp holds the user's plugins. Never run `omp plugin install|uninstall|upgrade`,
`omp plugin marketplace add|remove|update` or `omp config set|reset` against it while working
here. Read-only calls (`plugin list --json`, `marketplace list`, `upgrade --dry-run`, `--help`) are fine.
The suite puts the fake first on PATH, sets HOME to a temp dir and fails if any file appears in it.
Set the `MISE_*` directory variables only the way `test/run.sh` does.

Do not tag: the maintainer tags releases.

# omp-config

A [mise](https://mise.jdx.dev) settings plugin for [omp](https://github.com/can1357/oh-my-pi)
(oh-my-pi). It applies the settings you declare in `mise.toml` to omp's global `config.yml`.

**Experimental.** mise settings plugins need `experimental = true`. The mise interface may change.

For omp's plugins (marketplace plugins such as `kata@kata-plugin`), use the `omp` plugin in
this repo. One plugin directory can be only one kind, so the two are separate plugins in the
same repository.

## Install

In `mise.toml`, with mise 2026.12.17 or newer. It locks the newest matching tag's commit in
`mise.lock`, and `mise upgrade` moves it:

```toml
[settings]
experimental = true

[bootstrap.plugins]
omp-config = { url = "git::https://github.com/Ribelio/mise-plugins.git//omp-config", version = "0.2", version_prefix = "omp-config-v" }
```

Then `mise bootstrap plugins apply`. Or install it once by hand:

```sh
mise plugins install omp-config 'git::https://github.com/Ribelio/mise-plugins.git//omp-config?ref=omp-config-v0.2.0'
```

The plugin must be installed under the name `omp-config`; that is the name you write in the section.

## Use

Write omp's dotted setting keys under `[bootstrap.settings.omp-config]`:

```toml
[bootstrap.settings.omp-config]
"todo.backend" = "kata"
"startup.quiet" = true
"retry.maxRetries" = 3
"statusLine.leftSegments" = ["model", "git"]

[bootstrap.settings.omp-config.systemPromptTemplates]
"gemini-4-hydrogen" = "~/.omp/agent/system-prompt-hydrogen.md"
```

List the keys with `omp config list`. Then:

```sh
mise bootstrap settings status omp-config            # show current and declared values
mise bootstrap settings apply --dry-run omp-config   # show what would change
mise bootstrap settings apply omp-config             # run `omp config set` for each difference
mise bootstrap settings status --missing omp-config  # exit 1 when a value differs
```

`mise bootstrap --only settings` applies settings together with the rest of bootstrap.

## What it does

- Reads with one `omp config list --json --scope global`: the keys your global `config.yml`
  sets. Keys it does not set count as unset, even when omp's built-in default equals your value.
- Writes each differing key with `omp config set -- KEY VALUE`. The key and value go through the
  environment, never into the command line text. One `set` call per change.
- Runs omp from your home directory, so no project `.omp` layer is read or written.
- Leaves every key you did not declare alone. Removing a key from `mise.toml` does not reset it.
- A key omp does not know makes `apply` fail with omp's `Unknown setting: KEY`. Keys are applied in
  order, so the ones before it are already written.

A value equal to omp's default is still written once, so `config.yml` pins it. After that it
matches and nothing is written again. If you do not want a pin, leave the key out.

## Value types

| omp type           | Write in `mise.toml`              |
| ------------------ | --------------------------------- |
| boolean            | `true` / `false`                  |
| number             | `3`, `-2.5`                       |
| string, enum       | `"text"`                          |
| array of scalars   | `["a", "b"]`, `[]`                |

mise compares values by type: `4` and `"4"` differ. Declare each key with the TOML type omp uses.

Record settings (such as `systemPromptTemplates` or `modelRoles`) are declared one entry per key
under `[bootstrap.settings.omp-config.<record>]`. On write, declared entries are merged into the
current record in `config.yml`, leaving undeclared entries alone.

Not supported, and refused with an error that names the key:

- Bare record keys (declaring `modelRoles = ...` directly instead of individual entries).
- Credential settings (scalar or record). omp hides their values, so mise could not tell whether
  they match.

## Requirements

- Linux or macOS. Only Linux is tested. Windows is not supported.
- mise 2026.12.6 or newer (the oldest tested). Settings plugins are experimental there.
- `omp` on `PATH`, or provided by `[tools]`. Tested with omp 19.5.0. The plugin needs
  `omp config list --scope global --json` and `omp config set`.
- The plugin runs only `omp config list` and `omp config set`. It never uses `sudo`.

## Limitations

- `mise bootstrap status` and `mise bootstrap plan` do not check settings yet. Use
  `mise bootstrap settings status --missing` to detect drift.
- A `--config` overlay, `PI_CONFIG_FILES`, or an environment variable can still override a value in
  omp itself. The plugin reports and writes `config.yml` only.
- omp picks the global `config.yml` from its agent directory (`omp config path`). Set
  `PI_CODING_AGENT_DIR` before running mise if you use another one.

## Development

Run from the repository root:

```sh
mise run //omp-config:test   # tests against a fake omp in an isolated mise
mise run check                # hk check --all, then every plugin's suite
mise run fix                  # format the Lua
```

`mise run check` needs hk on `PATH`; the other tools are pinned in the root `mise.toml`.

The tests never touch your omp. See `AGENTS.md`.

## License

MIT. See the repository root `LICENSE`.

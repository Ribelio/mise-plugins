# omp

A [mise](https://mise.jdx.dev) package manager plugin for [omp](https://github.com/can1357/oh-my-pi)
marketplace plugins. It lets you declare them under `[bootstrap.packages]`:

```toml
[bootstrap.packages]
"omp:kata@Dangerboi/kata-plugin" = "latest"
```

`mise bootstrap packages apply` then adds the marketplace if omp does not know it and
installs the plugin. `status` shows what is missing, `upgrade` upgrades plugins that have a
newer version, and `prune --manager omp` removes plugins that mise installed and no config
declares any more.

omp settings (`omp config`) are a different plugin type: see the `omp-config` plugin in this repo.

## Install

With mise 2026.12.17 or newer, which locks the newest matching tag's commit in `mise.lock`;
`mise upgrade` moves it:

```toml
# mise.toml
[bootstrap.plugins]
omp = { url = "git::https://github.com/Ribelio/mise-plugins.git//omp", version = "0.1", version_prefix = "omp-v" }
```

```sh
mise bootstrap plugins apply
# or, without a config entry:
mise plugins install package:omp 'git::https://github.com/Ribelio/mise-plugins.git//omp?ref=omp-v0.1.0'
```

Without `version` or `?ref`, you get the default branch.

`omp` must be on `PATH`, or in your global `[tools]`. mise does not install it for you.
Tools declared only in a project's `mise.toml` are not visible to plugins.

## Package names

```
"omp:<plugin>@<source>" = "latest"
```

- `<plugin>` is the plugin's name in the marketplace catalog, such as `kata`.
- `<source>` is a GitHub `owner/repo` or a git URL, such as `Dangerboi/kata-plugin`. It is the
  source you would give to `omp plugin marketplace add`.
- If `<source>` has no `/` and no `:`, it is taken as the name of a marketplace that is already
  registered, such as `"omp:kata@kata-plugin"`. This plugin never adds a marketplace for a bare name.

The catalog name omp gives a marketplace is often not the repo name. This plugin reads
`omp plugin marketplace list` to map the source to the catalog name. A source matches the
one omp lists, compared without case and ignoring a trailing `/` or `.git`. Write the source the same
way each time: if you registered a marketplace by hand with another URL form, this plugin does not
recognise it and tries to add it again.

## What it does

| Command | omp calls |
| --- | --- |
| `status`, `apply`, `upgrade` (reading) | `omp plugin list --json` and `omp plugin marketplace list`, once each |
| `apply` | `omp plugin marketplace add <source>` once per unregistered source, then `omp plugin install --scope user <plugin>@<catalog>` |
| `apply --update` | `omp plugin marketplace update` first, to refresh the catalogs |
| `upgrade` | with mise 2026.12.20 or newer, a refresh of the marketplace catalogs; `omp plugin upgrade --dry-run` once, then `omp plugin upgrade --scope user <plugin>@<catalog>` for each plugin it lists as outdated |
| `prune --manager omp` | `omp plugin uninstall --scope user <plugin>@<catalog>` |

Every omp command runs in your home directory, so a project's `.omp` directory is never read or
written. With `--dry-run`, the plugin prints `would add marketplace …` and `would install …`
and runs nothing that changes omp. It never asks questions and never uses `sudo`.

A plugin counts as installed only if it has a **user-scope** install. A project-scope install
does not count. The version in `status` is the one omp reports.

## Limitations

- **No version pins.** omp installs the catalog's current version. A request such as
  `"omp:kata@Dangerboi/kata-plugin" = "1.0.0"` is skipped with mise's warning.
- **User scope only.** Plugins are installed to, and read from, the user scope.
- **Marketplaces are never removed**, not even by prune: other plugins may come from them.
- **npm plugins** and local-path installs are not handled. Only marketplace plugins are.
- **`upgrade` relies on the text of `omp plugin upgrade --dry-run`**, because naming a plugin
  in `omp plugin upgrade <id>` reinstalls it even when it is current. The output format
  (`[dry-run] Would upgrade <id> (<scope>): <from> -> <to>`, or "up to date") was read from
  omp 19.5.0. If omp prints something else, `upgrade` fails with an error and changes nothing.
- `omp plugin marketplace list` has no `--json`, so it is parsed as text, with the same risk.
- `apply` is not atomic: if the second install fails, the first stays installed.

## Platforms and tested versions

Linux and macOS (`os = ["linux", "macos"]`). Tested on Linux only, with mise 2026.12.6 and omp
19.5.0. mise 2026.12.6 is the oldest version tested.

## External programs it runs

Only `omp`, as listed above.

## Development

Run from the repository root:

```sh
mise run //omp:test   # isolated mise against a fake omp; needs jq
mise run check        # hk check --all, then every plugin's suite
mise run fix          # format the Lua
```

The tests never touch your real omp. See `AGENTS.md`.

## License

MIT. See the repository root `LICENSE`.

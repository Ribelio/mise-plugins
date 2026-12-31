# mise-plugins

[mise](https://mise.jdx.dev) plugins for the tools I use, one directory per plugin. They share one
set of tool pins, lint and format checks (hk), CI workflow and licence; each plugin keeps its own
README, tests and release tags.

| Plugin | What it is | Latest tag |
| --- | --- | --- |
| [`omp`](omp/README.md) | Package manager plugin for [omp](https://github.com/can1357/oh-my-pi) marketplace plugins | `omp-v0.1.0` |
| [`omp-config`](omp-config/README.md) | Settings plugin: declare `omp config` values in `mise.toml` | `omp-config-v0.2.0` |
| [`profiles`](profiles/README.md) | Settings plugin: keep working folders, [Obsidian](https://obsidian.md) vault folders and their icons in step with one list of profiles | `profiles-v0.2.0` |
| [`android`](android/README.md) | Package manager plugin: a phone's apps over adb, from a lock file | none yet |
| [`android-config`](android-config/README.md) | Settings plugin: a phone's Android settings over adb | none yet |
| [`kata-config`](kata-config/README.md) | Settings plugin, read-only so far: compare [Kata](https://katatracker.com)'s projects with `mise.toml` | none yet |
| [`sablier`](sablier/README.md) | Package manager plugin for [Sablier](https://sablierapp.dev) groups | `sablier-v0.3.0` |
| [`tern`](tern/README.md) | Backend plugin: install [Tern](https://tern.sh) plugins as tools, with `mise outdated` and `mise upgrade` | `tern-v0.1.0` |

## Install

A plugin installs from its subdirectory of this repository. Tags are prefixed with the plugin
name. In `mise.toml`, with mise 2026.12.17 or newer (the plugin's README says which name it expects):

```toml
# mise.toml
[bootstrap.plugins]
omp = { url = "git::https://github.com/Ribelio/mise-plugins.git//omp", version = "0.1", version_prefix = "omp-v" }
sablier = { url = "git::https://github.com/Ribelio/mise-plugins.git//sablier", version = "0.3", version_prefix = "sablier-v" }
omp-config = { url = "git::https://github.com/Ribelio/mise-plugins.git//omp-config", version = "0.2", version_prefix = "omp-config-v" }
profiles = { url = "git::https://github.com/Ribelio/mise-plugins.git//profiles", version = "0.2", version_prefix = "profiles-v" }
tern = { url = "git::https://github.com/Ribelio/mise-plugins.git//tern", version = "0.1", version_prefix = "tern-v" }
```

mise installs the newest tag that matches `version` and locks its commit in `mise.lock`;
`mise upgrade` moves it.

By hand, name the tag:

```sh
mise plugins install omp-config 'git::https://github.com/Ribelio/mise-plugins.git//omp-config?ref=omp-config-v0.2.0'
mise plugins install package:omp 'git::https://github.com/Ribelio/mise-plugins.git//omp?ref=omp-v0.1.0'
mise plugins install package:sablier 'git::https://github.com/Ribelio/mise-plugins.git//sablier?ref=sablier-v0.3.0'
```

## Develop

This is a mise monorepo: the root `mise.toml` pins `lua-language-server`, `stylua` and `selene`
and defines the `test` task template every plugin extends; `mise.lock` is the one lockfile.
`types/` describes mise's Lua API to the editor and `lua-language-server`, for every plugin.
Nothing loads it at run time. `lib/` holds the Lua that several plugins share, linked into each one's own
`lib/`: mise clones the whole repository for a plugin, so the links hold in an install.

```sh
mise run check              # hk (LuaLS, selene, stylua per plugin), then every plugin's suite
mise run fix                # format the Lua
mise run //omp:test         # one plugin's isolated suite
mise run '//...:test'       # every plugin's suite
```

`hk check --all` needs hk 2.18 or newer on `PATH`.

Each plugin needs `metadata.lua` and `hooks/` at its own directory root, which is what the
subdirectory install above relies on.

## Licence

[MIT](LICENSE).

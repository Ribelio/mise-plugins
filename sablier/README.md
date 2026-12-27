# sablier

A [mise](https://mise.jdx.dev) package manager plugin for [Sablier](https://sablierapp.dev) groups:
docker containers that must exist, stopped, so Sablier can start them on demand. It lets a stack
declare them in its `mise.toml`, next to the projects it keeps running with `[bootstrap.compose]`:

```toml
[bootstrap.packages]
"sablier:college" = "latest"
```

`mise bootstrap packages apply`, run in the stack's directory, creates the group's missing
containers without starting them. `status` shows whether each service has its container and
whether any is stale, `upgrade` recreates stale ones that are stopped, and `prune --manager sablier`
removes the stopped containers of groups that mise created and no config declares any more.

## Install

With mise 2026.12.17 or newer, which locks the newest matching tag's commit in `mise.lock`;
`mise upgrade` moves it:

```toml
# mise.toml
[bootstrap.plugins]
sablier = { url = "git::https://github.com/Ribelio/mise-plugins.git//sablier", version = "0.3", version_prefix = "sablier-v" }
```

```sh
mise bootstrap plugins apply
# or, without a config entry:
mise plugins install package:sablier 'git::https://github.com/Ribelio/mise-plugins.git//sablier?ref=sablier-v0.3.0'
```

Without `version` or `?ref`, you get the default branch.

`docker` (with the compose plugin) and `fnox` must be on `PATH`, or in your global `[tools]`.
mise does not install them for you. Tools declared only in a project's `mise.toml` are not visible
to plugins.

## Package names

```
"sablier:<group>" = "latest"
```

`<group>` is the value of the `sablier.group` label. A service is in the group when its compose
file gives it both labels:

```yaml
services:
  anki-sync-server:
    labels:
      - sablier.enable=true
      - sablier.group=college
```

## Which compose project

A package entry has no option for a path, and mise tells a package plugin nothing about the
config file that declared it. This plugin looks in two places, in order:

1. **Nearest ancestor.** The nearest directory, from mise's working directory up, that holds
   `compose.yaml`, `compose.yml`, `docker-compose.yaml` or `docker-compose.yml` — the same search
   `docker compose` does without `-f`.
2. **Enclosing mise monorepo.** When no compose file is found walking up, and mise is running at
   or under a config with `monorepo_root = true` and `[monorepo].config_roots`, the plugin scans
   the compose projects in those `config_roots`. Exactly one project defining the group is used;
   more than one fails naming all of them; none fails with the usual error.

Only containers of the resolved compose project count (their `com.docker.compose.project` label
is the project's name), so a group of the same name in another stack does not make this one look
installed. A group no resolved project defines is counted by its labels alone, in every project,
and `status` says so in the version column (`1 container by label; no compose file here`). That
is what lets `prune` work from anywhere, including after the group's services have left the
compose file.

If the project directory or an ancestor has a `fnox.toml`, every compose command runs as
`fnox exec -- docker compose ...` there: compose interpolates the whole file, secrets included,
even to read it.

## What it does

| Command | docker calls |
| --- | --- |
| every command (reading) | `docker compose config --format json` and `docker compose config --hash '*'` in the project directory, and one `docker ps -a` for the project's containers; `docker ps -a --filter label=sablier.enable=true` only for a group the project does not define |
| `apply` | `docker compose up --no-start --no-deps <services>`, passing only the group's services that have no container |
| `upgrade` | for each stale container, `docker inspect` of its state, then, if it is stopped, `docker compose up --no-start --no-deps <service>` |
| `prune --manager sablier` | `docker ps -a` of the group's containers in every project, then `docker rm` (never `-f`) of them, by name |

It never starts a container: Sablier does that when a request arrives. `--no-deps` leaves the
services a group depends on alone. With `--dry-run`, `apply` prints
`would create <services> (stopped) in <dir>` and `upgrade` prints `would recreate ...`. It never
asks questions and never uses `sudo`.

A group counts as installed when every service the compose file puts in it has a container in
this project, running or stopped. The version in `status` counts them, such as `1/1 containers`.
A group with some containers but not all is **missing**: mise shows no version for a missing
package, so the plugin logs a line such as `college: 1/2 containers; none for quiz`, and `apply`
creates only `quiz`. It never recreates a container that exists.

A container is **stale** when its `com.docker.compose.config-hash` label differs from the hash
`docker compose config --hash` gives its service now: the compose file changed since it was
created. `status` shows it, as in `2/2 containers, 1 stale`; a stale group is still installed.
`mise bootstrap packages upgrade` recreates stale containers that are stopped (created or exited),
and leaves them stopped. It reads each container's state right before acting on it, and skips a
running one with `skipping <name>: it is running; upgrade again when Sablier has stopped it`.

`prune` removes a group only when none of its containers is running. Otherwise it says
`skipping group <group>: <name> is running; prune again when it is idle` and leaves the whole
group, which stays installed, so the next prune offers it again.

## Limitations

- **No version pins.** A request such as `"sablier:college" = "2"` is skipped with mise's warning.
- **A small race remains in `upgrade`.** Sablier can start a container between the state check and
  `docker compose up --no-start`, and compose then stops it to recreate it. The window is one
  docker call wide. `prune` has no such race: `docker rm` without `-f` refuses a running container,
  so the prune fails with docker's error instead of stopping it.
- **Scale mode is unsupported and untested.** Groups whose services run more than one replica,
  or that use `sablier.idle.replicas` of 1 or more, are outside what this plugin checks: it
  counts services, not replicas, and `upgrade` recreates every replica of a service at once.
- **caddy-docker-proxy** routes only to containers it scans, and by default it skips stopped
  ones. Set `CADDY_DOCKER_SCAN_STOPPED_CONTAINERS=true` on it to route to the stopped containers
  this plugin guarantees.
- Outside a mise monorepo with `[monorepo].config_roots`, run `apply` and `upgrade` from the
  stack's directory. From anywhere else they find another project or none.

## Platforms and tested versions

Linux (`os = ["linux"]`), tested with mise 2026.12.6 and Docker Compose 5.8.0. CI runs the
suite on Ubuntu for every push, and against the published tag for every release.

## External programs it runs

`docker` (`ps`, `inspect`, `rm`, `compose config`, `compose up --no-start --no-deps`) and
`fnox exec`, as listed above.

## Development

Run from the repository root:

```sh
mise run //sablier:test   # isolated mise against a fake docker and fnox; needs jq
mise run check            # hk check --all, then every plugin's suite
mise run fix              # format the Lua
SABLIER_PLUGIN_URL='git::https://github.com/Ribelio/mise-plugins.git//sablier?ref=sablier-v0.2.0' test/run.sh   # a release, not the tree
```

The tests never touch your real docker. See `AGENTS.md`.

## License

MIT. See the repository root `LICENSE`.

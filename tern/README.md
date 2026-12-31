# mise-tern

Installs [Tern](https://tern.sh) plugins as mise tools, so `mise outdated`, `mise upgrade` and
`mise.lock` cover them.

```toml
# mise.toml
[bootstrap.plugins]
tern = { url = "git::https://github.com/Ribelio/mise-plugins.git//tern", version = "0.1", version_prefix = "tern-v" }

[tools]
"tern:gabrielmoreira/mise-tern-plugin" = "latest"
"tern:stencil-hq/tern/sdk/plugins/examples/workspaces" = "latest" # a folder of a repository
```

A version is the date of a commit that touched the plugin's folder, such as `2026.12.25.002427`;
the newest 100 are offered. Installing links the version into Tern (`tern plugin link`), and
uninstalling unlinks it. Remove a copy made by `tern plugin install` first.

Needs `tern`, `git`, `bash` and a logged-in `gh`.

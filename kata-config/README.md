# kata-config

A [mise](https://mise.jdx.dev) settings plugin that compares the projects in
[Kata](https://katatracker.com) with the ones you declare. It is a work in progress: it only reads,
and `mise bootstrap settings apply` refuses.

```toml
[settings]
experimental = true

[bootstrap.settings.kata-config]
inbox = "inbox"
undeclared = ""

[bootstrap.settings.kata-config.projects]
website = { area = "Work", folder = "~/code/website" }
inbox = { area = "", folder = "" }
```

- `area` is the project's heading in Kata's sidebar. `""` means it has none.
- `folder` is where its work happens. The folder's `.kata.toml` must name the project. `""` means it
  has no folder.
- `inbox` is the project that Kata uses as its inbox.
- `undeclared` lists the projects that Kata has and the file does not. Keep it `""` so that a new
  project shows as a difference.

`mise bootstrap settings status kata-config` shows each line beside the current value, and
`--missing` exits with 1 when any differs.

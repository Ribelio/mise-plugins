# kata-config

A [mise](https://mise.jdx.dev) settings plugin that compares the projects in
[Kata](https://katatracker.com) with the ones you declare. It is a work in progress: it only reads,
and `mise bootstrap settings apply` refuses.

```toml
[settings]
experimental = true

[bootstrap.settings.kata-config]
inbox = "inbox"

[bootstrap.settings.kata-config.area]
website = "Work"
garden = "Home"
scratch = ""
```

- `area.<project>` is the project's heading in Kata's sidebar. `""` means it has none.
- `inbox` is the project that Kata uses as its inbox.

`mise bootstrap settings status kata-config` shows each line beside Kata's value, and
`--missing` exits with 1 when any differs. A project that Kata has and the file does not is named in
a warning.

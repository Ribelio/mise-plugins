# profiles

A [mise](https://mise.jdx.dev) settings plugin that lays out the areas of your life, or any list of
topics, from one section in `mise.toml`. Each profile can have a working folder and a folder in an
[Obsidian](https://obsidian.md) vault; the plugin keeps the two linked, and gives the vault folder
the profile's icon and color.

```toml
[settings]
experimental = true

[bootstrap.settings.profiles]
folder = "~/Profiles/{path}/"
vault = "~/Notes/Profiles/{name_path}/"
drive = "~/Drive/{name}/"

[bootstrap.settings.profiles.profile]
music = { name = "Music", icon = "guitar", color = "maroon", about = "playing and making music" }
band = { name = "Band", in = "music" }
cooking = { name = "Cooking", icon = "chef-hat", vault = false }
```

`{path}` is the profile's key with its parent's (`music/band`), `{name_path}` the same with names
(`Music/Band`).

`drive` is optional: a mounted cloud drive with a top-level folder per profile, for those that need
one. The plugin warns about folders that match no profile, and skips that while nothing is mounted.

| Field | What the plugin does with it |
|---|---|
| `name` | Links `vault` and `profile.md` in the working folder to the vault folder and its main note, `Name/Name.md`. Change it and the vault folder and note are renamed. Two profiles cannot share a name when that gives them one folder. |
| `in` | Puts the profile inside a top-level one. Change it and move the working folder yourself; the vault folder is then moved for you. |
| `icon`, `color` | A [Lucide](https://lucide.dev) name and a [Catppuccin](https://catppuccin.com) name, set on the vault folder through the [Iconic](https://github.com/gfxholo/iconic) plugin when you have it. |
| `vault = false` | The profile keeps its notes in its working folder. |
| `about`, `until` | Nothing: they are for the programs that read your manifest. |

```sh
mise bootstrap settings status profiles            # what differs
mise bootstrap settings apply --dry-run profiles   # what would change
mise bootstrap settings apply profiles             # change it
```

## The manifest

Other programs need not parse your `mise.toml`. Add a path, and `apply` writes the list there as JSON:

```toml
[bootstrap.settings.profiles]
manifest = "~/.local/state/mise-profiles/manifest.json"
agenda = "~/calendars"                                      # your own, for your own programs

[bootstrap.settings.profiles.profile]
music = { name = "Music", icon = "guitar", calendars = ["gigs"] }
band = { name = "Band", in = "music" }
```

```json
{
  "agenda": "/home/me/calendars",
  "profiles": {
    "music": { "name": "Music", "icon": "guitar", "calendars": ["gigs"],
               "folder": "/home/me/Profiles/music", "vault": "/home/me/Notes/Profiles/Music" },
    "band": { "name": "Band", "in": "music", "icon": "guitar", "calendars": ["gigs"],
              "folder": "/home/me/Profiles/music/band", "vault": "/home/me/Notes/Profiles/Music/Band" }
  }
}
```

- Fields and top-level keys of your own are passed on as they are. Without `manifest` they are refused, which catches a
  misspelled one; with it, a misspelled one ends up in the file.
- A child gets its parent's fields unless it sets its own, except `name`, `about`, `until` and `vault`.
- A leading `~/` becomes your home folder. `vault = false` leaves `vault` out.
- It holds what you declared, not what is on the disk: check yourself whether a `folder` exists.
- `status` shows `manifest` as unset while the file is missing or differs from your list. It is replaced in one step, so
  a reader never sees half of it.

## Renames

Obsidian does the rename, so links to the notes follow. The key stays, and so does the working
folder. `mise bootstrap` applies settings too, so a changed `name` is renamed there without another question.
The plugin refuses, before it changes anything, when:

- Obsidian is closed, or does not update links by itself;
- `drive` is declared and not mounted, since its folder is renamed first;
- the new name is taken;
- the vault is a git repository with uncommitted changes.

The links in the working folder are the only record of the old name. A profile without a working
folder is renamed in Obsidian and on the Drive first, and in the list after.

Afterwards it lists links that broke, and files that still spell out the old path, such as a query
in a plugin's settings.

It never creates a folder or a note, never deletes one, and never replaces a real file with a link.

## Requirements

Linux, mise 2027.1.0 or newer, and Obsidian with its [command line interface](https://help.obsidian.md/cli) on.

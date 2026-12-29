---
slug: mise-android-config
about: "mise settings plugin: a phone's Android settings over adb, from [bootstrap.settings.android-config]"
---

# mise-android-config

README.md is the reference. `lib/android_settings.lua` maps mise's keys to the phone. Reading permissions
and changing the phone is nix-android's, downloaded by mise as a tool, except three tables:
`roles`, because nix-android reads them with `cmd role get-role-holders`, which Android 12 lacks;
`private-space-off`, because nix-android reaches only the main user, and `keep-on`, because it never
switches an app on. `lib/command.lua` and `lib/phone.lua` are links to the repository's `lib/`.

- To update nix-android, change the version and checksum in the root `mise.toml` and both
  READMEs, then run both suites.
- declaroid does the same job under GPL-3.0; this repository is MIT. Read it for ideas, copy nothing.
- A hook gets the project's `[env]` and `-E`, but its tools only through mise's shims, never `_.path`.
- Test: `mise run //android-config:test` (isolated mise, `test/fake-adb`). Never point a test at a real phone;
  for a real run use a wiped Android emulator.

---
owner: dotfiles
slug: mise-android
about: "mise package manager plugin: a phone's apps over adb, from a lock file"
---

# mise-android

README.md is the reference. `lib/android_apps.lua` pins and installs, `lib/glob.lua` is bash's file
patterns, `lib/signers.lua` reads signing keys, and `bin/adb-without-pull`
keeps nix-android from copying whole apps to do the same. Changing the phone and writing pins is nix-android's,
downloaded by mise as a tool. `lib/command.lua` and `lib/phone.lua` are links to the repository's `lib/`.

- To update nix-android, change the version and checksum in the root `mise.toml` and both
  READMEs, then run both suites.
- declaroid does the same job under GPL-3.0; this repository is MIT. Read it for ideas, copy nothing.
- A hook gets the project's `[env]` and `-E`, but its tools only through mise's shims, never `_.path`.
- Test: `mise run //android:test` (isolated mise, `test/fake-adb`). Never point a test at a real phone;
  for a real run use a wiped Android emulator.

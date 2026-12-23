---
owner: dotfiles
slug: mise-android
about: "mise package manager plugin: a phone's apps over adb, from a lock file"
---

# mise-android

README.md is the reference. The hooks only pass data to `bin/apps.sh`; everything that parses or
changes the phone is nix-android's, downloaded by mise as a tool.

- To update nix-android, change the version, url and checksum in the root `mise.toml` and both
  READMEs, then run both suites.
- declaroid does the same job under GPL-3.0; this repository is MIT. Read it for ideas, copy nothing.
- mise gives a hook neither `-E` nor the project's `[env]`, so the script loads `mise env` itself.
- Test: `mise run //android:test` (isolated mise, `test/fake-adb`). Never point a test at a real phone;
  for a real run use a wiped Android emulator.

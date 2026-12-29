# android

A [mise](https://mise.jdx.dev) package manager plugin that installs a phone's apps over adb, from a
lock file. No root, no Google account, no store on the phone: your computer downloads each APK, checks
it and installs it.

Pinning and installing are [nix-android](https://github.com/devindudeman/nix-android)'s scripts,
downloaded by mise as a tool at commit `321707a` (unmodified, MIT licence). They need no Nix.

## Use

```toml
# mise.toml
[tools]
"http:nix-android" = { version = "321707a4cb38496e7d513390ef325b43ff8df741", url = "https://github.com/devindudeman/nix-android/archive/{{ version }}.tar.gz", strip_components = 1, checksum = "sha256:10e3a4d93469c65b984d3dd7ef2c2ca89fda08f0934924edfa6bacfecdbe6398" }
java = "temurin-21"                                                      # these two are for pinning only
android-sdk = { version = "24.0", packages = ["build-tools;36.0.0"] }   # asks you to accept Google's licence

[env]
ANDROID_SERIAL = "emulator-5554"
ANDROID_APPS_LOCK = "{{config_root}}/apps.lock.json"

[bootstrap.plugins]
android = { url = "git::https://github.com/Ribelio/mise-plugins.git//android", version = "0.1", version_prefix = "android-v" }

[bootstrap.packages]
"android:com.example.ava" = "github:brownard/Ava"
"android:de.thomaskuenneth.benice" = "gitea:codeberg.org/tkuenneth/benice"
"android:org.fdroid.fdroid" = "fdroid"
"android:org.localsend.localsend_app" = "github:localsend/localsend#*-arm64v8.apk"  # LocalSend
```

```sh
mise bootstrap packages apply --update   # pin every missing app at its newest release and install it
mise bootstrap packages apply            # install what is missing, at its pin
mise bootstrap packages upgrade          # move the pins to the newest releases and install those
```

Each change is one line, such as `upgrade LocalSend 1.19.0 → 1.19.1`. The name is the comment after the
app's line in `mise.toml`, or its package id without one. `upgrade --dry-run` compares the installed apps with
the pins you have, and says when Android will refuse one because the phone's copy has another signing key.
A real upgrade skips such an app, does the others, and ends with an error that names it.

`upgrade` covers every manager in the config, the computer's own packages too. Add `-m android` for the
phone's apps only, or name one app: `mise bootstrap packages upgrade android:org.fdroid.fdroid`. An app
that `mise.toml` does not declare is refused.

## Where an app comes from

An app's value is its source:

| Value | Source |
| --- | --- |
| `fdroid` | F-Droid |
| `github:OWNER/REPO` | The newest GitHub release |
| `gitea:HOST/OWNER/REPO` | The newest release on a Gitea or Forgejo host, such as `codeberg.org` |

When a release holds several APKs, nix-android picks one: a universal build first, then the one for the
phone's CPU, always with the declared package id. To choose yourself, end the value with `#` and a
pattern for the file's name. It is a bash pattern: `*` stands for anything, `[0-9]` for one digit and
`+([0-9.])` for a run of digits and dots, so `app-v+([0-9.]).apk` takes `app-v1.2.apk` and not
`app-v1.2-arm64.apk`. It must match exactly one file, so an app with a CPU in its pattern is for
phones of that CPU. A release with a file named `arm32` or `debug` needs a pattern: nix-android would take
the first for a universal build, and could pick the second.

mise shows the value where other managers show a version: `packages status` lists each app's source.
Versions are in the lock file.

Give each phone its own folder, with its own `mise.toml` and lock file.

| Variable | Value |
| --- | --- |
| `ANDROID_SERIAL` | The phone, as `adb devices` names it |
| `ANDROID_APPS_LOCK` | Absolute path of the lock file; commit it |
| `ANDROID_INSTALLER` | Optional. Package to record as the installer, such as `dev.imranr.obtainium`, so it can still update these apps in the background |

mise 2026.12.17 or newer, `adb`, `bash`, `curl`, `gawk` and `jq` are needed always. Pinning also needs
`unzip`, and `aapt2`, `apksigner` and a JDK from the project's `[tools]`: a hook finds those through
mise's shims, not through `_.path`.

## What a pin holds

The version, URL, SHA-256 and signing certificate. F-Droid apps are resolved through its signed index.
Release apps never come from a prerelease. An APK signed with another key than the pinned one is
refused. A pin is a minimum: a newer app on the phone stays.

To pin without a phone attached, or from another source (a direct URL, another F-Droid repository), run
nix-android's own script from the project's folder; its header lists the flags:

```sh
$(mise where http:nix-android)/scripts/update-lock.sh --lock "$ANDROID_APPS_LOCK" --abi arm64-v8a \
  --github org.localsend.localsend_app=localsend/localsend
```

Downloads stay in `~/.cache/mise-android`, so an app pinned and fetched once can be reinstalled after
its release is gone.

## Limits

- The main user only; no work profile or Private Space.
- Single APKs, not split ones. Play Store apps are out of reach.
- App data, logins and eSIMs do not move; Android gives adb no way to.
- `mise bootstrap packages prune` does nothing here: uninstalling deletes an app's data.

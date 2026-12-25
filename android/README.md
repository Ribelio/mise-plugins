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
ANDROID_OBTAINIUM_EXPORT = "{{config_root}}/obtainium-export.json"

[bootstrap.plugins]
android = "git::https://github.com/Ribelio/mise-plugins.git//android?ref=android-v0.1.0"

[bootstrap.packages]
"android:org.fdroid.fdroid" = "latest"
"android:com.limelight" = "latest"
```

```sh
mise bootstrap packages apply --update   # pin every missing app at its newest release and install it
mise bootstrap packages apply            # install what is missing, at its pin
mise bootstrap packages upgrade          # move the pins to the newest releases and install those
```

| Variable | Value |
| --- | --- |
| `ANDROID_SERIAL` | The phone, as `adb devices` names it |
| `ANDROID_APPS_LOCK` | Absolute path of the lock file; commit it |
| `ANDROID_OBTAINIUM_EXPORT` | An Obtainium export. It says where each app comes from; needed to pin, not to install |
| `ANDROID_INSTALLER` | Optional. Package to record as the installer, such as `dev.imranr.obtainium`, so it can still update these apps in the background |

mise 2026.12.17 or newer, `adb`, `bash`, `curl`, `gawk` and `jq` are needed always. Pinning also needs
`unzip`, and `aapt2`, `apksigner` and a JDK from the project's `[tools]`: a hook finds those through
mise's shims, not through `_.path`.

## What a pin holds

The version, URL, SHA-256 and signing certificate. F-Droid apps are resolved through its signed index.
GitHub and Codeberg apps come from the latest release (never a prerelease), and from it the variant
Obtainium chose: the file with the same name apart from the version. When no single file fits, the
plugin says so and picks one by package id. An APK signed with another key than the pinned one is
refused. A pin is a minimum: a newer app on the phone stays.

To pin without a phone attached: `bin/apps.sh lock arm64-v8a PACKAGE…` from the project's folder.
Other sources (a direct URL, another F-Droid repository) are pinned with
`$(mise where http:nix-android)/scripts/update-lock.sh`; its header lists the flags.

Downloads stay in `~/.cache/mise-android`, so an app pinned and fetched once can be reinstalled after
its release is gone.

## Limits

- The main user only; no work profile or Private Space.
- The export must come from a phone with the same CPU type: Obtainium's chosen files are for that CPU.
- Single APKs, not split ones. Play Store apps are out of reach.
- App data, logins and eSIMs do not move; Android gives adb no way to.
- `mise bootstrap packages prune` does nothing here: uninstalling deletes an app's data.

# android-config

A [mise](https://mise.jdx.dev) settings plugin that applies a phone's Android settings over adb, without
root. Its sibling [`android`](../android/README.md) installs the apps.

Reading and writing are [nix-android](https://github.com/devindudeman/nix-android)'s engine,
downloaded by mise as a tool at commit `321707a` (unmodified, MIT licence). It needs no Nix,
but mise 2026.12.19 or newer.

## Use

```toml
# mise.toml
[tools]
"http:nix-android" = { version = "321707a4cb38496e7d513390ef325b43ff8df741", url = "https://github.com/devindudeman/nix-android/archive/{{ version }}.tar.gz", strip_components = 1, checksum = "sha256:10e3a4d93469c65b984d3dd7ef2c2ca89fda08f0934924edfa6bacfecdbe6398" }

[settings]
experimental = true

[env]
ANDROID_SERIAL = "emulator-5554"

[bootstrap.plugins]
android-config = { url = "git::https://github.com/Ribelio/mise-plugins.git//android-config", version = "0.1", version_prefix = "android-config-v" }

[bootstrap.settings.android-config.settings]
global.animator_duration_scale = 0.5
secure.lock_screen_show_silent_notifications = 1

[bootstrap.settings.android-config.permissions.CAMERA]
"Example app" = "com.example.app"

[bootstrap.settings.android-config.off]
Chrome = "com.android.chrome"

[bootstrap.settings.android-config.keep-on]
"eSIM manager" = "com.google.android.euicc"

[bootstrap.settings.android-config.private-space-off]
Gmail = "com.google.android.gm"
```

```sh
mise bootstrap settings status android-config
mise bootstrap settings apply --dry-run android-config
mise bootstrap settings apply android-config
```

## Keys

| Key | Value |
| --- | --- |
| `settings.global.<name>`, `settings.secure.<name>`, `settings.system.<name>` | What `adb shell settings` stores. Numbers unquoted, `1`/`0` rather than `true`/`false` |
| `roles.browser`, `roles.sms`, `roles.dialer`, `roles.home` | The default app's package |
| `permissions.<PERMISSION>.<name>` | The package that gets `android.permission.<PERMISSION>` |
| `off.<name>` | The package of an app to switch off for the main user, as Settings' Disable does; an app that is not installed counts as off |
| `keep-on.<name>` | The package of an app that must stay on |
| `private-space-off.<name>` | Like `off`, for the private space's own copy of the app, whether the space is locked or not. On a phone without one, every app counts as off there |

`<name>` is yours to choose; only the package reaches the phone. Taking a line out changes nothing on the
phone: the app stays off, or keeps its permission.

nix-android can switch an app off, not on. When an app that must stay on turns out to be off or gone,
`status` reports it and `apply` stops before it writes anything. It also stops when an app to switch off is
that profile's home, phone, SMS or keyboard app, which Android itself would allow.

To switch an app back on, take its line out and run `adb shell pm enable --user USER PACKAGE`. The main user is
0; `adb shell cmd user list -v` shows the private space's.

Android accepts any settings name, also one it never reads, and some it writes back itself. mise reads
every key again after writing and fails if one did not stick.

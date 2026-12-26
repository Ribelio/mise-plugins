# android-config

A [mise](https://mise.jdx.dev) settings plugin that applies a phone's Android settings over adb, without
root. Its sibling [`android`](../android/README.md) installs the apps.

Reading and writing are [nix-android](https://github.com/devindudeman/nix-android)'s engine,
downloaded by mise as a tool at commit `321707a` (unmodified, MIT licence). It needs no Nix,
but mise 2026.12.17 or newer.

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
android-config = "git::https://github.com/Ribelio/mise-plugins.git//android-config?ref=android-config-v0.1.0"

[bootstrap.settings.android-config]
dark_mode = true
do_not_disturb = "priority"

[bootstrap.settings.android-config.settings]
global.animator_duration_scale = 0.5
secure.lock_screen_show_silent_notifications = 1

[bootstrap.settings.android-config.permissions]
"com.example.app/android.permission.CAMERA" = false

[bootstrap.settings.android-config.apps]
"com.android.chrome/enabled" = false       # switched off
"com.google.android.euicc/enabled" = true  # must stay on

[bootstrap.settings.android-config.private-space]
"com.google.android.gm/enabled" = false    # switched off in the private space only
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
| `dark_mode`, `data_saver` | `true` or `false` |
| `do_not_disturb` | `"off"`, `"priority"`, `"alarms"` or `"total"` |
| `roles.browser`, `roles.sms`, `roles.dialer`, `roles.home` | The default app's package |
| `default_input_method` | A keyboard as `ime list -s` prints it |
| `input_methods."<keyboard>"` | Whether that keyboard is enabled |
| `permissions."<package>/<permission>"` | `true` grants, `false` revokes |
| `app_ops."<package>/<OP>"` | `"allow"`, `"ignore"`, `"deny"`, `"default"` or `"foreground"` |
| `battery_exempt."<package>"` | Whether battery optimization leaves the app alone |
| `apps."<package>/enabled"` | `false` switches the app off for the main user, as Settings' Disable does; an app that is not installed counts as off. `true` says it must stay on |
| `private-space."<package>/enabled"` | The same for the private space's own copy of the app, whether the space is locked or not. On a phone without one, every app counts as off there |
| `suspended."<package>"` | Whether adb has suspended the app |
| `locales."<package>"` | The app's languages, such as `"nl-NL,es-ES"`; `""` follows the system |
| `app_links."<package>/<domain>"` | Whether the app opens that domain's links |

nix-android can switch an app off, not on. When an app that must stay on turns out to be off or gone,
`status` reports it and `apply` stops before it writes anything. It also stops when an app to switch off is
that profile's home, phone, SMS or keyboard app, which Android itself would allow.

To switch an app back on, change its line and run `adb shell pm enable --user USER PACKAGE`. The main user is
0; `adb shell cmd user list -v` shows the private space's.

In the keys that end in a package (`battery_exempt`, `suspended`, `locales`), do not declare both
`com.example` and `com.example.more`: mise 2026.12.17 drops one of the two without a warning.

Android accepts any settings name, also one it never reads, and some it writes back itself. mise reads
every key again after writing and fails if one did not stick.

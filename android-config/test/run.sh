#!/usr/bin/env bash
# Runs the plugin in an isolated mise against test/fake-adb. Never reaches a phone.
set -euo pipefail

plugin=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
engine_dir=$(cd "$plugin/.." && mise where http:nix-android)
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
for v in $(compgen -v | grep -E '^(MISE_|ANDROID_)'); do unset "$v"; done
export HOME=$root/home MISE_YES=1 MISE_ENV_CACHE=0
export MISE_CONFIG_DIR=$root/config MISE_SYSTEM_CONFIG_DIR=$root/system MISE_GLOBAL_CONFIG_FILE=$root/global.toml
export MISE_DATA_DIR=$root/data MISE_CACHE_DIR=$root/cache MISE_STATE_DIR=$root/state
export FAKE_PHONE=$root/phone
mkdir -p "$HOME" "$root/bin" "$root/project" "$FAKE_PHONE"
ln -s "$plugin/test/fake-adb" "$root/bin/adb"
export PATH=$root/bin:$PATH
mise plugins link android-config "$plugin" >/dev/null
mise link http:nix-android@321707a4cb38496e7d513390ef325b43ff8df741 "$engine_dir"
cd "$root/project"
trap 'echo "FAIL at line $LINENO: ${out:-}" >&2' ERR

has() { [[ $1 == *"$2"* ]]; }
writes() { grep -c . "$FAKE_PHONE/calls.log" || true; }
config() {
  : >"$FAKE_PHONE/calls.log"
  printf '%s\n' '[tools]' '"http:nix-android" = { version = "321707a4cb38496e7d513390ef325b43ff8df741", url = "https://github.com/devindudeman/nix-android/archive/{{ version }}.tar.gz", strip_components = 1, checksum = "sha256:10e3a4d93469c65b984d3dd7ef2c2ca89fda08f0934924edfa6bacfecdbe6398" }' '[settings]' 'experimental = true' '[env]' 'ANDROID_SERIAL = "fake"' >mise.toml
  cat >>mise.toml
}
apply() { mise bootstrap settings apply android-config 2>&1; }

printf '%s\n' org.app org.wanted org.wanted.overlay org.unwanted org.already.off >"$FAKE_PHONE/apps"
echo org.already.off >"$FAKE_PHONE/off"
echo false >"$FAKE_PHONE/perm"
echo 1 >"$FAKE_PHONE/setting.secure.already"
config <<'TOML'
[bootstrap.settings.android-config.settings]
global.animator_duration_scale = 0.5
global.private_dns_specifier = "it's a \"$HOME\" name"
secure.already = 1
[bootstrap.settings.android-config.permissions]
"org.app/android.permission.CAMERA" = true
TOML
out=$(mise bootstrap settings apply --dry-run android-config 2>&1)
[ "$(writes)" = 0 ]
out=$(apply)
[ "$(writes)" = 3 ] # the key that already matched is not written
[ "$(cat "$FAKE_PHONE/setting.global.animator_duration_scale")" = 0.5 ]
[ "$(cat "$FAKE_PHONE/setting.global.private_dns_specifier")" = "it's a \"\$HOME\" name" ]
[ "$(cat "$FAKE_PHONE/perm")" = true ]
out=$(apply)
[ "$(writes)" = 3 ]
out=$(mise bootstrap settings status --missing android-config 2>&1)

config <<'TOML'
[bootstrap.settings.android-config.permissions]
"org.app/android.permission.CAMERA" = false
TOML
out=$(apply)
grep -q '^pm revoke ' "$FAKE_PHONE/calls.log"

# enabled = false switches off what is on, and counts an app the phone lacks as off. An app whose name
# continues another's keeps both entries.
config <<'TOML'
[bootstrap.settings.android-config.apps]
"org.unwanted/enabled" = false
"org.already.off/enabled" = false
"org.absent/enabled" = false
"org.wanted/enabled" = true
"org.wanted.overlay/enabled" = true
TOML
out=$(apply)
[ "$(cat "$FAKE_PHONE/calls.log")" = "pm disable-user --user 0 org.unwanted" ]
out=$(mise bootstrap settings status --missing android-config 2>&1)
[ "$(grep -c '^android-config  apps\.' <<<"$out")" = 5 ]
out=$(apply)
[ "$(writes)" = 1 ]

# an app that must stay on and is not stops the run before anything is written.
for lost in org.already.off org.absent; do
  config <<TOML
[bootstrap.settings.android-config.apps]
"org.app/enabled" = false
"$lost/enabled" = true
TOML
  if out=$(mise bootstrap settings status --missing android-config 2>&1); then false; fi
  if out=$(apply); then false; fi
  has "$out" "$lost must stay on"
  [ "$(writes)" = 0 ]
done

# a phone that lists no app at all is a failed read.
mv "$FAKE_PHONE/apps" "$FAKE_PHONE/apps.away"
: >"$FAKE_PHONE/apps"
if out=$(mise bootstrap settings status android-config 2>&1); then false; fi
has "$out" "cannot read which apps are enabled"
mv "$FAKE_PHONE/apps.away" "$FAKE_PHONE/apps"

# mistakes are refused before anything is written.
config <<'TOML'
[bootstrap.settings.android-config.settings]
global.quoted = "1"
TOML
if out=$(apply); then false; fi
has "$out" "without quotes"
config <<'TOML'
[bootstrap.settings.android-config]
drak_mode = true
TOML
if out=$(apply); then false; fi
has "$out" "unknown key"
[ "$(writes)" = 0 ]

echo "android-config: all passed"

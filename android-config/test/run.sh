#!/usr/bin/env bash
# Runs the plugin in an isolated mise against test/fake-adb. Never reaches a phone.
set -Eeuo pipefail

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
[bootstrap.settings.android-config.permissions.CAMERA]
"The App 2.0" = "org.app"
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

# `off` switches off what is on, and counts an app the phone lacks as off. A name that continues
# another's keeps both entries. A mistyped package warns; an uninstalled but known one does not.
echo org.removed >"$FAKE_PHONE/uninstalled"
config <<'TOML'
[bootstrap.settings.android-config.off]
Unwanted = "org.unwanted"
"Off already" = "org.already.off"
Removed = "org.removed"
Typo = "org.absent"
[bootstrap.settings.android-config.keep-on]
Wanted = "org.wanted"
"Wanted.overlay" = "org.wanted.overlay"
TOML
out=$(apply)
[ "$(cat "$FAKE_PHONE/calls.log")" = "pm disable-user --user 0 org.unwanted" ]
has "$out" "off.Typo: org.absent is not on the phone"
[[ $out != *"org.removed is not on the phone"* ]]
out=$(mise bootstrap settings status --missing android-config 2>&1)
[ "$(grep -cE '^android-config  (off|keep-on)\.' <<<"$out")" = 6 ]
has "$out" "off.Typo: org.absent is not on the phone"
[[ $out != *"org.removed is not on the phone"* ]]
out=$(apply)
[ "$(writes)" = 1 ]
rm "$FAKE_PHONE/uninstalled"

# an app that must stay on is switched back on; one the phone lacks stops the run before any write.
keep_on() {
  config <<TOML
[bootstrap.settings.android-config.off]
App = "org.app"
[bootstrap.settings.android-config.keep-on]
"Off already" = "org.already.off"
$1
TOML
}
keep_on 'Lost = "org.absent"'
if out=$(mise bootstrap settings status --missing android-config 2>&1); then false; fi
if out=$(apply); then false; fi
has "$out" "org.absent must stay on, but it is not installed"
[ "$(writes)" = 0 ]
keep_on ''
out=$(apply)
[ "$(cat "$FAKE_PHONE/calls.log")" = "pm disable-user --user 0 org.app
pm enable --user 0 org.already.off" ]
out=$(mise bootstrap settings status --missing android-config 2>&1)
printf '%s\n' org.already.off org.unwanted >"$FAKE_PHONE/off"

# an app in both tables is refused, not switched off.
config <<'TOML'
[bootstrap.settings.android-config.off]
App = "org.app"
[bootstrap.settings.android-config.keep-on]
"Same app" = "org.app"
TOML
if out=$(mise bootstrap settings status android-config 2>&1); then false; fi
if out=$(apply); then false; fi
has "$out" "off.App and keep-on.Same app are the same app, org.app"
[ "$(writes)" = 0 ]

# the private space has its own table; without one, nothing is on in it.
private() {
  config <<TOML
[bootstrap.settings.android-config.off]
Unwanted = "org.unwanted"
[bootstrap.settings.android-config.private-space-off]
$1
TOML
}
private 'Unwanted = "org.unwanted"'
out=$(mise bootstrap settings status --missing android-config 2>&1)
printf '%s\n' org.app org.unwanted org.second >"$FAKE_PHONE/apps.10"
echo org.already.off >"$FAKE_PHONE/off.10"
private 'Unwanted = "org.unwanted"
Absent = "org.absent"'
if out=$(mise bootstrap settings status --missing android-config 2>&1); then false; fi
out=$(apply)
[ "$(cat "$FAKE_PHONE/calls.log")" = "pm disable-user --user 10 org.unwanted" ] # the main user's is off already
out=$(mise bootstrap settings status --missing android-config 2>&1)
out=$(apply)
[ "$(writes)" = 1 ]

# in use: refused before anything is written, in either profile.
echo org.app >"$FAKE_PHONE/role.10.HOME"
echo org.second/.Keyboard >"$FAKE_PHONE/ime.10"
for refused in 'org.app|home app' 'org.second|keyboard'; do
  private "Used = \"${refused%|*}\""
  echo 'settings.global.other = 1' | sed 's/^settings/[bootstrap.settings.android-config.settings]\n&/; s/settings\.global/global/' >>mise.toml
  if out=$(apply); then false; fi
  has "$out" "${refused#*|}"
  [ "$(writes)" = 0 ]
done
rm "$FAKE_PHONE/role.10.HOME" "$FAKE_PHONE/ime.10"
echo org.wanted >"$FAKE_PHONE/role.0.DIALER"
config <<'TOML'
[bootstrap.settings.android-config.off]
Wanted = "org.wanted"
TOML
if out=$(apply); then false; fi
has "$out" "dialer app"
[ "$(writes)" = 0 ]
rm "$FAKE_PHONE/role.0.DIALER"

# a role goes to its app once; when Android refuses, the run fails with its words.
echo org.wanted >"$FAKE_PHONE/role.0.ASSISTANT"
config <<'TOML'
[bootstrap.settings.android-config.roles]
home = "org.app"
TOML
out=$(apply)
[ "$(cat "$FAKE_PHONE/calls.log")" = "cmd role add-role-holder --user 0 android.app.role.HOME org.app" ]
out=$(mise bootstrap settings status --missing android-config 2>&1)
out=$(apply)
[ "$(writes)" = 1 ]
echo org.wanted >"$FAKE_PHONE/refuse"
config <<'TOML'
[bootstrap.settings.android-config.roles]
home = "org.wanted"
TOML
if out=$(apply); then false; fi
has "$out" "Android refused to make org.wanted the home app"
[ "$(writes)" = 0 ]
rm "$FAKE_PHONE/refuse" "$FAKE_PHONE/role.0.ASSISTANT" "$FAKE_PHONE/role.0.HOME"

# an app is exempted from battery limits once, and Android's own exemptions count.
config <<'TOML'
[bootstrap.settings.android-config.battery-unrestricted]
"The App 2.0" = "org.app"
System = "org.system"
TOML
if out=$(mise bootstrap settings status --missing android-config 2>&1); then false; fi
out=$(apply)
[ "$(cat "$FAKE_PHONE/calls.log")" = "cmd deviceidle whitelist +org.app" ]
out=$(mise bootstrap settings status --missing android-config 2>&1)
out=$(apply)
[ "$(writes)" = 1 ]

# when Android refuses one app, the others still go off and the run fails with its words.
echo org.app >"$FAKE_PHONE/refuse"
private 'App = "org.app"
Second = "org.second"'
if out=$(apply); then false; fi
has "$out" "Cannot disable a protected package"
[ "$(cat "$FAKE_PHONE/calls.log")" = "pm disable-user --user 10 org.second" ]
rm "$FAKE_PHONE/refuse" "$FAKE_PHONE/apps.10" "$FAKE_PHONE/off.10"

# a phone that lists no app at all is a failed read.
mv "$FAKE_PHONE/apps" "$FAKE_PHONE/apps.away"
: >"$FAKE_PHONE/apps"
if out=$(mise bootstrap settings status android-config 2>&1); then false; fi
has "$out" "cannot read which apps are enabled"
mv "$FAKE_PHONE/apps.away" "$FAKE_PHONE/apps"

# true and false are Android's 1 and 0, a quoted number is that number, and other text is left alone.
echo 1 >"$FAKE_PHONE/setting.global.on_already"
echo yes >"$FAKE_PHONE/setting.global.odd"
config <<'TOML'
[bootstrap.settings.android-config.settings]
global.on_already = true
global.on = true
global.off = false
global.odd = true
global.quoted = "7"
global.word = "true"
TOML
out=$(apply)
[ "$(writes)" = 5 ]
[ "$(cd "$FAKE_PHONE" && cat setting.global.{on,off,odd,quoted,word} | xargs)" = "1 0 1 7 true" ]
out=$(mise bootstrap settings status --missing android-config 2>&1)
out=$(apply)
[ "$(writes)" = 5 ]

# system namespace settings read and write cleanly.
config <<'TOML'
[bootstrap.settings.android-config.settings]
system.screen_off_timeout = 60000
TOML
out=$(apply)
[ "$(writes)" = 1 ]
[ "$(cat "$FAKE_PHONE/setting.system.screen_off_timeout")" = 60000 ]
out=$(mise bootstrap settings status --missing android-config 2>&1)
out=$(apply)
[ "$(writes)" = 1 ]

# no phone: said in words, with adb's reason, on both status and apply.
: >"$FAKE_PHONE/calls.log"
touch "$FAKE_PHONE/unplugged"
if out=$(mise bootstrap settings status android-config 2>&1); then false; fi
has "$out" "no answer from the phone: device 'fake' not found"
has "$out" "Is it plugged in"
if out=$(apply); then false; fi
has "$out" "no answer from the phone: device 'fake' not found"
has "$out" "Is it plugged in"
[ "$(writes)" = 0 ]
rm "$FAKE_PHONE/unplugged"

# mistakes are refused before anything is written.
config <<'TOML'
[bootstrap.settings.android-config.settings]
global.list = ["a"]
TOML
if out=$(apply); then false; fi
for value in false '"Gmail"' '""'; do
  config <<TOML
[bootstrap.settings.android-config.off]
Unwanted = "org.app"
Mistake = $value
TOML
  if out=$(mise bootstrap settings status android-config 2>&1); then false; fi
  has "$out" "off.Mistake must be a package"
  if out=$(apply); then false; fi
  has "$out" "off.Mistake must be a package"
  [ "$(writes)" = 0 ]
done
for unknown in 'drak_mode = true' 'apps."org.app/enabled" = false' 'settings.bogus.foo = 1' 'bogus.foo = 1'; do
  config <<TOML
[bootstrap.settings.android-config]
$unknown
TOML
  if out=$(apply); then false; fi
  has "$out" "unknown key"
  [ "$(writes)" = 0 ]
done

echo "android-config: all passed"

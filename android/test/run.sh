#!/usr/bin/env bash
# Runs the plugin in an isolated mise against test/fake-adb and a web of files in one folder: for
# nix-android's scripts through a fake curl, for the plugin through a local server that mise sends every
# https address to. Never reaches a phone or the network.
set -Eeuo pipefail

plugin=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
engine_dir=$(cd "$plugin/.." && mise where http:nix-android)
root=$(mktemp -d)
trap 'kill $web 2>/dev/null || true; rm -rf "$root"' EXIT
web=
for v in $(compgen -v | grep -E '^(MISE_|ANDROID_)'); do unset "$v"; done
export HOME=$root/home XDG_CACHE_HOME=$root/xdg MISE_YES=1 MISE_ENV_CACHE=0
export NO_COLOR=1 # mise colors its output even into a pipe, and the checks match whole lines
export MISE_CONFIG_DIR=$root/config MISE_SYSTEM_CONFIG_DIR=$root/system MISE_GLOBAL_CONFIG_FILE=$root/global.toml
export MISE_DATA_DIR=$root/data MISE_CACHE_DIR=$root/cache MISE_STATE_DIR=$root/state
export FAKE_PHONE=$root/phone FAKE_WEB=$root/web
mkdir -p "$HOME" "$root/bin" "$root/project" "$FAKE_PHONE" "$FAKE_WEB"
ln -s "$plugin/test/fake-adb" "$root/bin/adb"
cat >"$root/bin/curl" <<'CURL'
#!/usr/bin/env bash
out=/dev/stdout
for arg; do case $arg in https://*) url=$arg ;; esac; done
while [ $# -gt 1 ]; do [ "$1" = -o ] && out=$2; shift; done
cat "$FAKE_WEB/${url##*/}" >"$out"
CURL
chmod +x "$root/bin/curl"
python3 -u -m http.server 0 --bind 127.0.0.1 --directory "$FAKE_WEB" >"$root/server" 2>"$root/requests" &
web=$!
until port=$(grep -oE 'port [0-9]+' "$root/server"); do sleep 0.05; done
export PATH=$root/bin:$PATH
mise plugins link android "$plugin" >/dev/null
mise link http:nix-android@321707a4cb38496e7d513390ef325b43ff8df741 "$engine_dir"
cd "$root/project"
export MISE_HTTP_RETRIES=0
MISE_URL_REPLACEMENTS=$(jq -nc --arg to "http://127.0.0.1:${port#port }/\$1" '{"regex:^https://.*/([^/]+)$": $to}')
export MISE_URL_REPLACEMENTS
trap 'echo "FAIL at line $LINENO: ${out:-}" >&2' ERR

has() { [[ $1 == *"$2"* ]]; }
has_line() { grep -qxF "mise [android] $2" <<<"$1"; }
installs() { grep -c ' install ' "$FAKE_PHONE/calls.log" || true; }
reset() { : >"$FAKE_PHONE/calls.log"; }
# entry PKG CODE: serve an APK for PKG and print its lock entry.
entry() {
  echo "$1 $2" >"$FAKE_WEB/$1-$2.apk"
  jq -n --arg p "$1" --argjson c "$2" --arg sha "$(sha256sum <"$FAKE_WEB/$1-$2.apk" | cut -d' ' -f1)" \
    '{($p): {versionCode: $c, url: "https://example.test/\($p)-\($c).apk", sha256: $sha}}'
}
lock() { jq -s '{abi: "arm64-v8a", packages: add}' >apps.lock.json; }

cat >mise.toml <<TOML
[tools]
"http:nix-android" = { version = "321707a4cb38496e7d513390ef325b43ff8df741", url = "https://github.com/devindudeman/nix-android/archive/{{ version }}.tar.gz", strip_components = 1, checksum = "sha256:10e3a4d93469c65b984d3dd7ef2c2ca89fda08f0934924edfa6bacfecdbe6398" }
[env]
ANDROID_SERIAL = "fake"
ANDROID_APPS_LOCK = "$PWD/apps.lock.json"
ANDROID_INSTALLER = "org.updater"
[bootstrap.packages]
"android:org.missing" = "fdroid"
"android:org.older" = "fdroid"  # Older App
"android:org.newer" = "fdroid"
TOML
echo arm64-v8a >"$FAKE_PHONE/abi"
printf '%s\n' "org.older 1" "org.newer 9" "org.updater 1" >"$FAKE_PHONE/packages"
{ entry org.missing 5; entry org.older 5; entry org.newer 5; } | lock

reset
out=$(mise bootstrap packages apply --dry-run 2>&1)
has "$out" "install org.missing build 5"
[[ $out != *"plan only"* && $out != *"install  "* ]]
[ "$(installs)" = 0 ]

# apply installs what is missing, and records the updater; it upgrades nothing.
out=$(mise bootstrap packages apply 2>&1)
[ "$(installs)" = 1 ]
grep -q -- '-i org.updater --user 0' "$FAKE_PHONE/calls.log"
grep -qx "org.missing 5 org.updater" "$FAKE_PHONE/packages"
grep -qx "org.older 1" "$FAKE_PHONE/packages"

for tool in jarsigner keytool unzip; do ln -s /bin/true "$root/bin/$tool"; done
cat >"$root/bin/aapt2" <<'AAPT'
#!/usr/bin/env bash
read -r pkg code <"${!#}"
echo "package: name='$pkg' versionCode='$code' versionName='$code'"
AAPT
cat >"$root/bin/apksigner" <<'SIGNER'
#!/usr/bin/env bash
printf 'Signer #1 certificate SHA-256 digest: %064d\n' 1
SIGNER
chmod +x "$root/bin/aapt2" "$root/bin/apksigner"

# upgrade names the app and both versions; a dry run says the same and installs nothing.
says() {
  out=$(mise bootstrap packages upgrade --dry-run 2>&1)
  has_line "$out" "$1"
}
reset
says "upgrade Older App build 1 → build 5"
echo 1.9 >"$FAKE_PHONE/version.org.older"
says "upgrade Older App 1.9 build 1 → build 5"
jq '.packages["org.older"].versionName = "1.9"' apps.lock.json >named.json && mv named.json apps.lock.json
says "upgrade Older App 1.9 build 1 → 1.9 build 5"
jq '.packages["org.older"].versionName = "1.10"' apps.lock.json >named.json && mv named.json apps.lock.json
says "upgrade Older App 1.9 → 1.10"
[ "$(installs)" = 0 ]

# a dry run compares the pin's key with the phone's copy, from its signing block, and copies no app.
le() { printf "%0$((2 * $1))x" "$2" | sed 's/../& /g' | xargs -n1 | tac | sed 's/^/\\x/' | tr -d '\n'; }
sized() { printf '%s' "$(le 4 "$(printf '%b' "$1" | wc -c)")$1"; }
# signed_apk SCHEME CERT: an APK whose signing block holds padding, then CERT under that scheme's id.
signed_apk() {
  local value pair block size
  value=$(sized "$(sized "$(sized "$(sized 'digests')$(sized "$(sized "$2")")")")")
  pair="$(le 4 "$1")$value"
  block="$(le 8 7)$(le 4 1114793335)pad$(le 8 "$(printf '%b' "$pair" | wc -c)")$pair"
  size=$(($(printf '%b' "$block" | wc -c) + 24))
  printf '%b' "contents$(le 8 $size)$block$(le 8 $size)APK Sig Block 42directoryPK\x05\x06$(le 12 0)$(le 4 $((size + 16)))$(le 2 0)"
}
pinned_key() {
  jq --arg s "$(printf '%s' "$1" | sha256sum | cut -d' ' -f1)" '.packages["org.older"].signerSha256 = [$s]' apps.lock.json >k.json
  mv k.json apps.lock.json
}
for scheme in $((0x7109871a)) $((0xf05368c0)) $((0x1b93ad61)); do
  signed_apk "$scheme" "the key" >"$FAKE_PHONE/apk.org.older"
  pinned_key "the key"
  says "upgrade Older App 1.9 → 1.10"
  [[ $out != *"signing key"* ]]
  pinned_key "another key"
  says "  Android will refuse this: the copy on the phone has another signing key. Uninstalling it first would delete its data"
done
for unreadable in '' 'not an APK at all, but longer than one'; do
  echo "$unreadable" >"$FAKE_PHONE/apk.org.older"
  says "  its signing key on the phone could not be read, so Android may refuse this upgrade"
done
# a full /tmp is said as such, not taken for another key.
if bwrap --dev-bind / / --size 4096 --tmpfs /tmp true 2>/dev/null; then
  signed_apk $((0x7109871a)) "the key" >"$FAKE_PHONE/apk.org.older"
  pinned_key "the key"
  # the suite itself can live in /tmp
  if out=$(bwrap --dev-bind / / --size 4096 --tmpfs /tmp --bind "$root" "$root" \
    sh -c 'echo fill >/tmp/fill; mise bootstrap packages upgrade --dry-run' 2>&1); then false; fi
  has "$out" "could not write a temporary file"
  [[ $out != *"another signing key"* ]]
fi
# an upgrade skips an app with another key, brings the others up, and fails by name.
signed_apk $((0x7109871a)) "the key" >"$FAKE_PHONE/apk.org.older"
pinned_key "another key"
sed -i 's/^org.missing .*/org.missing 4/' "$FAKE_PHONE/packages"
if out=$(mise bootstrap packages upgrade 2>&1); then false; fi
has "$out" "not upgraded, signed with another key than the copy on the phone: org.older"
grep -qx "org.older 1" "$FAKE_PHONE/packages"
grep -qx "org.missing 5 org.updater" "$FAKE_PHONE/packages"
[ "$(installs)" = 1 ]
reset
rm "$FAKE_PHONE/apk.org.older"
says "  its signing key on the phone could not be read, so Android may refuse this upgrade"
[ ! -e "$FAKE_PHONE/pulls.log" ]
[ "$(installs)" = 0 ]
jq 'del(.packages["org.older"].signerSha256)' apps.lock.json >k.json && mv k.json apps.lock.json

# no phone: said in words, with adb's reason, before anything is pinned.
touch "$FAKE_PHONE/unplugged"
for args in status apply 'apply --update' upgrade; do
  # shellcheck disable=SC2086  # the arguments of one command
  if out=$(mise bootstrap packages $args 2>&1); then false; fi
  has "$out" "no answer from the phone: device 'fake' not found"
  has "$out" "Is it plugged in"
done
rm "$FAKE_PHONE/unplugged"

# upgrade raises only what is below its pin, and keeps a pin it cannot refresh.
reset
out=$(mise bootstrap packages upgrade 2>&1)
has_line "$out" "upgrade Older App 1.9 → 1.10"
[[ $out != *"will likely fail"* ]]
[ ! -e "$FAKE_PHONE/pulls.log" ]
[ "$(installs)" = 1 ]
grep -qx "org.older 5 org.updater" "$FAKE_PHONE/packages"
grep -qx "org.newer 9" "$FAKE_PHONE/packages"

# in sync: nothing to do.
reset
out=$(mise bootstrap packages apply 2>&1; mise bootstrap packages upgrade 2>&1)
[ "$(installs)" = 0 ]

# a download that is not the locked file is refused.
sed -i '/org.missing/d' "$FAKE_PHONE/packages"
rm -rf "$XDG_CACHE_HOME"
echo "org.missing 666" >"$FAKE_WEB/org.missing-5.apk"
if out=$(mise bootstrap packages apply 2>&1); then false; fi
has "$out" "does not match its locked sha256"
[ "$(installs)" = 0 ]
asked=$(grep -c 'org.missing-5' "$root/requests")
[ "$asked" -gt 0 ]

# an address that is not https is never asked for, even when it holds the locked file.
entry org.missing 5 | jq --arg web "http://127.0.0.1:${port#port }" '.[].url = "\($web)/org.missing-5.apk"' | lock
if out=$(mise bootstrap packages apply android:org.missing 2>&1); then false; fi
has "$out" "is not an https address"
has "$out" "could not download org.missing"
[ "$(grep -c 'org.missing-5' "$root/requests")" = "$asked" ]
[ "$(installs)" = 0 ]

# an app without a pin is refused, by name.
entry org.older 5 | lock
if out=$(mise bootstrap packages apply 2>&1); then false; fi
has "$out" "org.missing is not in"
[ "$(installs)" = 0 ]

# release FILE…: what every source's newest release holds; each file is org.app at versionCode 7.
release() {
  local f
  for f; do echo "org.app 7" >"$FAKE_WEB/$f"; done
  printf '%s\n' "$@" | jq -Rn '{assets: [inputs | {name: ., browser_download_url: "https://example.test/\(.)"}]}' \
    >"$FAKE_WEB/latest"
}
# declare_app SOURCE: org.app is the only app in mise.toml, from there.
declare_app() {
  sed -i '/^"android:/d' mise.toml
  echo "\"android:org.app\" = \"$1\"" >>mise.toml
}
# set_up ABI SOURCE: a phone with no app and no lock, set up from this one line.
set_up() {
  echo "$1" >"$FAKE_PHONE/abi"
  echo "org.updater 1" >"$FAKE_PHONE/packages"
  rm -f apps.lock.json
  declare_app "$2"
  reset
  mise bootstrap packages apply --update 2>&1
}
# picks FILE: org.app is pinned at FILE and on the phone, and mise finds it there.
picks() {
  [ "$(jq -r '.packages["org.app"].url' apps.lock.json)" = "https://example.test/$1" ]
  grep -qx "org.app 7 org.updater" "$FAKE_PHONE/packages"
  [ "$(installs)" = 1 ]
  mise bootstrap packages apply >/dev/null 2>&1
  [ "$(installs)" = 1 ]
}

# without a pattern each phone gets the file for its CPU.
release app-arm64-v8a.apk app-armeabi-v7a.apk
for source in github:o/r gitea:example.test/o/r; do
  out=$(set_up arm64-v8a "$source")
  picks app-arm64-v8a.apk
  out=$(set_up armeabi-v7a "$source")
  picks app-armeabi-v7a.apk
done

# "arm32" is a name nix-android takes for universal: refused without a pattern, right with one.
release app-arm32.apk app-arm64.apk app.apk
for abi in arm64-v8a armeabi-v7a; do
  if out=$(set_up "$abi" github:o/r); then false; fi
  has "$out" "add #PATTERN"
  [ "$(installs)" = 0 ]
done
out=$(set_up arm64-v8a "github:o/r#*-arm64.apk")
has_line "$out" "install org.app 7"
picks app-arm64.apk
out=$(set_up armeabi-v7a "github:o/r#*-arm[0-9]2.apk")
picks app-arm32.apk

# a debug build is never picked by accident.
release app-debug.apk app-release.apk
if out=$(set_up arm64-v8a github:o/r); then false; fi
has "$out" "include a debug build"
[ "$(installs)" = 0 ]
out=$(set_up arm64-v8a "github:o/r#app-release.apk")
picks app-release.apk

# a run of digits and dots picks the build that names no CPU.
release app-v1.2.10-arm32.apk app-v1.2.10-arm64.apk app-v1.2.10.apk
out=$(set_up arm64-v8a "github:o/r#app-v+([0-9.]).apk")
picks app-v1.2.10.apk

# extglob alternation and negation pick a single matching release file.
release app-arm32.apk app-universal.apk app-debug.apk
out=$(set_up arm64-v8a "github:o/r#app-@(arm64|universal).apk")
picks app-universal.apk
out=$(set_up arm64-v8a "github:o/r#app-!(arm32|debug).apk")
picks app-universal.apk

# adb-without-pull blocks pull regardless of argument position.
if "$plugin/bin/adb-without-pull" pull /data/app/base.apk "$root/out.apk" 2>/dev/null; then false; fi
if "$plugin/bin/adb-without-pull" -s fake pull /data/app/base.apk "$root/out.apk" 2>/dev/null; then false; fi
[ ! -e "$FAKE_PHONE/pulls.log" ]

# a pattern that matches several files or none, and a source that cannot be read, are refused.
for source in 'github:o/r#*.apk' 'github:o/r#nothing'; do
  if out=$(set_up arm64-v8a "$source"); then false; fi
  has "$out" "must match exactly one"
  [ "$(installs)" = 0 ]
done
for source in o/r github:o gitea:o/r 'fdroid#*.apk' 'github:o/r#' 1.2 latest; do
  if out=$(set_up arm64-v8a "$source"); then false; fi
  has "$out" "cannot read the source of org.app, \"$source\""
  [ "$(installs)" = 0 ]
done

# an app named on the command line comes from its declared source, whichever loaded file declares it.
release app-arm32.apk app-arm64.apk app.apk
newer() { for f in app-arm64.apk app-arm32.apk app.apk; do echo "org.app $1" >"$FAKE_WEB/$f"; done; }
out=$(set_up arm64-v8a "github:o/r#*-arm64.apk")
grep -qx "org.app 7 org.updater" "$FAKE_PHONE/packages"
rm apps.lock.json
newer 8
out=$(mise bootstrap packages upgrade android:org.app 2>&1)
grep -qx "org.app 8 org.updater" "$FAKE_PHONE/packages"
[ "$(jq -r '.packages["org.app"].url' apps.lock.json)" = https://example.test/app-arm64.apk ]
printf '[bootstrap.packages]\n"android:org.app" = { version = "github:o/r#app.apk" }\n' >mise.phone.toml
rm apps.lock.json
newer 9
out=$(mise -E phone bootstrap packages upgrade android:org.app 2>&1)
[ "$(jq -r '.packages["org.app"].url' apps.lock.json)" = https://example.test/app.apk ]
printf '[bootstrap.packages]\n"android:org.other" = "fdroid"\n' >mise.phone.toml
rm apps.lock.json
newer 10
out=$(mise -E phone bootstrap packages upgrade android:org.app 2>&1)
[ "$(jq -r '.packages["org.app"].url' apps.lock.json)" = https://example.test/app-arm64.apk ]
grep -qx "org.app 10 org.updater" "$FAKE_PHONE/packages"

# an app that no file declares is refused, even with a pin to go by, and so is a source on the
# command line. Nothing changes.
rm mise.phone.toml
sed -i '/^"android:/d' mise.toml
newer 11
cp apps.lock.json before.json
sed -i 's/"versionCode": 10/"versionCode": 11/' apps.lock.json before.json
reset
for args in 'upgrade android:org.app' 'upgrade android:org.app@fdroid' 'apply android:org.gone' 'apply --update android:org.gone'; do
  # shellcheck disable=SC2086  # the arguments of one command
  if out=$(mise bootstrap packages $args 2>&1); then false; fi
  [[ $out == *"is not declared in"* || $out == *"by its package id alone"* ]]
  [ "$(installs)" = 0 ]
  cmp apps.lock.json before.json
done
echo "android: all passed"

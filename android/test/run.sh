#!/usr/bin/env bash
# Runs the plugin in an isolated mise against test/fake-adb and a curl that serves files from a
# folder. Never reaches a phone or the network.
set -euo pipefail

plugin=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
engine_dir=$(cd "$plugin/.." && mise where http:nix-android)
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
for v in $(compgen -v | grep -E '^(MISE_|ANDROID_)'); do unset "$v"; done
export HOME=$root/home XDG_CACHE_HOME=$root/xdg MISE_YES=1 MISE_ENV_CACHE=0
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
export PATH=$root/bin:$PATH
mise plugins link android "$plugin" >/dev/null
mise link http:nix-android@321707a4cb38496e7d513390ef325b43ff8df741 "$engine_dir"
cd "$root/project"
trap 'echo "FAIL at line $LINENO: ${out:-}" >&2' ERR

has() { [[ $1 == *"$2"* ]]; }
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
ANDROID_OBTAINIUM_EXPORT = "$PWD/export.json"
[bootstrap.packages]
"android:org.missing" = "latest"
"android:org.older" = "latest"
"android:org.newer" = "latest"
TOML
printf '%s\n' "org.older 1" "org.newer 9" "org.updater 1" >"$FAKE_PHONE/packages"
{ entry org.missing 5; entry org.older 5; entry org.newer 5; } | lock
echo '{"apps": []}' >export.json

reset
out=$(mise bootstrap packages apply --dry-run 2>&1)
has "$out" "install  org.missing"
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

# upgrade raises only what is below its pin, and keeps a pin it cannot refresh.
reset
out=$(mise bootstrap packages upgrade 2>&1)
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

# an app without a pin is refused, by name.
entry org.older 5 | lock
if out=$(mise bootstrap packages apply 2>&1); then false; fi
has "$out" "org.missing is not in"
[ "$(installs)" = 0 ]

# upgrade moves the pin to the variant Obtainium chose, not the 32-bit or universal file beside it.
variants=
for v in arm32 arm64 universal; do
  echo "org.older 7" >"$FAKE_WEB/app-v2.0.1-$v.apk"
  variants+=" app-v2.0.1-$v.apk"
done
jq -n --arg v "$variants" '{assets: [$v | split(" ")[] | select(. != "") | {name: ., browser_download_url: "https://example.test/\(.)"}]}' \
  >"$FAKE_WEB/latest"
echo '{"apps": [{"id": "org.older", "url": "https://github.com/o/r", "preferredApkIndex": 1,
  "apkUrls": "[[\"app-v1.9-arm32.apk\",\"\"],[\"app-v1.9-arm64.apk\",\"\"]]"}]}' >export.json
sed -i '/org.missing/d; /org.newer/d' mise.toml
out=$(mise bootstrap packages upgrade 2>&1)
[ "$(jq -r '.packages["org.older"].url' apps.lock.json)" = https://example.test/app-v2.0.1-arm64.apk ]
grep -q "^org.older 7" "$FAKE_PHONE/packages"
echo "android: all passed"

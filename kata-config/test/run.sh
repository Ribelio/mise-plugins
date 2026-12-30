#!/usr/bin/env bash
# Tests for the kata-config settings plugin: real mise in isolated directories, test/fake-kata as `kata`.
set -u -o pipefail

plugin_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
export MISE_CONFIG_DIR="$root/config" MISE_SYSTEM_CONFIG_DIR="$root/system"
export MISE_GLOBAL_CONFIG_FILE="$root/global.toml" MISE_DATA_DIR="$root/data"
export MISE_CACHE_DIR="$root/cache" MISE_STATE_DIR="$root/state" MISE_ENV_CACHE=0 MISE_YES=1
unset MISE_SAFE MISE_DISABLE_BACKENDS MISE_EXPERIMENTAL MISE_ENV
export FAKE_KATA_JSON="$root/projects.json"
mkdir -p "$root/bin" "$root/project"
ln -s "$plugin_dir/test/fake-kata" "$root/bin/kata"
export PATH="$root/bin:$PATH"
mise plugins link kata-config "$plugin_dir" > /dev/null || { echo "cannot link the plugin" >&2; exit 2; }

failures=0
# check NAME EXIT TEXT...: read settings lines from stdin, run status --missing, expect EXIT and each TEXT.
check() {
    local name="$1" want="$2" out rc text
    shift 2
    { printf '[settings]\nexperimental = true\n\n[bootstrap.settings.kata-config]\n'; cat; } > "$root/project/mise.toml"
    out="$(cd "$root/project" && mise bootstrap settings status kata-config --missing 2>&1)"
    rc=$?
    [ "$rc" -eq "$want" ] || { echo "FAIL $name: exit $rc, expected $want: $out"; failures=$((failures + 1)); }
    for text in "$@"; do
        case "$out" in
        *"$text"*) ;;
        *) echo "FAIL $name: output lacks '$text': $out"; failures=$((failures + 1)) ;;
        esac
    done
}

cat > "$FAKE_KATA_JSON" <<'J'
{"projects":[
 {"name":"wa-sip","active":true,"metadata":{"area":"Products"}},
 {"name":"buzon","active":true,"metadata":{"role":"inbox"}},
 {"name":"old","active":false,"metadata":{"area":"Gone"}}]}
J

home="$root/home"
bind() { mkdir -p "$home/$1" && printf 'version = 1\n\n[project]\nname = "%s"\n' "$2" > "$home/$1/.kata.toml"; }
bind sip wa-sip
bind stolen buzon
mkdir -p "$home/unbound"
export HOME="$home"

check "layout matches" 0 <<'T'
inbox = "buzon"
undeclared = ""
projects.wa-sip = { area = "Products", folder = "~/sip" }
projects.buzon = { area = "", folder = "" }
T
check "another heading, and no heading, are drift" 1 "Products" "Profiles" <<'T'
projects.wa-sip = { area = "Profiles", folder = "~/sip" }
projects.buzon = { area = "Home", folder = "" }
T
check "undeclared project is drift" 1 '"buzon"' <<'T'
undeclared = ""
projects.wa-sip = { area = "Products", folder = "~/sip" }
T
check "folder of another project is drift" 1 "belongs to buzon" <<'T'
projects.wa-sip = { area = "Products", folder = "~/stolen" }
T
check "unbound folder is drift" 1 "no .kata.toml there" <<'T'
projects.wa-sip = { area = "Products", folder = "~/unbound" }
T
check "missing folder is drift" 1 "no .kata.toml there" <<'T'
projects.wa-sip = { area = "Products", folder = "~/gone" }
T
check "project without a folder line is refused" 1 "projects.wa-sip has no folder" <<'T'
projects.wa-sip = { area = "Products" }
T
check "project Kata lacks is drift" 1 "projects.nope.area" <<'T'
projects.nope = { area = "", folder = "" }
T
check "archived project is drift" 1 "projects.old.area" <<'T'
projects.old = { area = "Gone", folder = "" }
T
check "another inbox is drift" 1 "buzon" <<'T'
inbox = "wa-sip"
T
check "unknown key is refused" 1 "unknown key areas.wa-sip" <<'T'
areas.wa-sip = "Products"
T
out="$(cd "$root/project" && printf '[settings]\nexperimental = true\n[bootstrap.settings.kata-config]\nprojects.wa-sip = { area = "Profiles", folder = "" }\n' > mise.toml && mise bootstrap settings apply 2>&1)" &&
    { echo "FAIL apply is refused: it exited 0: $out"; failures=$((failures + 1)); }
case "$out" in
*"kata-config only reads for now"*) ;;
*) echo "FAIL apply is refused: $out"; failures=$((failures + 1)) ;;
esac

rm "$FAKE_KATA_JSON"
check "daemon down is one error, not drift" 1 "daemon unavailable" <<'T'
projects.wa-sip = { area = "Products", folder = "" }
T

[ "$failures" -eq 0 ] || exit 1
echo "all tests passed"

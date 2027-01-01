#!/usr/bin/env bash
# Runs the tern backend plugin through an isolated mise against fake gh, git and tern.
set -u

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
command -v mise >/dev/null || { echo "mise not found" >&2; exit 2; }

tool="tern:acme/plugins/widget"
version="2026.12.25.002427"

# ---- helpers (run inside a case's subshell) --------------------------------

die() {
  echo "    FAIL: $*" >&2
  exit 1
}
has() { case $1 in *"$2"*) ;; *) die "expected '$2' in:"$'\n'"$1" ;; esac; }
lacks() { case $1 in *"$2"*) die "did not expect '$2' in:"$'\n'"$1" ;; *) ;; esac; }
eq() { [ "$1" = "$2" ] || die "expected '$2', got '$1'${3:+ ($3)}"; }

gh_calls() { cat "$GH_FAKE_LOG" 2>/dev/null || true; }
tern_calls() { cat "$TERN_FAKE_LOG" 2>/dev/null || true; }

setup() {
  c=$tmp/$1
  mkdir -p "$c"/{config,system,data,cache,state,project,fakebin,home,tern-plugins}
  for v in $(env | sed -n 's/^\(MISE_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
  export HOME="$c/home" PROJECT="$c/project"
  export MISE_CONFIG_DIR="$c/config" MISE_SYSTEM_CONFIG_DIR="$c/system" MISE_GLOBAL_CONFIG_FILE="$c/global.toml"
  export MISE_DATA_DIR="$c/data" MISE_CACHE_DIR="$c/cache" MISE_STATE_DIR="$c/state"
  export MISE_ENV_CACHE=0 MISE_YES=1
  cp "$root/test/fake-gh" "$c/fakebin/gh"
  cp "$root/test/fake-git" "$c/fakebin/git"
  cp "$root/test/fake-tern" "$c/fakebin/tern"
  chmod +x "$c/fakebin/gh" "$c/fakebin/git" "$c/fakebin/tern"
  export PATH="$c/fakebin:$PATH"
  export GH_FAKE_LOG="$c/gh-calls.log"
  export GIT_FAKE_LOG="$c/git-calls.log"
  export TERN_FAKE_LOG="$c/tern-calls.log"
  export TERN_FAKE_PLUGIN_DIR="$c/tern-plugins"
  unset GH_FAKE_COMMIT TERN_FAKE_LINK_NAME
  eq "$(command -v gh)" "$c/fakebin/gh" "fake gh must shadow real gh"
  eq "$(command -v git)" "$c/fakebin/git" "fake git must shadow real git"
  eq "$(command -v tern)" "$c/fakebin/tern" "fake tern must shadow real tern"
  cd "$PROJECT" || die "no project dir"
  mise plugins link tern "$root" >/dev/null 2>&1 || die "mise plugins link failed"
}

m() {
  out=$(mise "$@" 2>&1)
  rc=$?
}

# ---- cases -------------------------------------------------------------------

case_list_versions() {
  m ls-remote "$tool"
  eq "$rc" 0 "ls-remote failed: $out"
  has "$out" "2026.12.25.002427"
  has "$out" "2026.12.26.120000"
}

case_install_extracts_and_links() {
  m install "$tool@$version"
  eq "$rc" 0 "install failed: $out"
  install_dir=$(mise where "$tool@$version")
  [ -f "$install_dir/plugin.txt" ] || die "expected extracted plugin.txt in $install_dir"
  has "$(cat "$install_dir/plugin.txt")" "deadbeef1234:widget"
  has "$(gh_calls)" "-X GET repos/acme/plugins/commits -f per_page=1 -f path=widget -f until=2026-12-25T00:24:27Z -q .[0].sha"
  has "$(tern_calls)" "plugin link $install_dir"
  eq "$(cat "$TERN_FAKE_PLUGIN_DIR/widget.path")" "$install_dir"
}

case_install_fails_on_null_commit() {
  export GH_FAKE_COMMIT="null"
  m install "$tool@$version"
  [ "$rc" -ne 0 ] || die "expected install to fail when gh returns null"
  has "$out" "no commit found"
  lacks "$(tern_calls)" "plugin link"
}

case_install_fails_on_empty_commit() {
  export GH_FAKE_COMMIT=""
  m install "$tool@$version"
  [ "$rc" -ne 0 ] || die "expected install to fail when gh returns empty"
  has "$out" "no commit found"
  lacks "$(tern_calls)" "plugin link"
}

case_uninstall_unlinks_only_matching_paths() {
  m install "$tool@$version"
  eq "$rc" 0 "install failed: $out"
  install_dir=$(mise where "$tool@$version")
  # Add a second link pointing at the same install_dir and an unrelated link.
  printf '%s\n' "$install_dir" >"$TERN_FAKE_PLUGIN_DIR/widget-alias.path"
  printf '%s\n' "/some/other/install/path" >"$TERN_FAKE_PLUGIN_DIR/other.path"

  m uninstall "$tool@$version"
  eq "$rc" 0 "uninstall failed: $out"
  [ ! -e "$TERN_FAKE_PLUGIN_DIR/widget.path" ] || die "widget.path should have been unlinked"
  [ ! -e "$TERN_FAKE_PLUGIN_DIR/widget-alias.path" ] || die "widget-alias.path should have been unlinked"
  [ -f "$TERN_FAKE_PLUGIN_DIR/other.path" ] || die "other.path should not have been unlinked"
  has "$(tern_calls)" "plugin unlink widget"
  has "$(tern_calls)" "plugin unlink widget-alias"
  lacks "$(tern_calls)" "plugin unlink other"
}

# ---- runner ------------------------------------------------------------------

cases=$(declare -F | sed -n 's/^declare -f \(case_.*\)$/\1/p')
[ $# -gt 0 ] && cases=$(printf 'case_%s\n' "$@")
failed=0 passed=0
for name in $cases; do
  printf '%s\n' "${name#case_}"
  if (
    setup "${name#case_}"
    "$name"
  ); then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
  fi
done
echo "$passed passed, $failed failed"
[ "$failed" = 0 ]

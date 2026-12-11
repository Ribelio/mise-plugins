#!/usr/bin/env bash
# Runs the plugin through an isolated mise against a fake omp (test/fake-omp).
# Needs mise, bash and jq. Never touches the real omp: the fake is first on PATH,
# HOME is a temp dir, and each case checks that every omp call reached the fake.
set -u

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
command -v mise >/dev/null || { echo "mise not found" >&2; exit 2; }
command -v jq >/dev/null || { echo "jq not found" >&2; exit 2; }

pkg_kata=omp:kata@Dangerboi/kata-plugin
pkg_extras=omp:kata-extras@Dangerboi/kata-plugin
pkg_widget=omp:widget@acme/tools-repo

# ---- helpers (run inside a case's subshell) --------------------------------

die() {
  echo "    FAIL: $*" >&2
  exit 1
}
has() { case $1 in *"$2"*) ;; *) die "expected '$2' in:"$'\n'"$1" ;; esac; }
lacks() { case $1 in *"$2"*) die "did not expect '$2' in:"$'\n'"$1" ;; *) ;; esac; }
eq() { [ "$1" = "$2" ] || die "expected '$2', got '$1'${3:+ ($3)}"; }

calls() { cat "$OMP_FAKE_LOG" 2>/dev/null || true; }
# Every call that is not one of the three read-only verbs.
mutating_calls() {
  calls | grep -vxF -e 'plugin list --json' -e 'plugin marketplace list' -e 'plugin upgrade --dry-run' || true
}
# id, scope and version of every installed plugin, sorted.
installed() { jq -r '.installed[] | "\(.id) \(.scope) \(.version)"' "$OMP_FAKE_STATE" | sort; }
markets() { jq -r '.markets[] | "\(.name) \(.source)"' "$OMP_FAKE_STATE" | sort; }
add_market() { jq --arg n "$1" --arg s "$2" '.markets += [{name: $n, source: $s}]' "$OMP_FAKE_STATE" >"$OMP_FAKE_STATE.new" && mv "$OMP_FAKE_STATE.new" "$OMP_FAKE_STATE"; }
add_installed() { jq --arg id "$1" --arg s "$2" --arg v "$3" '.installed += [{id: $id, scope: $s, version: $v}]' "$OMP_FAKE_STATE" >"$OMP_FAKE_STATE.new" && mv "$OMP_FAKE_STATE.new" "$OMP_FAKE_STATE"; }
set_catalog_version() { jq --arg p "$1" --arg v "$2" '.catalogs[].plugins[$p] = $v' "$OMP_FAKE_STATE" >"$OMP_FAKE_STATE.new" && mv "$OMP_FAKE_STATE.new" "$OMP_FAKE_STATE"; }

# config PKG... : write mise.toml declaring each package as "latest".
config() {
  {
    echo "[bootstrap.packages]"
    for p in "$@"; do echo "\"$p\" = \"latest\""; done
  } >"$PROJECT/mise.toml"
}

# Isolated mise + fake omp for one case, as in mise's "Test in an isolated mise".
setup() {
  c=$tmp/$1
  mkdir -p "$c"/{config,system,data,cache,state,project,fakebin,home}
  for v in $(env | sed -n 's/^\(MISE_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
  export HOME="$c/home" PROJECT="$c/project"
  export MISE_CONFIG_DIR="$c/config" MISE_SYSTEM_CONFIG_DIR="$c/system" MISE_GLOBAL_CONFIG_FILE="$c/global.toml"
  export MISE_DATA_DIR="$c/data" MISE_CACHE_DIR="$c/cache" MISE_STATE_DIR="$c/state"
  export MISE_ENV_CACHE=0 MISE_YES=1
  cp "$root/test/fake-omp" "$c/fakebin/omp"
  export PATH="$c/fakebin:$PATH"
  export OMP_FAKE_STATE="$c/omp-state.json" OMP_FAKE_LOG="$c/omp-calls.log"
  unset OMP_FAKE_FAIL_INSTALL OMP_FAKE_COLOR
  cat >"$OMP_FAKE_STATE" <<'JSON'
{
  "markets": [],
  "installed": [],
  "catalogs": {
    "Dangerboi/kata-plugin": {"name": "kata-plugin", "plugins": {"kata": "1.2.3", "kata-extras": "2.0.0"}},
    "acme/tools-repo": {"name": "acme-catalog", "plugins": {"widget": "0.5.0"}}
  }
}
JSON
  eq "$(command -v omp)" "$c/fakebin/omp" "the fake omp must shadow the real one"
  cd "$PROJECT" || die "no project dir"
  mise plugins link omp "$root" >/dev/null 2>&1 || die "mise plugins link failed"
}

# Run mise, capturing stdout+stderr in $out and the exit status in $rc.
m() {
  out=$(mise "$@" 2>&1)
  rc=$?
}

# Every omp call ran in $HOME, and nothing leaked into it (a real omp would write ~/.omp).
finish() {
  if [ -s "$OMP_FAKE_LOG.cwd" ]; then
    bad=$(grep -vxF "$HOME" "$OMP_FAKE_LOG.cwd" || true)
    [ -z "$bad" ] || die "omp ran outside \$HOME: $bad"
  fi
  [ -z "$(ls -A "$HOME")" ] || die "files appeared in HOME: $(ls -A "$HOME")"
}

# ---- cases -------------------------------------------------------------------

case_empty_config() {
  : >"$PROJECT/mise.toml"
  m bootstrap packages status
  eq "$rc" 0
  m bootstrap packages apply
  eq "$rc" 0
  eq "$(mutating_calls)" ""
}

case_installed() {
  add_market kata-plugin Dangerboi/kata-plugin
  add_installed kata@kata-plugin user 1.2.3
  config "$pkg_kata"
  m bootstrap packages status
  eq "$rc" 0
  has "$out" "1.2.3"
  has "$out" "installed"
  m bootstrap packages apply
  eq "$rc" 0
  eq "$(mutating_calls)" ""
  # omp prints ANSI colour on a terminal; the parser must cope.
  OMP_FAKE_COLOR=1 m bootstrap packages status
  has "$out" "installed"
  finish
}

case_missing_unregistered_source() {
  config "$pkg_kata" "$pkg_extras"
  m bootstrap packages status
  eq "$rc" 0
  has "$out" "missing"
  m bootstrap packages apply
  eq "$rc" 0
  eq "$(calls | grep -c '^plugin marketplace add ')" 1 "one add for two plugins from one source"
  has "$(calls)" "plugin marketplace add Dangerboi/kata-plugin"
  has "$(calls)" "plugin install --scope user kata@kata-plugin"
  has "$(calls)" "plugin install --scope user kata-extras@kata-plugin"
  eq "$(installed)" $'kata-extras@kata-plugin user 2.0.0\nkata@kata-plugin user 1.2.3'
  m bootstrap packages status
  has "$out" "installed"
  lacks "$out" "missing"
  finish
}

case_catalog_name_differs_from_repo() {
  add_market kata-plugin Dangerboi/kata-plugin
  config "$pkg_widget" "$pkg_kata"
  m bootstrap packages apply
  eq "$rc" 0
  has "$(calls)" "plugin marketplace add acme/tools-repo"
  has "$(calls)" "plugin install --scope user widget@acme-catalog"
  eq "$(markets)" $'acme-catalog acme/tools-repo\nkata-plugin Dangerboi/kata-plugin'
  # The same plugin by catalog name, as an already registered marketplace.
  config "omp:widget@acme-catalog"
  m bootstrap packages status
  has "$out" "installed"
  lacks "$out" "missing"
  # A catalog name that is not registered is missing and cannot be installed.
  config "omp:widget@nowhere"
  m bootstrap packages status
  has "$out" "missing"
  m bootstrap packages apply
  [ "$rc" != 0 ] || die "apply of an unregistered catalog name should fail"
  has "$out" "marketplace 'nowhere' is not registered"
  # A GitHub URL for a registered owner/repo is the same source.
  config "omp:widget@https://github.com/Acme/tools-repo.git"
  m bootstrap packages status
  has "$out" "installed"
  finish
}

case_dry_run_changes_nothing() {
  config "$pkg_kata" "$pkg_extras"
  before=$(cat "$OMP_FAKE_STATE")
  m bootstrap packages apply --dry-run
  eq "$rc" 0
  has "$out" "would add marketplace Dangerboi/kata-plugin"
  has "$out" "would install kata@"
  has "$out" "would install kata-extras@"
  eq "$(calls | grep -c 'would add')" 0
  eq "$(mutating_calls)" ""
  eq "$(cat "$OMP_FAKE_STATE")" "$before"
  # With --update the catalogs are not refreshed on a dry run either.
  m bootstrap packages apply --dry-run --update
  eq "$rc" 0
  eq "$(mutating_calls)" ""
  eq "$(cat "$OMP_FAKE_STATE")" "$before"
  finish
}

case_status_changes_nothing() {
  add_market kata-plugin Dangerboi/kata-plugin
  add_installed kata@kata-plugin user 1.2.3
  config "$pkg_kata" "$pkg_extras" "$pkg_widget"
  before=$(cat "$OMP_FAKE_STATE")
  m bootstrap packages status
  eq "$rc" 0
  eq "$(mutating_calls)" ""
  eq "$(cat "$OMP_FAKE_STATE")" "$before"
  finish
}

case_update_refreshes_catalogs() {
  config "$pkg_kata"
  m bootstrap packages apply --update
  eq "$rc" 0
  has "$(calls)" "plugin marketplace update"
  has "$(calls)" "plugin install --scope user kata@kata-plugin"
}

case_subset_on_command_line() {
  config "$pkg_kata" "$pkg_extras"
  m bootstrap packages apply "$pkg_extras"
  eq "$rc" 0
  eq "$(installed)" "kata-extras@kata-plugin user 2.0.0"
  lacks "$(calls)" "install --scope user kata@"
  finish
}

case_failing_install_is_reported() {
  config "$pkg_kata"
  OMP_FAKE_FAIL_INSTALL=kata m bootstrap packages apply
  [ "$rc" != 0 ] || die "apply should fail when omp install fails"
  has "$out" "simulated failure"
  has "$out" "omp plugin install --scope user kata@kata-plugin"
  eq "$(installed)" ""
  finish
}

case_project_scope_is_not_installed() {
  add_market kata-plugin Dangerboi/kata-plugin
  add_installed kata@kata-plugin project 9.9.9
  config "$pkg_kata"
  m bootstrap packages status
  has "$out" "missing"
  lacks "$out" "9.9.9"
  m bootstrap packages apply
  eq "$rc" 0
  has "$(calls)" "plugin install --scope user kata@kata-plugin"
  eq "$(installed)" $'kata@kata-plugin project 9.9.9\nkata@kata-plugin user 1.2.3'
  finish
}

case_upgrade_touches_only_outdated() {
  config "$pkg_kata" "$pkg_extras"
  m bootstrap packages apply
  eq "$rc" 0
  set_catalog_version kata 1.3.0
  : >"$OMP_FAKE_LOG"
  before=$(cat "$OMP_FAKE_STATE")
  m bootstrap packages upgrade --dry-run
  eq "$rc" 0
  has "$out" "would upgrade kata@kata-plugin: 1.2.3 -> 1.3.0"
  lacks "$out" "kata-extras@kata-plugin: "
  eq "$(mutating_calls)" ""
  eq "$(cat "$OMP_FAKE_STATE")" "$before"
  m bootstrap packages upgrade
  eq "$rc" 0
  eq "$(mutating_calls)" "plugin upgrade --scope user kata@kata-plugin"
  eq "$(installed)" $'kata-extras@kata-plugin user 2.0.0\nkata@kata-plugin user 1.3.0'
  # Nothing outdated: no upgrade call at all.
  : >"$OMP_FAKE_LOG"
  m bootstrap packages upgrade
  eq "$rc" 0
  eq "$(mutating_calls)" ""
  finish
}

case_prune_removes_only_what_mise_installed() {
  add_market acme-catalog acme/tools-repo
  add_installed widget@acme-catalog user 0.5.0 # installed by hand, before mise
  config "$pkg_kata" "$pkg_widget"
  m bootstrap packages apply
  eq "$rc" 0
  eq "$(calls | grep -c '^plugin install ')" 1 "widget was already installed"
  # Drop both declarations; prune is the only thing that may uninstall.
  config
  m bootstrap packages prune --manager omp --dry-run
  eq "$rc" 0
  eq "$(installed)" $'kata@kata-plugin user 1.2.3\nwidget@acme-catalog user 0.5.0'
  lacks "$(calls)" "uninstall"
  m bootstrap packages prune --manager omp
  eq "$rc" 0
  eq "$(mutating_calls | grep -c uninstall)" 1
  has "$(calls)" "plugin uninstall --scope user kata@kata-plugin"
  eq "$(installed)" "widget@acme-catalog user 0.5.0"
  eq "$(markets)" $'acme-catalog acme/tools-repo\nkata-plugin Dangerboi/kata-plugin' "prune never removes a marketplace"
  finish
}

case_pinned_version_is_skipped() {
  {
    echo "[bootstrap.packages]"
    echo "\"$pkg_kata\" = \"1.0.0\""
    echo "\"$pkg_extras\" = \"latest\""
  } >"$PROJECT/mise.toml"
  m bootstrap packages apply
  eq "$rc" 0
  has "$out" "pin"
  has "$out" "kata@Dangerboi/kata-plugin"
  eq "$(installed)" "kata-extras@kata-plugin user 2.0.0"
  finish
}

case_omp_missing_reports_unavailable() {
  mkdir -p "$c/minbin"
  for b in mise sh env bash; do ln -s "$(command -v "$b")" "$c/minbin/$b"; done
  config "$pkg_kata"
  PATH="$c/minbin" command -v omp >/dev/null && die "omp is still on the minimal PATH"
  out=$(PATH="$c/minbin" mise bootstrap packages status 2>&1)
  eq "$?" 0
  has "$out" "required binary 'omp' not found"
  out=$(PATH="$c/minbin" mise bootstrap packages apply 2>&1)
  eq "$(calls)" "" "no omp call without omp"
  finish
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
    echo "  ^ ${name#case_} failed" >&2
  fi
done
echo "$passed passed, $failed failed"
[ "$failed" = 0 ]

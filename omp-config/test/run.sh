#!/usr/bin/env bash
# Tests for the omp-config settings plugin: real mise in isolated directories (see
# https://mise.jdx.dev/plugin-publishing.html#automated-testing) plus test/fake-omp as `omp`.
# The fake logs every call, so each test also proves the plugin never reached a real omp.
set -u -o pipefail

plugin_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
for tool in mise jq; do
    command -v "$tool" > /dev/null || { echo "test/run.sh needs $tool on PATH" >&2; exit 2; }
done

root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
export MISE_CONFIG_DIR="$root/config"
export MISE_SYSTEM_CONFIG_DIR="$root/system"
export MISE_GLOBAL_CONFIG_FILE="$root/global.toml"
export MISE_DATA_DIR="$root/data"
export MISE_CACHE_DIR="$root/cache"
export MISE_STATE_DIR="$root/state"
export MISE_ENV_CACHE=0
export MISE_YES=1
unset MISE_SAFE MISE_DISABLE_BACKENDS MISE_EXPERIMENTAL

# Fake omp first on PATH. If the plugin ever reached a real omp, PI_CODING_AGENT_DIR keeps it
# away from the user's config.
mkdir -p "$root/bin"
ln -s "$plugin_dir/test/fake-omp" "$root/bin/omp"
export PATH="$root/bin:$PATH"
export PI_CODING_AGENT_DIR="$root/real-omp-guard"
export FAKE_OMP_DIR="$root/fake"

# A PATH without omp, with just what mise needs to run hooks.
mkdir -p "$root/nobin"
ln -s "$(command -v mise)" "$root/nobin/mise"
ln -s "$(command -v sh)" "$root/nobin/sh"

mise plugins link omp-config "$plugin_dir" > /dev/null || { echo "cannot link the plugin" >&2; exit 2; }

failures=0
test_name=
out=
rc=0

fail() {
    printf '  FAIL %s: %s\n' "$test_name" "$*"
    failures=$((failures + 1))
}

# new_case GLOBAL_JSON [DEFS_JSON]: fresh project dir and fake omp state; the project mise.toml
# is read from stdin.
new_case() {
    local global="$1" defs="${2:-}"
    rm -rf "$root/fake" "$root/project"
    mkdir -p "$root/fake" "$root/project"
    printf '%s\n' "$global" > "$FAKE_OMP_DIR/global.json"
    if [ -n "$defs" ]; then
        printf '%s\n' "$defs" > "$FAKE_OMP_DIR/defs.json"
    else
        cp "$plugin_dir/test/defs.json" "$FAKE_OMP_DIR/defs.json"
    fi
    : > "$FAKE_OMP_DIR/calls.log"
    {
        printf '[settings]\nexperimental = true\n\n'
        cat
    } > "$root/project/mise.toml"
}

# declare: replace the project's [bootstrap.settings.omp-config] section with stdin.
declare() {
    {
        printf '[settings]\nexperimental = true\n\n[bootstrap.settings.omp-config]\n'
        cat
    } > "$root/project/mise.toml"
}

# m ARGS...: run mise in the project; leaves the output in $out and the exit status in $rc.
m() {
    out="$(cd "$root/project" && mise "$@" 2>&1)"
    rc=$?
}

assert_rc() {
    [ "$rc" -eq "$1" ] || fail "expected exit $1, got $rc: $out"
}

assert_rc_nonzero() {
    [ "$rc" -ne 0 ] || fail "expected a non-zero exit, got 0: $out"
}

assert_out_has() {
    case "$out" in
    *"$1"*) ;;
    *) fail "output lacks '$1': $out" ;;
    esac
}

assert_out_lacks() {
    case "$out" in
    *"$1"*) fail "output has '$1': $out" ;;
    esac
}

# The fake's call log, one line per call, "<cwd>\t<args>".
sets() { grep -P '\tconfig set ' "$FAKE_OMP_DIR/calls.log" | cut -f2 || true; }
call_count() { wc -l < "$FAKE_OMP_DIR/calls.log" | tr -d ' '; }

assert_sets() {
    local expected actual
    expected="$(printf '%s\n' "$@")"
    [ "$#" -eq 0 ] && expected=
    actual="$(sets)"
    [ "$actual" = "$expected" ] || fail "omp config set calls differ. Expected:
$expected
Got:
$actual"
}

# Every omp call must have reached the fake, and run from $HOME so no project layer applies.
assert_calls_from_home() {
    [ "$(call_count)" -gt 0 ] || fail "the fake omp was never called"
    local bad
    bad="$(cut -f1 "$FAKE_OMP_DIR/calls.log" | grep -vxF "$HOME" || true)"
    [ -z "$bad" ] || fail "omp ran outside \$HOME: $bad"
}

assert_no_calls() {
    [ "$(call_count)" -eq 0 ] || fail "omp was called: $(cat "$FAKE_OMP_DIR/calls.log")"
}

assert_global() {
    local actual
    actual="$(jq -S -c . "$FAKE_OMP_DIR/global.json")"
    [ "$actual" = "$(printf '%s' "$1" | jq -S -c .)" ] || fail "config.yml state is $actual, expected $1"
}

run_test() {
    test_name="$1"
    local before=$failures
    "$1"
    if [ "$failures" -eq "$before" ]; then
        echo "ok   $1"
    fi
}

[ "$(command -v omp)" = "$root/bin/omp" ] || { echo "omp does not resolve to the fake" >&2; exit 2; }

test_matching_value_is_not_written() {
    new_case '{"todo.backend":"kata"}' <<'EOT'
[bootstrap.settings.omp-config]
"todo.backend" = "kata"
EOT
    m bootstrap settings status --missing omp-config
    assert_rc 0
    m bootstrap settings apply omp-config
    assert_rc 0
    assert_sets
    assert_calls_from_home
    assert_global '{"todo.backend":"kata"}'
}

test_differing_values_are_written() {
    new_case '{"todo.backend":"native","startup.quiet":false,"retry.maxRetries":1,"statusLine.leftSegments":["vim"],"theme.dark":"titanium"}' <<'EOT'
[bootstrap.settings.omp-config]
"todo.backend" = "kata"
"startup.quiet" = true
"retry.maxRetries" = 3
"statusLine.leftSegments" = ["model", "git"]
EOT
    m bootstrap settings status --missing omp-config
    assert_rc 1
    m bootstrap settings apply --dry-run omp-config
    assert_rc 0
    assert_out_has 'would set omp-config: todo.backend "native" -> "kata"'
    assert_out_has 'would set omp-config: startup.quiet false -> true'
    assert_out_has 'would set omp-config: retry.maxRetries 1 -> 3'
    assert_out_has 'would set omp-config: statusLine.leftSegments ["vim"] -> ["model","git"]'
    assert_sets
    m bootstrap settings apply omp-config
    assert_rc 0
    assert_sets \
        'config set -- todo.backend kata' \
        'config set -- startup.quiet true' \
        'config set -- retry.maxRetries 3' \
        'config set -- statusLine.leftSegments ["model","git"]'
    assert_calls_from_home
    m bootstrap settings status --missing omp-config
    assert_rc 0
    # theme.dark is not declared, so it is left alone.
    assert_global '{"todo.backend":"kata","startup.quiet":true,"retry.maxRetries":3,"statusLine.leftSegments":["model","git"],"theme.dark":"titanium"}'
}

# omp's default for these keys is what is declared. config.yml sets neither. The first apply
# pins them in config.yml; after that nothing differs and nothing is written again.
test_declared_default_settles() {
    new_case '{}' <<'EOT'
[bootstrap.settings.omp-config]
"startup.quiet" = false
"retry.maxRetries" = 10
EOT
    m bootstrap settings apply omp-config
    assert_rc 0
    assert_sets 'config set -- startup.quiet false' 'config set -- retry.maxRetries 10'
    assert_global '{"startup.quiet":false,"retry.maxRetries":10}'
    m bootstrap settings status --missing omp-config
    assert_rc 0
    m bootstrap settings apply omp-config
    assert_rc 0
    assert_sets 'config set -- startup.quiet false' 'config set -- retry.maxRetries 10'
    assert_calls_from_home
}

test_awkward_values_round_trip() {
    new_case '{}' <<'EOT'
[bootstrap.settings.omp-config]
"theme.dark" = " padded "
"todo.backend" = '"quoted"'
"theme.light" = ""
"statusLine.rightSegments" = []
"retry.maxRetries" = -2.5
EOT
    m bootstrap settings apply omp-config
    assert_rc 0
    m bootstrap settings status --missing omp-config
    assert_rc 0
    assert_global '{"theme.dark":" padded ","todo.backend":"\"quoted\"","theme.light":"","statusLine.rightSegments":[],"retry.maxRetries":-2.5}'
    assert_calls_from_home
}

test_unknown_key_errors() {
    new_case '{}' <<'EOT'
[bootstrap.settings.omp-config]
"no.such.key" = 1
EOT
    m bootstrap settings apply omp-config
    assert_rc_nonzero
    assert_out_has 'no.such.key'
    assert_sets 'config set -- no.such.key 1'
    assert_global '{}'
}

test_record_entries_merge_and_preserve_undeclared() {
    local defs
    defs="$(jq -c '. + {
        "systemPromptTemplates": {"type":"record","default":{}},
        "edit.modelVariants": {"type":"record","default":{}},
        "retry.fallbackChains": {"type":"record","default":{}}
    }' "$plugin_dir/test/defs.json")"
    new_case '{"systemPromptTemplates":{"existing":"~/keep.md"}}' "$defs" <<'EOT'
[bootstrap.settings.omp-config.systemPromptTemplates]
"gemini-4-hydrogen" = "~/.omp/agent/system-prompt-hydrogen.md"
"gemini-3.8-flash" = "~/.omp/agent/flash.md"

[bootstrap.settings.omp-config."edit.modelVariants"]
"gemini-3.8-flash" = "patch"

[bootstrap.settings.omp-config."retry.fallbackChains"]
"empty-chain" = []
EOT
    m bootstrap settings status --missing omp-config
    assert_rc 1
    m bootstrap settings apply --dry-run omp-config
    assert_rc 0
    assert_out_has 'would set omp-config: systemPromptTemplates.gemini-4-hydrogen'
    assert_sets
    m bootstrap settings apply omp-config
    assert_rc 0
    assert_sets \
        'config set -- systemPromptTemplates {"existing":"~/keep.md","gemini-3.8-flash":"~/.omp/agent/flash.md","gemini-4-hydrogen":"~/.omp/agent/system-prompt-hydrogen.md"}' \
        'config set -- edit.modelVariants {"gemini-3.8-flash":"patch"}' \
        'config set -- retry.fallbackChains {"empty-chain":[]}'
    assert_calls_from_home
    m bootstrap settings status --missing omp-config
    assert_rc 0
    assert_global '{"systemPromptTemplates":{"existing":"~/keep.md","gemini-3.8-flash":"~/.omp/agent/flash.md","gemini-4-hydrogen":"~/.omp/agent/system-prompt-hydrogen.md"},"edit.modelVariants":{"gemini-3.8-flash":"patch"},"retry.fallbackChains":{"empty-chain":[]}}'
    # Second apply is a no-op.
    m bootstrap settings apply omp-config
    assert_rc 0
    assert_sets \
        'config set -- systemPromptTemplates {"existing":"~/keep.md","gemini-3.8-flash":"~/.omp/agent/flash.md","gemini-4-hydrogen":"~/.omp/agent/system-prompt-hydrogen.md"}' \
        'config set -- edit.modelVariants {"gemini-3.8-flash":"patch"}' \
        'config set -- retry.fallbackChains {"empty-chain":[]}'
}

test_record_merge_preserves_untouched_empty_list() {
    local defs
    defs="$(jq -c '. + {
        "retry.fallbackChains": {"type":"record","default":{}}
    }' "$plugin_dir/test/defs.json")"
    new_case '{"retry.fallbackChains":{"keep-empty":[],"other":["old"]}}' "$defs" <<'EOT'
[bootstrap.settings.omp-config."retry.fallbackChains"]
other = ["new"]
EOT
    m bootstrap settings apply omp-config
    assert_rc 0
    assert_sets 'config set -- retry.fallbackChains {"keep-empty":[],"other":["new"]}'
    assert_calls_from_home
    assert_global '{"retry.fallbackChains":{"keep-empty":[],"other":["new"]}}'
}

test_unwritable_values_are_refused() {
    new_case '{"auth.broker.token":"s3cret","modelRoles":{"default":"a"}}' "$(jq -c '. + {
        "modelRoles": {"type":"record","default":{}},
        "images.urls.credentials": {"type":"record","default":{},"credential":true}}' "$plugin_dir/test/defs.json")" < /dev/null
    declare <<'EOT'
"auth.broker.token" = "x"
EOT
    m bootstrap settings status --missing omp-config
    assert_rc_nonzero
    assert_out_has 'auth.broker.token'
    assert_out_has 'credential'
    assert_out_lacks 's3cret'
    declare <<'EOT'
modelRoles = ["x"]
EOT
    m bootstrap settings status --missing omp-config
    assert_rc_nonzero
    assert_out_has 'modelRoles is a record'
    declare <<'EOT'
"images.urls.credentials.example" = "s3cret"
EOT
    m bootstrap settings status --missing omp-config
    assert_rc_nonzero
    assert_out_has 'images.urls.credentials'
    assert_out_has 'credential'
    assert_sets
    assert_calls_from_home
}

test_experimental_off_reports_the_gate() {
    new_case '{}' <<'EOT'
[bootstrap.settings.omp-config]
"todo.backend" = "kata"
EOT
    sed -i '1,3d' "$root/project/mise.toml"
    m bootstrap settings status omp-config
    assert_rc_nonzero
    assert_out_has 'experimental'
    assert_no_calls
}

test_missing_omp_reports_the_plugin_cannot_run() {
    new_case '{}' <<'EOT'
[bootstrap.settings.omp-config]
"todo.backend" = "kata"
EOT
    out="$(cd "$root/project" && PATH="$root/nobin" mise bootstrap settings status omp-config 2>&1)"
    rc=$?
    assert_rc 0
    assert_out_has "omp-config needs 'omp', which was not found"
    out="$(cd "$root/project" && PATH="$root/nobin" mise bootstrap settings status --missing omp-config 2>&1)"
    rc=$?
    assert_rc 1
    assert_no_calls
}

run_test test_matching_value_is_not_written
run_test test_differing_values_are_written
run_test test_declared_default_settles
run_test test_awkward_values_round_trip
run_test test_unknown_key_errors
run_test test_record_entries_merge_and_preserve_undeclared
run_test test_record_merge_preserves_untouched_empty_list
run_test test_unwritable_values_are_refused
run_test test_experimental_off_reports_the_gate
run_test test_missing_omp_reports_the_plugin_cannot_run

if [ "$failures" -ne 0 ]; then
    echo "$failures assertion(s) failed" >&2
    exit 1
fi
echo "all tests passed"

#!/usr/bin/env bash
# What the settings hooks run.
#
#   config.sh read   $KEYS, one per line        → {"key": current value}; an unset key is left out
#   config.sh write  $CHANGES, [{key, to}, …]   → applied by nix-android's engine
#
# Parsing and writing are nix-android's (unmodified, a mise tool); this maps mise's keys to them.
# Only the private space is written here: nix-android reaches the main user alone.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
die() {
  echo "android-config: $*" >&2
  exit 1
}

engine=$(mise where http:nix-android)/engine || die "http:nix-android is not installed; add it to [tools] in mise.toml (see README) and run 'mise install http:nix-android'"
# shellcheck source=/dev/null
source "$engine/read-state.sh"

# One single-quoted remote command: adb joins its arguments with spaces before the phone's shell
# parses them, and would otherwise read the caller's stdin.
sh_() {
  local arg remote=
  for arg in "$@"; do remote+=" '${arg//\'/\'\\\'\'}'"; done
  adb shell "$remote" </dev/null | tr -d '\r'
}

put() { jq -cn --arg k "$1" --argjson v "$2" '{($k): $v}'; }
put_text() { jq -cn --arg k "$1" --arg v "$2" '{($k): $v}'; }
# put_member KEY LINE TEXT: true when TEXT has exactly LINE.
put_member() { if grep -Fqx -- "$2" <<<"$3"; then put "$1" true; else put "$1" false; fi; }

# Apps a user has and can run. No list is a failed read, not a phone with every app off.
declare -A enabled=()
load_enabled() {
  [ -z "${enabled[$1]:-}" ] || return 0
  enabled[$1]=$(sh_ pm list packages -e --user "$1")
  [ -n "${enabled[$1]}" ] || die "cannot read which apps are enabled"
}

# The private space's user id, or nothing on a phone without one. Its name can be changed, its type not.
private_user() {
  local users
  users=$(sh_ cmd user list -v)
  [[ $users == *"id=0,"* ]] || die "cannot read the phone's users"
  sed -n 's/.*id=\([0-9]*\),.*type=profile\.PRIVATE,.*/\1/p' <<<"$users"
}

# Refuse to switch off what USER needs to stay usable; Android would let adb do it.
refuse_in_use() {
  local user=$1 pkg=$2 role
  for role in HOME DIALER SMS; do
    [ "$(sh_ cmd role get-role-holders --user "$user" "android.app.role.$role")" != "$pkg" ] \
      || die "$pkg is the ${role,,} app of user $user; choose another one before switching it off"
  done
  [[ $(sh_ settings get --user "$user" secure default_input_method) != "$pkg/"* ]] \
    || die "$pkg is the keyboard of user $user; choose another one before switching it off"
}

declare -A dumps=()
load_dump() { [ -n "${dumps[$1]+x}" ] || dumps[$1]=$(sh_ dumpsys package "$1"); }

read_key() {
  local key=$1 family=${1%%.*} rest=${1#*.} pkg item out
  pkg=${rest%%/*} item=${rest#*/}
  case $key in
    settings.global.?* | settings.secure.?* | settings.system.?*)
      out=$(sh_ settings get --user 0 "${rest%%.*}" "${rest#*.}")
      # Android stores text; a plain number comes back as one, as the config writes it.
      [ "$out" = null ] || jq -cn --arg k "$key" --arg v "$out" \
        '{($k): ($v | if test("^-?(0|[1-9][0-9]*)([.][0-9]+)?$") then tonumber else . end)}'
      ;;
    dark_mode)
      case $(sh_ cmd uimode night) in
        *yes) put "$key" true ;;
        *no) put "$key" false ;;
      esac
      ;;
    data_saver)
      case $(sh_ cmd netpolicy get restrict-background) in
        *enabled) put "$key" true ;;
        *disabled) put "$key" false ;;
      esac
      ;;
    do_not_disturb)
      out=$(sh_ settings get --user 0 global zen_mode | zen_mode_name) || die "cannot read Do Not Disturb"
      put_text "$key" "$out"
      ;;
    roles.browser | roles.sms | roles.dialer | roles.home)
      out=$(sh_ cmd role get-role-holders --user 0 "android.app.role.${rest^^}")
      [ -z "$out" ] || put_text "$key" "$out"
      ;;
    default_input_method)
      out=$(sh_ settings get --user 0 secure default_input_method)
      [ "$out" = null ] || put_text "$key" "$out"
      ;;
    input_methods.?*/?*) put_member "$key" "$rest" "$(sh_ ime list -s --user 0)" ;;
    permissions.?*/?*)
      load_dump "$pkg"
      out=$({ permission_user_block 0 || true; } <<<"${dumps[$pkg]}")
      out+=$'\n'$(install_permission_block <<<"${dumps[$pkg]}")
      out=$(grep -F -m1 "  $item: granted=" <<<"$out" || true)
      case $out in
        *granted=true*) put "$key" true ;;
        *granted=false*) put "$key" false ;;
      esac
      ;;
    app_ops.?*/?*)
      out=$(sh_ appops get --user 0 "$pkg" "$item" 2>/dev/null | appop_mode_from_output "$item") || return 0
      put_text "$key" "$out"
      ;;
    battery_exempt.?*)
      if [[ $(sh_ cmd deviceidle whitelist) == *",$rest,"* ]]; then put "$key" true; else put "$key" false; fi
      ;;
    apps.?*/enabled)
      load_enabled 0
      put_member "$key" "package:$pkg" "${enabled[0]}"
      ;;
    private-space.?*/enabled)
      [ -n "${private+x}" ] || private=$(private_user)
      if [ -n "$private" ]; then
        load_enabled "$private"
        put_member "$key" "package:$pkg" "${enabled[$private]}"
      else
        put "$key" false # no private space, so nothing is on in it
      fi
      ;;
    suspended.?*)
      load_dump "$rest"
      if has_shell_suspension_in_dump 0 <<<"${dumps[$rest]}"; then put "$key" true; else put "$key" false; fi
      ;;
    locales.?*)
      out=$(sh_ cmd locale get-app-locales "$rest" --user 0)
      [[ $out == *" are ["*"]" ]] || return 0
      out=${out##*[}
      put_text "$key" "${out%]}"
      ;;
    app_links.?*/?*) put_member "$key" "$item" "$(sh_ pm get-app-links --user 0 "$pkg" | app_link_selected_domains)" ;;
    *) die "unknown key $family${rest:+ ($key)}; the README lists them" ;;
  esac
}

read_keys() {
  local key
  adb get-state >/dev/null # an unreachable phone is an error, not a phone with nothing set
  while read -r key; do read_key "$key"; done <<<"$KEYS" | jq -s 'add // {}'
}

write_changes() {
  local manifest abi pkg user out failed='' main=() private=()
  abi=$(sh_ getprop ro.product.cpu.abi)
  manifest=$(mktemp)
  # shellcheck disable=SC2064  # expand now: the variable is local
  trap "rm -f '$manifest'" EXIT
  jq --arg abi "$abi" -f "$root/bin/manifest.jq" <<<"$CHANGES" >"$manifest"
  # Every refusal comes before the first write.
  mapfile -t main < <(jq -r '.android.disabled[]' "$manifest")
  mapfile -t private < <(jq -r '.[] | .key | select(startswith("private-space.")) | ltrimstr("private-space.") | split("/")[0]' <<<"$CHANGES")
  for pkg in "${main[@]}"; do refuse_in_use 0 "$pkg"; done
  if [ "${#private[@]}" -gt 0 ]; then
    user=$(private_user)
    [ -n "$user" ] || die "this phone has no private space"
    for pkg in "${private[@]}"; do refuse_in_use "$user" "$pkg"; done
  fi
  if jq -e 'any(.[]; .key | startswith("private-space.") | not)' <<<"$CHANGES" >/dev/null; then
    "$engine/converge.sh" "$manifest" --apply
  fi
  for pkg in "${private[@]}"; do
    out=$(sh_ pm disable-user --user "$user" "$pkg" 2>&1) || {
      echo "android-config: Android refused to switch off $pkg in the private space: $out" >&2
      failed=1
    }
  done
  [ -z "$failed" ]
}

case ${1:-} in
  read) read_keys ;;
  write) write_changes ;;
  *) die "usage: config.sh read | write" ;;
esac

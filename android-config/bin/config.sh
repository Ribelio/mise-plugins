#!/usr/bin/env bash
# What the settings hooks run.
#
#   config.sh read   $KEYS, one per line, and $DECLARED, {"key": declared value}
#                                               → {"key": current value}; an unset key is left out
#   config.sh write  $CHANGES, [{key, to}, …]   → applied by nix-android's engine
#
# An app's key ends in a name the user picked and its value is the package. When the app is as its
# table says, `read` returns that package, so mise sees no change.
# Parsing and writing are nix-android's (unmodified, a mise tool); this maps mise's keys to them.
# Two things are written here: the private space, as nix-android reaches the main user alone, and
# switching an app on, which it never does.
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

# An unreachable phone is an error, not a phone with nothing set.
reach_phone() {
  local out
  out=$(adb get-state 2>&1 >/dev/null) && return
  out=${out##*error: }
  die "no answer from the phone: ${out%%$'\n'*}
Is it plugged in with USB debugging on, or connected over wireless debugging? \`adb devices\` must list it as \"device\"; when it says \"unauthorized\", accept the prompt on the phone."
}

put_text() { jq -cn --arg k "$1" --arg v "$2" '{($k): $v}'; }

# is_on USER PACKAGE: the user has the app and can run it. No list is a failed read, not a phone with
# every app off.
declare -A enabled=()
is_on() {
  if [ -z "${enabled[$1]:-}" ]; then
    enabled[$1]=$(sh_ pm list packages -e --user "$1") || enabled[$1]=
    [ -n "${enabled[$1]}" ] || die "cannot read which apps are enabled"
  fi
  grep -Fqx -- "package:$2" <<<"${enabled[$1]}"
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

# read_key KEY INFO: INFO is the package of an app's key, and the type of any other's declared value.
read_key() {
  local key=$1 pkg=$2 rest=${1#*.} out
  case $key in
    settings.global.?* | settings.secure.?* | settings.system.?*)
      out=$(sh_ settings get --user 0 "${rest%%.*}" "${rest#*.}")
      # Android stores text; it comes back as the config writes it: true for 1, a number, or text.
      [ "$out" = null ] || jq -cn --arg k "$key" --arg v "$out" --arg type "$2" \
        '{($k): ($v | if $type == "boolean" and (. == "1" or . == "0") then . == "1"
          elif $type != "string" and test("^-?(0|[1-9][0-9]*)([.][0-9]+)?$") then tonumber else . end)}'
      ;;
    roles.browser | roles.sms | roles.dialer | roles.home)
      out=$(sh_ cmd role get-role-holders --user 0 "android.app.role.${rest^^}")
      [ -z "$out" ] || put_text "$key" "$out"
      ;;
    permissions.?*.?*)
      load_dump "$pkg"
      out=$({ permission_user_block 0 || true; } <<<"${dumps[$pkg]}")
      out+=$'\n'$(install_permission_block <<<"${dumps[$pkg]}")
      out=$(grep -F -m1 "  android.permission.${rest%%.*}: granted=" <<<"$out" || true)
      case $out in
        *granted=true*) put_text "$key" "$pkg" ;;
        *granted=false*) put_text "$key" "not granted" ;;
      esac
      ;;
    off.?*)
      if is_on 0 "$pkg"; then put_text "$key" on; else put_text "$key" "$pkg"; fi
      ;;
    keep-on.?*)
      if is_on 0 "$pkg"; then put_text "$key" "$pkg"; else put_text "$key" off; fi
      ;;
    private-space-off.?*)
      [ -n "${private+x}" ] || private=$(private_user)
      # no private space, so nothing is on in it
      if [ -n "$private" ] && is_on "$private" "$pkg"; then put_text "$key" on; else put_text "$key" "$pkg"; fi
      ;;
    *) die "unknown key $key; the README lists them" ;;
  esac
}

read_keys() {
  local entries key pkg
  # Each key with its INFO for read_key.
  entries=$(jq -r --arg keys "$KEYS" '. as $declared | $keys / "\n"
    | (map(select(startswith("off."))) | map({($declared[.] | tostring): .}) | add) as $off
    | (.[] | select(startswith("keep-on.")) | . as $key | $off[$declared[$key] | tostring] // empty
        | error("\(.) and \($key) are the same app, \($declared[$key]); keep one")),
      .[]
    | if test("^(off|keep-on|private-space-off|permissions[.][^.]+)[.].") then
        . as $key | $declared[$key]
        | if type == "string" and test("^[A-Za-z0-9_]+([.][A-Za-z0-9_]+)+$") then "\($key)\t\(.)"
          else error("\($key) must be a package, such as \"com.google.android.gm\"") end
      else "\(.)\t\($declared[.] | type)" end' <<<"$DECLARED")
  reach_phone
  while IFS=$'\t' read -r key pkg; do read_key "$key" "$pkg"; done <<<"$entries" | jq -s 'add // {}'
}

# switch enable|disable-user USER PACKAGE: false, with Android's own words, when it refuses.
switch() {
  local out
  out=$(sh_ pm "$1" --user "$2" "$3" 2>&1) || {
    echo "android-config: Android refused to ${1%-user} $3 for user $2: $out" >&2
    return 1
  }
}

write_changes() {
  local manifest abi pkg user have failed='' main=() keep=() private=()
  abi=$(sh_ getprop ro.product.cpu.abi)
  manifest=$(mktemp)
  # shellcheck disable=SC2064  # expand now: the variable is local
  trap "rm -f '$manifest'" EXIT
  jq --arg abi "$abi" -f "$root/bin/manifest.jq" <<<"$CHANGES" >"$manifest"
  # Every refusal comes before the first write.
  mapfile -t main < <(jq -r '.android.disabled[]' "$manifest")
  mapfile -t private < <(jq -r '.[] | select(.key | startswith("private-space-off.")) | .to' <<<"$CHANGES")
  mapfile -t keep < <(jq -r '.[] | select(.key | startswith("keep-on.")) | .to' <<<"$CHANGES")
  for pkg in "${main[@]}"; do refuse_in_use 0 "$pkg"; done
  if [ "${#keep[@]}" -gt 0 ]; then
    have=$(sh_ pm list packages --user 0)
    for pkg in "${keep[@]}"; do
      grep -Fqx -- "package:$pkg" <<<"$have" \
        || die "$pkg must stay on, but it is not installed. If it came with the phone: adb shell pm install-existing --user 0 $pkg"
    done
  fi
  if [ "${#private[@]}" -gt 0 ]; then
    user=$(private_user)
    [ -n "$user" ] || die "this phone has no private space"
    for pkg in "${private[@]}"; do refuse_in_use "$user" "$pkg"; done
  fi
  if jq -e 'any(.[]; .key | test("^(keep-on|private-space-off)[.]") | not)' <<<"$CHANGES" >/dev/null; then
    "$engine/converge.sh" "$manifest" --apply
  fi
  for pkg in "${keep[@]}"; do switch enable 0 "$pkg" || failed=1; done
  for pkg in "${private[@]}"; do switch disable-user "$user" "$pkg" || failed=1; done
  [ -z "$failed" ]
}

case ${1:-} in
  read) read_keys ;;
  write) write_changes ;;
  *) die "usage: config.sh read | write" ;;
esac

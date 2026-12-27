#!/usr/bin/env bash
# What the package hooks run; `lock` also works by hand, with no phone attached.
#
#   apps.sh list [ENTRY…]                         the phone's packages and versionCodes
#   apps.sh ensure [--dry-run] [--update] ENTRY…  bring each app up to its locked version
#   apps.sh lock ABI ENTRY…                       pin each app at the newest release of its source
#
# An ENTRY is PKG=SOURCE, as in mise.toml's "android:PKG" = "SOURCE". SOURCE is one of
#   fdroid                          F-Droid
#   github:OWNER/REPO[#PATTERN]     GitHub releases
#   gitea:HOST/OWNER/REPO[#PATTERN] Gitea or Forgejo releases, such as codeberg.org
# PATTERN is a glob for the release file's name, for when nix-android's own pick is not the one.
# A bare PKG takes the source mise.toml declares, and is refused when it declares none.
#
# Pinning and installing are nix-android's (unmodified, a mise tool); this adds the download
# step Nix does there.
set -euo pipefail
shopt -s extglob

die() {
  echo "android: $*" >&2
  exit 1
}

vendor=$(mise where http:nix-android) || die "http:nix-android is not installed; add it to [tools] in mise.toml (see README) and run 'mise install http:nix-android'"

reach_phone() {
  local out
  out=$(adb get-state 2>&1 >/dev/null) && return
  out=${out##*error: }
  die "no answer from the phone: ${out%%$'\n'*}
Is it plugged in with USB debugging on, or connected over wireless debugging? \`adb devices\` must list it as \"device\"; when it says \"unauthorized\", accept the prompt on the phone."
}

# Print PKG's name: the comment after its line in the loaded mise files, or PKG.
label() {
  local name
  name=$(mise config ls --json | jq -r '.[].path' | xargs -d '\n' \
    sed -nE "s/^[[:space:]]*\"android:${1//./\\.}\"[[:space:]]*=.*[\"}][[:space:]]*#[[:space:]]*(.*[^[:space:]])[[:space:]]*\$/\1/p")
  name=${name%%$'\n'*}
  echo "${name:-$1}"
}

# Print the change to PKG: `install NAME VERSION`, or `upgrade NAME OLD → NEW` when the phone HAS a
# versionCode. An app that names no version shows its versionCode.
describe() {
  local pkg=$1 entry=$2 have=$3 name new code old
  name=$(label "$pkg")
  code=$(jq -r .versionCode <<<"$entry")
  new=$(jq -r '.versionName // empty' <<<"$entry")
  if [ -z "$have" ]; then
    echo "install $name ${new:-build $code}"
    return
  fi
  old=$(adb shell dumpsys package "$pkg" </dev/null | tr -d '\r' | awk '!n && sub(/^ *versionName=/, "") { print; n = 1 }')
  if [ -z "$old" ] || [ -z "$new" ] || [ "$old" = "$new" ]; then
    old="${old:+$old }build $have" new="${new:+$new }build $code"
  fi
  echo "upgrade $name $old → $new"
}

# Print the SHA-256 of each signing certificate of the installed PKG, or nothing when it cannot be
# read. They come from its APK's signing block, some kilobytes before the zip's central directory:
# copying whole APKs takes minutes. A key that was rotated has several.
# https://source.android.com/docs/security/features/apksigning/v2#apk-signing-block
installed_signers() {
  local hex at=0 len cert
  # shellcheck disable=SC2016  # for the phone's shell
  hex=$(adb shell 'f=$(pm path --user 0 '"$1"' | sed -n "1s/^package://p"); s=$(stat -c %s "$f") || exit 1
    dir=$(tail -c 6 "$f" | head -c 4 | od -An -tu4); from=$((s - dir))
    [ "$(tail -c $((from + 16)) "$f" | head -c 16)" = "APK Sig Block 42" ] || exit 1
    n=$(tail -c $((from + 24)) "$f" | head -c 8 | od -An -tu8)
    tail -c $((from + n)) "$f" | head -c $((n - 24)) | od -An -v -tx1' </dev/null 2>/dev/null | tr -d ' \r\n') || return 0
  # le32 OFFSET: the little-endian number there. Offsets count hex digits.
  le32() { local h=${hex:$1:8}; echo $((16#${h:6:2}${h:4:2}${h:2:2}${h:0:2})); }
  while [ "$at" -lt "${#hex}" ]; do
    len=$(le32 "$at")
    case ${hex:at+16:8} in
      1a870971 | c06853f0 | 61ad931b) # signature schemes v2, v3 and v3.1
        # past the lengths of the signers, the first one and its signed data; then past the digests
        cert=$((at + 48)) cert=$((cert + 16 + 2 * $(le32 "$cert")))
        printf '%s' "${hex:cert+8:2*$(le32 "$cert")}" | sed 's/../\\x&/g' | xargs -0 printf '%b' | sha256sum | cut -d' ' -f1
        ;;
    esac
    at=$((at + 16 + 2 * len))
  done
}

# Say so when Android will refuse to upgrade PKG, because its pin is signed with another key.
check_signer() {
  local pinned signers
  pinned=$(jq -r '.signerSha256 // [] | .[]' <<<"$2")
  [ -n "$pinned" ] || return 0
  signers=$(installed_signers "$1")
  if [ -z "$signers" ]; then
    echo "  its signing key on the phone could not be read, so Android may refuse this upgrade"
  elif ! grep -Fxqi -f <(echo "$pinned") <<<"$signers"; then
    echo "  Android will refuse this: the copy on the phone has another signing key. Uninstalling it first would delete its data"
  fi
}

# Print the source that the loaded mise files, highest precedence first, declare for PKG.
# mise passes none for an app named on the command line.
declared() {
  local key="bootstrap.packages.\"android:$1\"" file files
  mapfile -t files < <(mise config ls --json | jq -r '.[].path')
  for file in "${files[@]}"; do
    mise config get -f "$file" "$key.version" 2>/dev/null && return
    mise config get -f "$file" "$key" 2>/dev/null && return
  done
  return 1
}

# Print every ENTRY as PKG=SOURCE, or refuse them all.
resolve() {
  local entry pkg from failed=''
  for entry in "$@"; do
    pkg=${entry%%=*} from=${entry#*=}
    if [[ ! $pkg =~ ^[A-Za-z0-9_.]+$ ]]; then
      echo "android: $entry: name an app by its package id alone; its source is its value in mise.toml" >&2
      failed=1
      continue
    fi
    if [ "$entry" = "$pkg" ] && ! from=$(declared "$pkg"); then
      echo "android: $pkg is not declared in [bootstrap.packages]; add \"android:$pkg\" = \"SOURCE\" first" >&2
      failed=1
      continue
    fi
    case $from in
      fdroid | github:+([!/#])/+([!/#])?('#'?*) | gitea:+([!/#])/+([!/#])/+([!/#])?('#'?*)) echo "$pkg=$from" ;;
      *)
        echo "android: cannot read the source of $pkg, \"$from\"; write \"fdroid\", \"github:OWNER/REPO\" or \"gitea:HOST/OWNER/REPO\", the last two with an optional #PATTERN" >&2
        failed=1
        ;;
    esac
  done
  [ -z "$failed" ]
}

list() {
  local entry known=()
  # Only a source can be wrong here: whether a bare app is on the phone needs none.
  for entry in "$@"; do
    [[ $entry =~ ^[A-Za-z0-9_.]+$ ]] || known+=("$entry")
  done
  resolve "${known[@]}" >/dev/null || exit 1
  reach_phone
  adb shell pm list packages --show-versioncode --user 0 </dev/null | tr -d '\r'
}

# update-lock.sh leaves a temporary file behind on success, so it gets its own TMPDIR.
pin() (
  tmp=$(mktemp -d) || exit 1
  trap 'rm -rf "$tmp"' EXIT
  TMPDIR=$tmp "$vendor/scripts/update-lock.sh" --lock "$ANDROID_APPS_LOCK" --abi "$1" "${@:2}"
)

# Print a release API's JSON, signed in to GitHub as mise is: 60 anonymous requests an hour run out.
release() {
  local token=''
  [[ $1 != https://api.github.com/* ]] || token=$(mise token github --raw 2>/dev/null || true)
  curl --proto '=https' --tlsv1.2 -fsS --max-time 60 \
    -H @<([ -z "$token" ] || printf 'Authorization: Bearer %s\n' "$token") "$1"
}

# Print the URL of the only file in RELEASE whose name matches the glob PATTERN.
matching_asset() {
  local pattern=$1 release=$2 name url urls=()
  while IFS=$'\t' read -r name url; do
    # shellcheck disable=SC2053  # a glob on purpose
    [[ $name != $pattern ]] || urls+=("$url")
  done < <(jq -r '.assets[] | [.name, .browser_download_url] | @tsv' <<<"$release")
  [ "${#urls[@]}" = 1 ] || return 1
  echo "${urls[0]}"
}

lock() {
  local abi=$1 tool entries entry pkg from pattern repo api release asset source failed=0
  shift
  entries=$(resolve "$@") || exit 1
  mapfile -t entries <<<"$entries"
  # update-lock.sh hides a missing inspector behind "no release asset matched".
  for tool in aapt2 apksigner jarsigner keytool unzip; do
    command -v "$tool" >/dev/null || die "$tool is not on PATH; declare android-sdk and java in [tools] (see README)"
  done
  for entry in "${entries[@]}"; do
    pkg=${entry%%=*} from=${entry#*=} pattern='' api=''
    if [[ $from == *'#'* ]]; then
      pattern=${from#*#} from=${from%%#*}
    fi
    repo=${from#*:}
    case $from in
      fdroid) source=("$pkg") ;;
      github:*)
        api=https://api.github.com/repos/$repo/releases/latest
        source=(--github "$pkg=$repo")
        ;;
      gitea:*)
        api=https://${repo%%/*}/api/v1/repos/${repo#*/}/releases/latest
        source=(--gitea "$pkg=$repo")
        ;;
    esac
    if [ -n "$api" ]; then
      release=$(release "$api") || {
        echo "android: could not read the newest release of $pkg" >&2
        failed=1
        continue
      }
      if [ -n "$pattern" ]; then
        asset=$(matching_asset "$pattern" "$release") || {
          echo "android: $pkg: '$pattern' must match exactly one file of the newest release:" >&2
          jq -r '.assets[].name | select(test("[.](apk|tar[.]gz)$")) | "  " + .' <<<"$release" >&2
          failed=1
          continue
        }
        # A release file does not change, so a pin on this URL is current.
        [ "$(jq -r --arg p "$pkg" '.packages[$p].url' "$ANDROID_APPS_LOCK" 2>/dev/null)" != "$asset" ] || continue
        source=(--url "$pkg=$asset")
      elif jq -e 'any(.assets[].name; test("arm-?32.*[.]apk$"; "i"))' <<<"$release" >/dev/null; then
        # nix-android takes a name it reads no CPU from for a universal build, and "arm32" is one.
        echo "android: $pkg: its files say arm32, which nix-android would install on any phone; add #PATTERN to pick one:" >&2
        jq -r '.assets[].name | select(endswith(".apk")) | "  " + .' <<<"$release" >&2
        failed=1
        continue
      fi
    fi
    pin "$abi" "${source[@]}" || {
      echo "android: could not pin $pkg" >&2
      failed=1
    }
  done
  return "$failed"
}

# Print the path of a lock entry's APK, downloading it unless a verified copy is cached.
fetch() {
  local entry=$1 cache=${XDG_CACHE_HOME:-$HOME/.cache}/mise-android sha member file url
  sha=$(jq -r .sha256 <<<"$entry")
  member=$(jq -r '.apkPath // empty' <<<"$entry")
  file=$cache/$sha${member:+.tar.gz}
  [ -n "$member" ] || file+=.apk
  mkdir -p "$cache"
  if ! sha256sum --check --status <<<"$sha  $file" 2>/dev/null; then
    while read -r url; do
      curl --proto '=https' --tlsv1.2 -fsSL --max-time 900 -o "$file.part" "$url" || continue
      sha256sum --check --status <<<"$sha  $file.part" || {
        echo "android: $url does not match its locked sha256" >&2
        continue
      }
      mv "$file.part" "$file"
      break
    done < <(jq -r '.url, (.mirrors // [])[]' <<<"$entry")
    rm -f "$file.part"
    [ -f "$file" ] && sha256sum --check --status <<<"$sha  $file" || return 1
  fi
  if [ -n "$member" ]; then
    tar -xzOf "$file" -- "$member" >"$cache/$sha.apk"
    file=$cache/$sha.apk
  fi
  echo "$file"
}

ensure() {
  local dry_run='' update='' entries pkg entry have apk apps='[]' installed manifest
  while [[ ${1:-} == --* ]]; do
    case $1 in
      --dry-run) dry_run=1 ;;
      --update) update=1 ;;
      *) die "unknown flag $1" ;;
    esac
    shift
  done
  entries=$(resolve "$@") || exit 1
  mapfile -t entries <<<"$entries"
  if [ -n "$update" ] && [ -z "$dry_run" ]; then
    reach_phone
    lock "$(adb shell getprop ro.product.cpu.abi </dev/null | tr -d '\r')" "${entries[@]}" \
      || echo "android: continuing with the pins already in $ANDROID_APPS_LOCK" >&2
  fi
  [ -f "$ANDROID_APPS_LOCK" ] || die "no lock at $ANDROID_APPS_LOCK; apply with --update to write it"
  installed=$(list)
  for pkg in "${entries[@]%%=*}"; do
    entry=$(jq -ce --arg p "$pkg" '.packages[$p] // empty' "$ANDROID_APPS_LOCK") \
      || die "$pkg is not in $ANDROID_APPS_LOCK; apply with --update to pin it"
    have=$(sed -n "s/^package:${pkg//./\\.} versionCode:\([0-9]*\).*/\1/p" <<<"$installed")
    [ -z "$have" ] || [ "$have" -lt "$(jq .versionCode <<<"$entry")" ] || continue
    describe "$pkg" "$entry" "$have"
    if [ -n "$dry_run" ]; then
      [ -z "$have" ] || check_signer "$pkg" "$entry"
      continue
    fi
    apk=$(fetch "$entry") || die "could not download $pkg"
    apps=$(jq -c --arg p "$pkg" --arg apk "$apk" --arg inst "${ANDROID_INSTALLER:-}" --argjson e "$entry" \
      '. + [{package: $p, versionCode: $e.versionCode, apk: $apk,
             installer: (if $inst == "" then null else $inst end)}]' <<<"$apps")
  done
  [ "$apps" != '[]' ] || return 0

  manifest=$(mktemp)
  # shellcheck disable=SC2064  # expand now: the variable is local
  trap "rm -f '$manifest'" EXIT
  jq -n --argjson apps "$apps" --arg abi "$(jq -r .abi "$ANDROID_APPS_LOCK")" '{
    manifestVersion: 6,
    device: {name: "phone", user: 0, abi: $abi},
    apps: {managed: $apps, play: [], attended: [], cleanup: "none", reown: false},
    android: {appLinks: {}, appOps: {}, darkMode: null, dataSaver: {enabled: null},
      deviceidleExempt: [], deviceidleUnexempt: [], disabled: [], doNotDisturb: {mode: null},
      inputMethod: {default: null, enabled: [], disabled: []}, locales: {}, permissions: {},
      roles: {}, settings: {global: {}, secure: {}, system: {}}, suspended: [], unsuspended: []}
  }' >"$manifest"
  # Without the lines that `describe` printed already.
  "$vendor/engine/converge.sh" "$manifest" --apply | sed -E '/^(install|upgrade)  |^installing .*[.]{3}$/d'
}

command=${1:-}
[ $# -eq 0 ] || shift
case $command in
  list) list "$@" ;;
  lock | ensure)
    : "${ANDROID_APPS_LOCK:?set it to the absolute path of the app lock file}"
    [ $# -gt 0 ] || die "$command needs an entry"
    "$command" "$@"
    ;;
  *) die "usage: apps.sh list [ENTRY…] | ensure [--dry-run] [--update] ENTRY… | lock ABI ENTRY…" ;;
esac

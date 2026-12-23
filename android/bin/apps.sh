#!/usr/bin/env bash
# What the package hooks run; `lock` also works by hand, with no phone attached.
#
#   apps.sh list                                the phone's packages and versionCodes
#   apps.sh ensure [--dry-run] [--update] PKG…  bring each PKG up to its locked version
#   apps.sh lock ABI PKG…                       pin each PKG at the newest release of its source
#
# Pinning and installing are nix-android's (unmodified, a mise tool); this adds the download
# step Nix does there, and reads each app's source from an Obtainium export.
set -euo pipefail

die() {
  echo "android: $*" >&2
  exit 1
}

# mise gives a package hook the process environment, not the project's [env].
project_env=$(mise env -s bash)
eval "$project_env"
vendor=$(mise where http:nix-android) || die "http:nix-android is not installed; add it to [tools] in mise.toml (see README) and run 'mise install http:nix-android'"

list() { adb shell pm list packages --show-versioncode --user 0 </dev/null | tr -d '\r'; }

pin() { "$vendor/scripts/update-lock.sh" --lock "$ANDROID_APPS_LOCK" --abi "$1" "${@:2}"; }

# Print a release API's JSON, signed in to GitHub as mise is: 60 anonymous requests an hour run out.
release() {
  local token=''
  [[ $1 != https://api.github.com/* ]] || token=$(mise token github --raw 2>/dev/null || true)
  curl --proto '=https' --tlsv1.2 -fsS --max-time 60 \
    -H @<([ -z "$token" ] || printf 'Authorization: Bearer %s\n' "$token") "$1"
}

# Print the URL of the RELEASE file that matches the one Obtainium chose for APP: the same name
# apart from versions and commit hashes. The variant matters: Flutter apps give each CPU's build
# its own versionCode, so a pin on another variant cannot be compared with the phone's.
chosen_asset() {
  local app=$1 release=$2
  jq -er --argjson app "$app" '
    def shape: gsub("[0-9]+([._][0-9]+)+"; "#") | gsub("vc[0-9]+"; "vc#") | gsub("-[0-9a-f]{7,}(?=[-.])"; "-#");
    ($app.apkUrls | if type == "string" then fromjson else . end)[$app.preferredApkIndex // 0][0] as $chosen
    | [.assets[] | select((.name | shape) == ($chosen | shape))]
    | if length == 1 then .[0].browser_download_url else empty end' <<<"$release"
}

lock() {
  local abi=$1 tool pkg app url repo api release asset source failed=0
  shift
  : "${ANDROID_OBTAINIUM_EXPORT:?set it to an Obtainium export, which says where each app comes from}"
  # update-lock.sh hides a missing inspector behind "no release asset matched".
  for tool in aapt2 apksigner jarsigner keytool unzip; do
    command -v "$tool" >/dev/null || die "$tool is not on PATH (Android build-tools and a JDK have them)"
  done
  for pkg in "$@"; do
    app=$(jq -c --arg p "$pkg" '.apps[] | select(.id == $p)' "$ANDROID_OBTAINIUM_EXPORT")
    url=$(jq -r '.url | rtrimstr("/")' <<<"${app:-null}" 2>/dev/null || true)
    api=
    case $url in
      https://f-droid.org/*) source=("$pkg") ;;
      https://github.com/*/*)
        repo=${url#https://github.com/}
        api=https://api.github.com/repos/$repo/releases/latest
        source=(--github "$pkg=$repo")
        ;;
      https://codeberg.org/*/*)
        repo=${url#https://codeberg.org/}
        api=https://codeberg.org/api/v1/repos/$repo/releases/latest
        source=(--gitea "$pkg=codeberg.org/$repo")
        ;;
      *)
        echo "android: no source this can pin for $pkg (${url:-not in the Obtainium export})" >&2
        failed=1
        continue
        ;;
    esac
    if [ -n "$api" ]; then
      release=$(release "$api") || {
        echo "android: could not read the newest release of $pkg" >&2
        failed=1
        continue
      }
      if asset=$(chosen_asset "$app" "$release"); then
        # A release file does not change, so a pin on this URL is current.
        [ "$(jq -r --arg p "$pkg" '.packages[$p].url' "$ANDROID_APPS_LOCK" 2>/dev/null)" != "$asset" ] || continue
        source=(--url "$pkg=$asset")
      else
        echo "android: $pkg: no single file matches the one Obtainium chose; guessing by name, check its url in the lock" >&2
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
  local dry_run='' update='' pkg entry have apk apps='[]' installed manifest
  while [[ ${1:-} == --* ]]; do
    case $1 in
      --dry-run) dry_run=1 ;;
      --update) update=1 ;;
      *) die "unknown flag $1" ;;
    esac
    shift
  done
  if [ -n "$update" ] && [ -z "$dry_run" ]; then
    lock "$(adb shell getprop ro.product.cpu.abi </dev/null | tr -d '\r')" "$@" \
      || echo "android: continuing with the pins already in $ANDROID_APPS_LOCK" >&2
  fi
  [ -f "$ANDROID_APPS_LOCK" ] || die "no lock at $ANDROID_APPS_LOCK; apply with --update to write it"
  installed=$(list)
  for pkg in "$@"; do
    entry=$(jq -ce --arg p "$pkg" '.packages[$p] // empty' "$ANDROID_APPS_LOCK") \
      || die "$pkg is not in $ANDROID_APPS_LOCK; apply with --update to pin it"
    have=$(sed -n "s/^package:${pkg//./\\.} versionCode:\([0-9]*\).*/\1/p" <<<"$installed")
    [ -z "$have" ] || [ "$have" -lt "$(jq .versionCode <<<"$entry")" ] || continue
    if [ -n "$dry_run" ]; then
      apk=/not-downloaded
    else
      apk=$(fetch "$entry") || die "could not download $pkg"
    fi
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
  if [ -n "$dry_run" ]; then
    "$vendor/engine/converge.sh" "$manifest" || [ $? -eq 3 ] # 3: changes pending
  else
    "$vendor/engine/converge.sh" "$manifest" --apply
  fi
}

command=${1:-}
[ $# -eq 0 ] || shift
case $command in
  list) list ;;
  lock | ensure)
    : "${ANDROID_APPS_LOCK:?set it to the absolute path of the app lock file}"
    [ $# -gt 0 ] || die "$command needs a package"
    "$command" "$@"
    ;;
  *) die "usage: apps.sh list | ensure [--dry-run] [--update] PKG… | lock ABI PKG…" ;;
esac

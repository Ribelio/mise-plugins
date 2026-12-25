#!/usr/bin/env bash
# What the package hooks run; `lock` also works by hand, with no phone attached.
#
#   apps.sh list                                  the phone's packages and versionCodes
#   apps.sh ensure [--dry-run] [--update] ENTRY…  bring each app up to its locked version
#   apps.sh lock ABI ENTRY…                       pin each app at the newest release of its source
#
# An ENTRY is the name after "android:" in mise.toml:
#   PKG                                 from F-Droid
#   PKG@github:OWNER/REPO[#PATTERN]     from GitHub releases
#   PKG@gitea:HOST/OWNER/REPO[#PATTERN] from Gitea or Forgejo releases, such as codeberg.org
# PATTERN is a glob for the release file's name, for when nix-android's own pick is not the one.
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

list() { adb shell pm list packages --show-versioncode --user 0 </dev/null | tr -d '\r'; }

pin() { "$vendor/scripts/update-lock.sh" --lock "$ANDROID_APPS_LOCK" --abi "$1" "${@:2}"; }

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
  local abi=$1 tool entry pkg from pattern repo api release asset source failed=0
  shift
  # update-lock.sh hides a missing inspector behind "no release asset matched".
  for tool in aapt2 apksigner jarsigner keytool unzip; do
    command -v "$tool" >/dev/null || die "$tool is not on PATH; declare android-sdk and java in [tools] (see README)"
  done
  for entry in "$@"; do
    pkg=${entry%%[@#]*} from=${entry#"${entry%%[@#]*}"} pattern='' api=''
    if [[ $from == @*'#'?* ]]; then
      pattern=${from#*#} from=${from%%#*}
    fi
    case $from in
      '') source=("$pkg") ;;
      @github:+([!/#])/+([!/#]))
        repo=${from#@github:}
        api=https://api.github.com/repos/$repo/releases/latest
        source=(--github "$pkg=$repo")
        ;;
      @gitea:+([!/#])/+([!/#])/+([!/#]))
        repo=${from#@gitea:}
        api=https://${repo%%/*}/api/v1/repos/${repo#*/}/releases/latest
        source=(--gitea "$pkg=$repo")
        ;;
      *)
        echo "android: cannot read the source of $entry; write PKG@github:OWNER/REPO or PKG@gitea:HOST/OWNER/REPO, then an optional #PATTERN" >&2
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
  local dry_run='' update='' pkg entry have apk apps='[]' installed manifest declared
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
  for declared in "$@"; do
    pkg=${declared%%[@#]*}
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
    [ $# -gt 0 ] || die "$command needs an entry"
    "$command" "$@"
    ;;
  *) die "usage: apps.sh list | ensure [--dry-run] [--update] ENTRY… | lock ABI ENTRY…" ;;
esac

#!/usr/bin/env bash
# Tests for the profiles settings plugin: real mise and a throwaway home (see
# https://mise.jdx.dev/plugin-publishing.html#automated-testing), with test/fake-obsidian as `obsidian`.
set -u -o pipefail

plugin_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
for tool in mise jq git; do
    command -v "$tool" > /dev/null || { echo "test/run.sh needs $tool on PATH" >&2; exit 2; }
done

root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
export MISE_CONFIG_DIR="$root/config" MISE_SYSTEM_CONFIG_DIR="$root/system" MISE_GLOBAL_CONFIG_FILE="$root/global.toml"
export MISE_DATA_DIR="$root/data" MISE_CACHE_DIR="$root/cache" MISE_STATE_DIR="$root/state"
export MISE_ENV_CACHE=0 MISE_YES=1 MISE_TRUSTED_CONFIG_PATHS="$root"
unset MISE_SAFE MISE_DISABLE_BACKENDS MISE_EXPERIMENTAL MISE_ENV
mkdir -p "$root/bin"
ln -s "$plugin_dir/test/fake-obsidian" "$root/bin/obsidian"
ln -s "$plugin_dir/test/fake-pgrep" "$root/bin/pgrep"
ln -s "$plugin_dir/test/fake-mountpoint" "$root/bin/mountpoint"
export PATH="$root/bin:$PATH" HOME="$root/home" FAKE_LOG="$root/calls" MOUNTPOINT_LOG="$root/mountpoint.calls"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mise plugins link profiles "$plugin_dir" > /dev/null || { echo "cannot link the plugin" >&2; exit 2; }

failures=0
name=
fail() { printf '  FAIL %s: %s\n' "$name" "$*"; failures=$((failures + 1)); }

# fresh: Music with Tuna inside it, both laid out; Books without shortcuts; Food without a vault folder.
fresh() {
    name="$1"
    rm -rf "$HOME" "$FAKE_LOG" "$MOUNTPOINT_LOG"; : > "$FAKE_LOG"; : > "$MOUNTPOINT_LOG"
    mkdir -p "$HOME"/P/{music/tuna,books,food} "$HOME"/Vault/{.obsidian/plugins/iconic,L/Music/Tuna,L/Books,L/Money}
    echo '{"fileIcons":{"L/Music":{"icon":"lucide-guitar","color":"#eba0ac"}}}' > "$HOME/Vault/.obsidian/plugins/iconic/data.json"
    touch "$HOME"/Vault/L/{Music/Music,Music/Tuna/Tuna,Books/Books}.md
    ln -s ../../Vault/L/Music "$HOME/P/music/vault"; ln -s vault/Music.md "$HOME/P/music/profile.md"
    ln -s ../../../Vault/L/Music/Tuna "$HOME/P/music/tuna/vault"; ln -s vault/Tuna.md "$HOME/P/music/tuna/profile.md"
    git -C "$HOME/Vault" init -q; git -C "$HOME/Vault" add -A; git -C "$HOME/Vault" commit -qm x
    drive=
    list Music Tuna
}

# with_drive: a mounted Drive holding Music, Tuna and a hidden folder.
with_drive() { drive='drive = "~/Drive/{name}/"'; mkdir -p "$HOME"/Drive/{Music,Tuna,.Trash}; echo song > "$HOME/Drive/Music/song"; touch "$HOME/mounted"; list Music Tuna; }

# list MUSIC TUNA [LINE]: declare the profiles under these names.
list() {
    cat > "$HOME/mise.toml" << EOF
[settings]
experimental = true
[bootstrap.settings.profiles]
folder = "~/P/{path}/"
vault = "~/Vault/L/{name_path}/"
$drive
[bootstrap.settings.profiles.profile]
music = { name = "$1", icon = "guitar", color = "maroon", about = "a \"quoted\" word" }
tuna = { name = "$2", in = "music", until = 2026-12-04 }
food = { name = "Food", icon = "chef-hat", vault = false }
${3:-}
EOF
}

# with_manifest [TUNA_FIELDS]: declare a manifest, a key of our own, and calendars on Music.
manifest=state/deep/manifest.json
with_manifest() {
    list Music Tuna
    sed -i -e "s|^folder = |manifest = \"~/$manifest\"\nstore = \"~/cal\"\nprefix = \"a/b/\"\nfolder = |" \
        -e 's/^music = { /&calendars = ["gigs", "plan"], /' -e "s/^tuna = { /&${1:-}/" "$HOME/mise.toml"
}
get() { jq -c "$1" "$HOME/$manifest"; }

m() { out="$(cd "$HOME" && mise bootstrap settings "$@" profiles 2>&1)"; rc=$?; }
has() { case "$out" in *"$1"*) ;; *) fail "output lacks '$1': $out" ;; esac; }
is() { [ "$1" = "$2" ] || fail "expected '$2', got '$1'"; }
in_order() { m status --missing; [ "$rc" -eq 0 ] || fail "still differs: $out"; }
refused() { [ "$rc" -ne 0 ] || fail "was not refused: $out"; has "$1"; is "$(cat "$FAKE_LOG")" ""; }

fresh "a finished layout matches and is left alone"
in_order
m apply; is "$rc" 0; is "$(cat "$FAKE_LOG")" ""

fresh "without a drive line, status and apply work without calling mountpoint"
in_order
m apply; is "$rc" 0
is "$(cat "$FAKE_LOG")" ""
is "$(cat "$MOUNTPOINT_LOG")" ""

fresh "missing shortcuts are made"
list Music Tuna 'books = { name = "Books", icon = "book", color = "sky" }'
m status --missing; is "$rc" 1; has 'profile.books.name'
m apply; is "$rc" 0
is "$(readlink "$HOME/P/books/vault")" ../../Vault/L/Books
is "$(readlink "$HOME/P/books/profile.md")" vault/Books.md
is "$(jq -c '.fileIcons."L/Books"' "$HOME/Vault/.obsidian/plugins/iconic/data.json")" '{"color":"#89dceb","icon":"lucide-book"}'
in_order

fresh "a real file is never replaced by a shortcut"
echo mine > "$HOME/P/books/profile.md"
list Music Tuna 'books = { name = "Books" }'
m apply; refused "is not a shortcut"; is "$(cat "$HOME/P/books/profile.md")" mine

fresh "a rename moves the folder, its note and the shortcuts, the child's too"
list Sound Tuna
m apply; is "$rc" 0; has "L/Music is now L/Sound"
[ -e "$HOME/Vault/L/Sound/Sound.md" ] || fail "the main note was not renamed"
is "$(readlink "$HOME/P/music/vault")" ../../Vault/L/Sound
is "$(readlink "$HOME/P/music/tuna/vault")" ../../../Vault/L/Sound/Tuna
[ -e "$HOME/P/music/tuna/profile.md" ] || fail "the child's note shortcut is broken"

fresh "a parent and its child renamed together"
list Sound Band
m apply; is "$rc" 0
is "$(readlink "$HOME/P/music/tuna/vault")" ../../../Vault/L/Sound/Band
[ -e "$HOME/P/music/tuna/profile.md" ] || fail "the child's note shortcut is broken"

# tuna_to_books: list Tuna inside Books, with its working folder already moved there.
tuna_to_books() {
    ln -s ../../Vault/L/Books "$HOME/P/books/vault"; ln -s vault/Books.md "$HOME/P/books/profile.md"
    mv "$HOME/P/music/tuna" "$HOME/P/books/tuna"
    list "$1" Tuna "books = { name = \"$2\" }"; sed -i 's/in = "music"/in = "books"/' "$HOME/mise.toml"
}

fresh "a profile put inside another one takes its vault folder along, and its Drive folder stays"
with_drive; tuna_to_books Music Books
m status --missing; is "$rc" 1; has '/L/Music/Tuna'
m apply; is "$rc" 0
is "$(readlink "$HOME/P/books/tuna/vault")" ../../../Vault/L/Books/Tuna
[ -e "$HOME/P/books/tuna/profile.md" ] && [ -d "$HOME/Drive/Tuna" ] || fail "the note or the Drive folder is lost"
in_order

fresh "a profile put inside another one while both parents are renamed"
tuna_to_books Sound Shelf; m apply; is "$rc" 0
is "$(readlink "$HOME/P/books/tuna/vault")" ../../../Vault/L/Shelf/Tuna
[ -e "$HOME/P/books/tuna/profile.md" ] || fail "the note shortcut is broken"
m apply; in_order # fake-obsidian leaves the icon at the old path

fresh "a vault behind a symlink"
mkdir "$HOME/real"; mv "$HOME/Vault" "$HOME/real/Vault"; ln -s real/Vault "$HOME/Vault"
rm "$HOME/P/music/vault" "$HOME/P/music/tuna/vault"
ln -s ../../Vault/L/Music "$HOME/P/music/vault"; ln -s ../../../Vault/L/Music/Tuna "$HOME/P/music/tuna/vault"
in_order
list Sound Tuna; m apply; is "$rc" 0; has "L/Music is now L/Sound"; m apply; in_order

fresh "a file that spells out the old path is named after a rename"
echo '{"q":"L/Music/Songs"}' > "$HOME/Vault/.obsidian/views.json"
git -C "$HOME/Vault" add -A; git -C "$HOME/Vault" commit -qm y
list Sound Tuna
m apply; has "still spell out L/Music: "; has ".obsidian/views.json"

fresh "no rename while Obsidian is closed"
touch "$HOME/closed"; list Sound Tuna; m apply; refused "Obsidian is closed"

fresh "no rename onto a name that is taken"
list Books Tuna; m apply; refused "already exists"

fresh "no rename over uncommitted changes"
echo x > "$HOME/Vault/new.md"; list Sound Tuna; m apply; refused "uncommitted changes"

fresh "a dry run changes nothing"
list Sound Tuna; m apply --dry-run; is "$rc" 0; has '"Music" -> "Sound"'; is "$(cat "$FAKE_LOG")" ""

fresh "a profile without a folder is found by its name, never created"
list Music Tuna 'money = { name = "Money" }'; in_order
list Music Tuna 'money = { name = "Cash" }'; m apply; refused "no vault folder"

fresh "a Drive folder is renamed with its profile, the child's apart"
with_drive; in_order
list Sound Band; m apply; is "$rc" 0
is "$(cd "$HOME/Drive" && echo *)" "Band Sound"; is "$(cat "$HOME/Drive/Sound/song")" song

fresh "the Drive goes first: a failed vault rename is finished by the next run"
with_drive; list Sound Tuna
ln -sf "$(type -P false)" "$root/bin/obsidian"; m apply
[ -d "$HOME/Drive/Sound" ] && [ -d "$HOME/Vault/L/Music" ] || fail "the Drive was not renamed first: $out"
ln -sf "$plugin_dir/test/fake-obsidian" "$root/bin/obsidian"
m apply; is "$rc" 0; [ -d "$HOME/Vault/L/Sound" ] || fail "the second run did not finish"

fresh "a Drive folder of no profile is reported, never changed; a missing one is not made"
with_drive; mkdir "$HOME/Drive/Old Name"; rmdir "$HOME/Drive/Tuna"
m apply; is "$rc" 0; has "Drive/Old Name matches no profile"
is "$(cd "$HOME/Drive" && echo *)" "Music Old Name"

fresh "an unmounted Drive is not checked, and stops a rename"
with_drive; mkdir "$HOME/Drive/Old"; rm "$HOME/mounted"; in_order
case "$out" in *"matches no profile"*) fail "an unmounted Drive was checked" ;; esac
list Sound Tuna; m apply; refused "is not mounted"; [ -d "$HOME/Drive/Music" ] || fail "the Drive changed"

fresh "a Drive that does not answer is not checked, and stops a rename"
with_drive; chmod 000 "$HOME/Drive"; in_order
list Sound Tuna; m apply; refused "does not answer"; chmod 755 "$HOME/Drive"

fresh "no rename onto a Drive folder that is taken"
with_drive; mkdir "$HOME/Drive/Sound"; list Sound Tuna; m apply; refused "already exists"
[ -d "$HOME/Drive/Music" ] || fail "the Drive changed"

fresh "the manifest holds the resolved list, and is then left alone"
with_manifest; m status --missing; is "$rc" 1; has 'manifest'
m apply; is "$rc" 0; in_order
is "$(get 'del(.profiles) | to_entries | sort_by(.key) | from_entries')" "{\"prefix\":\"a/b/\",\"store\":\"$HOME/cal\"}"
is "$(get '.profiles | keys')" '["food","music","tuna"]'
is "$(get '.profiles.music | [.name, .about, .calendars, .folder, .vault]')" \
    "[\"Music\",\"a \\\"quoted\\\" word\",[\"gigs\",\"plan\"],\"$HOME/P/music\",\"$HOME/Vault/L/Music\"]"
is "$(get '.profiles.tuna | [.in, .until, .folder, .vault]')" \
    "[\"music\",\"2026-12-04\",\"$HOME/P/music/tuna\",\"$HOME/Vault/L/Music/Tuna\"]"
is "$(get '.profiles.tuna | [.icon, .color, .calendars, has("about")]')" '["guitar","maroon",["gigs","plan"],false]'
is "$(get '.profiles.food | has("vault")')" false
is "$(ls "$HOME/state/deep")" manifest.json
before=$(stat -c %i "$HOME/$manifest"); m apply; is "$(stat -c %i "$HOME/$manifest")" "$before"
is "$(cat "$FAKE_LOG")" ""

fresh "a child's own field wins, an empty list too"
with_manifest 'calendars = [], color = "sky", '; m apply
is "$(get '.profiles.tuna | [.calendars, .color, .icon]')" '[[],"sky","guitar"]'
sed -i 's/^music = { /&quiet = false, /' "$HOME/mise.toml"; m apply; is "$(get .profiles.tuna.quiet)" false

fresh "the manifest follows the list, and a damaged or edited one is rewritten"
with_manifest; m apply
sed -i 's/2026-12-04/2027-01-22/' "$HOME/mise.toml"; m status --missing; is "$rc" 1
m apply; is "$rc" 0; is "$(get .profiles.tuna.until)" '"2027-01-22"'; in_order
jq -S . "$HOME/$manifest" > "$HOME/x"; cp "$HOME/x" "$HOME/$manifest"; in_order # the same, written differently
for edit in '.profiles.music.calendars += ["x"]' '.extra = 1' 'del(.profiles.food)'; do
    jq "$edit" "$HOME/x" > "$HOME/$manifest"; m status --missing; is "$rc" 1
done
echo '{"profiles":' > "$HOME/$manifest"; m status --missing; is "$rc" 1
m apply; is "$rc" 0; in_order

fresh "the manifest says nothing about the disk: a vault behind a symlink, a folder that is not there"
mkdir "$HOME/real"; mv "$HOME/Vault" "$HOME/real/Vault"; ln -s real/Vault "$HOME/Vault"
rm -r "$HOME/P/food" "$HOME"/P/music/{vault,tuna/vault}
ln -s ../../Vault/L/Music "$HOME/P/music/vault"; ln -s ../../../Vault/L/Music/Tuna "$HOME/P/music/tuna/vault"
with_manifest; m apply; is "$rc" 0
is "$(get '[.profiles.music.vault, .profiles.food.folder]')" "[\"$HOME/Vault/L/Music\",\"$HOME/P/food\"]"

fresh "the manifest is written last: a refused rename leaves the old one"
with_manifest; m apply; before=$(cat "$HOME/$manifest")
sed -i 's/name = "Music"/name = "Sound"/' "$HOME/mise.toml"; touch "$HOME/closed"
m apply; refused "Obsidian is closed"; is "$(cat "$HOME/$manifest")" "$before"
rm "$HOME/closed"; m apply; is "$rc" 0; is "$(get .profiles.tuna.vault)" "\"$HOME/Vault/L/Sound/Tuna\""; m apply; in_order

fresh "a list spread over two files is read as one"
with_manifest; printf '[bootstrap.settings.profiles.profile]\nmoney = { name = "Money" }\n' > "$HOME/mise.local.toml"
m apply; is "$rc" 0; is "$(get .profiles.money.name)" '"Money"'; in_order

fresh "mistakes in the list are named"
list Music Tuna 'x = { name = "X", in = "nobody" }'; m status; has "x: \`in\` must name a top-level profile"
list Music Tuna 'x = { icon = "book" }'; m status; has "x: give it a \`name\`"
list Music Tuna 'x = { name = "Money", colour = "sky" }'; m status; has "unknown field profile.x.colour"
list Music Tuna 'x = { name = "Music" }'; m status; has "x and music would share one folder"
list Music Music; m status; is "$rc" 0
drive='drive = "~/Drive/{name}/"'; list Music Music; m status; has "would share one folder"; drive=
with_manifest 'deep = { a = 1 }, '; m status; has "unknown key profile.tuna.deep.a"
list Music Tuna; sed -i 's/^folder = /drives = "x"\n&/' "$HOME/mise.toml"; m status; has "unknown field drives"

if [ "$failures" -ne 0 ]; then echo "$failures assertion(s) failed" >&2; exit 1; fi
echo "all tests passed"

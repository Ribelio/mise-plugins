local json = require("json")
local log = require("log")
local obsidian = require("obsidian")
local runner = require("command")

---@class Profile
---@field slug string
---@field name string The declared name
---@field parent? Profile
---@field folder string
---@field vault? string Where the vault folder belongs, without symlinks; nil with `vault = false`
---@field has_folder boolean
---@field current? string The vault folder the profile has now
---@field note string What the profile.md shortcut points at, or empty

local M = {}

local SECTION = "bootstrap.settings.profiles"
local FIELDS = { name = true, ["in"] = true, icon = true, color = true, about = true, ["until"] = true, vault = true }

-- Catppuccin Mocha. `text` is the plain color, which Iconic stores as no color.
local COLORS = {
    rosewater = "#f5e0dc",
    flamingo = "#f2cdcd",
    pink = "#f5c2e7",
    mauve = "#cba6f7",
    red = "#f38ba8",
    maroon = "#eba0ac",
    peach = "#fab387",
    yellow = "#f9e2af",
    green = "#a6e3a1",
    teal = "#94e2d5",
    sky = "#89dceb",
    sapphire = "#74c7ec",
    blue = "#89b4fa",
    lavender = "#b4befe",
}

local RENAME = [[async (a) => {
  const v = app.vault, fm = app.fileManager;
  if (v.getConfig("alwaysUpdateLinks") !== true)
    throw new Error("turn on 'Automatically update internal links' first");
  const missing = () => {
    const s = new Set(), u = app.metadataCache.unresolvedLinks;
    for (const f in u) for (const l in u[f]) s.add(l);
    return s;
  };
  const dir = v.getAbstractFileByPath(a.from);
  if (!dir) throw new Error("no folder " + a.from);
  if (v.getAbstractFileByPath(a.to)) throw new Error(a.to + " already exists");
  const before = missing();
  await fm.renameFile(dir, a.to);
  const note = v.getAbstractFileByPath(a.to + "/" + a.old + ".md");
  if (note && a.old !== a.name) await fm.renameFile(note, a.to + "/" + a.name + ".md");
  // Obsidian goes on watching only the renamed folder itself, and would miss other programs' edits below it.
  for (const f of v.getAllLoadedFiles())
    if (f.children && f.path.startsWith(a.to + "/")) await v.adapter.startWatchPath(f.path);
  for (let i = 0, last = -1, same = 0; i < 40 && same < 3; i++) {
    await new Promise((r) => setTimeout(r, 500));
    const n = missing().size;
    same = n === last ? same + 1 : 0;
    last = n;
  }
  return { broken: [...missing()].filter((l) => !before.has(l)) };
}]]

local ICONS = [[async (a) => {
  const p = app.plugins.plugins.iconic;
  if (!p) throw new Error("the Iconic plugin is off");
  for (const c of a.icons) {
    const now = p.settings.fileIcons[c.path] ?? {};
    p.saveFileIcon({ id: c.path }, c.icon ?? now.icon ?? null, c.color === "" ? null : (c.color ?? now.color ?? null));
  }
  await p.saveSettings();
  p.refreshManagers();
  // Iconic writes its file a moment after saveSettings resolves.
  const file = p.manifest.dir + "/data.json", want = JSON.stringify(p.settings.fileIcons);
  for (let i = 0; i < 50; i++) {
    if (JSON.stringify(JSON.parse(await app.vault.adapter.read(file)).fileIcons) === want) return {};
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error("Iconic did not save its icons");
}]]

---@param message string
local function fail(message)
    error("profiles: " .. message, 0)
end

---The section as its file declares it. A write gets only the changed keys, so both hooks read it here.
---@return table<string, {name?: string, in?: string, vault?: false}> profiles
---@return table<string, string> places
local function declared()
    local files = {}
    for _, file in ipairs(json.decode(runner.run("mise config ls", "mise config ls --json"))) do
        table.insert(files, file.path)
    end
    local found = runner.run(
        "looking for the profiles",
        [[printf '%s\n' "$FILES" | while IFS= read -r f; do grep -qF "[$SECTION]" "$f" && printf '%s\n' "$f"; done; true]],
        { env = { FILES = table.concat(files, "\n"), SECTION = SECTION } }
    )
    local file = found:match("^([^\n]+)\n?$")
    if not file then
        fail("keep the whole [" .. SECTION .. "] section in one file; found it in: " .. found)
    end
    local text = runner.run("mise config get", 'mise config get --file "$F" ' .. SECTION, { env = { F = file } })
    local list, places, into = {}, {}, nil
    into = places
    for line in text:gmatch("[^\n]+") do
        local slug = line:match("^%[profile%.([%w_-]+)%]$")
        local key, value = line:match('^([%w_-]+) = "(.*)"$')
        if slug then
            into = {}
            list[slug] = into
        elseif key then
            into[key] = value:gsub('\\(["\\])', "%1")
        elseif line:match("^vault = false$") then
            into.vault = false
        end
    end
    if not places.folder or not places.vault then
        fail('declare `folder` and `vault`, such as vault = "~/Notes/{name_path}"')
    end
    return list, places
end

---What is on disk for each profile folder, in one process for the whole list.
---@param list Profile[]
local function inspect(list)
    local lines = {}
    for _, p in ipairs(list) do
        table.insert(lines, table.concat({ p.slug, p.folder, p.vault or "" }, "\t"))
    end
    local out = runner.run(
        "reading the profile folders",
        [[printf '%s\n' "$LIST" | while IFS="$(printf '\t')" read -r slug folder vault; do
            dir=; note=
            [ -z "$vault" ] || vault=$(realpath -m -- "$vault")
            [ -d "$folder" ] && has=1 || has=0
            if [ "$has" = 0 ]; then
                [ -d "$vault" ] && dir=$vault
            elif [ -L "$folder/vault" ] && [ -d "$folder/vault" ]; then
                dir=$(realpath "$folder/vault")
            fi
            [ -L "$folder/profile.md" ] && [ -e "$folder/profile.md" ] && note=$(readlink "$folder/profile.md")
            printf '%s\t%s\t%s\t%s\t%s\n' "$slug" "$has" "$vault" "$dir" "$note"
        done]],
        { env = { LIST = table.concat(lines, "\n") } }
    )
    local seen = {}
    for slug, has, vault, dir, note in out:gmatch("([^\t\n]*)\t([^\t\n]*)\t([^\t\n]*)\t([^\t\n]*)\t([^\n]*)") do
        seen[slug] = { has = has == "1", vault = vault, dir = dir ~= "" and dir or nil, note = note }
    end
    for _, p in ipairs(list) do
        p.has_folder = seen[p.slug].has
        p.vault = p.vault and seen[p.slug].vault
        p.current = p.vault and seen[p.slug].dir
        p.note = seen[p.slug].note
    end
end

---Every declared profile, parents first.
---@return Profile[]
---@return table<string, Profile> by_slug
---@return table<string, string> places
local function load()
    local entries, places = declared()
    local list, by_slug, taken = {}, {}, {}
    local function home(path)
        return (path:gsub("^~/", os.getenv("HOME") .. "/"):gsub("/+$", ""))
    end
    local function add(slug)
        if by_slug[slug] then
            return by_slug[slug]
        end
        local e = entries[slug]
        local inside = e["in"]
        local parent
        if inside then
            if not entries[inside] or entries[inside]["in"] then
                fail(slug .. ": `in` must name a top-level profile, not " .. inside)
            end
            parent = add(inside)
        end
        if not e.name or e.name == "" or e.name:find("[/\\:]") then
            fail(slug .. ": give it a `name` that can be a folder's name")
        end
        local values = {
            path = parent and parent.slug .. "/" .. slug or slug,
            name_path = parent and parent.name .. "/" .. e.name or e.name,
        }
        local p = {
            slug = slug,
            name = e.name,
            parent = parent,
            folder = home((places.folder:gsub("{([%w_]+)}", values))),
            vault = e.vault ~= false and home((places.vault:gsub("{([%w_]+)}", values))) or nil,
        }
        local spot = places.drive and p.name or p.vault or p.folder -- the Drive has no folders inside folders
        if taken[spot] then
            fail(slug .. " and " .. taken[spot] .. " would share one folder; give them different names")
        end
        taken[spot] = slug
        by_slug[slug] = p
        table.insert(list, p)
        return p
    end
    local slugs = {}
    for slug in pairs(entries) do
        table.insert(slugs, slug)
    end
    table.sort(slugs)
    for _, slug in ipairs(slugs) do
        add(slug)
    end
    inspect(list)
    return list, by_slug, places
end

---@param path string
---@return string
local function base(path)
    return path:match("([^/]+)$")
end

---The mount point that holds the Drive folders, or nil while it is not mounted or does not answer.
---@param places table<string, string>
---@return string?
local function drive_root(places)
    if not places.drive or places.drive == "" then
        return nil
    end
    local root = places.drive:gsub("^~/", os.getenv("HOME") .. "/"):gsub("/{name}/?$", "")
    return runner.try('mountpoint -q "$D" && timeout -k 1 10 ls "$D"', { D = root }) and root or nil
end

---Warn, since a difference that no write can settle would fail every `mise bootstrap`.
---@param drive string
---@param list Profile[]
local function warn_strays(drive, list)
    local known = {}
    for _, p in ipairs(list) do
        known[p.name] = true
        known[base(p.current or p.name)] = true -- its Drive folder's name until a rename is applied
    end
    local find = [[find "$D" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -printf '%f\n']]
    for name in runner.run("reading the Drive", find, { env = { D = drive } }):gmatch("[^\n]+") do
        if not known[name] then
            log.warn("profiles: " .. drive .. "/" .. name .. " matches no profile")
        end
    end
end

---The name on disk: nil while a shortcut is missing or wrong, the whole path while the folder is in the wrong place.
---@param p Profile
---@return string?
local function current_name(p)
    if not p.current then
        return nil
    end
    local name = base(p.current)
    if p.has_folder and p.note ~= "vault/" .. name .. ".md" then
        return nil
    end
    local parent = p.parent and p.parent.current or p.vault:match("^(.*)/")
    return p.current == parent .. "/" .. name and name or p.current
end

---Iconic's icons by path in the vault, or nil without the plugin.
---@param root string
---@return table<string, {icon?: string, color?: string}>?
local function icons(root)
    local ok, text = runner.try('cat "$F"', { F = root .. "/.obsidian/plugins/iconic/data.json" })
    return ok and (json.decode(text).fileIcons or {}) or nil
end

---@param list Profile[]
---@return string
local function vault_root(list)
    for _, p in ipairs(list) do
        local root = p.vault and obsidian.root(p.vault)
        if root then
            return root
        end
    end
    error("profiles: no profile has a vault folder inside an Obsidian vault", 0)
end

---@param keys string[]
---@param values table<string, SettingValue>
---@return table<string, SettingValue>
function M.read(keys, values)
    if not values then
        fail("this mise version does not pass ctx.declared; upgrade mise")
    end
    local list, by_slug, places = load()
    local root = vault_root(list)
    local shown = icons(root)
    local drive = drive_root(places)
    if drive then
        warn_strays(drive, list)
    end
    local out = {}
    for _, key in ipairs(keys) do
        local slug, field = key:match("^profile%.([^.]+)%.([^.]+)$")
        local p = by_slug[slug]
        if p and not FIELDS[field] then
            fail("unknown field " .. key)
        elseif not p and key ~= "folder" and key ~= "vault" and key ~= "drive" then
            fail("unknown key " .. key .. "; keep every profile in one file, under a key of a-z, 0-9, - and _")
        end
        local vault = p and p.vault
        if vault and field == "name" then
            out[key] = current_name(p)
        elseif vault and shown and (field == "icon" or field == "color") then
            local dir = p.current or vault
            local set = shown[dir:sub(#root + 2)] or {}
            if field == "icon" then
                out[key] = set.icon and set.icon:gsub("^lucide%-", "") or nil
            else
                out[key] = set.color or "text"
                for name, hex in pairs(COLORS) do
                    if hex == set.color then
                        out[key] = name
                    end
                end
            end
        else
            out[key] = values[key]
        end
    end
    return out
end

---Point the folder's two shortcuts at its vault folder; refuse to replace a real file.
---@param p Profile
local function link(p)
    local ok, why = runner.try(
        [[for f in vault profile.md; do
            if [ -e "$DIR/$f" ] && [ ! -L "$DIR/$f" ]; then echo "$DIR/$f is not a shortcut; move it away first"; exit 1; fi
        done
        [ -e "$VAULT/$NAME.md" ] || { echo "the vault has no main note $VAULT/$NAME.md"; exit 1; }
        ln -sfnr "$VAULT" "$DIR/vault" && ln -sfn "vault/$NAME.md" "$DIR/profile.md"]],
        { DIR = p.folder, VAULT = p.vault, NAME = p.name }
    )
    if not ok then
        fail(p.slug .. ": " .. why)
    end
end

---@param root string
---@param from string
---@param p Profile
---@return string[] follow_up
local function rename(root, from, p)
    local old, new = from:sub(#root + 2), p.vault:sub(#root + 2)
    local broken =
        obsidian.call(root, RENAME, { op = "rename", from = old, to = new, old = base(from), name = p.name }).broken
    local steps = { "commit the vault: " .. old .. " is now " .. new }
    if #broken > 0 then
        table.insert(steps, "links that broke in the rename: " .. table.concat(broken, ", "))
    end
    local _, left = runner.try(
        [[cd "$ROOT" && grep -rlF --exclude-dir=.git --exclude-dir=.trash --exclude='*.backup*' --exclude='workspace*.json' -- "$OLD" . || true]],
        { ROOT = root, OLD = old }
    )
    if left ~= "" then
        table.insert(steps, "files that still spell out " .. old .. ": " .. left:gsub("%./", ""):gsub("\n", ", "))
    end
    return steps
end

---@param changes SettingsChange[]
---@return string[] follow_up
function M.write(changes)
    local list, _, places = load()
    local root = vault_root(list)
    local drive = drive_root(places)
    local names, looks, steps = {}, {}, {}
    for _, c in ipairs(changes) do
        local slug, field = c.key:match("^profile%.([^.]+)%.([^.]+)$")
        if field == "name" then
            names[slug] = true
        else
            looks[slug] = looks[slug] or {}
            looks[slug][field] = c.to
        end
    end

    -- Check every rename before the first one, so a refusal leaves nothing half done.
    local renames = false
    for _, p in ipairs(list) do
        if names[p.slug] then
            local from = p.current
            if not from then
                -- Inside a parent this run renames, the folder is still at the parent's old place.
                local parent = p.parent
                local dir = parent and names[parent.slug] and parent.current and parent.current .. "/" .. p.name
                    or p.vault --[[@as string]]
                if not (runner.try('[ -d "$D" ]', { D = dir })) then
                    fail(p.slug .. ": no vault folder " .. dir .. "; make or rename it in Obsidian")
                end
            elseif from ~= p.vault then
                renames = true
                if runner.try('[ -e "$D" ]', { D = p.vault }) then
                    fail(p.slug .. ": cannot rename " .. from .. ", " .. p.vault .. " already exists")
                end
                local env = { D = drive, OLD = base(from), NEW = p.name }
                if drive and runner.try('[ "$OLD" != "$NEW" ] && [ -d "$D/$OLD" ] && [ -e "$D/$NEW" ]', env) then
                    fail(p.slug .. ": cannot rename its Drive folder, " .. drive .. "/" .. p.name .. " already exists")
                end
            end
        end
    end
    if renames then
        if places.drive and not drive then
            fail(places.drive .. " is not mounted or does not answer; its folder is renamed with the vault's")
        end
        if not obsidian.is_open() then
            fail("Obsidian is closed; it has to do the rename so that links follow")
        end
        local repo, dirty = runner.try('cd "$R" && git status --porcelain', { R = root })
        if repo and dirty ~= "" then
            fail("the vault has uncommitted changes; commit them before a rename")
        end
    end

    local moved = {} -- new vault folder by old one
    for _, p in ipairs(list) do
        local from = p.current
        for old, new in pairs(moved) do
            if from and from:sub(1, #old + 1) == old .. "/" then
                from = new .. from:sub(#old + 1)
            end
        end
        if names[p.slug] or from ~= p.current then
            if from and from ~= p.vault then
                if drive and base(from) ~= p.name then
                    -- Before the vault, whose folder is what remembers the old name if this run stops here.
                    local env = { D = drive, OLD = base(from), NEW = p.name }
                    runner.run("Drive rename", '[ ! -d "$D/$OLD" ] || mv -T -- "$D/$OLD" "$D/$NEW"', { env = env })
                end
                for _, step in ipairs(rename(root, from, p)) do
                    table.insert(steps, step)
                end
                moved[p.current] = p.vault
            end
            if p.has_folder and (names[p.slug] or from) then
                link(p)
            end
        end
    end

    local set = {}
    for _, p in ipairs(list) do
        local look = looks[p.slug]
        if look then
            local color = look.color
            table.insert(set, {
                path = p.vault:sub(#root + 2),
                icon = look.icon and "lucide-" .. look.icon or nil,
                color = color and (color == "text" and "" or COLORS[color] or fail(p.slug .. ": no color " .. color))
                    or nil,
            })
        end
    end
    if #set > 0 then
        obsidian.call(root, ICONS, { op = "icons", icons = set })
    end
    return steps
end

return M

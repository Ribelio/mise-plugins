-- Pins the declared apps and installs them. An app's value in mise.toml is its source:
--   fdroid                          F-Droid
--   github:OWNER/REPO[#PATTERN]     GitHub releases
--   gitea:HOST/OWNER/REPO[#PATTERN] Gitea or Forgejo releases, such as codeberg.org
-- PATTERN picks the release's file, for when nix-android's own pick is not the one. Pinning and
-- installing are nix-android's; this adds the download step Nix does there.
local checksum = require("checksum")
local cmd = require("cmd")
local command = require("command")
local file = require("file")
local http = require("http")
local json = require("json")
local log = require("log")
local phone = require("phone")
local signers = require("signers")

local M = {}

---@class AndroidApp
---@field name string Package id
---@field source string As in mise.toml

---@param path string
---@return string? content
local function read(path)
    local handle = io.open(path, "r")
    if not handle then
        return nil
    end
    local content = handle:read("*a")
    handle:close()
    return content
end

---@param text string
local function print_lines(text)
    for line in text:gmatch("[^\n]+") do
        print(line)
    end
end

---@type string[]?
local cached_config_files

---@return string[] paths The loaded mise files, highest precedence first
local function config_files()
    if cached_config_files then
        return cached_config_files
    end
    local paths = {}
    for _, config in ipairs(json.decode(command.run("`mise config ls`", "mise config ls --json"))) do
        table.insert(paths, config.path)
    end
    cached_config_files = paths
    return paths
end

---The source that the loaded mise files declare. mise passes none for an app named on the command line.
---@param name string
---@return string?
local function declared_source(name)
    local key = 'bootstrap.packages."android:' .. name .. '"'
    for _, path in ipairs(config_files()) do
        for _, field in ipairs({ key .. ".version", key }) do
            local ok, out = pcall(cmd.exec, 'mise config get -f "$FILE" "$KEY"', { env = { FILE = path, KEY = field } })
            if ok and out:match("%S") then
                return (out:gsub("%s+$", ""))
            end
        end
    end
end

---@param pattern string
---@param name string
---@return boolean
local function glob_matches(pattern, name)
    return (pcall(cmd.exec, [=[bash -O extglob -c '[[ $NAME == $PAT ]]']=], { env = { NAME = name, PAT = pattern } }))
end

---@param source string
---@return string origin
---@return string? pattern
local function split_source(source)
    local origin, pattern = source:match("^([^#]*)#(.+)$")
    return origin or source, pattern
end

---@param source string
---@return boolean
local function is_source(source)
    local origin, pattern = split_source(source)
    if origin == "fdroid" then
        return not pattern
    end
    return (origin:find("^github:[^/#]+/[^/#]+$") or origin:find("^gitea:[^/#]+/[^/#]+/[^/#]+$")) ~= nil
end

---Each requested app with its source, or refuse them all.
---@param packages PackageRequest[]
---@return AndroidApp[]
local function resolve(packages)
    local apps, problems = {}, {}
    for _, pkg in ipairs(packages) do
        local name = pkg.name
        if not name:find("^[%w_.]+$") then
            local entry = pkg.version and name .. "=" .. pkg.version or name
            table.insert(
                problems,
                entry .. ": name an app by its package id alone; its source is its value in mise.toml"
            )
        else
            local source = pkg.version or declared_source(name)
            if not source then
                table.insert(
                    problems,
                    name .. ' is not declared in [bootstrap.packages]; add "android:' .. name .. '" = "SOURCE" first'
                )
            elseif not is_source(source) then
                table.insert(
                    problems,
                    "cannot read the source of "
                        .. name
                        .. ', "'
                        .. source
                        .. '"; write "fdroid", "github:OWNER/REPO" or "gitea:HOST/OWNER/REPO", the last two with an optional #PATTERN'
                )
            else
                table.insert(apps, { name = name, source = source })
            end
        end
    end
    if #problems > 0 then
        phone.fail(table.concat(problems, "\n" .. PLUGIN.name .. ": "))
    end
    return apps
end

---The versionCode of every app the phone's main user has.
---@param packages PackageRequest[] Refused when one names a source that cannot be read
---@return table<string, integer>
function M.installed(packages)
    local sourced = {}
    -- Only a source can be wrong here: whether a bare app is on the phone needs none.
    for _, pkg in ipairs(packages) do
        if pkg.version or not pkg.name:find("^[%w_.]+$") then
            table.insert(sourced, pkg)
        end
    end
    resolve(sourced)
    phone.check()
    local codes = {}
    local out = phone.shell("pm list packages --show-versioncode --user 0")
    for name, code in out:gmatch("package:(%S+) versionCode:(%d+)") do
        codes[name] = tonumber(code)
    end
    return codes
end

---@return string path
local function lock_path()
    local path = os.getenv("ANDROID_APPS_LOCK")
    if not path or path == "" then
        phone.fail("set ANDROID_APPS_LOCK to the absolute path of the app lock file")
    end
    return path --[[@as string]]
end

---@return table? lock nil when there is none yet
local function read_lock()
    local content = read(lock_path())
    return content and json.decode(content)
end

---@param release table
---@param ends string Lua pattern for the names to show
---@return string
local function file_names(release, ends)
    local names = {}
    for _, asset in ipairs(release.assets) do
        if asset.name:find(ends) then
            table.insert(names, "\n  " .. asset.name)
        end
    end
    return table.concat(names)
end

---What update-lock.sh needs to pin an app at its source's newest release.
---@param app AndroidApp
---@param pinned? table Its entry in the lock file
---@return string? flag nil for F-Droid
---@return string? spec nil when its pin is already the newest
local function pin_arguments(app, pinned)
    local origin, pattern = split_source(app.source)
    if origin == "fdroid" then
        return nil, app.name
    end
    local kind, repo = origin:match("^(%a+):(.+)$")
    local host, path = "https://api.github.com", repo
    if kind == "gitea" then
        host, path = repo:match("^([^/]+)/(.+)$")
        host = "https://" .. host .. "/api/v1"
    end
    -- mise signs a request to GitHub in by itself.
    local ok, response = pcall(http.get, { url = host .. "/repos/" .. path .. "/releases/latest" })
    if not ok or response.status_code ~= 200 then
        local reason = ok and "HTTP " .. response.status_code or command.reason(response)
        phone.fail("could not read the newest release of " .. app.name .. ": " .. reason)
    end
    local release = json.decode(response.body)
    if not pattern then
        for _, asset in ipairs(release.assets) do
            local name = asset.name:lower()
            -- nix-android takes a name it reads no CPU from for a universal build, and "arm32" is one. It takes
            -- the first file with the right package id, which can be a debug build.
            local wrong = name:find("arm%-?32.*%.apk$") and "say arm32, which nix-android would install on any phone"
                or name:find("debug.*%.apk$") and "include a debug build, which nix-android could pick"
            if wrong then
                phone.fail(
                    app.name
                        .. ": its files "
                        .. wrong
                        .. "; add #PATTERN to pick one:"
                        .. file_names(release, "%.apk$")
                )
            end
        end
        return "--" .. kind, app.name .. "=" .. repo
    end
    local urls = {}
    for _, asset in ipairs(release.assets) do
        if glob_matches(pattern, asset.name) then
            table.insert(urls, asset.browser_download_url)
        end
    end
    if #urls ~= 1 then
        phone.fail(
            app.name
                .. ": '"
                .. pattern
                .. "' must match exactly one file of the newest release:"
                .. file_names(release, "%.apk$")
                .. file_names(release, "%.tar%.gz$")
        )
    end
    -- A release file does not change, so a pin on this URL is current.
    if pinned and pinned.url == urls[1] then
        return nil, nil
    end
    return "--url", app.name .. "=" .. urls[1]
end

---Pin each app at the newest release of its source.
---@param abi string
---@param apps AndroidApp[]
---@return boolean ok false when a pin could not be moved
local function pin(abi, apps)
    -- update-lock.sh hides a missing inspector behind "no release asset matched".
    for _, tool in ipairs({ "aapt2", "apksigner", "jarsigner", "keytool", "unzip" }) do
        if not pcall(cmd.exec, "command -v " .. tool) then
            phone.fail(tool .. " is not on PATH; declare android-sdk and java in [tools] (see README)")
        end
    end
    local lock = read_lock()
    local update_lock = phone.nix_android() .. "/scripts/update-lock.sh"
    local pinned_all = true
    for _, app in ipairs(apps) do
        local ok, flag, spec = pcall(pin_arguments, app, lock and lock.packages[app.name])
        if not ok then
            log.warn(command.reason(flag))
            pinned_all = false
        elseif spec then
            -- update-lock.sh leaves a temporary file behind on success, so it gets its own TMPDIR.
            local done, out = command.try(
                [[tmp=$(mktemp -d) || exit 1; trap 'rm -rf "$tmp"' EXIT
TMPDIR=$tmp "$UPDATE_LOCK" --lock "$LOCK" --abi "$ABI" ${FLAG:+"$FLAG"} "$SPEC"]],
                { UPDATE_LOCK = update_lock, LOCK = lock_path(), ABI = abi, FLAG = flag or "", SPEC = spec }
            )
            if done then
                print_lines(out)
            else
                log.warn("could not pin " .. app.name .. ": " .. out)
                pinned_all = false
            end
        end
    end
    return pinned_all
end

---The path of a lock entry's APK, downloading it unless a verified copy is cached.
---@param name string
---@param entry table
---@return string
local function fetch(name, entry)
    if type(entry.sha256) ~= "string" or entry.sha256 == "" then
        phone.fail(name .. " in " .. lock_path() .. " is missing sha256")
    end
    local cache = os.getenv("XDG_CACHE_HOME")
    if not cache or cache == "" then
        cache = os.getenv("HOME") .. "/.cache"
    end
    cache = cache .. "/mise-android"
    file.mkdir(cache)
    local sha = entry.sha256:lower()
    local member = type(entry.apkPath) == "string" and entry.apkPath or nil
    local path = cache .. "/" .. sha .. (member and ".tar.gz" or ".apk")
    local function verified(candidate)
        return file.exists(candidate) and checksum.digest(candidate, "sha256") == sha
    end
    if not verified(path) then
        local urls = { entry.url }
        for _, url in ipairs(type(entry.mirrors) == "table" and entry.mirrors or {}) do
            table.insert(urls, url)
        end
        local part = path .. ".part"
        for _, url in ipairs(urls) do
            if not url:find("^https://") then
                log.warn(url .. " is not an https address")
            else
                local ok, err = pcall(http.download_file, { url = url }, part)
                if not ok then
                    log.warn(command.reason(err))
                elseif not verified(part) then
                    log.warn(url .. " does not match its locked sha256")
                else
                    assert(os.rename(part, path))
                    break
                end
            end
        end
        os.remove(part)
        if not verified(path) then
            phone.fail("could not download " .. name)
        end
    end
    if not member then
        return path
    end
    local apk = cache .. "/" .. sha .. ".apk"
    command.run("`tar`", 'tar -xzOf "$ARCHIVE" -- "$MEMBER" >"$APK"', {
        env = {
            ARCHIVE = path,
            MEMBER = member --[[@as string]],
            APK = apk,
        },
    })
    return apk
end

---An app's name: the comment after its line in the loaded mise files, or its package id.
---@param name string
---@return string
local function label(name)
    local pattern = '^%s*"android:' .. name:gsub("%.", "%%.") .. '"%s*=.*["}]%s*#%s*(.-)%s*$'
    for _, path in ipairs(config_files()) do
        for line in (read(path) or ""):gmatch("[^\n]+") do
            local comment = line:match(pattern)
            if comment and comment ~= "" then
                return comment
            end
        end
    end
    return name
end

---@param name string
---@param entry table Its pin
---@param have? integer The phone's versionCode
---@return string change `install NAME VERSION`, or `upgrade NAME OLD → NEW`
local function describe(name, entry, have)
    local new = type(entry.versionName) == "string" and entry.versionName or nil
    local build = ("build %d"):format(entry.versionCode)
    if not have then
        return "install " .. label(name) .. " " .. (new or build)
    end
    local old = ("\n" .. phone.shell("dumpsys package " .. name)):match("\n *versionName=([^\n]*)")
    if not old or old == "" or not new or old == new then
        old = (old and old ~= "" and old .. " " or "") .. ("build %d"):format(have)
        new = (new and new .. " " or "") .. build
    end
    return "upgrade " .. label(name) .. " " .. old .. " → " .. new
end

---Say so when Android will refuse an upgrade, because its pin is signed with another key.
---@param name string
---@param entry table Its pin
---@return boolean allowed
local function check_signer(name, entry)
    local pinned = type(entry.signerSha256) == "table" and entry.signerSha256 or {}
    if #pinned == 0 then
        return true
    end
    local installed = signers.of(name)
    if next(installed) == nil then
        print("  its signing key on the phone could not be read, so Android may refuse this upgrade")
        return true
    end
    for _, sha in ipairs(pinned) do
        if installed[sha:lower()] then
            return true
        end
    end
    print(
        "  Android will refuse this: the copy on the phone has another signing key. Uninstalling it first would delete its data"
    )
    return false
end

---Bring each app up to its locked version; one already there or newer is left alone.
---@param ctx PackageActionCtx
---@param update boolean Move the pins to the newest releases first
function M.ensure(ctx, update)
    local apps = resolve(ctx.packages)
    if update and not ctx.dry_run then
        phone.check()
        if not pin(phone.shell("getprop ro.product.cpu.abi"), apps) then
            log.warn("continuing with the pins already in " .. lock_path())
        end
    end
    local lock = read_lock()
    if not lock then
        phone.fail("no lock at " .. lock_path() .. "; apply with --update to write it")
        return
    end
    local codes = M.installed(ctx.packages)
    local manifest = phone.manifest(lock.abi)
    local installer = os.getenv("ANDROID_INSTALLER")
    local refused = {}
    for _, app in ipairs(apps) do
        local entry = lock.packages[app.name]
        if not entry then
            phone.fail(app.name .. " is not in " .. lock_path() .. "; apply with --update to pin it")
        end
        local have = codes[app.name]
        if not have or have < entry.versionCode then
            print(describe(app.name, entry, have))
            if have and not check_signer(app.name, entry) then
                table.insert(refused, app.name)
            elseif not ctx.dry_run then
                table.insert(manifest.apps.managed, {
                    package = app.name,
                    versionCode = entry.versionCode,
                    apk = fetch(app.name, entry),
                    installer = installer and installer ~= "" and installer or phone.null,
                })
            end
        end
    end
    if #manifest.apps.managed > 0 then
        local out = phone.converge(manifest, RUNTIME.pluginDirPath .. "/bin/adb-without-pull")
        for line in out:gmatch("[^\n]+") do
            -- `describe` said the first three already; the last guesses at the key `check_signer` compared.
            if
                not (
                    line:find("^install  ")
                    or line:find("^upgrade  ")
                    or line:find("^installing .*%.%.%.$")
                    or line:find("^note: .* upgrade will likely fail: ")
                )
            then
                print(line)
            end
        end
    end
    if #refused > 0 and not ctx.dry_run then
        phone.fail("not upgraded, signed with another key than the copy on the phone: " .. table.concat(refused, ", "))
    end
end

return M

-- Maps mise's keys to the phone. An app's key ends in a name the user picked and its value is the
-- package: when the app is as its table says, `read` returns that package, so mise sees no change.
-- Reading permissions and writing are nix-android's. Two things are written here: the private space,
-- as nix-android reaches the main user alone, and switching an app on, which it never does.
local command = require("command")
local json = require("json")
local phone = require("phone")

local M = {}

-- The tables whose values are packages.
local APP_TABLES = { "^off%..", "^keep%-on%..", "^private%-space%-off%..", "^permissions%.[^.]+%.." }

---@param key string
---@return boolean
local function names_app(key)
    for _, pattern in ipairs(APP_TABLES) do
        if key:find(pattern) then
            return true
        end
    end
    return false
end

---Refuse mistakes that can be seen without the phone.
---@param keys string[]
---@param declared table<string, SettingValue>
local function validate(keys, declared)
    local off = {}
    for _, key in ipairs(keys) do
        local package = declared[key]
        if names_app(key) then
            if
                type(package) ~= "string"
                or not package:find("^[%w_]+%.[%w_.]*[%w_]$")
                or package:find("..", 1, true)
            then
                phone.fail(key .. ' must be a package, such as "com.google.android.gm"')
            end
        end
        if key:find("^off%.") then
            off[package] = key
        end
    end
    for _, key in ipairs(keys) do
        local package = declared[key]
        if key:find("^keep%-on%.") and off[package] then
            phone.fail(off[package] .. " and " .. key .. " are the same app, " .. package .. "; keep one")
        end
    end
end

---@param user string
---@param flags string
---@return table<string, boolean> packages
local function packages_of(user, flags)
    local found = {}
    for name in phone.shell("pm list packages" .. flags .. " --user " .. user):gmatch("package:([^\n]+)") do
        found[name] = true
    end
    return found
end

---@return string? user The private space's user id. Its name can be changed, its type not.
local function private_user()
    local users = phone.shell("cmd user list -v")
    if not users:find("id=0,", 1, true) then
        phone.fail("cannot read the phone's users")
    end
    for line in users:gmatch("[^\n]+") do
        if line:find("type=profile.PRIVATE,", 1, true) then
            return line:match("id=(%d+),")
        end
    end
end

---@param text string As Android stores it
---@param declared SettingValue
---@return SettingValue value As the config writes it: true for 1, a number, or text
local function setting_value(text, declared)
    if type(declared) == "boolean" and (text == "1" or text == "0") then
        return text == "1"
    end
    local number = text:find("^%-?%d+$") or text:find("^%-?%d+%.%d+$")
    if type(declared) ~= "string" and number and not text:find("^%-?0%d") then
        return tonumber(text) --[[@as number]]
    end
    return text
end

---Report what the phone holds for each key. An unset key is left out.
---@param keys string[]
---@param declared table<string, SettingValue>
---@return table<string, SettingValue>
function M.read(keys, declared)
    validate(keys, declared)
    phone.check()
    -- Read once per run; not kept longer, as mise reads again after writing.
    local enabled, permissions, private = {}, {}, nil

    ---Whether the user has the app and can run it.
    local function is_on(user, package)
        if not enabled[user] then
            local ok, packages = pcall(packages_of, user, " -e")
            -- No list is a failed read, not a phone with every app off.
            if not ok or next(packages) == nil then
                phone.fail("cannot read which apps are enabled")
            end
            enabled[user] = packages
        end
        return enabled[user][package] == true
    end

    ---The main user's permission lines, as nix-android finds them in Android's report on the app.
    local function permission_lines(package)
        if not permissions[package] then
            permissions[package] = command.run(
                "reading the permissions of " .. package,
                [[set -o pipefail; . "$ENGINE/read-state.sh"
dump=$(adb shell "dumpsys package $PACKAGE" </dev/null | tr -d '\r') || exit
permission_user_block 0 <<<"$dump" || true
install_permission_block <<<"$dump"]],
                {
                    shell = { "bash", "-c" },
                    env = { ENGINE = phone.nix_android() .. "/engine", PACKAGE = package },
                }
            )
        end
        return permissions[package]
    end

    local values = {}
    for _, key in ipairs(keys) do
        local value = declared[key]
        local package = value --[[@as string]]
        local namespace, setting = key:match("^settings%.(%l+)%.(.+)$")
        local role = key:match("^roles%.(%l+)$")
        local permission = key:match("^permissions%.([^.]+)%..")
        if namespace == "global" or namespace == "secure" or namespace == "system" then
            local text = phone.shell("settings get --user 0 " .. namespace .. " " .. phone.quote(setting))
            if text ~= "null" then
                values[key] = setting_value(text, value)
            end
        elseif role == "browser" or role == "sms" or role == "dialer" or role == "home" then
            local holder = phone.shell("cmd role get-role-holders --user 0 android.app.role." .. role:upper())
            if holder ~= "" then
                values[key] = holder
            end
        elseif permission then
            local line = "  android.permission." .. permission .. ": granted="
            local _, stop = permission_lines(package):find(line, 1, true)
            local granted = stop and permission_lines(package):match("^%a+", stop + 1)
            if granted == "true" then
                values[key] = package
            elseif granted == "false" then
                values[key] = "not granted"
            end
        elseif key:find("^off%..") then
            values[key] = is_on("0", package) and "on" or package
        elseif key:find("^keep%-on%..") then
            values[key] = is_on("0", package) and package or "off"
        elseif key:find("^private%-space%-off%..") then
            if private == nil then
                private = private_user() or false
            end
            -- no private space, so nothing is on in it
            values[key] = private and is_on(private, package) and "on" or package
        else
            phone.fail("unknown key " .. key .. "; the README lists them")
        end
    end
    return values
end

---Refuse to switch off what a user needs to stay usable; Android would let adb do it.
---@param user string
---@param package string
local function refuse_in_use(user, package)
    for _, role in ipairs({ "HOME", "DIALER", "SMS" }) do
        if phone.shell("cmd role get-role-holders --user " .. user .. " android.app.role." .. role) == package then
            phone.fail(
                ("%s is the %s app of user %s; choose another one before switching it off"):format(
                    package,
                    role:lower(),
                    user
                )
            )
        end
    end
    local keyboard = phone.shell("settings get --user " .. user .. " secure default_input_method")
    if keyboard:sub(1, #package + 1) == package .. "/" then
        phone.fail(("%s is the keyboard of user %s; choose another one before switching it off"):format(package, user))
    end
end

---@param key string
---@param value SettingValue
---@return string text As Android stores it
local function setting_text(key, value)
    if type(value) == "boolean" then
        return value and "1" or "0"
    elseif type(value) == "number" then
        return value % 1 == 0 and ("%.0f"):format(value) or tostring(value)
    elseif type(value) ~= "string" then
        phone.fail(key .. " must be true, false, a number or text")
    end
    return value --[[@as string]]
end

---@param changes SettingsChange[]
function M.write(changes)
    local manifest = phone.manifest(phone.shell("getprop ro.product.cpu.abi"))
    local android = manifest.android
    local keep, private, engine_needed = {}, {}, false
    for _, change in ipairs(changes) do
        local key, to = change.key, change.to
        local family, rest = key:match("^([^.]+)%.(.+)$")
        engine_needed = engine_needed or (family ~= "keep-on" and family ~= "private-space-off")
        if family == "settings" then
            local namespace, setting = rest:match("^([^.]+)%.(.+)$")
            android.settings[namespace][setting] = setting_text(key, to)
        elseif family == "roles" then
            android.roles[rest] = to
        elseif family == "permissions" then
            -- [] from JSON: an empty Lua table would become {}.
            local entry = android.permissions[to] or json.decode('{"grant":[],"revoke":[],"flags":{}}')
            table.insert(entry.grant, "android.permission." .. rest:match("^[^.]+"))
            android.permissions[to] = entry
        elseif family == "off" then
            table.insert(android.disabled, to)
        elseif family == "keep-on" then
            table.insert(keep, to)
        elseif family == "private-space-off" then
            table.insert(private, to)
        end
    end

    -- Every refusal comes before the first write.
    for _, package in ipairs(android.disabled) do
        refuse_in_use("0", package)
    end
    if #keep > 0 then
        local installed = packages_of("0", "")
        for _, package in ipairs(keep) do
            if not installed[package] then
                phone.fail(
                    package
                        .. " must stay on, but it is not installed. If it came with the phone: adb shell pm install-existing --user 0 "
                        .. package
                )
            end
        end
    end
    local user = #private > 0 and private_user() or nil
    if #private > 0 and not user then
        phone.fail("this phone has no private space")
    end
    for _, package in ipairs(private) do
        refuse_in_use(user --[[@as string]], package)
    end

    if engine_needed then
        phone.converge(manifest)
    end
    -- One refusal does not stop the others.
    local refused = {}
    local function switch(verb, for_user, package)
        local ok, out = command.try('adb shell "pm $VERB --user $FOR_USER $PACKAGE" </dev/null', {
            VERB = verb,
            FOR_USER = for_user,
            PACKAGE = package,
        })
        if not ok then
            table.insert(
                refused,
                ("Android refused to %s %s for user %s: %s"):format(verb:match("^%a+"), package, for_user, out)
            )
        end
    end
    for _, package in ipairs(keep) do
        switch("enable", "0", package)
    end
    for _, package in ipairs(private) do
        switch("disable-user", user, package)
    end
    if #refused > 0 then
        phone.fail(table.concat(refused, "\n"))
    end
end

return M

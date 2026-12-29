-- What the two Android plugins share: the phone, over adb, and nix-android (unmodified, a mise tool),
-- which reads and changes it. Linked into both plugins' lib/, like command.lua.
local cmd = require("cmd")
local command = require("command")
local json = require("json")

local M = {}

-- JSON null, which a Lua table cannot hold as nil.
M.null = json.decode('{"null":null}').null

---Stop with a message for the person who ran mise.
---@param message string
function M.fail(message)
    error(PLUGIN.name .. ": " .. message, 0)
end

local nix_android_dir

---@return string dir Where mise installed nix-android
function M.nix_android()
    if not nix_android_dir then
        local ok, out = pcall(cmd.exec, "mise where http:nix-android")
        if not ok then
            M.fail(
                "http:nix-android is not installed; add it to [tools] in mise.toml (see README) and run 'mise install http:nix-android'"
            )
        end
        nix_android_dir = out:gsub("%s+$", "")
    end
    return nix_android_dir
end

---Stop when no phone answers: that is an error, not a phone with nothing on it.
function M.check()
    local ok, out = pcall(cmd.exec, "adb get-state")
    if not ok then
        local reason = command.reason(out)
        reason = reason:match(".*error: ([^\n]*)") or reason:match("^[^\n]*")
        M.fail(
            "no answer from the phone: "
                .. reason
                .. "\n"
                .. [[
Is it plugged in with USB debugging on, or connected over wireless debugging? `adb devices` must list it as "device"; when it says "unauthorized", accept the prompt on the phone.]]
        )
    end
end

---Quote a value for the phone's shell.
---@param value string
---@return string
function M.quote(value)
    return "'" .. value:gsub("'", "'\\''") .. "'"
end

---Run code in the phone's shell. No shell on this computer reads it first.
---@param code string
---@return string output Without carriage returns and the last newline
function M.shell(code)
    local out = command.run("`adb shell " .. code .. "`", code, { shell = { "adb", "shell" } })
    return (out:gsub("\r", ""):gsub("\n+$", ""))
end

---Write a new temporary file. A full disk stops here, not later as a wrong answer from half a file.
---@param content string
---@return string path The caller removes it
function M.temp_file(content)
    local path = os.tmpname()
    local file, err = io.open(path, "wb")
    if file then
        local written, write_err = file:write(content)
        -- a small write reaches the disk only here
        local closed, close_err = file:close()
        if written and closed then
            return path
        end
        err = write_err or close_err
        os.remove(path)
    end
    M.fail("could not write a temporary file: " .. tostring(err))
    return path
end

---A nix-android manifest that declares nothing yet. It starts as JSON because an empty Lua table would
---become {} where the engine wants [].
---@param abi string
---@return table
function M.manifest(abi)
    local manifest = json.decode([[{
        "manifestVersion": 6,
        "device": {"name": "phone", "user": 0},
        "apps": {"managed": [], "play": [], "attended": [], "cleanup": "none", "reown": false},
        "android": {"appLinks": {}, "appOps": {}, "darkMode": null, "dataSaver": {"enabled": null},
            "deviceidleExempt": [], "deviceidleUnexempt": [], "disabled": [], "doNotDisturb": {"mode": null},
            "inputMethod": {"default": null, "enabled": [], "disabled": []}, "locales": {}, "permissions": {},
            "roles": {}, "settings": {"global": {}, "secure": {}, "system": {}}, "suspended": [], "unsuspended": []}
    }]])
    manifest.device.abi = abi
    return manifest
end

---Make the phone match a manifest.
---@param manifest table
---@param adb? string Program it uses as adb
---@return string output What nix-android printed
function M.converge(manifest, adb)
    local engine = M.nix_android() .. "/engine/converge.sh"
    local path = M.temp_file(json.encode(manifest))
    local ok, out = command.try(
        '"$ENGINE" "$MANIFEST" --apply',
        { ENGINE = engine, MANIFEST = path, NIX_ANDROID_ADB = adb or "adb" }
    )
    os.remove(path)
    if not ok then
        M.fail(out)
    end
    return out
end

return M

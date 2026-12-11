local cmd = require("cmd")
local json = require("json")

---Shared code of the omp-config hooks: read and write omp settings through the `omp config` CLI.
---@class OmpConfig
local M = {}

-- Seconds an omp call may take. Every call reads or writes local files only; this stops a hung omp.
local TIMEOUT = 30

---Run omp from the home directory so no project `.omp` layer is read or written.
---@param label string Name of the call, for the error message
---@param command string Shell code; pass values through `env`, never splice them in
---@param env? table<string, string>
---@return string stdout
local function run(label, command, env)
    local ok, out = pcall(cmd.exec, command, { cwd = os.getenv("HOME"), env = env, timeout = TIMEOUT })
    if not ok then
        error("omp-config: `" .. label .. "` failed: " .. tostring(out), 0)
    end
    return out
end

---@param value any
---@return boolean
local function is_scalar(value)
    local kind = type(value)
    return kind == "boolean" or kind == "number" or kind == "string"
end

---True for a non-empty or empty Lua sequence whose elements are all booleans, numbers or strings.
---@param value any
---@return boolean
local function is_scalar_list(value)
    if type(value) ~= "table" then
        return false
    end
    local count = 0
    for _, item in pairs(value) do
        if not is_scalar(item) then
            return false
        end
        count = count + 1
    end
    return count == #value
end

---Convert one entry of `omp config list --json` to the value a TOML user writes.
---@param key string
---@param entry table `{ value?, type, description, redacted? }`
---@param null any The JSON null sentinel
---@return SettingValue|nil value nil when the setting is unset
local function to_lua(key, entry, null)
    if entry.redacted then
        error("omp-config: omp hides the value of the credential setting " .. key .. "; it cannot be declared", 0)
    end
    local value = entry.value
    if value == nil or value == null then
        return nil
    end
    local kind = entry.type
    local ok
    if kind == "boolean" then
        ok = type(value) == "boolean"
    elseif kind == "number" then
        ok = type(value) == "number"
    elseif kind == "string" or kind == "enum" then
        ok = type(value) == "string"
    elseif kind == "array" then
        ok = is_scalar_list(value)
    elseif kind == "record" then
        error("omp-config: " .. key .. " is a record; records cannot be declared in mise.toml", 0)
    else
        error("omp-config: omp reports an unknown type '" .. tostring(kind) .. "' for " .. key, 0)
    end
    if not ok then
        error("omp-config: " .. key .. " holds a value that cannot be written as a " .. kind .. " in mise.toml", 0)
    end
    return value
end

---Read what the global config.yml sets for each key. A key that omp does not know, or that
---config.yml does not set, is left out.
---@param keys string[]
---@return table<string, SettingValue>
function M.read(keys)
    local out = run("omp config list --json --scope global", "omp config list --json --scope global")
    local ok, data = pcall(json.decode, out)
    if not ok or type(data) ~= "table" then
        error("omp-config: `omp config list --json --scope global` did not print a JSON object", 0)
    end
    local null = json.decode("null")
    local values = {}
    for _, key in ipairs(keys) do
        local entry = data[key]
        if type(entry) == "table" then
            local value = to_lua(key, entry, null)
            if value ~= nil then
                values[key] = value
            end
        end
    end
    return values
end

---Format a number so omp's `Number()` parses back exactly the same value.
---@param key string
---@param n number
---@return string
local function format_number(key, n)
    if n ~= n or n == math.huge or n == -math.huge then
        error("omp-config: " .. key .. " is not a finite number", 0)
    end
    if n == math.floor(n) and math.abs(n) < 2 ^ 53 then
        return string.format("%.0f", n)
    end
    for precision = 15, 17 do
        local text = string.format("%." .. precision .. "g", n)
        if tonumber(text) == n then
            return text
        end
    end
    return string.format("%.17g", n)
end

---Format a value as the argument `omp config set` parses back to the same value.
---omp reads booleans from true/false, numbers with Number(), lists as JSON, and strings
---trimmed (a leading quote starts a JSON string), so a string that trimming or unquoting would
---change is sent as a JSON string.
---@param key string
---@param value SettingValue
---@return string
local function format_value(key, value)
    local kind = type(value)
    if kind == "boolean" then
        return tostring(value)
    elseif kind == "number" then
        return format_number(key, value)
    elseif kind == "string" then
        if value:find("^%s") or value:find("%s$") or value:sub(1, 1) == '"' then
            return json.encode(value)
        end
        return value
    elseif is_scalar_list(value) then
        -- json.encode writes an empty Lua table as {}
        if next(value) == nil then
            return "[]"
        end
        return json.encode(value)
    end
    error("omp-config: " .. key .. " must be a boolean, number, string or list of those", 0)
end

---Set one key in the global config.yml with `omp config set`.
---@param key string
---@param value SettingValue
function M.write(key, value)
    local text = format_value(key, value)
    run(
        "omp config set " .. key,
        'omp config set -- "$MISE_OMP_CONFIG_KEY" "$MISE_OMP_CONFIG_VALUE"',
        { MISE_OMP_CONFIG_KEY = key, MISE_OMP_CONFIG_VALUE = text }
    )
end

return M

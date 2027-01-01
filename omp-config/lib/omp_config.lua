local json = require("json")
local runner = require("command")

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
    local opts = { cwd = os.getenv("HOME"), env = env, timeout = TIMEOUT }
    return runner.run("omp-config: `" .. label .. "`", command, opts)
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

---@param args string Extra flags after `omp config list --json` (empty or `" --scope global"`)
---@return table<string, table>
---@return string raw
local function list_json(args)
    local label = "omp config list --json" .. args
    local out = run(label, label)
    local ok, data = pcall(json.decode, out)
    if not ok or type(data) ~= "table" then
        error("omp-config: `" .. label .. "` did not print a JSON object", 0)
    end
    return data, out
end

---@param key string
---@param entry table `{ value?, type, description, redacted? }`
local function refuse_unwritable(key, entry)
    if entry.redacted then
        error("omp-config: omp hides the value of the credential setting " .. key .. "; it cannot be declared", 0)
    end
    if entry.type == "record" then
        error(
            "omp-config: "
                .. key
                .. " is a record; declare individual entries under [bootstrap.settings.omp-config."
                .. key
                .. "]",
            0
        )
    end
end

---Find the omp record setting that `key` addresses an entry of, if any.
---Takes the longest matching record prefix so dotted record names and dotted entry names both work.
---@param key string
---@param defs table<string, table>
---@return string|nil record_key
---@return string|nil entry_key
---@return table|nil def
local function resolve_record_entry(key, defs)
    local best_record, best_entry, best_def
    for def_key, def in pairs(defs) do
        if type(def) == "table" and def.type == "record" then
            local prefix = def_key .. "."
            if key:sub(1, #prefix) == prefix and #key > #prefix then
                if not best_record or #def_key > #best_record then
                    best_record = def_key
                    best_entry = key:sub(#prefix + 1)
                    best_def = def
                end
            end
        end
    end
    return best_record, best_entry, best_def
end

---Read what the global config.yml sets for each key. A key that omp does not know, or that
---config.yml does not set, is left out.
---@param keys string[]
---@return table<string, SettingValue>
function M.read(keys)
    local data = list_json(" --scope global")
    local null = json.decode("null")
    local defs
    local values = {}
    for _, key in ipairs(keys) do
        local entry = data[key]
        if type(entry) == "table" then
            refuse_unwritable(key, entry)
            if entry.value ~= nil and entry.value ~= null then
                values[key] = entry.value
            end
        else
            if not defs then
                defs = list_json("")
            end
            local def = defs[key]
            if type(def) == "table" then
                refuse_unwritable(key, def)
            else
                local record_key, entry_key, record_def = resolve_record_entry(key, defs)
                if record_key and entry_key and record_def then
                    local global_record = data[record_key]
                    if record_def.redacted or (type(global_record) == "table" and global_record.redacted) then
                        error(
                            "omp-config: omp hides the value of the credential setting "
                                .. record_key
                                .. "; it cannot be declared",
                            0
                        )
                    end
                    if type(global_record) == "table" and type(global_record.value) == "table" then
                        local value = global_record.value[entry_key]
                        if value ~= nil and value ~= null then
                            values[key] = value
                        end
                    end
                end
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

---Validate a record entry value and report whether it is an empty list.
---@param key string
---@param value SettingValue
---@return boolean is_empty_list
local function validate_record_entry_value(key, value)
    local kind = type(value)
    if kind == "boolean" or kind == "string" then
        return false
    elseif kind == "number" then
        format_number(key, value)
        return false
    elseif is_scalar_list(value) then
        return next(value) == nil
    end
    error("omp-config: " .. key .. " must be a boolean, number, string or list of those", 0)
end

---@param s string
---@param pos number
---@return number
local function skip_ws(s, pos)
    return s:match("^[ \t\r\n]*()", pos)
end

---@param s string
---@param pos number
---@return number|nil
local function scan_string(s, pos)
    local i = pos + 1
    while i <= #s do
        local b = s:byte(i)
        if b == 34 then
            return i + 1
        end
        i = i + (b == 92 and 2 or 1)
    end
    return nil
end

---@param s string
---@param pos number
---@param on_member? fun(key: string, val_pos: number): boolean?
---@return number|nil
local function scan_value(s, pos, on_member)
    local p = skip_ws(s, pos)
    local b = s:byte(p)
    if not b then
        return nil
    elseif b == 34 then
        return scan_string(s, p)
    elseif b ~= 123 and b ~= 91 then
        return s:match("^[^ \t\r\n,%]}]+()", p)
    end
    local close = b == 123 and 125 or 93
    p = skip_ws(s, p + 1)
    if s:byte(p) == close then
        return p + 1
    end
    while true do
        local val_pos = p
        if b == 123 then
            if s:byte(p) ~= 34 then
                return nil
            end
            local key_end = scan_string(s, p)
            if not key_end then
                return nil
            end
            local key = on_member and json.decode(s:sub(p, key_end - 1)) or nil
            p = skip_ws(s, key_end)
            if s:byte(p) ~= 58 then
                return nil
            end
            val_pos = skip_ws(s, p + 1)
            if on_member and type(key) == "string" and on_member(key, val_pos) then
                return val_pos
            end
        end
        local next_p = scan_value(s, val_pos)
        if not next_p then
            return nil
        end
        p = skip_ws(s, next_p)
        local sep = s:byte(p)
        if sep == close then
            return p + 1
        elseif sep ~= 44 then
            return nil
        end
        p = skip_ws(s, p + 1)
    end
end

---Find keys inside `raw[record_key].value` whose JSON value is an empty array `[]`.
---Lua's json.decode turns both `[]` and `{}` into `{}`; scanning the raw JSON preserves the distinction.
---@param raw string
---@param record_key string
---@return table<string, boolean>
local function find_empty_list_entries(raw, record_key)
    local empty_lists = {}
    local record_pos, val_pos
    scan_value(raw, 1, function(k, vp)
        if k == record_key then
            record_pos = vp
            return true
        end
    end)
    if not record_pos then
        return empty_lists
    end
    scan_value(raw, record_pos, function(k, vp)
        if k == "value" then
            val_pos = vp
            return true
        end
    end)
    if not val_pos or raw:byte(val_pos) ~= 123 then
        return empty_lists
    end
    scan_value(raw, val_pos, function(k, vp)
        if raw:byte(vp) == 91 and raw:byte(skip_ws(raw, vp + 1)) == 93 then
            empty_lists[k] = true
        end
    end)
    return empty_lists
end

---Encode a record table as a JSON object with sorted keys for deterministic output.
---`empty_lists` marks keys whose empty Lua table `{}` must serialize as `[]` rather than `{}`.
---@param record table<string, any>
---@param empty_lists table<string, boolean>
---@return string
local function encode_record(record, empty_lists)
    local sorted = {}
    for k in pairs(record) do
        sorted[#sorted + 1] = k
    end
    table.sort(sorted)
    local parts = {}
    for i, k in ipairs(sorted) do
        local v = record[k]
        local encoded
        if empty_lists[k] then
            encoded = "[]"
        elseif type(v) == "number" then
            encoded = format_number(k, v)
        else
            encoded = json.encode(v)
        end
        parts[i] = json.encode(k) .. ":" .. encoded
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

---@param key string
---@param value SettingValue
local function write_scalar(key, value)
    local text = format_value(key, value)
    run(
        "omp config set " .. key,
        'omp config set -- "$MISE_OMP_CONFIG_KEY" "$MISE_OMP_CONFIG_VALUE"',
        { MISE_OMP_CONFIG_KEY = key, MISE_OMP_CONFIG_VALUE = text }
    )
end

---Apply a batch of changes to the global config.yml with `omp config set`.
---Changes to entries of the same record are merged into the current record and written once.
---@param changes SettingsChange[]
function M.write_all(changes)
    if #changes == 0 then
        return
    end
    local defs = list_json("")
    local null = json.decode("null")
    local global, global_raw
    local written_records = {}

    for i, change in ipairs(changes) do
        local key = change.key
        local def = defs[key]
        if type(def) == "table" then
            refuse_unwritable(key, def)
            write_scalar(key, change.to)
        else
            local record_key, entry_key, record_def = resolve_record_entry(key, defs)
            if record_key and entry_key and record_def then
                if not written_records[record_key] then
                    written_records[record_key] = true
                    if not global then
                        global, global_raw = list_json(" --scope global")
                    end
                    local global_record = global[record_key]
                    if record_def.redacted or (type(global_record) == "table" and global_record.redacted) then
                        error(
                            "omp-config: omp hides the value of the credential setting "
                                .. record_key
                                .. "; it cannot be declared",
                            0
                        )
                    end
                    local merged = {}
                    if type(global_record) == "table" and type(global_record.value) == "table" then
                        for existing_k, existing_v in pairs(global_record.value) do
                            if existing_v ~= null then
                                merged[existing_k] = existing_v
                            end
                        end
                    end
                    local empty_lists = find_empty_list_entries(global_raw, record_key)
                    for j = i, #changes do
                        local c = changes[j]
                        local rk, ek = resolve_record_entry(c.key, defs)
                        if rk == record_key and ek then
                            local is_empty = validate_record_entry_value(c.key, c.to)
                            merged[ek] = c.to
                            if is_empty then
                                empty_lists[ek] = true
                            else
                                empty_lists[ek] = nil
                            end
                        end
                    end
                    run(
                        "omp config set " .. record_key,
                        'omp config set -- "$MISE_OMP_CONFIG_KEY" "$MISE_OMP_CONFIG_VALUE"',
                        {
                            MISE_OMP_CONFIG_KEY = record_key,
                            MISE_OMP_CONFIG_VALUE = encode_record(merged, empty_lists),
                        }
                    )
                end
            else
                write_scalar(key, change.to)
            end
        end
    end
end

return M

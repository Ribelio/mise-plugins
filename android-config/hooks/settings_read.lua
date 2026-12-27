local cmd = require("cmd")
local json = require("json")

---Report what the phone holds for each declared key. Read-only.
---@param self Plugin
---@param ctx SettingsReadCtx
---@return SettingsReadResult
function PLUGIN:SettingsRead(ctx)
    if #ctx.keys == 0 then
        return { values = {} }
    end
    local env = {
        PLUGIN_DIR = RUNTIME.pluginDirPath,
        KEYS = table.concat(ctx.keys, "\n"),
        DECLARED = json.encode(ctx.declared),
    }
    return { values = json.decode(cmd.exec('bash "$PLUGIN_DIR/bin/config.sh" read', { env = env })) }
end

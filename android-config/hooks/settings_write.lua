local cmd = require("cmd")
local json = require("json")

---Write each changed key. Keys not in `ctx.changes` are never touched.
---@param self Plugin
---@param ctx SettingsWriteCtx
---@return SettingsWriteResult?
function PLUGIN:SettingsWrite(ctx)
    local env = { PLUGIN_DIR = RUNTIME.pluginDirPath, CHANGES = json.encode(ctx.changes) }
    cmd.exec('bash "$PLUGIN_DIR/bin/config.sh" write', { env = env })
end

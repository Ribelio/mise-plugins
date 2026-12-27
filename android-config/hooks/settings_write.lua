local settings = require("android_settings")

---Write each changed key. Keys not in `ctx.changes` are never touched.
---@param self Plugin
---@param ctx SettingsWriteCtx
---@return SettingsWriteResult?
function PLUGIN:SettingsWrite(ctx)
    settings.write(ctx.changes)
end

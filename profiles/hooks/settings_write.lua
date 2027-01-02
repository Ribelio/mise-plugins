local profiles = require("profiles")

---Make shortcuts, rename vault folders, set folder icons and write the manifest for the keys that differ.
---@param self Plugin
---@param ctx SettingsWriteCtx
---@return SettingsWriteResult
function PLUGIN:SettingsWrite(ctx)
    return { follow_up = profiles.write(ctx.changes, ctx.declared) }
end

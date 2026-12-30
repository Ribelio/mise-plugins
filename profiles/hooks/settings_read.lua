local profiles = require("profiles")

---Return what the profile folders and the vault hold for each declared key.
---@param self Plugin
---@param ctx SettingsReadCtx
---@return SettingsReadResult
function PLUGIN:SettingsRead(ctx)
    return { values = profiles.read(ctx.keys, ctx.declared) }
end

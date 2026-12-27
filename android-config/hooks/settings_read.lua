local settings = require("android_settings")

---Report what the phone holds for each declared key. Read-only.
---@param self Plugin
---@param ctx SettingsReadCtx
---@return SettingsReadResult
function PLUGIN:SettingsRead(ctx)
    if #ctx.keys == 0 then
        return { values = {} }
    end
    return { values = settings.read(ctx.keys, ctx.declared) }
end

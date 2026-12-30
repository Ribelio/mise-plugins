local kata_config = require("kata_config")

---Return what Kata and the project folders hold for each declared key.
---@param self Plugin
---@param ctx SettingsReadCtx
---@return SettingsReadResult
function PLUGIN:SettingsRead(ctx)
    return { values = kata_config.read(ctx.keys, ctx.declared) }
end

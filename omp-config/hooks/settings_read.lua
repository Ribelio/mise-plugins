local omp_config = require("omp_config")

---Report the value config.yml sets for each requested key.
---@param self Plugin
---@param ctx SettingsReadCtx
---@return SettingsReadResult
function PLUGIN:SettingsRead(ctx)
    return { values = omp_config.read(ctx.keys) }
end

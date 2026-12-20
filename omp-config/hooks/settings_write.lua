local omp_config = require("omp_config")

---Write each changed key with `omp config set`.
---@param self Plugin
---@param ctx SettingsWriteCtx
---@return SettingsWriteResult
function PLUGIN:SettingsWrite(ctx)
    omp_config.write_all(ctx.changes)
    return {}
end

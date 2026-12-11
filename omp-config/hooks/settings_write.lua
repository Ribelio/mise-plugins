local omp_config = require("omp_config")

---Write each changed key with `omp config set`.
---@param self Plugin
---@param ctx SettingsWriteCtx
---@return SettingsWriteResult
function PLUGIN:SettingsWrite(ctx)
    for _, change in ipairs(ctx.changes) do
        omp_config.write(change.key, change.to)
    end
    return {}
end

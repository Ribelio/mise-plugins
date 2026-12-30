---Refuse to write; mise only accepts a settings plugin that has this hook.
---@param self Plugin
---@param ctx SettingsWriteCtx
---@return SettingsWriteResult
function PLUGIN:SettingsWrite(ctx)
    error("kata-config only reads for now; Kata was not changed (" .. #ctx.changes .. " differ)", 0)
end

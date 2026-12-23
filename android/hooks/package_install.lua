local apps = require("android_apps")

---Install each missing app at its pin; --update moves the pins to the newest releases first.
---@param self Plugin
---@param ctx PackageActionCtx
function PLUGIN:PackageInstall(ctx)
    apps.ensure(ctx, ctx.update == true)
end

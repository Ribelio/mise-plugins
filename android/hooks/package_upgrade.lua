local apps = require("android_apps")

---Move each app's pin to the newest release and install it. A dry run compares with the current pins.
---@param self Plugin
---@param ctx PackageActionCtx
function PLUGIN:PackageUpgrade(ctx)
    apps.ensure(ctx, true)
end

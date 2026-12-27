local apps = require("android_apps")

---Which requested apps the phone's main user has. Read-only. mise compares an app's version with its
---value in mise.toml, so a declared app reports that value, its source, and not its versionCode.
---@param self Plugin
---@param ctx PackageInstalledCtx
---@return PackageInstalledResult
function PLUGIN:PackageInstalled(ctx)
    local results = {}
    if #ctx.packages == 0 then
        return { packages = results }
    end
    local installed = apps.installed(ctx.packages)
    for _, pkg in ipairs(ctx.packages) do
        local code = installed[pkg.name]
        table.insert(results, {
            name = pkg.name,
            state = code and "installed" or "missing",
            version = code and (pkg.version or ("%d"):format(code)),
        })
    end
    return { packages = results }
end

local cmd = require("cmd")

---Which requested apps the phone's main user has, with their versionCodes. Read-only.
---@param self Plugin
---@param ctx PackageInstalledCtx
---@return PackageInstalledResult
function PLUGIN:PackageInstalled(ctx)
    local results = {}
    if #ctx.packages == 0 then
        return { packages = results }
    end
    local installed = {}
    local out = cmd.exec('bash "$PLUGIN_DIR/bin/apps.sh" list', { env = { PLUGIN_DIR = RUNTIME.pluginDirPath } })
    for name, code in out:gmatch("package:(%S+) versionCode:(%d+)") do
        installed[name] = code
    end
    for _, pkg in ipairs(ctx.packages) do
        local version = installed[pkg.name:match("^[^@#]+")] -- the source follows the package id
        table.insert(results, { name = pkg.name, state = version and "installed" or "missing", version = version })
    end
    return { packages = results }
end

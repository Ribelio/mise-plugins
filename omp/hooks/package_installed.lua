local cli = require("omp_cli")
local parse = require("omp_parse")

---Report which requested plugins are installed in omp's user scope. Read-only.
---@param self Plugin
---@param ctx PackageInstalledCtx
---@return PackageInstalledResult
function PLUGIN:PackageInstalled(ctx)
    local installed = cli.installed()
    local markets = cli.marketplaces()
    local results = {}
    for _, pkg in ipairs(ctx.packages) do
        local req = parse.request(pkg.name)
        local market = parse.find_market(markets, req)
        local version = market and installed[req.plugin .. "@" .. market.name]
        results[#results + 1] = {
            name = pkg.name,
            state = version and "installed" or "missing",
            version = version or nil,
        }
    end
    return { packages = results }
end

local cli = require("omp_cli")
local parse = require("omp_parse")

---Remove the given plugins from user scope. Never removes a marketplace.
---@param self Plugin
---@param ctx PackageUninstallCtx
function PLUGIN:PackageUninstall(ctx)
    local markets = cli.marketplaces()
    for _, pkg in ipairs(ctx.packages) do
        local req = parse.request(pkg.name)
        local market = parse.find_market(markets, req)
        if not market then
            error("cannot uninstall " .. pkg.name .. ": marketplace '" .. req.source .. "' is not registered", 0)
        end
        local id = req.plugin .. "@" .. market.name
        print("uninstalling " .. id)
        cli.uninstall(id)
    end
end

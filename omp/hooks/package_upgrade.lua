local cli = require("omp_cli")
local parse = require("omp_parse")

---Upgrade only the plugins omp lists as outdated: `omp plugin upgrade <id>` reinstalls even a current plugin.
---@param self Plugin
---@param ctx PackageActionCtx
function PLUGIN:PackageUpgrade(ctx)
    if ctx.update then
        if ctx.dry_run then
            print("would refresh marketplace catalogs")
        else
            cli.update_marketplaces()
        end
    end
    local markets = cli.marketplaces()
    local outdated = cli.outdated()
    for _, pkg in ipairs(ctx.packages) do
        local req = parse.request(pkg.name)
        local market = parse.find_market(markets, req)
        local id = market and (req.plugin .. "@" .. market.name)
        local newer = id and outdated[id]
        if id and newer then
            if ctx.dry_run then
                print("would upgrade " .. id .. ": " .. newer.from .. " -> " .. newer.to)
            else
                print("upgrading " .. id .. ": " .. newer.from .. " -> " .. newer.to)
                cli.upgrade(id)
            end
        end
    end
end

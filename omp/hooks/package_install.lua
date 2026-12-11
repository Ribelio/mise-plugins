local cli = require("omp_cli")
local parse = require("omp_parse")

---Add the marketplace when it is not registered, then install each plugin in user scope.
---@param self Plugin
---@param ctx PackageActionCtx
function PLUGIN:PackageInstall(ctx)
    if ctx.update then
        if ctx.dry_run then
            print("would refresh marketplace catalogs")
        else
            cli.update_marketplaces()
        end
    end
    local markets = cli.marketplaces()
    for _, pkg in ipairs(ctx.packages) do
        local req = parse.request(pkg.name)
        local market = parse.find_market(markets, req)
        if not market then
            if req.catalog_only then
                error(
                    "marketplace '" .. req.source .. "' is not registered; name it as <plugin>@<owner/repo> to add it",
                    0
                )
            end
            if ctx.dry_run then
                print("would add marketplace " .. req.source)
                -- The catalog name is known only after the add; a placeholder keeps the add once per source.
                market = { name = "<marketplace of " .. req.source .. ">", source = req.source }
                markets[#markets + 1] = market
            else
                print("adding marketplace " .. req.source)
                cli.add_marketplace(req.source)
                markets = cli.marketplaces()
                market = parse.find_market(markets, req)
                if not market then
                    error("omp added " .. req.source .. " but `omp plugin marketplace list` does not show it", 0)
                end
            end
        end
        local id = req.plugin .. "@" .. market.name
        if ctx.dry_run then
            print("would install " .. id)
        else
            print("installing " .. id)
            cli.install(id)
        end
    end
end

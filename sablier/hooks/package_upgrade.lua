local docker = require("sablier_docker")
local project = require("sablier_project")

---Recreate, still stopped, the containers of each group whose compose config changed. A running
---one is skipped: recreating it would stop it under Sablier. mise sends only installed groups
---(every service has a container); `apply` handles the missing ones.
---@param self Plugin
---@param ctx PackageActionCtx
function PLUGIN:PackageUpgrade(ctx)
    local res = project.resolver(docker)
    local targets = {}
    for _, pkg in ipairs(ctx.packages) do
        local p, reason = res:resolve(pkg.name)
        if p then
            table.insert(targets, { name = pkg.name, project = p })
        elseif reason == "no_project" or reason == "not_in_monorepo" then
            res:require_project(pkg.name)
        end
    end
    for _, target in ipairs(targets) do
        for _, c in ipairs(res:compare(target.project, target.name).stale) do
            -- Read again right before acting: Sablier may have started it since the listing.
            local state = docker.state(c.name)
            if state ~= "created" and state ~= "exited" then
                print("skipping " .. c.name .. ": it is " .. state .. "; upgrade again when Sablier has stopped it")
            elseif ctx.dry_run then
                print("would recreate " .. c.name .. " (stopped) from the changed config of " .. c.service)
            else
                print("recreating " .. c.name .. " (stopped) from the changed config of " .. c.service)
                docker.create(target.project.dir, { c.service })
            end
        end
    end
end

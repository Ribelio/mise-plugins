local docker = require("sablier_docker")
local project = require("sablier_project")

---Create the containers a group is missing, stopped, in the compose project that defines it.
---Only services with no container are passed to compose, so nothing that exists is recreated and
---nothing is started: Sablier wakes the group on demand.
---@param self Plugin
---@param ctx PackageActionCtx
function PLUGIN:PackageInstall(ctx)
    local res = project.resolver(docker)
    local targets = {}
    for _, pkg in ipairs(ctx.packages) do
        table.insert(targets, { name = pkg.name, project = res:require_project(pkg.name) })
    end
    for _, target in ipairs(targets) do
        local g = res:compare(target.project, target.name)
        if #g.missing > 0 then
            local what = "create " .. table.concat(g.missing, " ") .. " (stopped) in " .. target.project.dir
            if ctx.dry_run then
                print("would " .. what)
            else
                print(what)
                docker.create(target.project.dir, g.missing)
            end
        end
    end
end

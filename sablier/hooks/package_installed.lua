local docker = require("sablier_docker")
local group = require("sablier_group")
local project = require("sablier_project")

---A group the compose project here defines is installed when each of its services has a container
---in this project, running or stopped; the version text counts them and the stale ones. A group
---it does not define (or with no compose file here) has nothing to compare with, so it is installed
---when any container carries its labels. That is what prune needs: it may run anywhere, even after
---the group left the compose file, and mise forgets a group this hook reports missing.
---Read-only.
---@param self Plugin
---@param ctx PackageInstalledCtx
---@return PackageInstalledResult
function PLUGIN:PackageInstalled(ctx)
    local res = project.resolver(docker)
    local counts -- by label, read only if a group needs it
    local results = {}
    for _, pkg in ipairs(ctx.packages) do
        local p, reason = res:resolve(pkg.name)
        if p then
            local g = res:compare(p, pkg.name)
            if #g.missing > 0 and #g.missing < #g.services then
                -- mise shows no version for a missing package, so say what is there.
                print(pkg.name .. ": " .. group.describe(g) .. "; none for " .. table.concat(g.missing, " "))
            end
            table.insert(results, {
                name = pkg.name,
                -- A partial group is missing, so apply creates the services that have no container.
                state = #g.missing == 0 and "installed" or "missing",
                version = group.describe(g),
            })
        else
            counts = counts or docker.group_counts()
            local count = counts[pkg.name]
            local where = reason == "not_in_single" and "the compose file here has no such group"
                or reason == "not_in_monorepo" and ("no compose project under " .. res.monorepo_root .. " has such a group")
                or "no compose file here"
            table.insert(results, {
                name = pkg.name,
                state = count and "installed" or "missing",
                version = count and (count .. (count == 1 and " container" or " containers") .. " by label; " .. where),
            })
        end
    end
    return { packages = results }
end

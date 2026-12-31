-- Tern plugins have no releases, so a version is the date of a commit that touched the plugin's folder.
function PLUGIN:BackendListVersions(ctx)
    local dates = require("cmd").exec(
        'IFS=/ read -r owner repo path <<<"$TOOL"; gh api "repos/$owner/$repo/commits?per_page=100&path=$path" '
            .. "--jq '[.[].commit.committer.date] | unique[]'",
        { shell = { "bash", "-c" }, env = { TOOL = ctx.tool } }
    )
    local versions = {}
    for date in dates:gmatch("%S+") do
        local version = date:gsub("[-T]", "."):gsub("[:Z]", "")
        table.insert(versions, { version = version, created_at = date })
    end
    return { versions = versions }
end

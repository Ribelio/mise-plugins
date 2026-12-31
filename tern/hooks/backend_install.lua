function PLUGIN:BackendInstall(ctx)
    local date = ctx.version:gsub("^(%d+)%.(%d+)%.(%d+)%.(%d%d)(%d%d)(%d%d)$", "%1-%2-%3T%4:%5:%6Z")
    require("cmd").exec(
        [[
        set -euo pipefail
        IFS=/ read -r owner repo path <<<"$TOOL"
        commit=$(gh api "repos/$owner/$repo/commits?per_page=1&path=$path&until=$DATE" --jq '.[0].sha')
        clone=$(mktemp -d)
        trap 'rm -rf "$clone"' EXIT
        git -C "$clone" init -q
        git -C "$clone" remote add origin "https://github.com/$owner/$repo"
        git -C "$clone" fetch -q --depth 1 --filter=blob:none origin "$commit"
        mkdir -p "$DIR"
        git -C "$clone" archive "$commit:$path" | tar -x -C "$DIR"
        tern plugin link "$DIR"
        ]],
        { shell = { "bash", "-c" }, env = { TOOL = ctx.tool, DATE = date, DIR = ctx.install_path } }
    )
    return {}
end

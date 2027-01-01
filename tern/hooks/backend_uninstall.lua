-- An upgrade has already linked the new version by now, so only a link to this one goes.
function PLUGIN:BackendUninstall(ctx)
    require("cmd").exec(
        [[
        set -euo pipefail
        dir=$(tern plugin dir)
        shopt -s nullglob
        for link in "$dir"/*.path; do
            if grep -qxF "$DIR" "$link"; then
                tern plugin unlink "$(basename "$link" .path)"
            fi
        done
        ]],
        { shell = { "bash", "-c" }, env = { DIR = ctx.install_path } }
    )
    return {}
end

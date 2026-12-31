-- An upgrade has already linked the new version by now, so only a link to this one goes.
function PLUGIN:BackendUninstall(ctx)
    require("cmd").exec(
        [[
        link=$(grep -lxF "$DIR" "$(tern plugin dir)"/*.path) || exit 0
        tern plugin unlink "$(basename "$link" .path)"
        ]],
        { shell = { "bash", "-c" }, env = { DIR = ctx.install_path } }
    )
    return {}
end

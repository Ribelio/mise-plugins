local cmd = require("cmd")

local M = {}

-- mise shows a hook's stderr only when it fails; warnings must show either way.
-- ARGS is split at its newlines, never evaluated.
local COMMAND = [[
set -f
IFS='
'
out=$(bash "$PLUGIN_DIR/bin/apps.sh" $ARGS 2>&1) || { printf '%s\n' "$out" >&2; exit 1; }
printf '%s\n' "$out"
]]

---Run apps.sh with one argument per flag and package; a package goes as PKG=SOURCE. mise passes its
---source as the version, and none for an app named on the command line: apps.sh looks that one up.
---@param args string[]
---@param packages PackageRequest[]
---@return string
function M.run(args, packages)
    for _, pkg in ipairs(packages) do
        table.insert(args, pkg.version and pkg.name .. "=" .. pkg.version or pkg.name)
    end
    return cmd.exec(COMMAND, { env = { PLUGIN_DIR = RUNTIME.pluginDirPath, ARGS = table.concat(args, "\n") } })
end

---Bring each app up to its locked version; one already there or newer is left alone.
---@param ctx PackageActionCtx
---@param update boolean Move the pins to the newest releases first
function M.ensure(ctx, update)
    local args = { "ensure" }
    if ctx.dry_run then
        table.insert(args, "--dry-run")
    end
    if update then
        table.insert(args, "--update")
    end
    for line in M.run(args, ctx.packages):gmatch("[^\n]+") do
        print(line)
    end
end

return M

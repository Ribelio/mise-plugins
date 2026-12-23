local cmd = require("cmd")

local M = {}

-- mise shows a hook's stderr only when it fails; warnings must show either way.
-- ARGS is split into words, never evaluated.
local COMMAND = [[
set -f
out=$(bash "$PLUGIN_DIR/bin/apps.sh" $ARGS 2>&1) || { printf '%s\n' "$out" >&2; exit 1; }
printf '%s\n' "$out"
]]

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
    for _, pkg in ipairs(ctx.packages) do
        table.insert(args, pkg.name)
    end
    local env = { PLUGIN_DIR = RUNTIME.pluginDirPath, ARGS = table.concat(args, " ") }
    local out = cmd.exec(COMMAND, { env = env })
    for line in out:gmatch("[^\n]+") do
        print(line)
    end
end

return M

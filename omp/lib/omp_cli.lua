-- Runs omp. Every command starts in $HOME so a project's .omp layer is never read
-- or written, and passes names through the environment, never the command line.
local cmd = require("cmd")
local parse = require("omp_parse")

local M = {}

---@param label string What to show in the error
---@param command string Shell code; names go through env
---@param env? table<string, string>
---@param timeout number Seconds
---@return string
local function run(label, command, env, timeout)
    local ok, out = pcall(cmd.exec, command, { cwd = os.getenv("HOME"), env = env, timeout = timeout })
    if not ok then
        error("`" .. label .. "` failed: " .. tostring(out), 0)
    end
    return out
end

---@return table<string, string>
function M.installed()
    return parse.installed(run("omp plugin list --json", "omp plugin list --json", nil, 30))
end

---@return OmpMarket[]
function M.marketplaces()
    return parse.marketplaces(run("omp plugin marketplace list", "omp plugin marketplace list", nil, 30))
end

---@return table<string, OmpUpgrade>
function M.outdated()
    return parse.outdated(run("omp plugin upgrade --dry-run", "omp plugin upgrade --dry-run", nil, 120))
end

function M.update_marketplaces()
    run("omp plugin marketplace update", "omp plugin marketplace update", nil, 120)
end

---@param source string
function M.add_marketplace(source)
    run(
        "omp plugin marketplace add " .. source,
        'omp plugin marketplace add "$OMP_SOURCE"',
        { OMP_SOURCE = source },
        120
    )
end

---@param id string "<plugin>@<catalog>"
function M.install(id)
    run("omp plugin install --scope user " .. id, 'omp plugin install --scope user "$OMP_ID"', { OMP_ID = id }, 180)
end

---@param id string
function M.upgrade(id)
    run("omp plugin upgrade --scope user " .. id, 'omp plugin upgrade --scope user "$OMP_ID"', { OMP_ID = id }, 180)
end

---@param id string
function M.uninstall(id)
    run("omp plugin uninstall --scope user " .. id, 'omp plugin uninstall --scope user "$OMP_ID"', { OMP_ID = id }, 60)
end

return M

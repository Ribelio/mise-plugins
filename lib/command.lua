-- Runs programs for the hooks. One file for all five plugins, linked into each one's lib/: mise
-- clones the whole repository for a plugin, so the link holds in an install too.
local cmd = require("cmd")

local M = {}

---@param what string The command as the error names it
---@param command string Shell code; values go through opts.env, never spliced in
---@param opts? CmdExecOpts
---@return string stdout
function M.run(what, command, opts)
    local ok, out = pcall(cmd.exec, command, opts or {})
    if not ok then
        error(what .. " failed: " .. tostring(out), 0)
    end
    return out
end

---A caught error as the program itself put it, without mise's wrapping and stack trace.
---@param err any
---@return string
function M.reason(err)
    local text = tostring(err):gsub("\n?stack traceback:.*", ""):gsub("^runtime error: ", "")
    text = text:gsub("^Command failed with status [^\n]-: %d+: ", "")
    return (text:gsub("%s+$", ""))
end

---Run a command that may fail, and return whether it worked with all it printed. cmd.exec alone
---drops stderr when a command works, and stdout when it fails.
---@param command string Shell code for sh
---@param env? table<string, string>
---@return boolean ok
---@return string output
function M.try(command, env)
    local wrapped = "out=$( { "
        .. command
        .. "\n} 2>&1 ) || { printf '%s\\n' \"$out\" >&2; exit 1; }\nprintf '%s\\n' \"$out\""
    local ok, out = pcall(cmd.exec, wrapped, { env = env })
    if not ok then
        return false, M.reason(out)
    end
    return true, (out:gsub("%s+$", ""))
end

return M

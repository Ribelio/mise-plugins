-- Talks to the running Obsidian app through its `obsidian` command.
local json = require("json")
local runner = require("command")

local M = {}

---The vault that holds a path: the nearest folder above it with `.obsidian`, or nil.
---@param path string
---@return string?
function M.root(path)
    local out = runner.run(
        "looking for the vault",
        'd=$P; while [ "$d" != / ] && [ ! -d "$d/.obsidian" ]; do d=$(dirname "$d"); done; printf %s "$d"',
        { env = { P = path } }
    )
    return out ~= "/" and out or nil
end

---Whether the app is open. The command would start a closed app, so ask the process list.
---@return boolean
function M.is_open()
    return (runner.try("pgrep -f 'obsidian/app[.]asar' > /dev/null"))
end

---Run a JavaScript function in the app and return what it resolves to.
---@param root string The vault's folder
---@param fn string An async function that takes one argument and returns a table
---@param arg table
---@return table
function M.call(root, fn, arg)
    if not M.is_open() then
        error("Obsidian is closed; open the vault " .. root .. " and run this again", 0)
    end
    local code = "(async(a)=>{try{return JSON.stringify(await ("
        .. fn
        .. ")(a))}catch(e){return JSON.stringify({error:String(e.message||e)})}})("
        .. json.encode(arg)
        .. ")"
    local out = runner.run("obsidian eval", 'obsidian vault="$VAULT" eval code="$CODE"', {
        env = { VAULT = root:match("([^/]+)$"), CODE = code },
    })
    local ok, result = pcall(json.decode, out:match("=> (.*)") or "")
    if not ok or type(result) ~= "table" then
        error("obsidian eval did not answer: " .. out, 0)
    end
    if result.error then
        error("Obsidian: " .. result.error, 0)
    end
    return result
end

return M

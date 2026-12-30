local json = require("json")
local runner = require("command")

---Reads Kata's project layout through the `kata` CLI and each project folder's `.kata.toml`.
---@class KataConfig
local M = {}

-- Seconds the call may take: the daemon can be on another machine.
local TIMEOUT = 30
local LIST = "kata projects list --json"

---@return table[] projects Each `{ name, metadata, active, … }`
local function projects()
    local out = runner.run("kata-config: `" .. LIST .. "`", LIST, { cwd = os.getenv("HOME"), timeout = TIMEOUT })
    local ok, data = pcall(json.decode, out)
    if not ok or type(data) ~= "table" or type(data.projects) ~= "table" then
        error("kata-config: `" .. LIST .. "` did not print a list of projects", 0)
    end
    return data.projects
end

---The declared folder when its `.kata.toml` names the project, else what is wrong with it.
---@param folder string
---@param project string
---@return string
local function check_folder(folder, project)
    if folder == "" then
        return ""
    end
    -- shortcut: reads the file itself, until Kata can resolve a folder without changing anything
    local file = io.open((folder:gsub("^~/", os.getenv("HOME") .. "/")) .. "/.kata.toml")
    if not file then
        return "no .kata.toml there"
    end
    local text = file:read("*a")
    file:close()
    local bound = ("\n" .. text):match('\n%s*%[project%].-\n%s*name%s*=%s*"([^"]*)"')
    if bound == project then
        return folder
    end
    return "belongs to " .. (bound or "no project")
end

---Read the declared keys:
---`projects.<name>.area`, its sidebar heading, "" for none;
---`projects.<name>.folder`, the folder whose work it holds, "" for none;
---`inbox`, the inbox project; `undeclared`, the projects in Kata that no line declares.
---A project Kata lacks is left out, so it shows as unset.
---@param keys string[]
---@param declared table<string, SettingValue>
---@return table<string, SettingValue>
function M.read(keys, declared)
    local areas, inbox = {}, nil
    for _, project in ipairs(projects()) do
        if project.active then
            local metadata = project.metadata or {}
            areas[project.name] = type(metadata.area) == "string" and metadata.area or ""
            if metadata.role == "inbox" then
                inbox = project.name
            end
        end
    end

    local values, seen = {}, {}
    for _, key in ipairs(keys) do
        local name, field = key:match("^projects%.(.+)%.(%a+)$")
        if field == "area" or field == "folder" then
            seen[name] = true
            local other = field == "area" and "folder" or "area"
            if declared["projects." .. name .. "." .. other] == nil then
                error("kata-config: projects." .. name .. " has no " .. other .. '; write "" for none', 0)
            end
            if areas[name] then
                values[key] = field == "area" and areas[name] or check_folder(tostring(declared[key]), name)
            end
        elseif key == "inbox" then
            values.inbox = inbox
        elseif key ~= "undeclared" then
            error("kata-config: unknown key " .. key, 0)
        end
    end

    if declared.undeclared ~= nil then
        local names = {}
        for name in pairs(areas) do
            if not seen[name] then
                names[#names + 1] = name
            end
        end
        table.sort(names)
        values.undeclared = table.concat(names, ", ")
    end
    return values
end

return M

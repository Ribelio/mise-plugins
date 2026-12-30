local json = require("json")
local log = require("log")
local runner = require("command")

---Reads Kata's project layout through the `kata` CLI.
---@class KataConfig
local M = {}

-- Seconds the call may take: the daemon can be on another machine.
local TIMEOUT = 30
local LIST = "kata projects list --json"
local AREA = "area."

---@return table[] projects Each `{ name, metadata, active, … }`
local function projects()
    local out = runner.run("kata-config: `" .. LIST .. "`", LIST, { cwd = os.getenv("HOME"), timeout = TIMEOUT })
    local ok, data = pcall(json.decode, out)
    if not ok or type(data) ~= "table" or type(data.projects) ~= "table" then
        error("kata-config: `" .. LIST .. "` did not print a list of projects", 0)
    end
    return data.projects
end

---Read the declared keys: `area.<project>` is the project's sidebar heading, "" when it has none;
---`inbox` is the inbox project. A project Kata lacks is left out, and one that Kata has but the
---config does not declare is named in a warning.
---@param keys string[]
---@return table<string, SettingValue>
function M.read(keys)
    local areas, undeclared, values = {}, {}, {}
    for _, project in ipairs(projects()) do
        if project.active then
            local metadata = project.metadata or {}
            areas[project.name] = type(metadata.area) == "string" and metadata.area or ""
            undeclared[project.name] = true
            if metadata.role == "inbox" then
                values.inbox = project.name
            end
        end
    end

    local declares_areas, declares_inbox = false, false
    for _, key in ipairs(keys) do
        if key == "inbox" then
            declares_inbox = true
        elseif key:sub(1, #AREA) == AREA and #key > #AREA then
            local name = key:sub(#AREA + 1)
            declares_areas = true
            values[key] = areas[name]
            undeclared[name] = nil
        else
            error("kata-config: unknown key " .. key .. "; declare area.<project> or inbox", 0)
        end
    end
    if not declares_inbox then
        values.inbox = nil
    end

    if declares_areas and next(undeclared) then
        local names = {}
        for name in pairs(undeclared) do
            names[#names + 1] = name
        end
        table.sort(names)
        log.warn("kata-config: in Kata but not declared: " .. table.concat(names, ", "))
    end
    return values
end

return M

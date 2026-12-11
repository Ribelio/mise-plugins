-- Pure parsing for the omp package manager plugin. No commands run here.
local json = require("json")

---@class OmpRequest
---@field name string The package name as written in mise.toml
---@field plugin string Plugin name, e.g. "kata"
---@field source string What follows the "@": an owner/repo, a git URL or a catalog name
---@field catalog_only boolean true when source names an already registered marketplace

---@class OmpMarket
---@field name string Catalog name omp prints
---@field source string Source omp prints

---@class OmpUpgrade
---@field from string
---@field to string

local M = {}

---@param text string
---@return string
function M.strip_ansi(text)
    return (text:gsub("\27%[[%d;]*%a", ""))
end

-- "kata@Dangerboi/kata-plugin" -> { plugin = "kata", source = "Dangerboi/kata-plugin" }.
-- A source with no "/" and no ":" is the name of an already registered marketplace.
---@param name string
---@return OmpRequest
function M.request(name)
    local plugin, source = tostring(name):match("^([^@]+)@(.+)$")
    if not plugin or not plugin:match("^[%w][%w._-]*$") or source:find("%s") or source:sub(1, 1) == "-" then
        error("invalid omp package '" .. tostring(name) .. "': expected <plugin>@<owner/repo> or <plugin>@<git url>", 0)
    end
    return {
        name = name,
        plugin = plugin,
        source = source,
        catalog_only = not source:find("[/:]"),
    }
end

-- Lowercase and drop the GitHub URL decoration, so "Owner/Repo", "github:owner/repo"
-- and "https://github.com/owner/repo.git" compare equal.
---@param source string
---@return string
function M.normalize_source(source)
    local s = source:lower():gsub("^%s+", ""):gsub("%s+$", "")
    for _, prefix in ipairs({
        "github:",
        "https://github.com/",
        "http://github.com/",
        "git://github.com/",
        "ssh://git@github.com/",
        "git@github.com:",
    }) do
        if s:sub(1, #prefix) == prefix then
            s = s:sub(#prefix + 1)
            break
        end
    end
    s = s:gsub("/+$", ""):gsub("%.git$", "")
    return s
end

-- Text of `omp plugin marketplace list` (it ignores --json):
--   Configured Marketplaces:
--
--     <catalog-name>  <source>
-- or "No marketplaces configured". Returns a list of { name =, source = }.
---@param text string
---@return OmpMarket[]
function M.marketplaces(text)
    text = M.strip_ansi(text)
    if text:find("No marketplaces configured", 1, true) then
        return {}
    end
    local _, header_end = text:find("Configured Marketplaces:", 1, true)
    if not header_end then
        error("cannot parse `omp plugin marketplace list` output: " .. text:sub(1, 200), 0)
    end
    local list = {}
    for line in text:sub(header_end + 1):gmatch("[^\r\n]+") do
        local name, source = line:match("^%s+(%S+)%s%s+(%S.-)%s*$")
        if name then
            list[#list + 1] = { name = name, source = source }
        end
    end
    return list
end

-- The marketplace a request points at, or nil when it is not registered.
---@param markets OmpMarket[]
---@param req OmpRequest
---@return OmpMarket?
function M.find_market(markets, req)
    local want = not req.catalog_only and M.normalize_source(req.source) or nil
    for _, market in ipairs(markets) do
        if req.catalog_only then
            if market.name == req.source then
                return market
            end
        elseif M.normalize_source(market.source) == want then
            return market
        end
    end
    return nil
end

-- JSON of `omp plugin list --json`. Returns { ["kata@kata-plugin"] = "5.7.0" } for
-- user-scope marketplace entries only.
---@param text string
---@return table<string, string>
function M.installed(text)
    local ok, data = pcall(json.decode, text)
    if not ok or type(data) ~= "table" or type(data.marketplace) ~= "table" then
        error("cannot parse `omp plugin list --json` output: " .. text:sub(1, 200), 0)
    end
    local installed = {}
    for _, item in ipairs(data.marketplace) do
        if
            type(item) == "table"
            and item.scope == "user"
            and type(item.id) == "string"
            and type(item.entries) == "table"
        then
            local entry
            for _, candidate in ipairs(item.entries) do
                if type(candidate) == "table" and (entry == nil or candidate.scope == "user") then
                    entry = entry == nil and candidate or (candidate.scope == "user" and candidate or entry)
                end
            end
            if entry then
                installed[item.id] = type(entry.version) == "string" and entry.version or "unknown"
            end
        end
    end
    return installed
end

-- Text of `omp plugin upgrade --dry-run`: one line per outdated plugin,
--   [dry-run] Would upgrade <id> (<scope>): <from> -> <to>
-- or "[dry-run] All marketplace plugins are up to date". Returns the user-scope
-- ones as { [id] = { from =, to = } }. Anything else is an error: guessing here
-- would force-reinstall plugins that are current.
---@param text string
---@return table<string, OmpUpgrade>
function M.outdated(text)
    text = M.strip_ansi(text)
    local outdated, seen = {}, false
    for line in text:gmatch("[^\r\n]+") do
        local id, scope, from, to = line:match("^%[dry%-run%] Would upgrade (%S+) %((%w+)%): (.-) %-> (.+)$")
        if id then
            seen = true
            if scope == "user" then
                outdated[id] = { from = from, to = to }
            end
        end
    end
    if not seen and not text:find("up to date", 1, true) then
        error("cannot parse `omp plugin upgrade --dry-run` output: " .. text:sub(1, 200), 0)
    end
    return outdated
end

return M

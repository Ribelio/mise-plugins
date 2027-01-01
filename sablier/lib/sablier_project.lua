-- Finds the compose project that defines a group. Package hooks are told nothing about the
-- config that declared a package (ctx holds only `packages`, each with `name` and `version`),
-- and a package entry takes no options of its own. First check the nearest directory, from
-- mise's working directory up, holding a compose file (the same search `docker compose` does
-- without `-f`). If none is found and cwd is at or under a mise monorepo root, search the
-- compose projects in that root's `[monorepo].config_roots` and require a unique match.
local cmd = require("cmd")
local file = require("file")
local group = require("sablier_group")
local json = require("json")

local M = {}

-- The names `docker compose` looks for, in its order.
local COMPOSE_FILES = { "compose.yaml", "compose.yml", "docker-compose.yaml", "docker-compose.yml" }

---mise's working directory, which is also every hook's.
---@return string
function M.cwd()
    return (cmd.exec("pwd"):gsub("%s+$", ""))
end

---@param dir string
---@return boolean
local function has_compose_file(dir)
    for _, name in ipairs(COMPOSE_FILES) do
        if file.exists(file.join_path(dir, name)) then
            return true
        end
    end
    return false
end

---@param path string
---@return string
local function parent_dir(path)
    if path == "/" then
        return "/"
    end
    local dir = path:match("^(.*)/[^/]*$")
    if not dir or dir == "" then
        return "/"
    end
    return dir
end

local CONFIG_SUFFIXES = { "/.config/mise", "/.mise", "/.config" }

---The project root a mise config file belongs to (e.g. `/a/.mise/config.toml` -> `/a`).
---@param config_path string
---@return string
local function config_root_of(config_path)
    local dir = parent_dir(config_path)
    for _, suffix in ipairs(CONFIG_SUFFIXES) do
        if dir:sub(-#suffix) == suffix then
            local base = dir:sub(1, -#suffix - 1)
            return base == "" and "/" or base
        end
    end
    return dir
end

---@param path string
---@param root string
---@return boolean
local function is_same_or_under(path, root)
    if path == root then
        return true
    end
    if root == "/" then
        return path:sub(1, 1) == "/"
    end
    return path:sub(1, #root + 1) == root .. "/"
end

---@param start string
---@param config_path string
---@param key string
---@return string?
local function mise_config_get(start, config_path, key)
    local ok, out = pcall(cmd.exec, 'mise config get --file "$SABLIER_CONFIG" ' .. key, {
        cwd = start,
        env = { SABLIER_CONFIG = config_path },
        timeout = 15,
    })
    if not ok then
        return nil
    end
    return (out:gsub("^%s+", ""):gsub("%s+$", ""))
end

---@param start string An absolute directory
---@return string? dir The nearest directory at or above start with a compose file
function M.find_dir(start)
    local dir = start
    while true do
        if has_compose_file(dir) then
            return dir
        end
        if dir == "/" then
            return nil
        end
        dir = parent_dir(dir)
    end
end

---If start is at or under a mise monorepo root with explicit `[monorepo].config_roots`,
---return the sorted compose project directories matching those roots and the monorepo root path.
---@param start string An absolute directory
---@return string[]? dirs
---@return string? root
function M.monorepo_compose_dirs(start)
    local ok, out = pcall(cmd.exec, "mise config ls --json", { cwd = start, timeout = 30 })
    if not ok then
        return nil, nil
    end
    local dec_ok, configs = pcall(json.decode, out)
    if not dec_ok or type(configs) ~= "table" then
        return nil, nil
    end
    local candidates = {}
    for _, entry in ipairs(configs) do
        local path = type(entry) == "table" and entry.path
        if type(path) == "string" and path:sub(1, 1) == "/" then
            local root = config_root_of(path)
            if is_same_or_under(start, root) then
                table.insert(candidates, { path = path, root = root })
            end
        end
    end
    -- Nearest ancestor first in case of nested monorepos.
    table.sort(candidates, function(a, b)
        return #a.root > #b.root
    end)
    for _, c in ipairs(candidates) do
        local is_root = mise_config_get(start, c.path, "monorepo_root") == "true"
            or mise_config_get(start, c.path, "experimental_monorepo_root") == "true"
        if is_root then
            local raw_roots = mise_config_get(start, c.path, "monorepo.config_roots")
            local roots_ok, patterns = false, nil
            if raw_roots then
                roots_ok, patterns = pcall(json.decode, raw_roots)
            end
            if roots_ok and type(patterns) == "table" then
                local seen, dirs = {}, {}
                for _, pat in ipairs(patterns) do
                    if type(pat) == "string" then
                        local clean = pat:gsub("/+$", ""):gsub("^%./+", "")
                        if clean:find("%*%*") ~= nil then
                            error(
                                "unsupported '**' glob in [monorepo].config_roots of "
                                    .. c.path
                                    .. ": "
                                    .. pat
                                    .. " (use single-segment '*' patterns instead)",
                                0
                            )
                        end
                        local bad = clean == ""
                            or clean:sub(1, 1) == "/"
                            or clean == ".."
                            or clean:match("^%.%./") ~= nil
                            or clean:match("/%.%./") ~= nil
                            or clean:match("/%.%.$") ~= nil
                        if not bad then
                            local g_ok, matches = pcall(file.glob, file.join_path(c.root, clean))
                            if g_ok and type(matches) == "table" then
                                for _, m in ipairs(matches) do
                                    local dir = m:gsub("/+$", "")
                                    if not seen[dir] then
                                        local st = file.stat(dir)
                                        if st and st.is_dir and has_compose_file(dir) then
                                            seen[dir] = true
                                            table.insert(dirs, dir)
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
                table.sort(dirs)
                return dirs, c.root
            end
        end
    end
    return nil, nil
end

---@class SablierResolver
---@field cwd string
---@field single? SablierProject
---@field monorepo_root? string
---@field by_group table<string, SablierProject[]>
---@field hashed table<string, boolean>
---@field containers_cache table<string, SablierContainer[]>
---@field docker table
local Resolver = {}
Resolver.__index = Resolver

---Resolve a group to its compose project. Errors on an ambiguous match in monorepo mode.
---@param group_name string
---@return SablierProject? project
---@return ("not_in_single"|"not_in_monorepo"|"no_project")? reason
function Resolver:resolve(group_name)
    if self.single then
        local services = self.single.groups[group_name]
        if services and #services > 0 then
            return self.single, nil
        end
        return nil, "not_in_single"
    end
    if self.monorepo_root then
        local matches = self.by_group[group_name]
        if not matches or #matches == 0 then
            return nil, "not_in_monorepo"
        end
        if #matches > 1 then
            local dirs = {}
            for _, p in ipairs(matches) do
                table.insert(dirs, p.dir)
            end
            error(
                "group "
                    .. group_name
                    .. " is defined in more than one compose project under "
                    .. self.monorepo_root
                    .. ": "
                    .. table.concat(dirs, ", "),
                0
            )
        end
        return matches[1], nil
    end
    return nil, "no_project"
end

---Resolve a group for a mutating hook; fails loudly when no single compose project defines it.
---@param group_name string
---@return SablierProject
function Resolver:require_project(group_name)
    local p, reason = self:resolve(group_name)
    if p then
        return p
    end
    if reason == "not_in_single" then
        local fix = 'declare "sablier:' .. group_name .. '" in the mise.toml of the stack that defines it'
        local labels = "sablier.enable=true and sablier.group=" .. group_name
        error("the compose project in " .. self.single.dir .. " has no service labelled " .. labels .. "; " .. fix, 0)
    end
    local fix = "run mise in the stack directory whose compose file defines the group"
    if reason == "not_in_monorepo" then
        local labels = "sablier.enable=true and sablier.group=" .. group_name
        error(
            "no compose file in "
                .. self.cwd
                .. " or above it, and no compose project under "
                .. self.monorepo_root
                .. " has a service labelled "
                .. labels
                .. "; "
                .. fix,
            0
        )
    end
    error("no compose file in " .. self.cwd .. " or above it; " .. fix, 0)
end

---Compare a resolved project's group definition against its containers, loading hashes and
---container lists lazily once per project.
---@param p SablierProject
---@param group_name string
---@return SablierGroup
function Resolver:compare(p, group_name)
    if not self.hashed[p.dir] then
        p.hashes = self.docker.hashes(p.dir)
        self.hashed[p.dir] = true
    end
    local containers = self.containers_cache[p.dir]
    if not containers then
        containers = self.docker.containers(p.name)
        self.containers_cache[p.dir] = containers
    end
    return group.compare(p, containers, group_name)
end

---Build a resolver for the current working directory. Checks nearest-ancestor compose files first,
---then falls back to the enclosing mise monorepo root's `config_roots`.
---@param docker table
---@return SablierResolver
function M.resolver(docker)
    local cwd = M.cwd()
    local self = setmetatable({
        cwd = cwd,
        single = nil,
        monorepo_root = nil,
        by_group = {},
        hashed = {},
        containers_cache = {},
        docker = docker,
    }, Resolver)
    local dir = M.find_dir(cwd)
    if dir then
        self.single = docker.project_config(dir)
        return self
    end
    local dirs, root = M.monorepo_compose_dirs(cwd)
    if root and dirs then
        self.monorepo_root = root
        for _, d in ipairs(dirs) do
            local p = docker.project_config(d)
            for name in pairs(p.groups) do
                self.by_group[name] = self.by_group[name] or {}
                table.insert(self.by_group[name], p)
            end
        end
    end
    return self
end

return M

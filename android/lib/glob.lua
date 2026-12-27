-- Bash's file patterns, extglob included: * ? [a-z] [!a-z] [[:digit:]] \x, and ?(a|b) *(a|b) +(a|b)
-- @(a|b) !(a|b).
local M = {}

local NAMED = { alnum = "%w", alpha = "%a", digit = "%d", lower = "%l", punct = "%p", space = "%s", upper = "%u" }

---Read the bracket expression that starts pattern.
---@param pattern string
---@param char string The character to test, or "" to only find its end
---@return integer? stop Where it closes; nil when it never does, and "[" is a plain character
---@return boolean matches
local function bracket(pattern, char)
    local at, negated, found = 2, false, false
    if pattern:find("^[!^]", at) then
        negated, at = true, at + 1
    end
    local first = at
    while at <= #pattern do
        local c = pattern:sub(at, at)
        if c == "]" and at > first then
            return at, found ~= negated
        end
        local name = pattern:match("^%[:(%a+):%]", at)
        if name and NAMED[name] then
            found = found or char:find(NAMED[name]) ~= nil
            at = at + #name + 4
        else
            if c == "\\" and at < #pattern then
                at = at + 1
                c = pattern:sub(at, at)
            end
            local high = pattern:match("^%-([^%]])", at + 1)
            if high then
                found = found or (c <= char and char <= high)
                at = at + 3
            else
                found = found or c == char
                at = at + 1
            end
        end
    end
    return nil, false
end

---Split the group that opens at pattern's second character into its alternatives.
---@param pattern string
---@return string[]? alternatives nil when it never closes
---@return integer stop
local function group(pattern)
    local alternatives, depth, from, at = {}, 0, 3, 3
    while at <= #pattern do
        local c = pattern:sub(at, at)
        if c == "\\" then
            at = at + 1
        elseif c == "[" then
            at = at + (bracket(pattern:sub(at), "") or 1) - 1
        elseif c == "(" then
            depth = depth + 1
        elseif c == ")" and depth > 0 then
            depth = depth - 1
        elseif depth == 0 and (c == ")" or c == "|") then
            table.insert(alternatives, pattern:sub(from, at - 1))
            from = at + 1
            if c == ")" then
                return alternatives, at
            end
        end
        at = at + 1
    end
    return nil, 0
end

---Whether the whole text matches the pattern.
---@param pattern string
---@param text string
---@return boolean
function M.matches(pattern, text)
    if pattern == "" then
        return text == ""
    end
    local c = pattern:sub(1, 1)
    if pattern:find("^[?*+@!]%(") then
        local alternatives, stop = group(pattern)
        if alternatives then
            local rest = pattern:sub(stop + 1)
            if (c == "?" or c == "*") and M.matches(rest, text) then
                return true
            end
            for length = 0, #text do
                local head, tail = text:sub(1, length), text:sub(length + 1)
                local found = false
                for _, alternative in ipairs(alternatives) do
                    found = found or M.matches(alternative, head)
                end
                if found ~= (c == "!") then
                    if M.matches(rest, tail) then
                        return true
                    end
                    local again = (c == "*" or c == "+") and length > 0
                    if again and M.matches("*" .. pattern:sub(2), tail) then
                        return true
                    end
                end
            end
            return false
        end
    end
    if c == "*" then
        for from = 1, #text + 1 do
            if M.matches(pattern:sub(2), text:sub(from)) then
                return true
            end
        end
        return false
    end
    if text == "" then
        return false
    end
    local char = text:sub(1, 1)
    if c == "?" then
        return M.matches(pattern:sub(2), text:sub(2))
    end
    if c == "[" then
        local stop, found = bracket(pattern, char)
        if stop then
            return found and M.matches(pattern:sub(stop + 1), text:sub(2))
        end
    elseif c == "\\" and #pattern > 1 then
        pattern = pattern:sub(2)
        c = pattern:sub(1, 1)
    end
    return c == char and M.matches(pattern:sub(2), text:sub(2))
end

return M

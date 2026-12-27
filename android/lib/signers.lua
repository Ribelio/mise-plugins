-- Which keys signed an app on the phone, read from its APK's signing block: some kilobytes before the
-- zip's central directory, where copying whole APKs takes minutes.
-- https://source.android.com/docs/security/features/apksigning/v2#apk-signing-block
local checksum = require("checksum")
local phone = require("phone")

local M = {}

-- Runs in the phone's shell. Prints the signing block's entries in hex: raw bytes would not survive
-- the trip into Lua.
local READ_BLOCK = [[f=$(pm path --user 0 PACKAGE | sed -n "1s/^package://p"); s=$(stat -c %s "$f") || exit 1
dir=$(tail -c 6 "$f" | head -c 4 | od -An -tu4); from=$((s - dir))
[ "$(tail -c $((from + 16)) "$f" | head -c 16)" = "APK Sig Block 42" ] || exit 1
n=$(tail -c $((from + 24)) "$f" | head -c 8 | od -An -tu8)
tail -c $((from + n)) "$f" | head -c $((n - 24)) | od -An -v -tx1]]

-- The entries that hold signatures: schemes v2, v3 and v3.1, as they are stored.
local SCHEMES = { ["1a870971"] = true, ["c06853f0"] = true, ["61ad931b"] = true }

---@param hex string
---@param at integer Hex digits before the number
---@return integer? value The little-endian 32-bit number there
local function le32(hex, at)
    local a, b, c, d = hex:match("^(%x%x)(%x%x)(%x%x)(%x%x)", at + 1)
    return a and tonumber(d .. c .. b .. a, 16)
end

---@param hex string
---@return string sha256
local function digest(hex)
    local path = os.tmpname()
    local file = assert(io.open(path, "wb"))
    file:write((hex:gsub("%x%x", function(byte)
        return string.char(tonumber(byte, 16))
    end)))
    file:close()
    local sum = checksum.digest(path, "sha256")
    os.remove(path)
    return sum
end

---The SHA-256 of each certificate that signed the installed package. A key that was rotated has
---several; none means the block could not be read.
---@param package string
---@return table<string, boolean>
function M.of(package)
    local found = {}
    local ok, hex = pcall(phone.shell, (READ_BLOCK:gsub("PACKAGE", package)))
    if not ok then
        return found
    end
    hex = hex:gsub("%s", "")
    local at = 0
    while at < #hex do
        local length = le32(hex, at)
        if not length then
            break
        end
        if SCHEMES[hex:sub(at + 17, at + 24)] then
            -- past the lengths of the signers, the first one and its signed data; then past the digests
            local digests = le32(hex, at + 48)
            local cert = digests and at + 64 + 2 * digests
            local size = cert and le32(hex, cert)
            if size then
                found[digest(hex:sub(cert + 9, cert + 8 + 2 * size))] = true
            end
        end
        at = at + 16 + 2 * length
    end
    return found
end

return M

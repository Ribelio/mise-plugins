--- LuaCATS types for mise settings plugins (hooks/settings_read.lua, hooks/settings_write.lua).
--- Shapes follow https://mise.jdx.dev/settings-plugin-development.html

---A value mise passes in a settings section, as a TOML user writes it: boolean, number, string or a list of those.
---@alias SettingValue boolean|number|string|(boolean|number|string)[]

---@class SettingsReadCtx
---@field keys string[] Dotted keys mise asks about
---@field declared table<string, SettingValue> Every key the config declares in the section, with its value (mise 2026.12.19; whole after a write too since 2027.1.0)

---@class SettingsReadResult
---@field values table<string, SettingValue> Current value of each known key; leave a key out when it is unset

---@class SettingsChange
---@field key string Dotted key
---@field from? SettingValue Current value, nil when unset
---@field to SettingValue Value to write

---@class SettingsWriteCtx
---@field changes SettingsChange[] Only the keys whose value differs
---@field declared table<string, SettingValue> Every key the config declares in the section, with its value (mise 2027.1.0)

---@class SettingsWriteResult
---@field follow_up? string[] Steps the user must take for the change to show

---@class Plugin
---@field SettingsRead? fun(self: Plugin, ctx: SettingsReadCtx): SettingsReadResult
---@field SettingsWrite? fun(self: Plugin, ctx: SettingsWriteCtx): SettingsWriteResult?

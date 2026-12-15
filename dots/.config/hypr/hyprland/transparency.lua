-- The Transparency switch in Settings > Quick. Hyprland can't read the shell's config.json, so
-- the shell mirrors the switch into custom/transparency.enabled: "0" is off, absent is on.
local Readers = require("hyprland.readers")
local M = {}

function M.enabled()
    return Readers.customFlag("transparency")
end

-- With the switch off every window is drawn solid, over any opacity set in the rules or in
-- general.lua, which stay saved. The shell switches this rule live by its name.
function M.registerRule()
    hl.window_rule({ name = "mainstream-opaque-windows", enabled = not M.enabled(),
        match = { class = ".*" }, opaque = true })
end

return M

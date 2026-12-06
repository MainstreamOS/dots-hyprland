-- The Transparency switch in Settings > Quick. Hyprland can't read the shell's config.json, so
-- the shell mirrors the switch into custom/transparency.enabled: "0" is off, absent is on.
local M = {}

-- Read fresh on every call, so a reload or the shell's live update always sees the file as it is.
function M.enabled()
    local f = io.open((os.getenv("HOME") or "") .. "/.config/hypr/custom/transparency.enabled", "r")
    if not f then return true end
    local v = f:read("*l")
    f:close()
    return not (v and v:match("^%s*0%s*$"))
end

-- With the switch off every window is drawn solid, over any opacity set in the rules or in
-- general.lua, which stay saved. The shell switches this rule live by its name.
function M.registerRule()
    hl.window_rule({ name = "mainstream-opaque-windows", enabled = not M.enabled(),
        match = { class = ".*" }, opaque = true })
end

return M

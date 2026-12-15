-- File readers shared by the config. They read fresh on every call, so a reload or a live update
-- from the shell always sees the files as they are.
local M = {}

-- Settings mirrors a switch into custom/<name>.enabled: "0" is off, absent is on.
function M.customFlag(name)
    local f = io.open((os.getenv("HOME") or "") .. "/.config/hypr/custom/" .. name .. ".enabled", "r")
    if not f then return true end
    local v = f:read("l")
    f:close()
    return not (v and v:match("^%s*0%s*$"))
end

return M

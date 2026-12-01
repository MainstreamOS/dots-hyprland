-- Game windows carry the "game" tag, so your own rules in custom/rules.lua can
-- target { tag = "game" }. Most games run under XWayland and never declare the
-- game content type, so known game classes are listed too.
hl.window_rule({match = {content = "game" },                                       tag = "+game"})
hl.window_rule({match = {class = "^steam_app_\\d+$" },                             tag = "+game"})
hl.window_rule({match = {class = "^(com\\.mojang\\.minecraft|Minecraft\\*? \\d.*)$" }, tag = "+game"})
hl.window_rule({match = {class = "^com\\.libretro\\.RetroArch$" },                 tag = "+game"})

local function hasTag(window, name)
    for _, tag in ipairs(window.tags or {}) do
        if tag == name or tag == name .. "*" then
            return true
        end
    end
    return false
end

-- Holding movement keys pauses the touchpad while typing, which leaves aiming
-- with it dead in games. Turn that off while a game has focus and put back
-- the value Settings > Mouse saved once focus leaves.
local typingSetting = nil

local function followFocus(window)
    local inGame = window ~= nil and hasTag(window, "game")

    if inGame and typingSetting == nil then
        typingSetting = hl.get_config("input:touchpad:disable_while_typing")
        if typingSetting then
            hl.config({ input = { touchpad = { disable_while_typing = false } } })
        end
    elseif not inGame and typingSetting ~= nil then
        if typingSetting then
            hl.config({ input = { touchpad = { disable_while_typing = true } } })
        end
        typingSetting = nil
    end
end

hl.on("window.active", followFocus)

-- A reload applies the saved value again, even with a game focused.
hl.on("config.reloaded", function()
    typingSetting = nil
    followFocus(hl.get_active_window())
end)

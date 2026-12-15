require("hyprland.variables")
require("custom.variables")

local qsScripts = "$HOME/.config/quickshell/$qsConfig/scripts"
local hyprScripts = "$HOME/.config/hypr/hyprland/scripts"
local qsIpcCall = "qs -c $qsConfig ipc call"
local qsIsAlive = qsIpcCall.." TEST_ALIVE"

-- Fast in-process check for whether Quickshell is running: while any
-- quickshell:* layer surface is mapped, fallback hotkeys return immediately
-- without forking sh + a Qt6 `qs` process on every keypress. Only if no
-- quickshell:* layer exists do we fall back to the IPC probe + fallback cmd.
local function qsAlive()
    if not hl.get_layers then return false end
    local ok, layers = pcall(hl.get_layers)
    if not ok or type(layers) ~= "table" then return false end
    for _, ls in ipairs(layers) do
        local ns = ls and ls.namespace or ""
        if ns:sub(1, 11) == "quickshell:" then
            return true
        end
    end
    return false
end

local function fallbackIfQsDead(cmd)
    return function()
        if not qsAlive() then
            hl.exec_cmd(qsIsAlive .. " || " .. cmd)
        end
    end
end

-- Guards a layoutmsg dispatch so it only fires when its target layout is
-- actually active. hl.dsp.layout() with a message the current layout doesn't
-- support throws a runtime error (shown as a notification popup), so this
-- checks hl.get_active_workspace().tiled_layout before dispatching.
local function on_layout(layout_name, msg)
 return function()
 local ws = hl.get_active_workspace()
 if ws ~= nil and ws.tiled_layout == layout_name then
 hl.dispatch(hl.dsp.layout(msg))
 end
 end
end

--#!
--##! Desktop
-- These absolutely need to be on top, or they won't work consistently
-- Native release binds suppress the launcher when Super was used in another shortcut.
hl.bind("SUPER + SUPER_L", hl.dsp.global("quickshell:searchToggleRelease"), {release = true, description = "Toggle search"} )
hl.bind("SUPER + SUPER_R", hl.dsp.global("quickshell:searchToggleRelease"), {release = true} )
hl.bind("SUPER + SUPER_L", fallbackIfQsDead("pkill fuzzel || fuzzel"), {release = true} )
hl.bind("SUPER + SUPER_R", fallbackIfQsDead("pkill fuzzel || fuzzel"), {release = true} )

hl.bind("SUPER_L", hl.dsp.global("quickshell:workspaceNumber"), {ignore_mods = true, transparent = true} )
hl.bind("SUPER_R", hl.dsp.global("quickshell:workspaceNumber"), {ignore_mods = true, transparent = true} )
hl.bind("SUPER_L", hl.dsp.global("quickshell:workspaceNumber"), {ignore_mods = true, transparent = true, release = true} )
hl.bind("SUPER_R", hl.dsp.global("quickshell:workspaceNumber"), {ignore_mods = true, transparent = true, release = true} )

-- Fork overhaul (f9dec549, 401f0e4f): overview on f10, cheatsheet on Tab,
-- OSK on f11, overlay on f12, bar on H. Frees J/K/M/Slash/Space for layout dispatchers below.
hl.bind("SUPER + f10", hl.dsp.global("quickshell:overviewWorkspacesToggle"), {description = "Toggle overview"} )
hl.bind("SUPER + V", hl.dsp.global("quickshell:overviewClipboardToggle"), {description = "Clipboard history >> clipboard"} )
hl.bind("SUPER + Period", hl.dsp.global("quickshell:overviewEmojiToggle"), {description = "Emoji >> clipboard"} )
hl.bind("SUPER + A", hl.dsp.global("quickshell:sidebarLeftToggle"), {description = "Toggle left sidebar"} )
hl.bind("SUPER + ALT + A", hl.dsp.global("quickshell:sidebarLeftToggleDetach") )
hl.bind("SUPER + N", hl.dsp.global("quickshell:sidebarRightToggle"), {description = "Toggle right sidebar"} )
hl.bind("SUPER + Tab", hl.dsp.global("quickshell:cheatsheetToggle"), {description = "Toggle cheatsheet"} )
-- Activities-style window spread. Alt release selects; the toggle stays open
-- for browsing workspaces with the wheel, Page Up/Down, or Ctrl+Left/Right.
hl.bind("ALT + Tab", hl.dsp.global("quickshell:windowOverviewNext"), {description = "Next window in Activities overview"})
hl.bind("ALT + SHIFT + Tab", hl.dsp.global("quickshell:windowOverviewPrevious"), {description = "Previous window in Activities overview"})
hl.bind("ALT_L", hl.dsp.global("quickshell:windowOverviewAccept"), {release = true, ignore_mods = true, non_consuming = true})
hl.bind("ALT_R", hl.dsp.global("quickshell:windowOverviewAccept"), {release = true, ignore_mods = true, non_consuming = true})
hl.bind("SUPER + SHIFT + Tab", hl.dsp.global("quickshell:windowOverviewToggle"), {description = "Toggle Activities overview"})
hl.bind("SUPER + f11", hl.dsp.global("quickshell:oskToggle"), {description = "Toggle on-screen keyboard"} )
hl.bind("SUPER + M", hl.dsp.global("quickshell:mediaControlsToggle"), {description = "Toggle media controls"} )
hl.bind("SUPER + f12", hl.dsp.global("quickshell:overlayToggle"), {description = "Toggle overlay"} )
hl.bind("CTRL + ALT + Delete", hl.dsp.global("quickshell:sessionToggle"), {description = "Toggle session menu"} )
hl.bind("SUPER + H", hl.dsp.global("quickshell:barToggle"), {description = "Toggle bar"} )
hl.bind("CTRL + ALT + Delete", fallbackIfQsDead("pkill wlogout || wlogout -p layer-shell") )
hl.bind("SHIFT + SUPER + ALT + Slash", hl.dsp.exec_cmd("qs -p $HOME/.config/quickshell/$qsConfig/welcome-tutorial.qml") )

hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd(qsIpcCall.." brightness increment || brightnessctl s 5%+"), {locked = true, repeating = true} )
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd(qsIpcCall.." brightness decrement || brightnessctl s 5%-"), {locked = true, repeating = true} )
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 2%+ -l 1.5"), {locked = true, repeating = true} )
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 2%-"), {locked = true, repeating = true} )

hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_SINK@ toggle"), {locked = true} )
hl.bind("SUPER + SHIFT + M", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_SINK@ toggle"), {locked = true, description = "Toggle mute"} )
hl.bind("ALT + XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_SOURCE@ toggle"), {locked = true} )
hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_SOURCE@ toggle"), {locked = true} )
hl.bind("SUPER + ALT + M", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_SOURCE@ toggle"), {locked = true, description = "Toggle mic"} )

--##! Laptop Switches & Clamshell
hl.bind("switch:on:Lid Switch", hl.dsp.exec_cmd(hyprScripts .. "/clamshell.sh close"), {locked = true})
hl.bind("switch:off:Lid Switch", hl.dsp.exec_cmd(hyprScripts .. "/clamshell.sh open"), {locked = true})
hl.bind("switch:on:Apple SMC power/lid events", hl.dsp.exec_cmd(hyprScripts .. "/clamshell.sh close"), {locked = true})
hl.bind("switch:off:Apple SMC power/lid events", hl.dsp.exec_cmd(hyprScripts .. "/clamshell.sh open"), {locked = true})

-- Fork overhaul: wallpaper selector moved from Ctrl+Super+T → Super+W
hl.bind("SUPER + W", hl.dsp.global("quickshell:wallpaperSelectorToggle"), {description = "Toggle wallpaper selector"} )
hl.bind("SUPER + ALT + W", hl.dsp.global("quickshell:wallpaperSelectorRandom"), {description = "Select random wallpaper"} )
hl.bind("SUPER + W", fallbackIfQsDead(qsScripts.."/colors/switchwall.sh") )
hl.bind("CTRL + SUPER + T", hl.dsp.exec_cmd(qsScripts.."/colors/switchwall.sh"), {description = "Pick wallpaper image"} )
-- Light/dark toggle — added by upstream merge (CTRL+SUPER+SHIFT+D powertoys-style).
-- Wired to a GlobalShortcut in MaterialThemeLoader.qml; same name keeps that intact.
hl.bind("CTRL + SUPER + SHIFT + D", hl.dsp.global("quickshell:toggleLightDark"), {description = "Toggle light/dark mode"} )
-- Walks the saved themes in the order the Themes page lists them, so the key
-- and the page agree about what comes next.
hl.bind("CTRL + SUPER + N", hl.dsp.exec_cmd(qsScripts.."/themes/next-theme.sh"), {description = "Next theme"} )
hl.bind("CTRL + SUPER + R", hl.dsp.exec_cmd("killall ydotool qs quickshell; qs -c $qsConfig &"), {description = "Restart widgets"} )
-- Cycle the layouts selected in Settings → Keyboard, on every keyboard at once. Hyprland's "current" keyboard is whichever device
-- sent the last key event, releases included, and on some keyboards the
-- modifiers and the letter arrive from different evdev nodes, so a switch
-- aimed at "current" now and then lands on a device nobody types on while
-- the bar reports the layout of the other.
hl.bind("CTRL + SUPER + K", hl.dsp.exec_cmd("hyprctl switchxkblayout all next"), {description = "Next keyboard layout"} )

-- Save the new LED state after the real Num Lock event has reached Hyprland.
-- locked keeps state tracking active on the lock screen, while non_consuming
-- preserves the key's normal behaviour.
hl.bind("Num_Lock", hl.dsp.exec_cmd(hyprScripts.."/save-numlock-state.sh"), {locked = true, non_consuming = true} )

--##! Media
local mediaNextCommand = "playerctl next || playerctl position `bc <<< \"100 * $(playerctl metadata mpris:length) / 1000000 / 100\"`"
hl.bind("SUPER + SHIFT + N", hl.dsp.exec_cmd(mediaNextCommand), {locked = true, description = "Next track"} )
hl.bind("XF86AudioNext", hl.dsp.exec_cmd(mediaNextCommand), {locked = true} )
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), {locked = true} )
hl.bind("SUPER + SHIFT + ALT + mouse:275", hl.dsp.exec_cmd("playerctl previous") )
hl.bind("SUPER + SHIFT + ALT + mouse:276", hl.dsp.exec_cmd(mediaNextCommand) )
hl.bind("SUPER + SHIFT + B", hl.dsp.exec_cmd("playerctl previous"), {locked = true, description = "Previous track"} )
hl.bind("SUPER + SHIFT + P", hl.dsp.exec_cmd("playerctl play-pause"), {locked = true, description = "Play/pause media"} )
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"), {locked = true} )
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), {locked = true} )

--#!
--##! Window
--# Focusing
hl.bind("SUPER + mouse:272", hl.dsp.window.drag(), {mouse = true, description = "Move"} )
hl.bind("SUPER + mouse:274", hl.dsp.window.drag(), {mouse = true} )
hl.bind("SUPER + mouse:273", hl.dsp.window.resize(), {mouse = true, description = "Resize"} )
--#/# bind = SUPER + ←/↑/→/↓,, -- Focus in direction
for i = 1, 6 do
 local arrowkey = {"Left","Right","Up","Down","BracketLeft","BracketRight"}
 local focusdir = {"l","r","u","d","l","r"}
 local colscroll = {"move -col", "move +col"}
 if i <= 2 then
  -- In the scrolling layout SUPER+Left/Right scrolls the view by one column instead of
  -- directional focus. One handler picks the action, so both can never fire on one press.
  hl.bind("SUPER + "..arrowkey[i], function()
   local ws = hl.get_active_workspace()
   if ws ~= nil and ws.tiled_layout == "scrolling" then
    hl.dispatch(hl.dsp.layout(colscroll[i]))
   else
    hl.dispatch(hl.dsp.focus({direction = focusdir[i]}))
   end
  end)
 else
  hl.bind("SUPER + "..arrowkey[i], hl.dsp.focus({direction = focusdir[i]}) )
 end
end
--#/# bind = SUPER + SHIFT + ←/↑/→/↓,, -- Move in direction
for i = 1, 4 do
 local arrowkey = {"Left","Right","Up","Down"}
 local focusdir = {"l","r","u","d"}
 hl.bind("SUPER + SHIFT + "..arrowkey[i], hl.dsp.window.move({direction = focusdir[i]}) )
end

hl.bind("ALT + F4", function() hl.exec_cmd("notify-send \"Wrong close keybind\" \"Super+Q to close. Use Alt+F4 for Windows VMs\" -a Hyprland") end, {non_consuming = true} )
hl.bind("SUPER + Q", hl.dsp.window.close(), {description = "Close"} )
hl.bind("SUPER + SHIFT + ALT + Q", hl.dsp.exec_cmd("hyprctl kill"), {description = "Forcefully zap a window"} )

--# Window split ratio
--#/# binde = SUPER + ;/',, -- Adjust split ratio
hl.bind("SUPER + Semicolon", hl.dsp.layout("splitratio -0.1"), {repeating = true} )
hl.bind("SUPER + Apostrophe", hl.dsp.layout("splitratio +0.1"), {repeating = true} )
--# Positioning mode
hl.bind("SUPER + ALT + Space", hl.dsp.window.float({action = "toggle"}), {description = "Float/Tile"} )
hl.bind("SUPER + D", function() hl.dispatch(MainstreamToggleMaximize()) end, {description = "Maximize"} )
hl.bind("SUPER + F", hl.dsp.window.fullscreen({mode = "fullscreen"}), {description = "Fullscreen"} )
hl.bind("SUPER + ALT + F", hl.dsp.window.fullscreen_state({internal = 0, client = 3}), {description = "Fullscreen spoof"} )
hl.bind("SUPER + P", hl.dsp.window.pin(), {description = "Pin"} )

--#/# bind = SUPER + ALT + Hash,, -- Send to workspace -- (1, 2, 3,...)
--# We use raw keycodes because some keyboard layouts register number keys as different chars. The codes can be verified with `wev`
for i = 1, 10 do
 local numberkey = {10,11,12,13,14,15,16,17,18,19}
 hl.bind("SUPER + ALT + code:"..numberkey[i], hl.dsp.window.move({ workspace = i, follow = false}) )
end
--# keypad numbers
for i = 1, 10 do
 local numpadkey = {87,88,89,83,84,85,79,80,81,90}
 hl.bind("SUPER + ALT + code:"..numpadkey[i], hl.dsp.window.move({ workspace = i, follow = false}) )
end

--#/# bind = SUPER + SHIFT + Scroll ↑/↓,, -- Send to workspace left/right
for i = 1, 4 do
 local key = {"SUPER + SHIFT + mouse_", "SUPER + ALT + mouse_"}
 local keycombos = {key[1].."down", key[1].."up", key[2].."down", key[2].."up"}
 local prefix = {"r+","r-","+","-"}
 hl.bind(keycombos[i], hl.dsp.window.move({workspace = prefix[i].."1"}) )
end

--#/# bind = SUPER + SHIFT + Page_↑/↓,, -- Send to workspace left/right
for i = 1, 6 do
 local key = {"SUPER + ALT + Page_", "SUPER + SHIFT + Page_", "CTRL + SUPER + SHIFT + "}
 local keycombos = {key[1].."down", key[1].."up", key[2].."down", key[2].."up", key[3].."Right", key[3].."Left"}
 local prefix = {"+","-","r+","r-","r+","r-"}
 hl.bind(keycombos[i], hl.dsp.window.move({workspace = prefix[i].."1"}) )
end

hl.bind("SUPER + ALT + S", hl.dsp.window.move({workspace = "special", follow = false}), {description = "Send to scratchpad"} )
hl.bind("CTRL + SUPER + S", function()
 local w = hl.get_active_window()
 if w and w.workspace and w.workspace.special then
 local m = hl.get_active_monitor()
 local t = m and m.active_workspace
 local destination = require("hyprland.workspace").selector(t)
 if destination then return hl.dispatch(hl.dsp.window.move({workspace = destination, follow = true}) ) end
 end
 hl.dispatch(hl.dsp.window.move({workspace = "special", follow = false}) )
end, {description = "Minimize / restore window"} )

--##! Virtual machines
hl.define_submap("virtual-machine", function()
 hl.bind("SUPER + ALT + F1", function()
 local currentsubmap = hl.get_current_submap()
 if currentsubmap == "virtual-machine" then
 hl.dispatch(hl.dsp.exec_cmd("notify-send 'Exited Virtual Machine submap' 'Keybinds re-enabled' -a 'Hyprland'") )
 hl.dispatch(hl.dsp.submap("reset") )
 elseif currentsubmap == "" then
 hl.dispatch(hl.dsp.exec_cmd("notify-send 'Entered Virtual Machine submap' 'Keybinds disabled. hit SUPER+ALT+F1 to escape' -a 'Hyprland'") )
 hl.dispatch(hl.dsp.submap("virtual-machine") )
 end
 end, {submap_universal = true, description = "Disable keybinds"})
end)

--##! Session
hl.bind("SUPER + L", hl.dsp.exec_cmd("loginctl lock-session"), {description = "Lock"} )
hl.bind("SUPER + SHIFT + L", hl.dsp.exec_cmd("systemctl suspend || loginctl suspend"), {locked = true, description = "Sleep"} )

hl.bind("CTRL + SHIFT + ALT + SUPER + Delete", hl.dsp.exec_cmd("systemctl poweroff || loginctl poweroff") )

--##! Screen
--# Zoom
local function zoomfunction(value)
 local zoomvalue = hl.get_config("cursor:zoom_factor")
 if (zoomvalue + value) > 3.0 then
 hl.config({cursor = {zoom_factor = 3.0}})
 elseif (zoomvalue + value) < 1.0 then
 hl.config({cursor = {zoom_factor = 1.0}})
 else
 hl.config({cursor = {zoom_factor = zoomvalue + value}})
 end
end
hl.bind("SUPER + Minus", function() zoomfunction(-0.3) end, {repeating = true, description = "Zoom out"} )
hl.bind("SUPER + Equal", function() zoomfunction(0.3) end, {repeating = true, description = "Zoom in"} )

--# Zoom with keypad
hl.bind("SUPER + code:82", function() zoomfunction(-0.3) end, {repeating = true} )
hl.bind("SUPER + code:86", function() zoomfunction(0.3) end, {repeating = true} )

--#!
--##! Workspace
--# Switching
--#/# bind = SUPER + Hash,, -- Focus workspace -- (1, 2, 3,...)
for i = 1, 10 do
 local numberkey = {10,11,12,13,14,15,16,17,18,19}
 hl.bind("SUPER + code:"..numberkey[i], hl.dsp.focus({ workspace = i}) )
end
--# keypad numbers
for i = 1, 10 do
 local numpadkey = {87,88,89,83,84,85,79,80,81,90}
 hl.bind("SUPER + code:"..numpadkey[i], hl.dsp.focus({ workspace = i}) )
end

--#/# bind = CTRL + SUPER + ←/→,, -- Focus left/right
for i = 1, 4 do
 local key = {"CTRL + SUPER + ", "CTRL + SUPER + ALT + "}
 local keycombos = {key[1].."Right", key[1].."Left", key[2].."Right", key[2].."Left"}
 local prefix = {"r+","r-","m+","m-"}
 local colmsg = {"swapcol r", "swapcol l"}
 if i <= 2 then
 -- In the scrolling layout CTRL+SUPER+Left/Right swaps the column with its neighbour instead of
 -- switching workspace. One handler picks the action, so both can never fire on one press.
 hl.bind(keycombos[i], function()
 local ws = hl.get_active_workspace()
 if ws ~= nil and ws.tiled_layout == "scrolling" then
 hl.dispatch(hl.dsp.layout(colmsg[i]))
 else
 hl.dispatch(hl.dsp.focus({workspace = prefix[i].."1"}))
 end
 end)
 else
 hl.bind(keycombos[i], hl.dsp.focus({workspace = prefix[i].."1"}) )
 end
end
--#/# bind = SUPER + Page_↑/↓,, -- Focus left/right
for i = 1, 4 do
 local key = {"SUPER + Page_Down", "SUPER + Page_Up"}
 local keycombos = {key[1], key[2], "CTRL + "..key[1], "CTRL + "..key[2]}
 local prefix = {"r+","r-","r+","r-"}
 hl.bind(keycombos[i], hl.dsp.focus({workspace = prefix[i].."1"}) )
end
--#/# bind = SUPER + Scroll ↑/↓,, -- Focus left/right
for i = 1, 4 do
 local key = {"SUPER + mouse_down", "SUPER + mouse_up"}
 local keycombos = {key[1], key[2], "CTRL + "..key[1], "CTRL + "..key[2]}
 local prefix = {"+","-","r+","r-"}
 hl.bind(keycombos[i], hl.dsp.focus({workspace = prefix[i].."1"}) )
end
--## Special
-- No name selects the default scratchpad, matching window.move("special").
-- The name "special" can resolve to a different workspace with the same label.
hl.bind("SUPER + S", hl.dsp.workspace.toggle_special(), {description = "Toggle scratchpad"} )
hl.bind("SUPER + mouse:275", hl.dsp.workspace.toggle_special() )
for i = 1, 4 do
 local key = {"BracketLeft","BracketRight","Up","Down"}
 local prefix = {"-1","+1","r-5","r+5"}
 hl.bind("CTRL + SUPER + "..key[i], hl.dsp.focus({workspace = prefix[i]}) )
end

--##! Master Layout
hl.bind("SUPER + Return", on_layout("master", "swapwithmaster"), {description = "Swap master window"} )
hl.bind("CTRL + SUPER + Space", on_layout("master", "focusmaster"), {description = "Focus master window"} )
hl.bind("SUPER + comma", on_layout("master", "addmaster"), {description = "Add master window"} )
hl.bind("SUPER + Slash", on_layout("master", "removemaster"), {description = "Remove master window"} )
hl.bind("SUPER + Space", on_layout("master", "orientationnext"), {description = "Swap master layout orientation"} )

--##! Scrolling Layout
-- The scrolloverview:overview dispatcher's colon makes it unreachable from
-- hl.dispatch (which only takes hl.dsp.* userdata or Lua functions, and
-- hyprctl's `dispatch X` Lua-wrap fails to parse the colon). The plugin
-- exposes a Lua-callable wrapper via addLuaFunction in Lua mode — we route
-- through that. The hyprbarsActive-style guard avoids a parse-time error
-- when the plugin's Lua function isn't yet registered (load happens async).
hl.bind("SUPER + O", function()
    if hl.plugin and hl.plugin.scrolloverview and hl.plugin.scrolloverview.overview then
        hl.plugin.scrolloverview.overview("toggle")
    end
end, {description = "Toggle Scrolling overview"})

--# Columns
-- CTRL+SUPER is used where the plain SUPER key already belongs to an unguarded
-- bind (Period = emoji, P = pin, E/C/X = apps, L = lock), so nothing double-fires.
-- Everything here is guarded with on_layout, so it only acts in the scrolling layout.
-- SUPER+Left/Right and CTRL+SUPER+Left/Right also focus windows or switch workspaces in
-- other layouts, so their real binds live in the Window and Workspace sections, where
-- one handler picks the action by layout. Listed here for the cheatsheet.
--#/# bind = SUPER + ←/→,, -- Scroll view one column left/right
--#/# bind = CTRL + SUPER + ←/→,, -- Swap column left/right

--# Restructuring
-- These change how many columns there are without a window opening or closing.
local Scrolling = require("hyprland.scrolling")
local function restructure(msg)
 local run = on_layout("scrolling", msg)
 return function()
  run()
  Scrolling.fitSoon()
 end
end
hl.bind("CTRL + SUPER + P", restructure("promote"), {description = "Promote window to its own column"} )
hl.bind("CTRL + SUPER + E", restructure("expel"), {description = "Expel window to its own column"} )
hl.bind("CTRL + SUPER + C", restructure("consume"), {description = "Consume window into previous column"} )
hl.bind("CTRL + SUPER + X", restructure("consume_or_expel next"), {description = "Consume or expel window"} )
hl.bind("CTRL + SUPER + L", on_layout("scrolling", "inhibit_scroll"), {description = "Toggle scroll lock"} )

--# Nudge and column width
--#/# binde = SUPER + ALT + ←/→,, -- Nudge view left/right
hl.bind("SUPER + ALT + Left", on_layout("scrolling", "move -200"), {repeating = true} )
hl.bind("SUPER + ALT + Right", on_layout("scrolling", "move +200"), {repeating = true} )
-- SUPER+ALT+Equal is already taken (notification test), so width uses CTRL+SUPER.
hl.bind("CTRL + SUPER + Minus", on_layout("scrolling", "colresize -conf"), {description = "Previous column width preset"} )
hl.bind("CTRL + SUPER + Equal", on_layout("scrolling", "colresize +conf"), {description = "Next column width preset"} )
hl.bind("CTRL + SUPER + F", on_layout("scrolling", "fit expand"), {description = "Expand column into the free space"} )
hl.bind("CTRL + SUPER + A", on_layout("scrolling", "fit all"), {description = "Fit all columns on screen"} )

--##! Monocle Layout
hl.bind("SUPER + J", on_layout("monocle", "cyclenext"), {description = "Next window"} )
hl.bind("SUPER + K", on_layout("monocle", "cycleprev"), {description = "Previous window"} )

--#!
--##! Apps
-- Fork overhaul (f9dec549): W→wallpaper selector, B→browser.
hl.bind("SUPER + T", hl.dsp.exec_cmd(terminal), {description = "Terminal"} )
hl.bind("CTRL + ALT + T", hl.dsp.exec_cmd(terminal) )
hl.bind("SUPER + E", hl.dsp.exec_cmd(fileManager), {description = "File manager"} )
hl.bind("SUPER + B", hl.dsp.exec_cmd(browser), {description = "Browser"} )
hl.bind("SUPER + C", hl.dsp.exec_cmd(codeEditor), {description = "Code editor"} )
hl.bind("CTRL + SUPER + SHIFT + ALT + W", hl.dsp.exec_cmd(officeSoftware), {description = "Office software"} )
hl.bind("SUPER + X", hl.dsp.exec_cmd(textEditor), {description = "Text editor"} )
hl.bind("CTRL + SUPER + V", hl.dsp.exec_cmd(volumeMixer), {description = "Volume mixer"} )
hl.bind("SUPER + I", hl.dsp.exec_cmd(settingsApp), {description = "Settings app"} )
hl.bind("CTRL + SHIFT + Escape", hl.dsp.exec_cmd(taskManager), {description = "Task manager"} )

--##! Gaming
hl.bind("SUPER + G", hl.dsp.exec_cmd("setsid -f /usr/bin/gaming-mode"), {description = "Gaming Mode (Steam Big Picture)"} )
hl.bind("CTRL + SUPER + G", hl.dsp.exec_cmd("setsid -f /usr/bin/gaming-mode --setup"), {description = "Gaming Mode Setup"} )

--##! Utilities
--# Screenshot, Record, OCR, Color picker, Clipboard history
hl.bind("SUPER + V", fallbackIfQsDead(
 "pkill fuzzel || cliphist list | fuzzel --match-mode fzf --dmenu | cliphist decode | wl-copy") )
hl.bind("SUPER + Period", fallbackIfQsDead(
 "pkill fuzzel || "..hyprScripts.."/fuzzel-emoji.sh copy") )
hl.bind("SUPER + SHIFT + S", hl.dsp.global("quickshell:regionScreenshot"), {description = "Screen snip"} )
hl.bind("SUPER + SHIFT + S", fallbackIfQsDead("pidof slurp || hyprshot --freeze --clipboard-only --mode region --silent") )
hl.bind("SUPER + SHIFT + A", hl.dsp.global("quickshell:regionSearch"), {description = "Google Lens"} )
hl.bind("SUPER + SHIFT + A", fallbackIfQsDead("pidof slurp || "..hyprScripts.."/snip_to_search.sh") )
--# OCR
hl.bind("SUPER + SHIFT + X", hl.dsp.global("quickshell:regionOcr"), {description = "Character recognition >> clipboard"} )
hl.bind("SUPER + SHIFT + T", hl.dsp.global("quickshell:regionOcr") )
hl.bind("SUPER + SHIFT + X", fallbackIfQsDead(
 "pidof slurp || grim -g \"$(slurp $SLURP_ARGS)\" \"/tmp/ocr_image.png\" && tesseract \"/tmp/ocr_image.png\" stdout -l $(tesseract --list-langs | awk 'NR>1{print $1}' | tr '\\\\n' '+' | sed 's/\\\\+$/\\\\n/') | wl-copy && rm \"/tmp/ocr_image.png\""
) )
--# Color picker
hl.bind("SUPER + SHIFT + C", hl.dsp.exec_cmd("hyprpicker -a"), {description = "Pick color #RRGGBB >> clipboard"} )
--# Recording stuff
hl.bind("SUPER + SHIFT + R", hl.dsp.global("quickshell:regionRecord"), {locked = true, description = "Record region (no sound)"} )
hl.bind("SUPER + SHIFT + R", fallbackIfQsDead(qsScripts.."/videos/record.sh"), {locked = true} )
hl.bind("SUPER + ALT + R", hl.dsp.global("quickshell:regionRecord"), {locked = true} )
hl.bind("SUPER + ALT + R", fallbackIfQsDead(qsScripts.."/videos/record.sh"), {locked = true} )
hl.bind("CTRL + ALT + R", hl.dsp.exec_cmd(qsScripts.."/videos/record.sh --fullscreen"), {locked = true} )
hl.bind("SUPER + SHIFT + ALT + R", hl.dsp.exec_cmd(qsScripts.."/videos/record.sh --fullscreen --sound"), {locked = true, description = "Record screen (with sound)"} )

--# Fullscreen screenshots — fork pipeline (f9dec549): file + clipboard, Ctrl=file-only, Shift=Satty
hl.bind("Print", hl.dsp.exec_cmd(
 "mkdir -p ~/Pictures/Screenshots && grim - | tee ~/Pictures/Screenshots/Screenshot_\"$(date '+%Y-%m-%d_%H.%M.%S')\".png | wl-copy"
), {locked = true, description = "Screenshot >> clipboard & file"} )
hl.bind("CTRL + Print", hl.dsp.exec_cmd(
 "mkdir -p $(xdg-user-dir PICTURES)/Screenshots && grim $(xdg-user-dir PICTURES)/Screenshots/Screenshot_\"$(date '+%Y-%m-%d_%H.%M.%S')\".png"
), {locked = true, non_consuming = true, description = "Screenshot >> file"} )
hl.bind("SHIFT + Print", hl.dsp.exec_cmd(
 "mkdir -p ~/Pictures/Screenshots && SCREENSHOT=~/Pictures/Screenshots/Screenshot_\"$(date '+%Y-%m-%d_%H.%M.%S')\".png && grim - | tee \"$SCREENSHOT\" | wl-copy && SATTY_SIZE=$(hyprctl monitors -j | jq -r '.[] | select(.focused) | \"\\((.width/.scale/2|floor))x\\((.height/.scale/2|floor))\"') && satty --filename \"$SCREENSHOT\" --resize \"$SATTY_SIZE\""
), {locked = true, description = "Screenshot >> clipboard & file & Satty"} )

--# AI
hl.bind("SUPER + SHIFT + ALT + mouse:273", hl.dsp.exec_cmd(hyprScripts.."/ai/primary-buffer-query.sh"), {description = "Generate AI summary for selected text"} )

--# Cursed stuff
--## Make window not amogus large
hl.bind("CTRL + SUPER + Backslash", hl.dsp.window.resize({x = 640, y = 480}) )

--# Testing — kept hidden from the cheatsheet on purpose (no description).
hl.bind("SUPER + ALT + F11", hl.dsp.exec_cmd("bash -c 'RANDOM_IMAGE=$(find ~/Pictures -type f | shuf -n 1); ACTION=$(notify-send \"Test notification with body image\" \"This notification should contain your user account <b>image</b> and <a href=\\\"https://discord.com/app\\\">Discord</a> <b>icon</b>. Oh and here is a random image in your Pictures folder: <img src=\\\"$RANDOM_IMAGE\\\" alt=\\\"Testing image\\\"/>\" -a \"Hyprland\" -p -h \"string:image-path:/var/lib/AccountsService/icons/$USER\" -t 6000 -i \"discord\" -A \"openImage=Profile image\" -A \"action2=Open the random image\" -A \"action3=Useless button\"); [[ $ACTION == *openImage ]] && xdg-open \"/var/lib/AccountsService/icons/$USER\"; [[ $ACTION == *action2 ]] && xdg-open \"$RANDOM_IMAGE\"'")
 )
hl.bind("SUPER + ALT + F12", hl.dsp.exec_cmd("bash -c 'RANDOM_IMAGE=$(find ~/Pictures -type f | shuf -n 1); ACTION=$(notify-send \"Test notification\" \"This notification should contain a random image in your <b>Pictures</b> folder and <a href=\\\"https://discord.com/app\\\">Discord</a> <b>icon</b>.\n<i>Flick right to dismiss!</i>\" -a \"Discord (fake)\" -p -h \"string:image-path:$RANDOM_IMAGE\" -t 6000 -i \"discord\" -A \"openImage=Profile image\" -A \"action2=Useless button\"); [[ $ACTION == *openImage ]] && xdg-open \"/var/lib/AccountsService/icons/$USER\"'")
 )
hl.bind("SUPER + ALT + Equal", hl.dsp.exec_cmd("notify-send 'Urgent notification' 'Ah hell no' -u critical -a 'Hyprland keybind'") )

-- Preserve Num Lock across both compositor handoffs and full reboots. Keep
-- the existing enabled default until the user has made a saved choice: on a
-- cold boot the hardware LEDs initially read off before anything sets them.
local function inheritedNumlockState()
    local statePath = (os.getenv("HOME") or "") .. "/.local/state/mainstream/numlock"
    local saved = io.open(statePath, "r")
    if saved then
        local value = saved:read("*l")
        saved:close()
        if value == "1" then
            return true
        elseif value == "0" then
            return false
        end
    end

    return true
end

-- The layout the machine was set up with, read from the same file the login
-- screen reads: systemd-localed's X11 config, which the installer's keyboard
-- page writes, then the console keymap. Read at every start rather than copied
-- in once, so an update that refreshes this file cannot send the desktop back
-- to QWERTY. Settings → Keyboard writes its own list into custom/general.lua,
-- which is sourced after this file and wins.
local function systemKeyboardLayout()
    local conf = io.open("/etc/X11/xorg.conf.d/00-keyboard.conf", "r")
    if conf then
        local layout, variant
        for line in conf:lines() do
            layout = layout or line:match('Option%s+"XkbLayout"%s+"([^"]*)"')
            variant = variant or line:match('Option%s+"XkbVariant"%s+"([^"]*)"')
        end
        conf:close()
        -- localed writes XKB names here, one or a comma-separated list.
        if layout and layout:match("^[%a,]+$") then
            if not (variant and variant:match("^[%w_,%-]*$")) then
                variant = ""
            end
            return layout, variant
        end
    end

    local vconsole = io.open("/etc/vconsole.conf", "r")
    if vconsole then
        local keymap
        for line in vconsole:lines() do
            keymap = keymap or line:match("^KEYMAP=(.-)%s*$")
        end
        vconsole:close()
        if keymap then
            keymap = keymap:gsub('"', "")
            -- Console keymaps carry a variant after a dash and a hardware
            -- number at the end (fr-latin1, jp106); XKB knows neither.
            keymap = keymap:match("^([^-]+)") or keymap
            keymap = keymap:gsub("%d+$", "")
            if keymap:match("^%a%a+$") then
                return keymap, ""
            end
        end
    end

    return "us", ""
end

local kbLayout, kbVariant = systemKeyboardLayout()

-- Async page flips fail on Intel i915 and xe with fullscreen VRR, which freezes
-- fullscreen games, so tearing stays off while a screen is connected to an Intel GPU.
local function intelCard(i)
    local uevent = io.open("/sys/class/drm/card" .. i .. "/device/uevent", "r")
    if not uevent then
        return false
    end
    local driver = (uevent:read("a") or ""):match("DRIVER=(%S+)")
    uevent:close()
    return driver == "i915" or driver == "xe"
end

-- A screen's name is its connector's, such as DP-1, which /sys/class/drm lists per card.
local function screenOnIntel(leaving)
    for _, monitor in ipairs(hl.get_monitors() or {}) do
        if monitor.name ~= leaving then
            for i = 0, 15 do
                local status = io.open("/sys/class/drm/card" .. i .. "-" .. monitor.name .. "/status", "r")
                if status then
                    local connected = (status:read("l") or "") == "connected"
                    status:close()
                    if connected and intelCard(i) then
                        return true
                    end
                end
            end
        end
    end
    return false
end

-- Settings > Gaming saves 0 here to turn tearing off for every game.
local function tearingEnabled()
    local f = io.open((os.getenv("HOME") or "") .. "/.config/hypr/custom/tearing.enabled", "r")
    if not f then
        return true
    end
    local v = f:read("l")
    f:close()
    return v ~= "0"
end

local tearingOn = tearingEnabled()
local tearingAllowed = tearingOn and not screenOnIntel()

-- MONITOR CONFIG
hl.monitor({
    output = "",
    mode = "preferred",
    position = "auto",
    scale = 1
})

-- BEGIN gestures — rewritten by Settings → Mouse; change them there
hl.gesture({
    fingers = 3,
    direction = "swipe",
    action = "move"
})
hl.gesture({
    fingers = 3,
    direction = "pinch",
    action = "float"
})
hl.gesture({
    fingers = 4,
    direction = "horizontal",
    action = "workspace"
})
hl.gesture({
    fingers = 4,
    direction = "up",
    action = function()
        hl.dispatch(hl.dsp.global("quickshell:overviewWorkspacesToggle"))
    end
})
hl.gesture({
    fingers = 4,
    direction = "down",
    action = function()
        hl.dispatch(hl.dsp.global("quickshell:overviewWorkspacesClose"))
    end
})
-- END gestures

hl.config({
    gestures = {
        workspace_swipe_distance = 700,
        workspace_swipe_cancel_ratio = 0.2,
        workspace_swipe_min_speed_to_force = 5,
        workspace_swipe_direction_lock = true,
        workspace_swipe_direction_lock_threshold = 10,
        workspace_swipe_create_new = true
    },
    general = {
        -- Settings → Layouts panel rewrites this line via regex.
        layout = "dwindle",

        -- Gaps and border
        gaps_in = 4,
        gaps_out = 5,
        gaps_workspaces = 50,

        border_size = 4,

        col = {
            active_border = "rgba(0DB7D455)",
            inactive_border = "rgba(31313600)"
        },
        resize_on_border = true,

        no_focus_fallback = true,
        allow_tearing = tearingAllowed, -- Lets the `immediate` window rule work
        snap = {
            enabled = true,
            window_gap = 4,
            monitor_gap = 5,
            respect_gaps = true
        }
    },
    decoration = {
        -- 2 = circle, higher = squircle, 4 = very obvious squircle
        -- We use a slightly higher power here to make the rounding feel more continuous
        rounding_power = 4,
        rounding = 10,

        blur = {
            enabled = true,
            variant = 0,
            xray = true,
            special = false,
            new_optimizations = true,
            size = 10,
            passes = 3,
            noise = 0,
            contrast = 0.89,
            vibrancy = 0.5,
            vibrancy_darkness = 0.5,
            popups = true,
            popups_ignorealpha = 0.6,
            input_methods = true,
            input_methods_ignorealpha = 0.8
        },
        shadow = {
            enabled = true,
            range = 20,
            offset = {0, 2},
            render_power = 4,
            color = "rgba(00000020)"

        },
        -- Dim
        dim_inactive = true,
        dim_strength = 0.05,
        dim_special = 0.2
    },
    animations = {
        enabled = true
    },
    dwindle = {
        preserve_split = true,
        smart_split = false,
        smart_resizing = false
        -- precise_mouse_move = true,
    },
})
-- Animations live in a profile file so the set can be swapped whole: curves
-- and targets belong together, and half of one profile over half of another
-- is a window easing against a curve tuned for something else. The name in
-- animations/active picks the file; anything missing or unreadable falls
-- back to the stock profile. Read from disk on every reload rather than
-- required, so a change shows without restarting.
local animationsDir = os.getenv("HOME") .. "/.config/hypr/hyprland/animations/"
local animationProfile = "expressive"
local activeFile = io.open(animationsDir .. "active", "r")
if activeFile then
    local line = activeFile:read("*l")
    activeFile:close()
    if line then
        line = line:match("^%s*([%w_%-]+)%s*$")
        if line then animationProfile = line end
    end
end

-- A profile is meant to be data: a set of curves and the targets they drive.
-- It can arrive inside a theme file downloaded from anywhere, and dofile would
-- run it with the whole standard library within reach — os.execute included.
-- It is loaded into an environment holding only the two calls a profile has
-- any business making, and only as source, never as bytecode. A profile that
-- reaches for anything else finds nil and fails, which is the fallback's cue.
local function loadAnimationProfile(file)
    local fh = io.open(file, "r")
    if not fh then return false end
    local src = fh:read("*a")
    fh:close()
    if not src then return false end
    local chunk = load(src, "@" .. file, "t",
        { hl = { curve = hl.curve, animation = hl.animation } })
    if not chunk then return false end
    return (pcall(chunk))
end

if not loadAnimationProfile(animationsDir .. animationProfile .. ".lua") then
    -- The stock profile is loaded the same guarded way: a missing or broken
    -- one must not abort general.lua, or the input and misc config below
    -- never applies.
    loadAnimationProfile(animationsDir .. "expressive.lua")
end

-- By default Hyprland offers HDR to every fullscreen window on an HDR-capable output,
-- which can black out the screen. Only the Fullscreen Only mode in Settings → Display asks for that.
local function fullscreenHdrChosen()
    local monitors = io.open((os.getenv("HOME") or "") .. "/.config/hypr/monitors.lua", "r")
    if not monitors then return false end
    local text = monitors:read("*a")
    monitors:close()
    return text:match("%-%-%s*ii_hdr_mode:%S+%s*=%s*1%f[%D]") ~= nil
end

hl.config({
    render = {
        cm_auto_hdr = fullscreenHdrChosen() and 1 or 0
    },

    input = {
        kb_layout = kbLayout,
        kb_variant = kbVariant,
        numlock_by_default = inheritedNumlockState(),
        repeat_delay = 250,
        repeat_rate = 35,

        follow_mouse = 1,
        off_window_axis_events = 2,

        touchpad = {
            -- natural_scroll and disable_while_typing live in custom/env.lua
            -- (Settings → Mouse writes them there); a duplicate here would win
            -- on every hyprctl reload.
            clickfinger_behavior = true,
            scroll_factor = 0.7
        }
    },

    misc = {
        disable_hyprland_logo = true,
        disable_splash_rendering = true,
        vrr = 0,
        mouse_move_enables_dpms = true,
        key_press_enables_dpms = true,
        animate_manual_resizes = false,
        animate_mouse_windowdragging = false,
        enable_swallow = false,
        swallow_regex = "(foot|kitty|allacritty|Alacritty)",
        on_focus_under_fullscreen = 2,
        allow_session_lock_restore = true,
        session_lock_xray = true,
        initial_workspace_tracking = false,
        focus_on_activate = true,
        render_unfocused_fps = 60
    },

    binds = {
        scroll_event_delay = 0,
        hide_special_on_workspace_change = true
    },

    cursor = {
        zoom_factor = 1,
        zoom_rigid = false,
        zoom_disable_aa = true,
        hotspot_padding = 1
    },

    -- 10-bit (bitdepth=10 in monitors.lua): the old layer-surface modeset
    -- flicker was fixed upstream in 0.55.1 (#14397, "don't modeset on reserved changes").

    xwayland = {
        force_zero_scaling = true
    }
})

-- From Linux 7.3 the hardware cursor stays invisible on AMD Polaris cards and
-- on Macs with the T2 chip, so draw it in software there. Set
-- cursor.no_hardware_cursors back to false in custom/general.lua to undo this.
local function needsSoftwareCursor()
    local release = io.open("/proc/sys/kernel/osrelease", "r")
    local major, minor = (release and release:read("*l") or ""):match("^(%d+)%.(%d+)")
    if release then release:close() end
    if not major or tonumber(major) * 100 + tonumber(minor) < 703 then
        return false
    end

    local devices = io.open("/proc/bus/pci/devices", "r")
    if not devices then
        return false
    end
    local text = devices:read("a") or ""
    devices:close()

    -- Polaris 10, 11 and 12 and Vega M, from amdgpu's device table.
    local polaris = {}
    for id in ("67c0 67c1 67c2 67c4 67c7 67c8 67c9 67ca 67cc 67cf 67d0 67d4 67df 6fdf "
            .. "67e0 67e1 67e3 67e7 67e8 67e9 67eb 67ef 67ff "
            .. "6980 6981 6985 6986 6987 698f 6995 6997 699f 694c 694e 694f"):gmatch("%x+") do
        polaris[id] = true
    end
    for line in text:gmatch("[^\n]+") do
        local vendor, device = line:match("^%x+%s+(%x%x%x%x)(%x%x%x%x)")
        vendor, device = (vendor or ""):lower(), (device or ""):lower()
        if (vendor == "1002" and polaris[device])
                or (vendor == "106b" and (device == "1801" or device == "1802")) then
            return true
        end
    end
    return false
end
if needsSoftwareCursor() then
    hl.config({ cursor = { no_hardware_cursors = true } })
end

-- Screens come and go without a reload. A value custom/general.lua set itself is left alone.
local function followScreens(monitor, leaving)
    if hl.get_config("general:allow_tearing") ~= tearingAllowed then
        return
    end
    local allowed = tearingOn and not screenOnIntel(leaving and monitor and monitor.name or nil)
    if allowed ~= tearingAllowed then
        tearingAllowed = allowed
        hl.config({ general = { allow_tearing = allowed } })
    end
end
hl.on("monitor.added", function(monitor) followScreens(monitor, false) end)
hl.on("monitor.removed", function(monitor) followScreens(monitor, true) end)

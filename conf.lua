-- TailscaleMu -- LÖVE configuration
-- mux_launch.sh passes "WxH" (the panel's native size); fskit picks its screen
-- profile from the window. Without an argument: 640x480.

local W, H = 640, 480
for _, a in pairs(arg or {}) do
    local w, h = tostring(a):match("^(%d+)x(%d+)$")
    if w then W, H = tonumber(w), tonumber(h) end
end
-- TAILSCALEMU_WINDOWED=WxH: a window for desktop tests (never set on the device)
local dw, dh = (os.getenv("TAILSCALEMU_WINDOWED") or ""):match("^(%d+)x(%d+)$")

function love.conf(t)
    t.identity            = "TailscaleMu"
    t.version             = "11.5"
    t.console             = false
    t.appendidentity      = true

    t.window.title        = "TailscaleMu"
    t.window.width        = dw and tonumber(dw) or W
    t.window.height       = dh and tonumber(dh) or H
    t.window.fullscreen   = dw == nil
    t.window.fullscreentype = "exclusive"
    t.window.resizable    = false
    t.window.borderless   = true
    t.window.vsync        = 1
    t.window.highdpi      = false
    t.window.displayindex = 1

    t.modules.physics  = false
    t.modules.video    = false
    t.modules.touch    = false
    t.modules.mouse    = false
    t.modules.audio    = false
    t.modules.sound    = false
    t.modules.joystick = true
end

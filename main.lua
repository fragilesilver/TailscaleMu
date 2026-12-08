-- TailscaleMu -- Tailscale for MustardOS (Andromeda 2606.0 and Supernova 2612) on fskit.
-- The daemon is run by scripts/tailscale.sh and the bundled ts/tailscale CLI; this file
-- is the controller UI. Every shell command runs as a background job (lib/job.lua) so
-- the UI never stalls on a slow CLI or network.

local fskit = require("fskit")
local json  = require("lib.json")
local job   = require("lib.job")
local login = require("lib.login")

local SC, L, T = fskit.scene, fskit.layout, fskit.theme
local q = job.quote

-- ============================================================
-- PATHS + SETTINGS
-- ============================================================
local APP_DIR   = os.getenv("TAILSCALEMU_DIR") or love.filesystem.getSource()
local SVC       = APP_DIR .. "/scripts/tailscale.sh"
local UPDATER   = APP_DIR .. "/scripts/update.sh"
local TS        = APP_DIR .. "/ts/tailscale"
local LATEST    = "/tmp/tailscalemu-latest"

local function readFile(p)
    local f = io.open(p, "rb"); if not f then return nil end
    local d = f:read("*a"); f:close(); return d
end
local function trim(s) return (s or ""):gsub("^%s+", ""):gsub("%s+$", "") end

local APP_VERSION = trim(readFile(APP_DIR .. "/VERSION"))
if APP_VERSION == "" then APP_VERSION = "dev" end

local function loadTheme() return trim(fskit.muos.read("TailscaleMu", "theme")) end
local function saveTheme() fskit.muos.write("TailscaleMu", "theme", T.id() .. "\n") end

-- ============================================================
-- STATE (from `tailscale status --json`)
-- ============================================================
local st = {
    known     = false,     -- first status poll done
    daemon    = false,     -- tailscaled running
    backend   = "Daemon",  -- BackendState, or "Daemon" when not running
    addr      = nil,
    name      = nil,
    tsVersion = nil,
    autostart = false,
    peers     = {},
    update    = nil,       -- newer release tag, if any
    checking  = false,
}

local LABEL = {
    Daemon = "Not running", Running = "Connected", Stopped = "Disconnected",
    Starting = "Connecting...", NoState = "Connecting...", NeedsLogin = "Needs login",
    NeedsMachineAuth = "Awaiting approval",
}

local function shortName(dns)
    dns = (dns or ""):gsub("%.$", "")
    return dns ~= "" and dns or nil
end

local function parseStatus(ok, out, rc)
    st.known = true
    st.autostart = out:find("^AUTOSTART=1") ~= nil
    if rc == 3 then
        st.daemon, st.backend, st.addr, st.name, st.peers = false, "Daemon", nil, nil, {}
        return
    end
    st.daemon = true
    local data = json.decode(out:match("({.*})") or "")
    if type(data) ~= "table" then return end
    st.backend   = type(data.BackendState) == "string" and data.BackendState or "NoState"
    st.tsVersion = type(data.Version) == "string" and data.Version:match("^[%d%.]+") or st.tsVersion
    local self = type(data.Self) == "table" and data.Self or {}
    st.addr = type(self.TailscaleIPs) == "table" and self.TailscaleIPs[1] or nil
    st.name = shortName(self.DNSName)
    local peers = {}
    if type(data.Peer) == "table" then
        for _, p in pairs(data.Peer) do
            if type(p) == "table" then
                peers[#peers + 1] = {
                    name   = (shortName(p.DNSName) or ""):match("^[^%.]+") or p.HostName or "?",
                    host   = p.HostName,
                    ip     = type(p.TailscaleIPs) == "table" and p.TailscaleIPs[1] or "",
                    os     = p.OS or "",
                    online = p.Online == true,
                }
            end
        end
    end
    table.sort(peers, function(a, b)
        if a.online ~= b.online then return a.online end
        return a.name:lower() < b.name:lower()
    end)
    st.peers = peers
end

local function refresh()
    job.run("status",
        q(SVC) .. " autostart && echo AUTOSTART=1; pidof tailscaled >/dev/null || exit 3; "
            .. q(TS) .. " status --json", parseStatus)
end

local function checkUpdate()
    st.checking = true
    job.run("check", q(UPDATER) .. " check", function(ok, out)
        st.checking = false
        local tag = ok and trim(out):match("v[%d%.]+$") or nil
        st.update = tag
    end)
end

-- ============================================================
-- TOAST + BUSY OVERLAY
-- ============================================================
local toast = { text = nil, t = 0 }
local function say(text, secs) toast.text, toast.t = text, secs or 2.5 end

local spin = 0
local busyText

local function busyOverlay()
    return {
        input = function() end,           -- swallow input while a command runs
        update = function(dt) spin = spin + dt end,
        draw = function()
            love.graphics.setColor(0, 0, 0, 0.55)
            love.graphics.rectangle("fill", 0, 0, L.SW, L.SH)
            local f = fskit.font.lg
            local w = math.max(300, f:getWidth(busyText or "") + 100)
            local h = 84
            local x, y = (L.SW - w) / 2, (L.SH - h) / 2
            fskit.ui.card.draw(x, y, w, h)
            local cx, cy = x + 38, y + h / 2
            T.rgba("accent")
            love.graphics.setLineWidth(4)
            love.graphics.arc("line", "open", cx, cy, 13, spin * 6, spin * 6 + 4.2)
            love.graphics.setLineWidth(1)
            love.graphics.setFont(f)
            T.rgba("text_primary")
            love.graphics.print(busyText or "", x + 66, y + (h - f:getHeight()) / 2)
        end,
    }
end

local showOutput     -- forward

-- run a command with a busy card; on failure show its output, on success a toast
local function action(text, cmd, done, okText)
    busyText = text
    SC.setOverlay(busyOverlay())
    job.run("action", cmd, function(ok, out, rc)
        SC.clearOverlay()
        if done then done(ok, out, rc) end
        if not ok then
            showOutput(text:gsub("%.%.%.$", "") .. " failed", out ~= "" and out or ("Exit code " .. rc))
        elseif okText then
            say(okText)
        end
        refresh()
    end)
end

-- ============================================================
-- SHARED CHROME
-- ============================================================
local function background()
    T.rgba("bg_main")
    love.graphics.rectangle("fill", 0, 0, L.SW, L.SH)
end

local function head(title)
    local right = "v" .. APP_VERSION:gsub("^v", "")
    if st.tsVersion then right = "TS " .. st.tsVersion .. "  ·  " .. right end
    fskit.ui.header.draw{ title = title, right = right }
end

local function drawToast()
    if not toast.text then return end
    local f = fskit.font.md
    local w = f:getWidth(toast.text) + 40
    local h = 36
    local x, y = (L.SW - w) / 2, L.SH - L.FOOTER_H - h - 10
    local a = math.min(1, toast.t * 4)
    T.rgba("accent", a)
    love.graphics.rectangle("fill", x, y, w, h, L.RADIUS, L.RADIUS)
    love.graphics.setFont(f)
    T.rgba("on_accent", a)
    love.graphics.print(toast.text, x + 20, y + (h - f:getHeight()) / 2)
end

-- ============================================================
-- MAIN SCENE
-- ============================================================
local menuSel = 1

local function loginServerArg()
    local s = trim((readFile(APP_DIR .. "/login_server") or ""):match("^[^\n]*"))
    return s ~= "" and (" --login-server=" .. q(s)) or ""
end

local function menuItems()
    local items = {}
    local function add(id, label, hint) items[#items + 1] = { id = id, label = label, hint = hint } end
    local b = st.backend
    if not st.known then
        add("wait", "Checking status...")
    elseif b == "Daemon" then
        add("start", "Start Tailscale", "Run the Tailscale service")
    elseif b == "Running" or b == "Starting" then
        add("peers", "Show Devices", #st.peers .. " on your tailnet")
        add("down", "Disconnect", "Stay logged in, stop routing")
    elseif b == "Stopped" or b == "NoState" then
        add("up", "Connect")
    else
        add("up", "Log In", "Scan a QR code with your phone")
    end
    if st.known and b ~= "Daemon" then
        if b == "Running" or b == "Starting" or b == "Stopped" then add("logout", "Log Out") end
        add("stop", "Stop Tailscale")
    end
    if st.known then
        add("boot", "Start on Boot", st.autostart and "On" or "Off")
    end
    if st.update then
        add("update", "Update to " .. st.update)
    else
        add("check", st.checking and "Checking for updates..." or "Check for Updates")
    end
    return items
end

local function choose(item)
    local id = item.id
    if id == "start" then
        action("Starting Tailscale...", q(SVC) .. " start", nil, "Tailscale started")
    elseif id == "stop" then
        action("Stopping Tailscale...", q(SVC) .. " stop", nil, "Tailscale stopped")
    elseif id == "up" then
        SC.go("login")
    elseif id == "down" then
        action("Disconnecting...", q(TS) .. " down", nil, "Disconnected")
    elseif id == "logout" then
        fskit.ui.dialog.open{
            title = "Log out?", body = "This device leaves your tailnet until you log in again.",
            confirm = "Log out", cancel = "Cancel", tone = "warn",
            onConfirm = function() action("Logging out...", q(TS) .. " logout", nil, "Logged out") end,
        }
    elseif id == "peers" then
        SC.go("peers")
    elseif id == "boot" then
        if st.autostart then
            action("Turning off start on boot...", q(SVC) .. " autostart off", nil, "Start on boot: off")
        else
            action("Turning on start on boot...", q(SVC) .. " autostart on", nil, "Start on boot: on")
        end
    elseif id == "check" then
        if not st.checking then
            checkUpdate()
            say("Checking GitHub for updates")
        end
    elseif id == "update" then
        action("Updating to " .. st.update .. "...", q(UPDATER) .. " install", function(ok)
            if ok then love.event.quit("restart") end     -- reopen the version just installed
        end)
    end
end

local function drawMain()
    background()
    head("Tailscale")
    local x, y, w, h = L.content()

    -- status cards
    local cols = 3
    local gap = L.GAP
    local cw = (w - gap * (cols - 1)) / cols
    local ch = 72
    local connected = st.backend == "Running"
    fskit.ui.card.stat(x, y, cw, ch, "Status", st.known and (LABEL[st.backend] or st.backend) or "...",
        { valueFont = fskit.font.lg, valueRole = connected and "ok" or "warn", role = connected and "accent" or "warn" })
    fskit.ui.card.stat(x + cw + gap, y, cw, ch, "Address", st.addr or "-", { valueFont = fskit.font.lg })
    fskit.ui.card.stat(x + (cw + gap) * 2, y, cw, ch, "Name", st.name and st.name:match("^[^%.]+") or "-",
        { valueFont = fskit.font.lg, sub = st.name and st.name:match("^[^%.]+%.(.+)$") or nil })

    local ly = y + ch + gap
    local items = menuItems()
    menuSel = math.min(menuSel, #items)
    fskit.ui.list(items, menuSel, {
        id = "main", x = x, y = ly, w = w, h = y + h - ly,
        draw = function(it, rx, ry, rw, rh, focused)
            love.graphics.setFont(fskit.font.lg)
            T.rgba(focused and "on_accent" or (it.id == "wait" and "text_disabled" or "text_primary"))
            love.graphics.print(it.label, rx, ry + (rh - fskit.font.lg:getHeight()) / 2)
            if it.hint then
                love.graphics.setFont(fskit.font.sm)
                T.rgba(focused and "on_accent" or "text_secondary", focused and 0.8 or 1)
                local hw = fskit.font.sm:getWidth(it.hint)
                love.graphics.print(it.hint, rx + rw - hw, ry + (rh - fskit.font.sm:getHeight()) / 2)
            end
        end,
    })

    fskit.ui.footer.draw{
        { icon = "a", label = "Select" },
        { icon = "select", label = "Theme" },
        { icon = "b", label = "Quit", side = "right" },
    }
    drawToast()
end

local function inputMain(b)
    local items = menuItems()
    local n = fskit.ui.list.nav(menuSel, b, #items, 6)
    if n then menuSel = n; return end
    if b == "a" or b == "start" then
        if items[menuSel] then choose(items[menuSel]) end
    elseif b == "select" then
        SC.go("theme")
    elseif b == "b" then
        fskit.ui.dialog.confirmExit("TailscaleMu", {
            body = st.daemon and "Tailscale keeps running in the background." or "Return to muOS.",
        })
    end
end

-- ============================================================
-- LOGIN SCENE
-- ============================================================
local lg = { parsed = {}, poll = 0, done = false }

local function enterLogin()
    lg.parsed, lg.poll, lg.done, lg.cancelled = {}, 0, false, false
    local started = job.run("login", q(TS) .. " up --qr --qr-format=small" .. loginServerArg(), function(ok, out)
        lg.done = true
        if SC.now() ~= "login" then return end
        if ok then
            say("Connected")
            SC.go("main")
        elseif not lg.cancelled then
            showOutput("Log in failed", out)
        end
        refresh()
    end)
    if not started then             -- the last login is still shutting down
        lg.done = true
        say("Still cancelling the last log in, try again")
        SC.go("main", nil, true)
    end
end

local function updateLogin(dt)
    lg.poll = lg.poll - dt
    if lg.poll <= 0 and not lg.done then
        lg.poll = 0.5
        lg.parsed = login.parse(job.output("login"))
    end
end

local function drawQR(qr, x, y, size)
    local quiet = 3
    local mod = math.floor(size / (qr.size + quiet * 2))
    if mod < 1 then return 0 end
    local full = mod * (qr.size + quiet * 2)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.rectangle("fill", x, y, full, full, 4, 4)
    love.graphics.setColor(0, 0, 0, 1)
    local ox, oy = x + quiet * mod, y + quiet * mod
    for r = 1, qr.size do
        local row = qr[r]
        for c = 1, qr.size do
            if row[c] then love.graphics.rectangle("fill", ox + (c - 1) * mod, oy + (r - 1) * mod, mod, mod) end
        end
    end
    return full
end

local function drawLogin()
    background()
    head("Log in")
    local x, y, w, h = L.content()
    local p = lg.parsed
    if p.qr then
        local size = math.min(h, w * 0.55)
        local full = drawQR(p.qr, x, y + (h - size) / 2, size)
        local tx, tw = x + full + L.GAP * 2, w - full - L.GAP * 2
        love.graphics.setFont(fskit.font.lg)
        T.rgba("text_primary")
        love.graphics.printf("Scan with your phone", tx, y + 8, tw)
        love.graphics.setFont(fskit.font.body)
        T.rgba("text_secondary")
        love.graphics.printf("Approve this device in the Tailscale app or browser. This screen closes on its own once you're in.",
            tx, y + 40, tw)
        if p.url then
            love.graphics.setFont(fskit.font.sm)
            T.rgba("accent")
            love.graphics.printf(p.url, tx, y + h - 60, tw)
        end
    else
        love.graphics.setFont(fskit.font.lg)
        T.rgba("text_primary")
        local msg = p.url and "Open this link to log in:" or "Contacting Tailscale..."
        love.graphics.printf(msg, x, y + h / 2 - 40, w, "center")
        if p.url then
            love.graphics.setFont(fskit.font.md)
            T.rgba("accent")
            love.graphics.printf(p.url, x, y + h / 2, w, "center")
        end
    end
    fskit.ui.footer.draw{ { icon = "b", label = "Cancel", side = "right" } }
end

local function inputLogin(b)
    if b == "b" then
        lg.cancelled = true
        job.kill("login")
        say("Log in cancelled")
        SC.go("main")
    end
end

-- ============================================================
-- PEERS SCENE
-- ============================================================
local peerSel = 1

local function drawPeers()
    background()
    head("Devices")
    local x, y, w, h = L.content()
    fskit.ui.list(st.peers, peerSel, {
        id = "peers", x = x, y = y, w = w, h = h, empty = "No other devices on this tailnet",
        draw = function(p, rx, ry, rw, rh, focused)
            local f = fskit.font.lg
            -- online dot
            if p.online then T.rgba(focused and "on_accent" or "ok") else T.rgba(focused and "on_accent" or "text_disabled", 0.6) end
            love.graphics.circle(p.online and "fill" or "line", rx + 6, ry + rh / 2, 5)
            love.graphics.setFont(f)
            T.rgba(focused and "on_accent" or (p.online and "text_primary" or "text_secondary"))
            love.graphics.print(p.name, rx + 22, ry + (rh - f:getHeight()) / 2)
            local right = p.ip .. (p.os ~= "" and ("  ·  " .. p.os) or "")
            local sf = fskit.font.sm
            love.graphics.setFont(sf)
            T.rgba(focused and "on_accent" or "text_secondary")
            love.graphics.print(right, rx + rw - sf:getWidth(right), ry + (rh - sf:getHeight()) / 2)
        end,
    })
    fskit.ui.footer.draw{
        { icon = "l1", label = "Page" },
        { icon = "r1", label = "Page" },
        { icon = "b", label = "Back", side = "right" },
    }
end

local function inputPeers(b)
    local per = fskit.ui.list.pageSize{}
    local n = fskit.ui.list.nav(peerSel, b, #st.peers, per)
    if n then peerSel = n; return end
    if b == "b" then SC.go("main") end
end

-- ============================================================
-- OUTPUT SCENE (errors, command output)
-- ============================================================
local outView, outTitle

function showOutput(title, text)
    outTitle = title
    outView:set(trim(text) ~= "" and trim(text) or "(no output)")
    SC.go("output")
end

local function drawOutput()
    background()
    head(outTitle or "Output")
    local x, y, w, h = L.content()
    outView:draw(x, y, w, h)
    fskit.ui.footer.draw{
        { icon = "l1", label = "Page up" },
        { icon = "r1", label = "Page down" },
        { icon = "b", label = "Back", side = "right" },
    }
end

-- ============================================================
-- SCENES + LOVE CALLBACKS
-- ============================================================
local themePicker
local pollT = 0

local SCENES = {
    main  = { draw = drawMain, input = inputMain },
    login = { enter = enterLogin, update = updateLogin, draw = drawLogin, input = inputLogin },
    peers = { enter = function() peerSel = 1; fskit.ui.list.reset("peers") end, draw = drawPeers, input = inputPeers },
    output = {
        draw = drawOutput,
        input = function(b)
            if outView:input(b) then return end
            if b == "b" then SC.go("main") end
        end,
    },
    theme = {
        enter = function() themePicker = fskit.ui.themepicker.new() end,
        draw = function() themePicker:draw() end,
        input = function(b)
            local r = themePicker:input(b)
            if r == "keep" then saveTheme(); SC.go("main")
            elseif r == "cancel" then SC.go("main") end
        end,
    },
}

function love.load()
    fskit.load()
    outView = fskit.ui.textview.new{ font = fskit.font.body, role = "text_primary" }
    fskit.theme.bind{ load = loadTheme, save = saveTheme }

    SC.register(SCENES)
    fskit.hookInput()
    SC.start("main")

    st.update = trim(readFile(LATEST)):match("^v[%d%.]+$")
    -- Picks up an app update without making the user stop and start Tailscale; a no-op otherwise
    job.run("restart", "pidof tailscaled >/dev/null && " .. q(SVC) .. " start", function() refresh() end)
    refresh()
    checkUpdate()
end

function love.update(dt)
    SC.update(dt)
    job.poll()
    if toast.text then
        toast.t = toast.t - dt
        if toast.t <= 0 then toast.text = nil end
    end
    pollT = pollT - dt
    if pollT <= 0 then
        pollT = 2
        refresh()            -- no-op while the previous poll still runs
    end
end

function love.draw()
    fskit.screen.begin()
    SC.draw()
    fskit.screen.finish()
end

function love.resize(w, h)
    fskit.screen.resize(w, h)
end

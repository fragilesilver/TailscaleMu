-- test/parsers.lua -- runs the app's parsers on real CLI output (plain LuaJIT, no LÖVE).
--   luajit test/parsers.lua <app dir> <status.json> <login.txt>
-- Without arguments it runs only the built-in samples.

local app, statusFile, loginFile = arg[1], arg[2], arg[3]
local here = (arg[0]:match("^(.*)[/\\]test[/\\]") or ".")
package.path = (app or here) .. "/?.lua;" .. here .. "/?.lua;" .. package.path

local json  = require("lib.json")
local login = require("lib.login")

local failed = 0
local function check(cond, msg)
    if cond then print("ok: " .. msg) else print("FAIL: " .. msg); failed = failed + 1 end
end
local function read(p) local f = assert(io.open(p, "rb")); local d = f:read("*a"); f:close(); return d end

-- JSON samples
local v = json.decode('{"a":[1,2.5,-3e2],"b":{"c":"x\\u00e9\\n"},"d":true,"e":null,"f":""}')
check(v and v.a[3] == -300 and v.b.c == "x\195\169\n" and v.d == true and v.e == json.null and v.f == "",
    "json decodes the sample")
check(json.decode("{bad") == nil, "json rejects broken input")

-- A tiny hand-made QR-like block (dark text on light, as the CLI draws it inverted)
local FULL, UP, LO = "\226\150\136", "\226\150\128", "\226\150\132"
local lines = {}
for r = 1, 12 do
    local row = {}
    for c = 1, 25 do
        local edge = r == 1 or c == 1 or c == 25          -- light quiet zone drawn as blocks
        row[c] = edge and FULL or ((r + c) % 2 == 0 and UP or LO)
    end
    lines[r] = table.concat(row)
end
local sample = "To authenticate, visit:\n\n\thttps://login.tailscale.com/a/abc123\n\n" .. table.concat(lines, "\n") .. "\n"
local p = login.parse(sample)
check(p.url == "https://login.tailscale.com/a/abc123", "login URL from the sample")
check(p.qr and p.qr.size > 10, "QR matrix from the sample")

if statusFile then
    local s = json.decode(read(statusFile))
    check(type(s) == "table", "status --json decodes")
    check(s and s.BackendState == "NeedsLogin", "fresh daemon BackendState is NeedsLogin (" .. tostring(s and s.BackendState) .. ")")
    check(s and type(s.Self) == "table", "status --json has Self")
    check(s and type(s.Version) == "string", "status --json has Version")
end

if loginFile then
    local out = read(loginFile)
    local r = login.parse(out)
    check(r.url and r.url:match("^https://login%.tailscale%.com/a/%w+$"), "real login URL (" .. tostring(r.url) .. ")")
    -- QR versions are 21 + 4k modules square
    check(r.qr and (r.qr.size - 21) % 4 == 0, "real QR is a valid size (" .. tostring(r.qr and r.qr.size) .. ")")
    if r.qr then
        -- every QR has a dark 7x7 finder in the top-left corner: its top row is all dark
        local finder = true
        for x = 1, 7 do finder = finder and r.qr[1][x] end
        check(finder and not r.qr[2][2], "real QR finder pattern is dark-on-light")
    end
end

os.exit(failed == 0 and 0 or 1)

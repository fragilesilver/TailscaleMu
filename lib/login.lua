-- lib/login.lua -- read what `tailscale up --qr --qr-format=small` prints.
-- The CLI prints the login URL and a QR code drawn with half-block characters
-- (two module rows per text line). login.parse(text) returns
--   { url = "https://...", qr = { size = n, [y] = { [x] = true when dark } } }
-- with either field nil when it has not been printed yet.

local login = {}

-- UTF-8 half blocks: full, upper half, lower half
local FULL, UPPER, LOWER = "\226\150\136", "\226\150\128", "\226\150\132"

local function cells(line)
    -- split a QR text line into { top, bottom } pairs; nil if it is not a QR line
    local out, i, n = {}, 1, #line
    while i <= n do
        local c = line:sub(i, i)
        if c == " " then
            out[#out + 1] = { false, false }; i = i + 1
        else
            local u = line:sub(i, i + 2)
            if u == FULL then out[#out + 1] = { true, true }
            elseif u == UPPER then out[#out + 1] = { true, false }
            elseif u == LOWER then out[#out + 1] = { false, true }
            else return nil end
            i = i + 3
        end
    end
    return out
end

function login.parse(text)
    text = text or ""
    local res = {}
    res.url = text:match("(https?://[%w%._~:/%?#%[%]@!%$&'%(%)%*%+,;=%-%%]+)")

    -- the longest run of consecutive QR lines
    local rows, best = {}, {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        line = line:gsub("\r", "")
        local c = (line:find("[^ ]") and line:find(FULL, 1, true) or line:find(UPPER, 1, true)
            or line:find(LOWER, 1, true)) and cells(line) or nil
        if c then
            rows[#rows + 1] = c
        else
            if #rows > #best then best = rows end
            rows = {}
        end
    end
    if #rows > #best then best = rows end
    if #best < 10 then return res end

    -- expand to module rows, trimming the common leading indent
    local width = 0
    for _, r in ipairs(best) do if #r > width then width = #r end end
    local m = {}
    for _, r in ipairs(best) do
        local top, bot = {}, {}
        for x = 1, width do
            local c = r[x] or { false, false }
            top[x], bot[x] = c[1], c[2]
        end
        m[#m + 1] = top; m[#m + 1] = bot
    end

    -- terminals are dark, so the CLI may draw LIGHT modules as blocks. The quiet
    -- zone around a QR code is light: if the frame is mostly "set", invert.
    local set, total = 0, 0
    local h = #m
    for x = 1, width do
        total = total + 2
        if m[1][x] then set = set + 1 end
        if m[h][x] then set = set + 1 end
    end
    if set > total / 2 then
        for y = 1, h do for x = 1, width do m[y][x] = not m[y][x] end end
    end

    -- crop to the dark modules' bounding box (the drawer adds its own quiet zone)
    local x0, x1, y0, y1 = width + 1, 0, h + 1, 0
    for y = 1, h do for x = 1, width do
        if m[y][x] then
            if x < x0 then x0 = x end
            if x > x1 then x1 = x end
            if y < y0 then y0 = y end
            if y > y1 then y1 = y end
        end
    end end
    if x1 < x0 then return res end
    local qr = { size = math.max(x1 - x0 + 1, y1 - y0 + 1) }
    for y = 1, qr.size do
        qr[y] = {}
        for x = 1, qr.size do
            local row = m[y0 + y - 1]
            qr[y][x] = row and row[x0 + x - 1] or false
        end
    end
    res.qr = qr
    return res
end

return login

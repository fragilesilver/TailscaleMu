-- lib/json.lua -- a small JSON decoder (enough for `tailscale status --json`).
-- json.decode(str) -> value, or nil + error. null decodes to json.null.

local json = { null = setmetatable({}, { __tostring = function() return "null" end }) }

local sub, byte, find, char = string.sub, string.byte, string.find, string.char

local function err(s, i, msg)
    error(("json: %s at %d"):format(msg, i), 0)
end

local function skip(s, i)
    local _, e = find(s, "^[ \t\r\n]*", i)
    return e + 1
end

local function utf8(cp)
    if cp < 0x80 then return char(cp) end
    if cp < 0x800 then return char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64) end
    if cp < 0x10000 then
        return char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
    end
    return char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64,
        0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

local ESC = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }

local value

local function str(s, i)
    local out, j = {}, i + 1
    while true do
        local a = find(s, '["\\]', j)
        if not a then err(s, i, "unterminated string") end
        out[#out + 1] = sub(s, j, a - 1)
        if sub(s, a, a) == '"' then return table.concat(out), a + 1 end
        local c = sub(s, a + 1, a + 1)
        if c == "u" then
            local cp = tonumber(sub(s, a + 2, a + 5), 16) or err(s, a, "bad \\u escape")
            j = a + 6
            if cp >= 0xD800 and cp <= 0xDBFF and sub(s, j, j + 1) == "\\u" then
                local lo = tonumber(sub(s, j + 2, j + 5), 16)
                if lo and lo >= 0xDC00 and lo <= 0xDFFF then
                    cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00)
                    j = j + 6
                end
            end
            out[#out + 1] = utf8(cp)
        else
            out[#out + 1] = ESC[c] or err(s, a, "bad escape")
            j = a + 2
        end
    end
end

local function arr(s, i)
    local t, n = {}, 0
    i = skip(s, i + 1)
    if sub(s, i, i) == "]" then return t, i + 1 end
    while true do
        local v
        v, i = value(s, i)
        n = n + 1; t[n] = v
        i = skip(s, i)
        local c = sub(s, i, i)
        if c == "]" then return t, i + 1 end
        if c ~= "," then err(s, i, "expected , or ]") end
        i = skip(s, i + 1)
    end
end

local function obj(s, i)
    local t = {}
    i = skip(s, i + 1)
    if sub(s, i, i) == "}" then return t, i + 1 end
    while true do
        if sub(s, i, i) ~= '"' then err(s, i, "expected key") end
        local k
        k, i = str(s, i)
        i = skip(s, i)
        if sub(s, i, i) ~= ":" then err(s, i, "expected :") end
        local v
        v, i = value(s, skip(s, i + 1))
        t[k] = v
        i = skip(s, i)
        local c = sub(s, i, i)
        if c == "}" then return t, i + 1 end
        if c ~= "," then err(s, i, "expected , or }") end
        i = skip(s, i + 1)
    end
end

function value(s, i)
    i = skip(s, i)
    local c = byte(s, i)
    if c == 123 then return obj(s, i) end            -- {
    if c == 91 then return arr(s, i) end             -- [
    if c == 34 then return str(s, i) end             -- "
    if sub(s, i, i + 3) == "true" then return true, i + 4 end
    if sub(s, i, i + 4) == "false" then return false, i + 5 end
    if sub(s, i, i + 3) == "null" then return json.null, i + 4 end
    local a, e = find(s, "^-?%d+%.?%d*[eE]?[-+]?%d*", i)
    if a then return tonumber(sub(s, a, e)), e + 1 end
    err(s, i, "unexpected character")
end

function json.decode(s)
    if type(s) ~= "string" or s == "" then return nil, "empty" end
    local ok, v = pcall(value, s, 1)
    if ok then return v end
    return nil, v
end

return json

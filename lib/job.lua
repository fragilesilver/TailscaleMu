-- lib/job.lua -- run shell commands in the background so the UI never blocks.
-- Each job writes its output, exit code and pid to files under /tmp/tailscalemu,
-- and job.poll() picks up the ones that finished.
--
--   job.run("status", "ts/tailscale status --json", function(ok, out, rc) ... end)
--   job.running("status")          -- true while it runs
--   job.output("login")            -- what it has printed so far
--   job.kill("login")              -- stop it (its callback still fires)
--   job.poll()                     -- call every frame or so

local job = {}

job.DIR = os.getenv("TAILSCALEMU_TMP") or "/tmp/tailscalemu"

local jobs = {}          -- name -> { cb, started }
local made = false

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
job.quote = q

local function path(name, ext) return job.DIR .. "/" .. name .. "." .. ext end

local function read(p)
    local f = io.open(p, "rb")
    if not f then return nil end
    local d = f:read("*a"); f:close()
    return d
end
job.read = read

function job.run(name, cmd, cb)
    if jobs[name] then return false end
    if not made then os.execute("mkdir -p " .. q(job.DIR)); made = true end
    os.remove(path(name, "rc")); os.remove(path(name, "out")); os.remove(path(name, "pid"))
    -- the inner sh records its pid so job.kill can stop the whole command;
    -- the rc file is written last, so its presence means "finished"
    local inner = "echo $$ >" .. q(path(name, "pid")) .. "; exec sh -c " .. q(cmd)
    local line = "( sh -c " .. q(inner) .. " >" .. q(path(name, "out")) .. " 2>&1 </dev/null; "
        .. "echo $? >" .. q(path(name, "rc") .. ".part") .. "; "
        .. "mv " .. q(path(name, "rc") .. ".part") .. " " .. q(path(name, "rc")) .. " ) >/dev/null 2>&1 &"
    os.execute(line)
    jobs[name] = { cb = cb, started = os.time() }
    return true
end

function job.running(name) return jobs[name] ~= nil end

function job.output(name) return read(path(name, "out")) or "" end

function job.kill(name)
    if not jobs[name] then return end
    local pid = tonumber((read(path(name, "pid")) or ""):match("%d+"))
    if pid then
        -- children first (tailscale up runs as the exec'd process itself, so this is belt and braces)
        os.execute("pkill -P " .. pid .. " 2>/dev/null; kill " .. pid .. " 2>/dev/null")
    end
end

function job.poll()
    for name, j in pairs(jobs) do
        local rc = read(path(name, "rc"))
        if rc then
            jobs[name] = nil
            local code = tonumber(rc:match("%-?%d+")) or -1
            if j.cb then j.cb(code == 0, job.output(name), code) end
        end
    end
end

return job

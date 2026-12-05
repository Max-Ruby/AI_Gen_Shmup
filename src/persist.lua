-- SAVE FILES, THE MENU'S REPLAY LISTING, AND THE PLAYBACK DRIVER.
--
-- SPECIFICATIONS.md pins the folder as "a subfolder named saves inside the game
-- directory", each name a raw UTC timestamp number, and then flags the build trap this
-- file exists to survive: love.filesystem.write lands in the IDENTITY DIRECTORY
-- (~/.local/share/love/galaga_like, which conf.lua pins), NOT the game directory, so
-- a write to <game dir>/saves needs a physical path plus ordinary file I/O.  The
-- decisive line is the next one: "the write path and the listing path must end up the
-- same folder -- writing to one and listing the other yields an always-'no replays'
-- menu" -- and WHICH directory is meant is explicitly left to debugging.
--
-- So the folder is RESOLVED AT BOOT by PROOF rather than by guessing:
--   1. physical mode -- <game dir>/saves via the io module, accepted only after a
--      probe file has been WRITTEN, then SEEN in a LISTING of that folder, then READ
--      BACK.  Three APIs, one folder, demonstrated before anything is promised.
--   2. love.filesystem mode -- "saves" relative to the game root (which on this build
--      resolves through the identity directory).  Write, list and read all go through
--      the SAME module, so the mismatch is impossible by construction.
-- Boot prints the mode and the path, which turns "which directory is meant?" into one
-- line on the console instead of a debugging session.

-- cfg AND THE SIM MODULE arrive as loader arguments from main.lua.  Loading sim.lua
-- here instead would be the same file read twice, and -- worse -- the loader runs with
-- NO arguments, so sim.lua's `local cfg = ...` would abort with "config module required"
-- at BOOT.  Passing the module in keeps ONE instance and makes the load order explicit.
local cfg, SIM = ...
if type(cfg) ~= "table" then error("persist: config module required", 0) end
if type(SIM) ~= "table" or type(SIM.parse) ~= "function" then
  error("persist: sim module required", 0)
end
local lfs, io, os = love.filesystem, io, os

local P = { mode = nil, dir = nil, rel = cfg.SAVE_FOLDER, report = "?" }
local PLAY = {}

local function join(root, sub)
  if root:sub(-1) == "/" then return root .. sub end
  return root .. "/" .. sub
end

local function has(tbl, names)
  for _, n in ipairs(names) do
    if not (tbl and type(tbl[n]) == "function") then return false end
  end
  return true
end

-- io.readdir's return shape is a build detail (iterator pair versus plain array versus
-- absent), so all three are handled: guessing wrong here would empty the menu in
-- silence, which is precisely the failure the spec warns about.
local function phys_list(dir)
  local out = {}
  if io and io.readdir then
    local ok, a, b = pcall(io.readdir, dir)
    if ok then
      if type(a) == "function" then
        while true do
          local more, name = a(b)
          if not more or name == nil then break end
          if name ~= "." and name ~= ".." then out[#out + 1] = tostring(name) end
        end
      elseif type(a) == "table" then
        for _, name in ipairs(a) do
          if name ~= "." and name ~= ".." then out[#out + 1] = tostring(name) end
        end
      end
    end
  elseif io and io.popen then              -- shell fallback: LISTING is all it needs
    local ok, txt = pcall(io.popen, "ls -1 " .. string.format("%q", dir) .. " 2>/dev/null")
    if ok and type(txt) == "string" then
      for line in (txt .. "\n"):gmatch("([^\n]*)\n") do
        if line ~= "" and line ~= "." and line ~= ".." then out[#out + 1] = line end
      end
    end
  end
  return out
end

local function phys_read(path)
  if io and io.read then
    local ok, txt = pcall(io.read, path)
    if ok and type(txt) == "string" then return txt end
  end
  if io and io.open then
    local ok, f = pcall(io.open, path, "r")
    if ok and f then
      local data = nil
      pcall(function() data = f:read(4194304) end)   -- 4 MB cap; (data, bytes) pair: keep the
      if f.close then pcall(function() f:close() end) end -- first half
      if type(data) == "string" then return data end
    end
  end
  return nil
end

local function phys_write(path, text)
  if not (io and io.open) then return false end
  local ok, f = pcall(io.open, path, "w")
  if not (ok and f) then return false end
  local done = false
  pcall(function() f:write(text); f:close(); done = true end)
  return done
end

local function phys_exists(path)
  if not (io and io.exists) then return false end
  local ok, found = pcall(io.exists, path)
  return ok and found ~= nil and found ~= false and found ~= ""
end

-- "The folder must be created before the first write" (spec).  A missing mkdir is not
-- fatal: it just fails the probe below and drops to love.filesystem mode.
local function phys_mkdir(dir)
  if io and io.mkdir then
    local ok = pcall(io.mkdir, dir)
    if ok then return true end
  end
  if io and io.popen then
    local ok = pcall(io.popen, "mkdir -p " .. string.format("%q", dir) .. " >/dev/null 2>&1")
    return ok == true
  end
  return false
end

local function phys_remove(path)
  if io and io.remove then pcall(io.remove, path) end
end

-- love.filesystem.getSourceBaseDirectory() is the spec's suggested handle for a
-- physical path, but it REFUSES to work unless the filesystem paths were remapped first
-- -- the one line in conf.lua that exists for this -- and for a .love archive it names
-- the ARCHIVE, not a folder, so the probe below rejects it too.
local function resolve()
  local base, dir = nil, nil
  if lfs.getSourceBaseDirectory then
    local ok, src = pcall(lfs.getSourceBaseDirectory)
    if ok and type(src) == "string" and #src > 0 and src:sub(-5) ~= ".love" then
      base = src
    end
  end
  if base and io and has(io, { "open", "read", "exists" }) then
    dir = join(base, cfg.SAVE_FOLDER)
    local probe = join(dir, cfg.SAVE_PROBE)
    if (phys_exists(dir) or phys_mkdir(dir))
        and phys_write(probe, "probe\n")
        and phys_list(dir)[1] ~= nil
        and phys_read(probe) ~= nil then
      phys_remove(probe)
      P.mode, P.dir, P.report = "phys", dir, dir .. " (game directory, io module)"
      return
    end
    phys_remove(probe)
  end
  pcall(lfs.createDirectories, cfg.SAVE_FOLDER)
  P.mode, P.dir, P.report = "lfs", cfg.SAVE_FOLDER,
    tostring(lfs.getSaveDirectory()) .. "/" .. cfg.SAVE_FOLDER ..
    " (love.filesystem identity directory)"
end

-- ----------------------------------------------------------- folder api ----
function P.name()
  -- "Each filename is a raw UTC timestamp number -- no extension, no separators,
  -- no decoration": the file is named by the SECOND it was SAVED, not by the seed, which
  -- lives inside the file as its first field. Two runs of the same seed are therefore
  -- two different tapes, and the folder sorts chronologically as digits sort here.
  local now = 0
  if os and os.time then
    local ok, t = pcall(os.time)
    if ok and type(t) == "number" then now = math.floor(t) end
  end
  if now < 0 then now = 0 end
  return tostring(now)
end

function P.write(name, text)
  if P.mode == "phys" then
    local ok = phys_write(join(P.dir, name), text)
    if not ok then
      phys_mkdir(P.dir)                       -- deleted mid-session: try once more
      ok = phys_write(join(P.dir, name), text)
    end
    return ok
  end
  pcall(lfs.createDirectories, cfg.SAVE_FOLDER)
  local wrote = lfs.write(P.rel .. "/" .. name, text)
  return wrote ~= false and wrote ~= nil
end

function P.read(name)
  if P.mode == "phys" then return phys_read(join(P.dir, name)) end
  local text = lfs.read(P.rel .. "/" .. name)
  return type(text) == "string" and text or nil
end

function P.exists(name)
  if P.mode == "phys" then return phys_exists(join(P.dir, name)) end
  return lfs.exists(P.rel .. "/" .. name)
end

-- The replay menu: "the folder is scanned and its files are listed as menu entries,
-- showing the FILENAME only for now".  Numeric names sort numerically, which is
-- chronological for as long as they share a digit count (spec: true until 2286); a
-- name that does not look like an epoch second still appears, pushed to the end so a
-- stray file is visible but never interleaved with real replays.
function P.list()
  local raw = {}
  if P.mode == "phys" then
    raw = phys_list(P.dir)
  else
    if not lfs.exists(P.rel) then return {} end
    raw = lfs.getDirectoryItems(P.rel) or {}
  end
  local stamp, other = {}, {}
  for _, name in ipairs(raw) do
    local n = tonumber(name)
    if name:sub(1, 1) == "." then
      -- the probe file and anything else dot-named: not a replay
    elseif n and n >= cfg.SAVE_NAME_MIN then
      stamp[#stamp + 1] = name
    else
      other[#other + 1] = tostring(name)
    end
  end
  table.sort(stamp, function(a, b) return tonumber(a) < tonumber(b) end)
  table.sort(other)
  for _, name in ipairs(other) do stamp[#stamp + 1] = name end
  return stamp
end

-- ------------------------------------------------------------ playback ----
-- ONE DRIVER FOR BOTH PATHS: a playback sim gets the parsed log AS its own rec, so
-- SIM.advance feeds it through the same fixed-step drain, the same step boundaries
-- and the same MAX_STEPS clamp as live play.  Re-implementing that loop here instead
-- would be a second place where replay could drift from the run it recorded.
-- Recording is inert during playback: SIM.record returns early the moment sim.rec
-- is nil, and the only writer of sim.rec is the live input path -- which main.lua
-- does not call while a replay is on screen ("pause is unavailable during replay
-- playback", so a log can never contain a pause taken inside a replay either).
function PLAY.load(name)
  local text = P.read(name)
  if text == nil then return nil, "cannot read " .. name end
  local parsed, err = SIM.parse(text)
  if not parsed then return nil, err end
  local sim = SIM.new(parsed.seed)
  sim.rec, sim.li = parsed.events, 1     -- the log IS the input; state is derived
  return { sim = sim, done = nil, hold = 0, name = name }
end

-- One frame of playback. Nothing is written back to the folder here: the only P.write
-- call in the program is main.lua's, at the live win/loss moment.
function PLAY.feed(p, dt)
  if p.done then
    p.hold = p.hold + (dt or 0)     -- "when a replay finishes the game returns to the
    return p.done                   -- main menu": the caller holds, then leaves
  end
  SIM.advance(p.sim, dt)
  local s = p.sim
  if s.state == "win" or s.state == "loss" then
    p.done = s.state                       -- the recorded terminal moment
  elseif s.paused and p.sim.rec[p.sim.li] == nil then
    p.done = "stuck"                         -- truncated log: pause, no unpause after it
  elseif s.t > cfg.REPLAY_MAX_TIME then
    p.done = "unfinished"                    -- log never reached a terminal state
  end
  return p.done
end

resolve()   -- decided at boot: main.lua reads P.report before it draws anything

return { P = P, PLAY = PLAY, SIM = SIM }

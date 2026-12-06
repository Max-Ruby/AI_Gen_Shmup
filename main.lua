-- THE GAME.  A LÖVE project: conf.lua sizes the window, this file boots it.
--
-- Modes, selected by argument, so one entry point serves play, screenshot-diffing and
-- CI:
--   love .                    play (menu -> game -> menu, per SPECIFICATIONS.md)
--   love . --scale N          integer zoom of the 224x256 playfield (conf.lua agrees)
--   love . --gallery          every placeholder sprite, both renderers, side by side
--   love . --test             renderer + palette contract asserts, quit(0/1)
--   love . --ph               procedural sprites only, zero assets
--   love . --shot [N]         render frame N then quit: headless visual regression
--
-- love.filesystem paths are relative to the GAME ROOT (the directory handed to `love`),
-- which is why modules load as "src/sim.lua" and assets as "assets/sprites/sheet.png".
-- `love somefile.lua` is REJECTED on this build -- always pass a directory or a .love
-- zip.  For the saves folder specifically, see src/persist.lua: it resolves ONE folder
-- at boot by proving write + list + read all agree, because the spec warns that a
-- mismatch between the two yields an always-"no replays" menu.
--
-- captureScreenshot is CALLBACK-based and its callback gets an ImageData of RAW pixels,
-- so it MUST be :encode("png")-ed before love.filesystem.write -- see take_shot().

-- Headless CI gotcha: an uncaught error inside a callback makes LÖVE print the error
-- and then KEEP RUNNING, so the process never exits and a CI job dies on its outer
-- timeout (exit 124, which reads as a hang rather than a failure).  Route errors to
-- stdout + quit(1) instead.  File scope, so it also covers errors thrown in love.load.
love.errorhandler = function(msg, _)
  io.write("FATAL " .. tostring(msg) .. "\n")
  love.event.quit(1)
end

local g, kbrd, ev = love.graphics, love.keyboard, love.event

local MODE, SHOT_AT, SHOT_FRAME, TICK, SHOT_DONE = "game", nil, nil, 0, false

-- --shot is an ORTHOGONAL flag, not a mode: folding it into MODE meant "love .
-- --gallery --shot" matched no draw branch and left a STALE frame.png behind, which I
-- then read as if it were new.  Modes pick the scene; --shot only decides whether to
-- capture and quit.
local function parse(args)
  local mode, frame, shot = "game", 6, false
  for i, a in ipairs(args) do
    if a == "--test" then mode = "test"
    elseif a == "--gallery" then mode = "gallery"
    elseif a == "--ph" then mode = "ph_only"
    elseif a == "--shot" then
      shot = true
      local nxt = tonumber(args[i + 1])
      if nxt then frame = nxt end
    end
  end
  return mode, (shot and frame or nil)
end

-- love.filesystem.load returns a LOADER FUNCTION, not the module table: the trailing
-- call is what turns it into the module.  cfg is handed in as the loader ARGUMENT
-- because src/sim.lua and src/persist.lua read it with `local cfg = ...` -- the spec
-- demands the numeric constants live in ONE place, and an argument keeps the load
-- order obvious instead of smuggling a global between files.
local function load_module(path, ...)
  local mod = love.filesystem.load(path)
  if mod == nil then error("main: cannot load " .. path, 0) end
  -- the trailing call is the loader RUNNING, WITH the arguments the module declares
  -- (`local cfg = ...`); src/persist.lua also takes the sim module this way, so the
  -- file is read once and the load order stays explicit.
  mod = mod(...)
  if mod == nil then error("main: " .. path .. " loaded but returned nothing", 0) end
  return mod
end

local cfg, palette, art, ph, gallery
local SIM, P, PLAY, ctl

-- ------------------------------------------------------------- state ----
-- STATE IS THE INPUT SCOPE, which the spec makes mandatory: "the same arrow keys mean
-- different things by game state (movement while playing, menu navigation while on the
-- menu), so input handling must be scoped by state, not global."
local STATE, SEL, AWAIT = "menu", 1, nil
local RUN, PLAYING, VIEW = nil, nil, nil     -- live run / playback / what gets drawn
local LIST, RESULT, FROM_REPLAY = nil, nil, false
local NOTE, NOTE_LEFT = nil, 0
local KEYQ = {}                                -- FIFO of {key, down} this frame
local SCALE, OX, OY, GAP = 3, 0, 0, 0

-- EXIT sits LAST: the destructive action is no longer one mis-press away from START.
local MENU_ROWS = { "START A NEW GAME", "CHANGE THE OPTIONS", "VIEW A REPLAY",
                    "EXIT" }
local ROLE_ROWS = { "move up", "move down", "move left", "move right", "shoot", "pause" }

-- THE ONLY WALL-CLOCK READS IN THE PROGRAM.  One per RUN, to seed the RNG -- "never
-- per-decision at spawn time", or playback diverges because a replay re-seeds from the
-- stored seed.  (The other, in persist.lua, names the save file at the win/loss moment
-- and is not a sim input: see SPECIFICATIONS.md, "a save file is effectively named by
-- its seed".)
local function clock()
  if os and os.time then
    local ok, t = pcall(os.time)
    if ok and type(t) == "number" then return math.floor(t) end
  end
  return 0
end

-- ---------------------------------------------------------- drawing ----
-- One coordinate convention for the whole program: entities are stored in 224x256
-- playfield units, and the two helpers below do the integer-scale placement, so
-- "22.4 px of column" and "14 px/s of fall" read straight off the code.
local function X(x) return OX + x * SCALE end
local function Y(y) return OY + y * SCALE end

local function text(x, y, s, c, zoom)
  if c then palette.set(c) end
  local z = SCALE * (zoom or 1)
  g.print(s, math.floor(x * SCALE + OX), math.floor(y * SCALE + OY), 0, z, z)
end

local function centre(y, s, c, zoom)
  if c then palette.set(c) end
  local z = SCALE * (zoom or 1)
  g.print(s, math.floor((g.getWidth() - g.getWidth(s) / z) * 0.5),
    math.floor(y * SCALE + OY), 0, z, z)
end

local function rect(mode, x, y, w, h, c)
  if c then palette.set(c) end
  g.rectangle(mode, X(x), Y(y), w * SCALE, h * SCALE)
end

-- The drawn sprite is 16px and the HITBOX is a quarter column; SPECIFICATIONS.md says
-- so deliberately ("the art will be fixed to match the hitboxes when it lands"), so
-- the hitbox stays authoritative and only the sprite is CENTRED on the entity.
-- CENTRING means: entity's SCREEN position minus half the sprite's SCREEN size.  The
-- old code subtracted half from the PLAYFIELD coordinate before scaling
-- (X(cx - half)), which shifts every sprite left/up by half*(SCALE-1) px whenever
-- SCALE > 1 -- 16 px at the default 3x.  At the left clamp that pushed the ship
-- almost entirely off the left edge of the screen ("the player can go off the left
-- edge"), and at every other position it left the whole scene 5.3 units off-centre.
local function sprite(kind, cx, cy, frame)
  local half = art.CELL * (cfg.SPRITE_SCALE or 1) * 0.5
  art.draw(kind, X(cx) - half, Y(cy) - half, frame, cfg.SPRITE_SCALE or 1)
end

-- The player's sprite is kept ENTIRELY inside the playfield, on top of the centre fix:
-- the hitbox clamp stops the ship's centre only PLAYER_SIZE/2 = 2.8 units from an
-- edge, which at SCALE 1-2 is less than the 8 px sprite half, so the drawn ship would
-- still overhang.  This clamps the DRAWN position only -- the hitbox, collisions and
-- replays are untouched (spec: the hitbox edges stay authoritative).
local function sprite_inside_field(kind, cx, cy, frame)
  local half = art.CELL * (cfg.SPRITE_SCALE or 1) * 0.5
  local px = math.max(X(0) + half, math.min(X(cx), X(cfg.BASE_W) - half))
  local py = math.max(Y(0) + half, math.min(Y(cy), Y(cfg.BASE_H) - half))
  art.draw(kind, px - half, py - half, frame, cfg.SPRITE_SCALE or 1)
end

local function notice(msg)
  NOTE, NOTE_LEFT = msg, cfg.HOLD_NOTICE
end

local function draw_note(y)
  if NOTE_LEFT <= 0 or not NOTE then return end
  palette.set(cfg.PAL.warn)
  centre(y, tostring(NOTE))
end

-- ---- one playfield, drawn for live play, for the frozen result banner and for
-- playback, because in all three cases the scene IS a sim (state derived, never
-- stored: see SPECIFICATIONS.md's replay section).
local function draw_field(s)
  palette.set(cfg.PAL.bullet)
  for i = 1, #s.bullets do
    local b = s.bullets[i]
    sprite("bullet", b.x, b.y, 1)
  end
  for i = 1, #s.enemies do
    local e = s.enemies[i]
    -- ONE enemy type for now (spec): the placeholders' bee frame cycle stands in for
    -- the art that has not arrived, and animation never changes a hitbox.
    sprite("bee", e.x, e.y, art.animate("bee", s.t, 6))
  end
  local frame = art.animate("player", s.t, s.player.moving and 10 or 3)
  sprite_inside_field("player", s.player.x, s.player.y, frame)

  -- HUD.  Placement is explicitly deferred by the spec, which also notes the player
  -- clamps to the SCREEN, so the text deliberately shares play space with the ship.
  palette.set(cfg.PAL.score)
  text(4, 1, ("SCORE %03d"):format(s.score))
  palette.set(cfg.PAL.life)
  -- y=249 put the text's bottom edge past the 256-unit playfield: the default font
  -- (Bitstream Vera Sans 12 before LÖVE 12, Noto Sans 13 after) puts the baseline of
  -- ALL-CAPS text ~11-13 units below y, so the line ran to ~260-262 and the bottoms of
  -- the digits bled off the screen.  "LIVES n" has no descenders, so its ink ends at
  -- the baseline: y=242 keeps the whole line inside (bottom ~253-255) with a margin.
  text(4, 242, ("LIVES %d"):format(s.lives))
  -- The 3-bullet budget made visible: a full budget explains why the next Z does
  -- nothing, which is otherwise invisible during testing.
  local live = #s.bullets
  for i = 1, cfg.MAX_BULLETS do
    local bx = 216 - (i - 1) * 6
    if i <= live then
      rect("fill", bx, 1, 4, 4, cfg.PAL.bullet)
    else
      rect("line", bx, 1, 4, 4, cfg.PAL.dim)
    end
  end
end

local function draw_hud_overlay(s)
  if s.paused then
    centre(120, "PAUSED", cfg.PAL.banner, 2)
    centre(132, "press pause again to resume", cfg.PAL.dim)
  end
end

local function draw_menu()
  centre(16, "SHMUP", cfg.PAL.menu, 2)
  centre(34, "Made by AI", cfg.PAL.dim)
  for i, label in ipairs(MENU_ROWS) do
    local y = 60 + (i - 1) * 16
    local selected = (i == SEL)
    if selected then
      rect("fill", 30, y - 2, 164, 12, { 40, 40, 60, 255 })
      palette.set(cfg.PAL.cursor)
    else
      palette.set(cfg.PAL.menu)
    end
    text(34, y, (selected and "> " or "  ") .. label)
    -- THE HINT'S ANCHOR LEAVES ROOM FOR 9 GLYPHS AT THE SIZE-8 DEFAULT FONT'S ADVANCE
    -- (~54 px): the old 176, sized for "[enter]", clipped "[z/enter]" at the right edge of
    -- the 224-unit playfield, and clipped outright by the window at the default scale.
    if selected then text(166, y, "[z/enter]", cfg.PAL.dim) end
  end
  palette.set(cfg.PAL.dim)
  text(30, 140, "arrows select, z or enter confirms")
  text(30, 152, "in play: arrows move, shoot fires, pause pauses")
  draw_note(170)
  if P then
    palette.set(cfg.PAL.dim)
    text(8, 216, "saves: " .. tostring(P.report):sub(1, 42))
    if P.mode == "lfs" then
      text(8, 226, "  (love.filesystem mode: the identity directory, not the game dir)")
    end
  end
  text(8, 238, ("scale %dx%d  window %dx%d  seed %s"):format(SCALE, SCALE,
    g.getWidth(), g.getHeight(), RUN and tostring(RUN.seed) or "-"))
end

local function draw_options()
  centre(16, "CHANGE THE OPTIONS", cfg.PAL.menu, 2)
  centre(32, "controls only, in memory: nothing here is saved to disk", cfg.PAL.dim)
  centre(42, "a replay stores ROLES, not keys, so a rebinding cannot break one", cfg.PAL.dim)
  local free = ctl.free()
  for i, role in ipairs(ROLE_ROWS) do
    local y = 58 + (i - 1) * 14
    local key = ctl.bindings[ctl.ROLES[i]]
    if i == SEL then
      palette.set(cfg.PAL.cursor)
      text(24, y, ">")
    end
    palette.set(cfg.PAL.menu)
    text(38, y, ROLE_ROWS[i])
    palette.set(cfg.PAL.white)
    -- THE KEY EXACTLY AS STORED. Uppercasing it made the screen promise "V" for a binding
    -- LÖVE reports as "v": the player would press SHIFT and get "V", which is a different
    -- key and does nothing -- a rebind that looked broken. The free-keys list below already
    -- shows names verbatim, so the two lists now agree in CASE as well as in CONTENT.
    text(140, y, key and ("-> " .. tostring(key)) or "-> (unbound)")
  end
  palette.set(cfg.PAL.dim)
  -- free() returns a TABLE of key names; :sub is a STRING method, so this was a
  -- nil-method call (table.concat takes the range itself).
  text(24, 152, "free keys: " .. table.concat(free, " ", 1, math.min(24, #free)))
  if AWAIT then
    centre(172, "press any key to bind it to: " .. ROLE_ROWS[SEL], cfg.PAL.banner, 1)
  else
    text(24, 172, "z or enter captures a key for the selected row; arrows pick the row")
  end
  text(24, 184, "fire and pause must stay bound and distinct; arrows + enter are fixed")
  draw_note(198)
end

local function draw_replays()
  centre(16, "VIEW A REPLAY", cfg.PAL.menu, 2)
  centre(32, "seed + input log; state is derived on playback, never stored", cfg.PAL.dim)
  if not LIST or #LIST == 0 then
    centre(96, "no replays", cfg.PAL.white, 2)
  else
    for i, name in ipairs(LIST) do
      local y = 52 + (i - 1) * 12
      if i > 14 then
        text(34, y, "... %d more"):format(#LIST - 13)
        break
      end
      local selected = (i == SEL)
      if selected then
        palette.set(cfg.PAL.cursor); text(26, y, ">")
      end
      palette.set(selected and cfg.PAL.white or cfg.PAL.dim)
      -- FILENAME ONLY for now (spec): the name is the seed AND the start second.
      text(34, y, tostring(name))
    end
  end
  palette.set(cfg.PAL.dim)
  text(24, 214, "saves folder: " .. tostring(P.report):sub(1, 60))
  text(24, 226, "arrows pick, z or enter plays; playback writes no new file")
  draw_note(240)
end

local function draw_result()
  local s = VIEW
  if s then draw_field(s) end
  rect("fill", 0, 104, 224, 48, { 8, 8, 12, 220 })
  if RESULT == "win" then
    centre(110, FROM_REPLAY and "REPLAY: YOU WIN" or "YOU WIN", cfg.PAL.banner, 2)
  elseif RESULT == "loss" then
    centre(110, FROM_REPLAY and "REPLAY: GAME OVER" or "GAME OVER", cfg.PAL.warn, 2)
  else
    centre(110, ("REPLAY %s"):format(RESULT:upper()), cfg.PAL.banner, 1)
  end
  centre(130, ("SCORE %03d"):format(s and s.score or 0), cfg.PAL.white)
  if RUN and RUN.saved then
    centre(144, ("replay saved: " .. RUN.fname), cfg.PAL.dim)
  elseif FROM_REPLAY then
    centre(144, "playback wrote no new file", cfg.PAL.dim)
  end
  centre(160, "arrows, z or enter return to the menu", cfg.PAL.dim)
end

local function draw_play()
  local s = (RUN and RUN.sim) or (PLAYING and PLAYING.sim)
  if not s then
    palette.set(cfg.PAL.dim)
    centre(120, "no run in progress", cfg.PAL.dim)
    return
  end
  draw_field(s)
  draw_hud_overlay(s)
end

-- ------------------------------------------------------------ screens ----
local function draw_screen()
  if MODE == "ph_only" then
    -- every procedural sprite, no assets at all: the art-less bring-up check
    local scale = 6
    for i, kind in ipairs({"player","bee","butterfly","diver","explosion","bullet","star"}) do
      local y = 20 + (i - 1) * (16 * scale + 10)
      for f = 0, 5 do
        local ok, e = pcall(function()
          ph.draw(kind, 20 + f * (16 * scale + 8), y, f, scale)
        end)
        if not ok then io.write("ph.draw FAIL " .. kind .. " f" .. f .. ": " ..
          tostring(e) .. "\n") end
      end
    end
    palette.set(255, 0, 0, 255)
    g.setLineWidth(1)
    g.rectangle("line", 20, 20, 16 * scale, 16 * scale)
    return
  end
  if MODE == "gallery" then
    gallery.draw()
    return
  end
  if STATE == "menu" then
    draw_menu()
  elseif STATE == "options" then
    draw_options()
  elseif STATE == "replays" then
    draw_replays()
  elseif STATE == "result" then
    draw_result()
  else
    draw_play()
  end
  if SHOT_FRAME then
    palette.set(cfg.PAL.dim)
    text(180, 238, "frame " .. TICK)
  end
end

-- ----------------------------------------------------------- input ----
-- One queue per frame, snapshotted by the update so a state machine that leaves a
-- state mid-queue cannot re-dispatch a stale Enter into the new state (the classic
-- "skipped one menu item" bug).  love.keyboard.isDown is NOT the input of the simulation
-- -- the LOG of pressed/released EVENTS is -- because "pause is an input event" and
-- because a recorded run must be replayable from WHEN each key landed.
function love.keypressed(k)
  KEYQ[#KEYQ + 1] = { k, true }
end

function love.keyreleased(k)
  KEYQ[#KEYQ + 1] = { k, false }
end

local function start_run()
  -- FULL RESET ON LEAVING THE MENU (spec): a run is nothing but a fresh sim, so
  -- score, lives, enemies, bullets, the batch ramp and the RNG all come from SIM.new
  -- and a player can start several runs in one process.
  local seed = clock()
  local sim = SIM.new(seed)
  RUN = { sim = sim, seed = seed, saved = false, fname = nil }
  VIEW, PLAYING, RESULT, FROM_REPLAY = sim, nil, nil, false
  STATE, SEL = "play", 1
end

local function open_replays()
  LIST = P.list()
  STATE, SEL = "replays", 1
  if #LIST == 0 then notice("no replays in " .. P.report) end
end

local function finish(sim, outcome, saved, fname)
  RESULT, VIEW, FROM_REPLAY = outcome, sim, FROM_REPLAY
  if saved then
    RUN.saved, RUN.fname = true, fname
    notice("replay saved: " .. fname)
  end
  STATE = "result"
end

local function leave_to_menu()
  STATE, SEL, VIEW, AWAIT = "menu", 1, nil, nil
end

-- ONE NAVIGATION HELPER FOR EVERY MENU-LIKE SCREEN: 1-based WRAP-AROUND, dir = +1 for
-- down (next row, wrapping to the first) and -1 for up (previous row, wrapping to the last).
-- Up must always move the CURSOR TOWARD THE FIRST ROW; each screen had its own copy of this
-- arithmetic and two of them were wrong -- the MENU had the two directions SWAPPED ("the
-- arrow keys are flipped") and the REPLAY LIST was off by one, so its up key reselected the
-- row it was already on.  With one implementation there is nothing left to disagree about.
local function move_sel(n, dir)
  if n < 2 then return 1 end          -- one row (or an empty list): nowhere to move
  if dir > 0 then return SEL % n + 1 end
  return (SEL - 2) % n + 1
end

-- Returns false when the state machine CONSUMED a confirm, so the rest of the frame's
-- queue is dropped rather than leaking into the state that was entered.
local function handle_key(k, down)
  local role = ctl.role(k)

  if STATE == "play" then
    local s = RUN and RUN.sim
    if not s then return true end
    if role == "pause" then
      if down then SIM.toggle_pause(s) end   -- toggle: press again to resume
      return true
    end
    if s.paused then
      return true          -- swallowed: not recorded, so playback stays faithful
    end
    if role == "fire" then
      if down then SIM.fire(s) end
      return true
    end
    if role then SIM.key(s, role, down) end
    return true
  end

  if STATE == "options" then
    if AWAIT then
      -- Capture: whatever key PRESS lands is the new binding, then the menu returns.  Refusals
      -- (reserved arrows, a duplicate, an unbindable name) become a NOTE line instead
      -- of eating the selection, so the screen stays usable.
      -- A RELEASE IS NOT A KEY CHOICE. LÖVE pushes keypressed and keyreleased for the SAME
      -- physical tap into the same frame queue, and the update drains that queue in order,
      -- so the Enter that armed this capture was immediately followed by its own release --
      -- which the old code read as the answer, ended the capture with no binding made, and
      -- bounced the player back to the menu as if Enter did nothing. Only presses answer.
      if not down then return true end
      -- THE ENTER KEYS DO NOT ANSWER THE CAPTURE. They are the only confirm keys that can
      -- never BE A BINDING at all (ctl.set refuses them as menu keys), and LÖVE puts the
      -- press that armed the capture in the SAME frame queue as its own release, so letting
      -- one answer would end the capture with nothing bound. Z DOES ANSWER: it is a legal
      -- binding, and its menu meaning belongs to a DIFFERENT STATE.
      if ctl.enter_key(k) then return true end
      AWAIT = nil
      -- READ THE OPTIONS ROW BEFORE the reset: SEL is about to become the MENU row this
      -- screen belongs to, and the old code read ctl.ROLES[SEL] AFTER that assignment -- so
      -- every capture wrote ctl.ROLES[3], "move left", no matter which row had been selected:
      -- binding SHOOT to a key moved LEFT instead, and a PAUSE capture looked like it did
      -- nothing at all.
      local row = ctl.ROLES[SEL]
      -- the menu's own row for these settings (OPTIONS is row 2 now that EXIT moved
      -- to the bottom), so returning leaves the player looking at the item they came
      -- from instead of at a cursor that is off the list.
      STATE, SEL = "menu", 2
      if down then
        local ok, why = ctl.set(row, k)
        NOTE, NOTE_LEFT = nil, 0
        if not ok then notice("refused: " .. tostring(why)) end
      end
      return false                            -- do not re-dispatch the menu
    end
    if not down then return true end
    if k == "up" or k == "down" then
      SEL = move_sel(#ctl.ROLES, k == "down" and 1 or -1)
    elseif ctl.confirm(k) then
      AWAIT = true          -- arms the capture; "enter" is matched here as a harmless alias
    end
    return true
  end

  if STATE == "replays" then
    if not down then return true end
    if k == "up" or k == "down" then
      -- (LIST and #LIST) or 0 keeps an empty folder out of a divide-by-zero; move_sel then
      -- returns 1, which is the only row there is.
      SEL = move_sel(math.max((LIST and #LIST) or 0, 1), k == "down" and 1 or -1)
      return true
    elseif ctl.confirm(k) then
      if not LIST or #LIST == 0 then
        leave_to_menu()
        notice("no replays")
        return false
      end
      local p, err = PLAY.load(LIST[SEL])
      if not p then
        leave_to_menu()
        notice("cannot play " .. tostring(LIST[SEL]) .. ": " .. tostring(err))
        return false
      end
      PLAYING, RUN, FROM_REPLAY = p, nil, true
      VIEW = p.sim
      STATE = "replay"
      return true
    end
    return true
  end

  if STATE == "replay" then
    return true            -- playback is not pausable and takes no input (spec)
  end

  if STATE == "result" then
    -- "On either win or loss the game returns to the start menu": the banner is a
    -- TRANSIENT STATE, and arrows/z/enter leave it early on purpose.
    if down and (ctl.confirm(k) or k == "up" or k == "down" or k == "left" or
                 k == "right") then
      leave_to_menu()
      return false
    end
    return true
  end

  if STATE == "menu" then
    if not down then return true end
    if k == "up" or k == "down" then
      -- up moves the cursor toward "START A NEW GAME", down away from it (wrapping).
      SEL = move_sel(#MENU_ROWS, k == "down" and 1 or -1)
      return true
    elseif ctl.confirm(k) then
      -- z AND Enter confirm; "k == 'enter'" alone never matched because LÖVE sends "return".
      local pick = SEL
      if pick == 4 then
        -- THE ONE ACTION THAT ENDS THE PROGRAM (spec): exit code from config, stable
        -- for a CI harness.  EXIT is the last row (see MENU_ROWS).
        ev.quit(cfg.EXIT_CODE)
        return false
      elseif pick == 1 then
        start_run()
      elseif pick == 2 then
        STATE, SEL, AWAIT = "options", 1, nil
      else
        open_replays()
      end
      return false
    end
    return true
  end

  return true
end

-- ------------------------------------------------------------- timing ----
-- How long a win/loss banner lingers before the menu returns by itself.  The spec
-- fixes that these are TRANSIENT states and that only the menu's Exit ends the
-- program, but not the duration, so it is a config constant and arrows/enter leave
-- early (see cfg.HOLD_RESULT / cfg.HOLD_REPLAY).
local PLAY_HOLD = 0

local function step(dt)
  if NOTE_LEFT > 0 then NOTE_LEFT = math.max(0, NOTE_LEFT - dt) end

  if STATE == "play" and RUN then
    local s = RUN.sim
    if s.fatal then
      -- A fatal sim error is reported on the menu, not left as a silent field.
      notice("fatal: " .. tostring(s.fatal))
      RUN, VIEW, STATE, SEL = nil, nil, "menu", 1
      return
    end
    SIM.advance(s, dt)
    if s.state == "win" or s.state == "loss" then
      -- "Replays are written on win or loss only. A run abandoned through the menu is
      -- NOT saved": leaving via the menu never reaches this line.
      local fname = P.name()
      local wrote = P.write(fname, SIM.dump(s))
      FROM_REPLAY = false
      finish(s, s.state, wrote, fname)
      if not wrote then notice("could not write " .. fname) end
    end
    return
  end

  if STATE == "replay" and PLAYING then
    local done = PLAY.feed(PLAYING, dt)
    if done then
      RESULT = done
      VIEW = PLAYING.sim
      STATE = "result"
      if done ~= "win" and done ~= "loss" then notice("replay ended: " .. done) end
    end
    return
  end

  if STATE == "result" then
    PLAY_HOLD = PLAY_HOLD + dt
    local hold = FROM_REPLAY and cfg.HOLD_REPLAY or cfg.HOLD_RESULT
    if PLAY_HOLD >= hold then
      -- Win and loss are transient: the menu comes back on its own, and a finished
      -- replay does too -- "it does not loop".
      PLAY_HOLD, PLAYING, RUN = 0, nil, nil
      leave_to_menu()
    end
    return
  end
end

-- The zoom and the letterbox offsets are a function of the WINDOW SIZE ALONE, so they
-- are derived HERE and nowhere else -- love.load calls this at boot and love.resize
-- calls it on every window change.  Without the resize hook the playfield stayed
-- locked to the boot-time geometry: enlarge the window and the scene stayed pinned to
-- the top-left instead of re-centring, and shrink it and the playfield was cropped
-- rather than rescaled.  Defined BEFORE love.load so the local is in scope there.
local function refit()
  local w, h = g.getWidth(), g.getHeight()
  local fit = math.floor(math.min(w / cfg.BASE_W, h / cfg.BASE_H))
  if fit < 1 then fit = 1 elseif fit > 4 then fit = 4 end
  SCALE = fit
  -- The playfield is CENTRED. The spec defers HUD placement and notes the player clamps
  -- to the screen, so with a window larger than BASE*SCALE the leftover border is dead
  -- space, and a shot taken at a window that is too small is clipped, loudly.
  OX = math.floor((w - cfg.BASE_W * SCALE) / 2)
  OY = math.floor((h - cfg.BASE_H * SCALE) / 2)
end

-- ---------------------------------------------------------------- boot ----
function love.load(args)
  MODE, SHOT_FRAME = parse(args)
  -- Nearest filtering is a boot-time, GLOBAL decision, not a renderer side effect:
  -- swap src/art.lua for a hand-drawn renderer and a load-time filter call would
  -- silently vanish and every scaled sprite would blur.
  g.setDefaultFilter("nearest", "nearest")
  g.setNewFont(8)                 -- arcade-proportioned once scaled by SCALE
  cfg = load_module("src/config.lua")
  palette = load_module("src/palette.lua")
  art = load_module("src/art.lua")
  ph = load_module("src/placeholders.lua")
  gallery = load_module("src/gallery.lua")
  ctl = load_module("src/controls.lua")
  SIM = load_module("src/sim.lua", cfg)
  local store = load_module("src/persist.lua", cfg, SIM)
  P, PLAY = store.P, store.PLAY

  -- Key repeat OFF: a repeating press would spam press events into the log, and two
  -- presses of the same held key are one input, not a stream of them.
  pcall(kbrd.setKeyRepeat, false)
  palette.bg(cfg.PAL.bg)
  pcall(love.window.setTitle, cfg.TITLE)

  -- SCALE comes from the WINDOW THE GAME ACTUALLY GOT, so conf.lua and main.lua cannot
  -- disagree about the zoom and a small window shrinks the scene instead of cropping it.
  refit()

  if MODE == "test" then
    -- gallery.selftest writes its own report and quits 0/1 -- it must NOT be wrapped
    -- in another quit here, or a passing run would be reported as a failure.
    io.write(("main: saves folder = %s (%s)\n"):format(P.report, P.mode))
    gallery.selftest(art, ph, palette)
    return
  end
  if MODE == "gallery" then
    gallery.init(art, ph, palette)
  end
end

-- captureScreenshot's callback gets an ImageData of RAW pixels, not PNG: writing it
-- straight out produced a 229376-byte "improper image header" here.  Encode first.
local function take_shot()
  if SHOT_DONE then return end
  SHOT_DONE = true
  g.captureScreenshot(function(image, meta)
    local png = image:encode("png")
    love.filesystem.write("frame.png", png)
    io.write("main: wrote frame.png\n")
    ev.quit(0)
  end)
end

function love.update(dt)
  TICK = TICK + 1
  if MODE == "gallery" then
    gallery.update(dt)
  elseif MODE == "game" then
    local q, buf = KEYQ, {}
    KEYQ = buf                      -- swap: a handler that re-enters appends to buf
    for i = 1, #q do
      if not handle_key(q[i][1], q[i][2]) then break end
    end
    step(dt)
  end
  if SHOT_FRAME and not SHOT_DONE and TICK >= SHOT_FRAME then take_shot() end
end

function love.resize()
  -- Re-derive SCALE/OX/OY from the new window size: the playfield RE-CENTRES (and
  -- re-scales) on every window change instead of staying locked to the top-left.
  refit()
end

function love.draw()
  if MODE == "game" then
    -- Letterbox bars, so the playfield edge is legible against the window border: the
    -- spec has enemies that phase out at the edge and a player that clamps to it, and
    -- both are invisible if the edge is not drawn.
    draw_screen()
    if OX > 0 or OY > 0 then
      palette.set(cfg.PAL.ink)
      if OX > 0 then
        g.rectangle("fill", 0, 0, OX, g.getHeight())
        g.rectangle("fill", g.getWidth() - OX, 0, OX, g.getHeight())
      end
      if OY > 0 then
        g.rectangle("fill", 0, 0, g.getWidth(), OY)
        g.rectangle("fill", 0, g.getHeight() - OY, g.getWidth(), OY)
      end
    end
    return
  end
  draw_screen()
end

function love.quit()
  -- Nothing to flush: a replay is written at the win/loss moment, and "a run
  -- abandoned through the menu is NOT saved", so a quit mid-run leaves no artifact.
end

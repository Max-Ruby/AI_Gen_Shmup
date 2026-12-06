-- THE SIMULATION: A PURE FUNCTION OF (seed, input log).
--
-- This file touches NOTHING but its arguments: no love.graphics, no love.keyboard,
-- no os.time, no math.random.  SPECIFICATIONS.md makes that a hard requirement --
-- "the simulation must be a pure function of (seed, input log) ... No game state is
-- stored in the replay; state is derived on playback" -- and the clock is read in
-- main.lua ONCE per run, to seed the RNG, never at spawn time.
--
-- THE FIXED STEP IS WHAT MAKES THE PURE-FUNCTION CLAIM LITERAL.  Physics are dt-scaled
-- by cfg.SIM_STEP (see src/config.lua), so the sim advances in identical increments
-- whatever the display does, and an input event is matched to a STEP, not to a frame.
-- "All physics are dt-scaled" therefore holds without letting a 30 fps laptop and a
-- 144 fps gaming PC produce different games from one replay file.  Both drivers --
-- live (main.lua) and playback (src/persist.lua) -- feed the same SIM.drain, which is
-- what keeps the two modes from ever disagreeing about when an input landed.
--
-- The seed controls EXACTLY TWO THINGS (spec, "Seeding surface"): an enemy's start
-- COLUMN and its initial zig-zag direction.

local cfg = ...
if type(cfg) ~= "table" then error("sim: config module required", 0) end
local bit, math, string = bit, math, string

local SIM = {}

-- ---------------------------------------------------------------- geometry ----
-- Columns are numbered 0..COLS-1 and column i's CENTRE LINE is at (i + 0.5) * SPACING.
-- The zig-zag bounces on the centre lines of the columns ONE EITHER SIDE of its own, so
-- (spec, "Enemies oscillate across exactly three columns"):
--   * it oscillates across its own column plus one neighbour either side, alternating
--     sides each leg, and passes back through its own centre line every leg after the
--     first -- twice per period;
--   * it STARTS on its own centre line, which is what makes the first leg one column
--     wide and every later leg two columns wide: "the first leg is half the length of
--     every later leg";
--   * at 45 degrees |vx| == vy by construction, so fall speed alone sets both axes;
--   * enemies in a batch are MIRRORED, never offset in phase: the leg schedule is
--     identical for all of them, only the column and first direction differ.
local function centre(i) return (i + 0.5) * cfg.SPACING end

SIM.START_X = cfg.BASE_W * 0.5                     -- bottom-middle ...
SIM.START_Y = cfg.BASE_H - cfg.PLAYER_SIZE * 0.5   -- ... clamped by HITBOX EDGES

-- ------------------------------------------------------------------- rng ----
-- Plain arithmetic ONLY.  A LÖVE build's Lua is LuaJIT, whose dialect is Lua 5.1 plus
-- the `bit` MODULE: `>>`, `&` and `~` are NOT OPERATORS THERE (they arrive with Lua 5.3
-- / LuaJIT 3.0), and whether require("bit") resolves at all is a LINK-TIME detail -- so
-- a mix built on them does not even PARSE, let alone reproduce.
-- Why it matters for REPLAYS: the state and every product stay under 2^53, so * and %
-- are EXACT in a double build AND in an int64 one, and a replay cannot diverge on how
-- some particular build promotes an overflowing multiply.
-- math.random is NEVER called: it is unseeded on playback, which is the spec's
-- stated failure mode for replay divergence.
local RNG = {}
function RNG.new(seed)
  seed = math.floor(tonumber(seed) or 0)
  -- Fold FIRST, then hash: an epoch second (10 digits) times RNG_SEED_MUL is ~2e15, so
  -- the product stays under 2^53 and a double build and an int64 build agree on the
  -- state they derive from the SAME clock second.  `%` is used instead of a mask HERE
  -- because the seed may arrive as a plain double.
  local s = math.floor(seed % cfg.RNG_MOD)
  s = math.floor((s * cfg.RNG_SEED_MUL + cfg.RNG_BIAS) % cfg.RNG_MOD)
  if s == 0 then s = cfg.RNG_BIAS end   -- a multiplicative cycle HATES the state 0
  local st = { s = s }
  -- Closures over ONE state cell: a batch of N spawns therefore draws N DISTINCT
  -- values (each call moves the state), which is what the spec's "each enemy chooses
  -- its first zig-zag direction at random" needs -- one value for a whole batch
  -- would put every enemy in the same column.
  local function next()
    -- The classic MINIMAL LCM: (x * 16807) % (2^31-1), period MOD-1, no XOR and no
    -- SHIFT needed, so it parses on a Lua 5.1 dialect and is exact in every one.
    st.s = math.floor((st.s * cfg.RNG_MUL) % cfg.RNG_MOD)
    return st.s
  end
  -- The state's HIGH BITS are the readable ones: an LCG's bit k has period 2^(k+1),
  -- so `next() % 8` would sample three weak bits and every batch in a run would land
  -- in a pattern of columns.  Scaling the FRACTION instead reads from the top down.
  local function unit()
    -- DRAW FIRST, THEN READ: a batch of N spawns must draw N DISTINCT values, or every
    -- enemy in it gets the SAME zig-zag direction and the whole batch moves as one.
    next()
    return st.s / cfg.RNG_MOD                -- in (0,1): exact IEEE on both builds
  end
  local function range(lo, hi)
    if not hi or hi <= lo then return lo end
    local span = hi - lo + 1
    local v = math.floor(unit() * span)
    if v >= span then v = span - 1 end      -- a fraction that rounds up to 1
    return lo + v
  end
  -- MOD is odd, so exactly (MOD-1)/2 states fall on each side of the half: this flip
  -- is unbiased, not 50.0000001%.
  local function coin() return unit() < 0.5 end
  return { seed = seed, next = next, range = range, coin = coin, s = st }
end

-- ---------------------------------------------------------------- events ----
-- Logged actions are ROLES, never physical keys (see src/controls.lua): a recording
-- made with arrows+Z still plays back after the controls have been rebound, which is
-- what makes the spec's in-memory option set safe for the replay contract.
--
-- The four movement roles record BOTH press and release, because two movement keys
-- held at once are exactly one 8-way direction and the vector comes from the SET of
-- pressed roles.  Normalising that vector is how "diagonal speed is normalised: no
-- 1.41x diagonal speed boost" falls out of the data rather than a special case.
local function is_move(role)
  return role == "move_up" or role == "move_down" or role == "move_left"
     or role == "move_right"
end

-- An event belongs to the step whose boundary it is within half a step of.  Timestamps
-- are written at cfg.REPLAY_TIME_PRECISION, so an event can be off its boundary by at
-- most half a microsecond; the window absorbs that and can never shift an input a whole
-- step between record and playback.
local WINDOW = cfg.SIM_STEP * 0.5
local dts = cfg.SIM_STEP

-- ----------------------------------------------------------------- new ----
function SIM.new(seed)
  local rng = RNG.new(seed)
  -- A deterministic fraction-of-a-second start phase.  Without it, vsync 60 Hz plus a
  -- 1/120 step leaves the same residue every frame and the first batch's timing would
  -- depend on boot timing instead of on the seed.
  local tau = (rng.seed * 0.0173) % 1
  return {
    seed = rng.seed, rng = rng,
    tau = tau, t = tau, steps = 0, acc = 0,
    state = "play", fatal = nil,        -- play | win | loss (+ fatal, handled by main)
    paused = false,
    score = 0,                        -- cumulative across lives: score persists
    lives = cfg.START_LIVES,
    player = { x = SIM.START_X, y = SIM.START_Y, moving = false },
    pressed = {}, dx = 0, dy = 0,     -- direction, derived from what is held
    bullets = {}, enemies = {},
    fire_pending = false, fire_cooldown = 0,
    batch_size = 0,                 -- the batch drawn next is batch_size + 1, so 1 first
    next_batch_at = cfg.FIRST_BATCH_AT,  -- OPEN QUESTION 3: the first 6 s tick
    rec = {},                         -- the log; NIL on playback (nothing to store)
    log = nil, li = 1,                -- playback feeds through the same drain
  }
end

-- ------------------------------------------------------------- recording ----
-- sim.t is the time of the step ABOUT TO RUN, the same value the drain compares against
-- by construction, so record and playback agree on the timestamp to the step.
local function record(sim, action, flag)
  if not sim.rec then return end
  local n = #sim.rec + 1
  if n > cfg.REPLAY_EVENT_CAP then
    sim.fatal = "replay log exceeded " .. cfg.REPLAY_EVENT_CAP .. " events"
    sim.state = "loss"
    return
  end
  sim.rec[n] = { t = sim.t, a = action, f = flag or 1 }
end

local function apply_key(sim, role, down)
  if not is_move(role) then return end
  if down then sim.pressed[role] = true else sim.pressed[role] = nil end
  local vx, vy = 0, 0
  if sim.pressed.move_left then vx = vx - 1 end
  if sim.pressed.move_right then vx = vx + 1 end
  if sim.pressed.move_up then vy = vy - 1 end
  if sim.pressed.move_down then vy = vy + 1 end
  local len = math.sqrt(vx * vx + vy * vy)
  if len > 0 then vx, vy = vx / len, vy / len end   -- NORMALISED 8-way magnitude
  sim.dx, sim.dy = vx, vy             -- opposing keys cancel to a standstill
end

-- Live entry points, called by main.lua from keypressed / keyreleased: record, then
-- apply.  The playback path calls the apply half alone (its sim.rec is nil).
function SIM.key(sim, role, down)
  record(sim, role, down and 1 or 0)
  apply_key(sim, role, down)
end

function SIM.fire(sim)
  record(sim, "fire", 1)
  sim.fire_pending = true             -- consumed by the next tick's fire()
end

function SIM.toggle_pause(sim)
  -- "Pause is an input event, not a gap in time": logged like any other input, and
  -- it costs ZERO sim time because SIM.advance stops consuming real dt while paused.
  -- Pressing the pause key again unpauses, and the two entries share one timestamp --
  -- the same instant of sim time, which is exactly right.
  if sim.state ~= "play" then return end
  local now = not sim.paused
  record(sim, "pause", now and 1 or 0)
  sim.paused = now
end

-- ------------------------------------------------------------- playback ----
function SIM.apply(sim, e)
  if e.a == "fire" then
    sim.fire_pending = true
  elseif e.a == "pause" then
    -- "Pause is unavailable during replay playback", so a pause entry can only ever
    -- have come from live play -- the log can never contain a pause taken during a
    -- replay (spec), and re-applying it here is faithful.
    if sim.state == "play" then sim.paused = (e.f == 1) end
  else
    apply_key(sim, e.a, e.f == 1)
  end
end

function SIM.drain(sim, events, i, boundary)
  -- A sim driven from an EXTERNAL log hands its events in through sim.rec, so this
  -- guard only fires for a caller that passes nil -- and indexing nil is a hard error
  -- in Lua, so the guard is what lets SIM.advance serve a playback sim too.
  if not events then return i end
  while events[i] do
    local e = events[i]
    if e.t > boundary + WINDOW then break end
    SIM.apply(sim, e)
    i = i + 1
  end
  return i
end

-- ------------------------------------------------------------- movement ----
local function move_player(sim)
  if sim.dx ~= 0 or sim.dy ~= 0 then
    sim.player.moving = true
    sim.player.x = sim.player.x + sim.dx * cfg.PLAYER_SPEED * dts
    sim.player.y = sim.player.y + sim.dy * cfg.PLAYER_SPEED * dts
    -- Clamp on the HITBOX EDGES, so the ship is always ENTIRELY inside (spec).  That
    -- clamp is also what makes "no enemy can hit the player while entirely off-screen"
    -- true for free: a fully-below enemy's TOP edge is below the bottom edge, and the
    -- player's centre can never be lower than the bottom edge minus a half hitbox.
    local half = cfg.PLAYER_SIZE * 0.5
    if sim.player.x < half then
      sim.player.x = half
    elseif sim.player.x > cfg.BASE_W - half then
      sim.player.x = cfg.BASE_W - half
    end
    if sim.player.y < half then
      sim.player.y = half
    elseif sim.player.y > cfg.BASE_H - half then
      sim.player.y = cfg.BASE_H - half
    end
  else
    sim.player.moving = false
  end
end

local function move_bullets(sim)
  for i = #sim.bullets, 1, -1 do
    local b = sim.bullets[i]
    b.y = b.y + b.vy * dts
    -- A bullet DESPAWNS at the top of the screen, and despawning is what frees its
    -- slot: without it, three shots would permanently exhaust the player and the 0.3 s
    -- lockout would be moot (spec).
    if b.y - cfg.BULLET_H * 0.5 <= 0 then
      table.remove(sim.bullets, i)
    end
  end
end

local function fire(sim)
  if sim.fire_cooldown > 0 then
    sim.fire_cooldown = math.max(0, sim.fire_cooldown - dts)
  end
  if sim.fire_pending then
    sim.fire_pending = false
    -- Max 3 live bullets, min 0.3 s between fires (spec).
    if #sim.bullets < cfg.MAX_BULLETS and sim.fire_cooldown <= 0 then
      local n = #sim.bullets + 1
      sim.bullets[n] = {
        x = sim.player.x,
        -- Spawned clear of the player hitbox, so the shot cannot collide with an
        -- enemy on the very step it was fired.
        y = sim.player.y - cfg.PLAYER_SIZE * 0.5 - cfg.BULLET_H * 0.5,
        vy = -cfg.BULLET_SPEED,
      }
      sim.fire_cooldown = cfg.FIRE_LOCKOUT
    end
  end
end

local function move_enemies(sim)
  for i = #sim.enemies, 1, -1 do
    local e = sim.enemies[i]
    local py, px = e.y, e.x
    e.x = e.x + e.vx * dts
    e.y = e.y + e.vy * dts
    -- Reflect on the step that crosses the bounce surface instead of teleporting back
    -- to it, carrying the overshoot through the wall: leg timing then survives any frame
    -- rate, which matters because the leg schedule IS the difficulty dial.
    local rel = e.x - e.colx
    if (e.vx > 0 and rel >= cfg.SPACING) or (e.vx < 0 and rel <= -cfg.SPACING) then
      local over = (e.vx > 0) and (rel - cfg.SPACING) or (-cfg.SPACING - rel)
      e.x = e.colx + ((e.vx > 0) and (cfg.SPACING - over) or (-cfg.SPACING + over))
      e.vx = -e.vx
    elseif e.y < cfg.BOUNCE_FLOOR then
      -- Before its FIRST bounce there is no surface to bounce off ABOVE the screen:
      -- the bounce surface is a COLUMN CENTRE LINE and the top edge is not one, so a
      -- top-row enemy would otherwise dive out of the screen at 45 degrees, unshootable
      -- and never killable (its own column is 11 px of fall = 0.79 s below the edge).
      -- Config puts the top row at BOUNCE_FLOOR so this clamp is a safety net for a
      -- column-spacing change; while clamped it keeps moving sideways at 45 degrees.
      local span = math.min(dts, (cfg.BOUNCE_FLOOR - py) / e.vy)
      e.x = px + e.vx * span
      e.y = math.min(e.y, cfg.BOUNCE_FLOOR)
    end
    -- Despawn AFTER 4 s of being COMPLETELY below the bottom edge -- the timer starts
    -- when the body is fully clear, not on first touch and not from spawn time (spec).
    if e.y - e.half >= cfg.BASE_H then
      e.below = (e.below or 0) + dts
      if e.below >= cfg.OFFSCREEN_DESPAWN then
        table.remove(sim.enemies, i)     -- reverse scan: removal keeps indices valid
      end
    end
  end
end

-- Overlap on CENTRE DISTANCE vs SUM OF HALF EXTENTS; both sizes come from config, so
-- a tuning pass moves enemies, player and bullets together (the spec insists enemy
-- size and column spacing are a matched pair).
-- The *2 that used to sit on the centre distance was a factor-of-two bug: it tested
-- |d|*2 < sum instead of |d| < sum, halving every hitbox in effect (two 5.6 px boxes
-- overlapped only within 2.8 px instead of 5.6 px), so enemies passed clean through
-- the player far more often than the spec's geometry allows.
local function overlap(ax, ay, ahx, ahy, bx, by, bhx, bhy)
  return math.abs(ax - bx) < (ahx + bhx) and math.abs(ay - by) < (ahy + bhy)
end

-- The edge phase-out SAFETY NET: an enemy that reaches a screen edge becomes
-- non-collidable, "so the player cannot hit it".  The usable-column rule (config USABLE
-- / EDGE_COLUMNS) is what keeps normal play from ever relying on it.
local function in_reach(e)
  return not (e.x - e.half > cfg.BASE_W or e.x + e.half < 0)
end

local function lose_life(sim)
  sim.lives = sim.lives - 1
  if sim.lives <= 0 then
    -- Losing the last life is the loss condition.  The score is NOT rolled back:
    -- "points are only ever earned, never refunded", and main.lua keeps the value to
    -- write the win/loss banner with.
    sim.state = "loss"
    return
  end
  -- SCREEN CLEAR, the spec's list:
  sim.enemies = {}                                       -- all enemies removed
  sim.bullets = {}                                       -- all bullets removed, so any
  -- shot in flight is lost: points come only from enemies actually destroyed.
  sim.player.x, sim.player.y = SIM.START_X, SIM.START_Y -- player back to the start
  sim.player.moving = false
  sim.fire_cooldown = 0
  sim.batch_size = 0                             -- ramp resets to 1 (collision only)
  sim.next_batch_at = sim.t + cfg.CLEAR_DELAY
  -- "Spawning pauses: wait 1 second", and "the spawn clock shifts permanently": the
  -- next batch is anchored to this clear and the 6 s cadence continues from there, so
  -- a test must locate batches relative to the last collision, never at absolute times.
end

local function collide(sim)
  -- BULlets vs ENEMies.  Both arrays are in spawn order and every enemy falls at the
  -- same rate, so the scan reaches the TOPMOST candidate first: a bullet is consumed
  -- by the first enemy it touches and "cannot take out a second" (no piercing).
  for bi = 1, #sim.bullets do
    local b = sim.bullets[bi]
    if not b.dead then
      for ei = 1, #sim.enemies do
        local e = sim.enemies[ei]
        if in_reach(e)
            and overlap(b.x, b.y, cfg.BULLET_W * 0.5, cfg.BULLET_H * 0.5,
                        e.x, e.y, e.half, e.half) then
          b.dead, e.dead = true, true
          sim.score = sim.score + 1     -- "enemies destroyed by a shot award 1 point"
          break                         -- exactly one enemy per bullet
        end
      end
    end
  end
  for i = #sim.enemies, 1, -1 do
    if sim.enemies[i].dead then table.remove(sim.enemies, i) end
  end
  for i = #sim.bullets, 1, -1 do
    if sim.bullets[i].dead then table.remove(sim.bullets, i) end
  end
  -- PLAYER vs ENEMY.  "Crossing enemies simply pass through each other": the only
  -- collision that costs anything is the player's, and the first one ends the life.
  local ph = cfg.PLAYER_SIZE * 0.5
  for i = 1, #sim.enemies do
    local e = sim.enemies[i]
    if in_reach(e)
        and overlap(sim.player.x, sim.player.y, ph, ph, e.x, e.y, e.half, e.half) then
      lose_life(sim)
      return
    end
  end
end

-- The BATCH CLOCK. SIM.tick spawns when sim.t reaches sim.next_batch_at, and THIS
-- reschedules it; without the line at the end of spawn() the 6 s interval is a one-time
-- anchor and EVERY step after t = 6 s spawns another batch (60 s of play then holds
-- thousands of enemies on screen -- caught by the headless run below, not by eye).
-- Anchoring on the PREVIOUS boundary instead of on sim.t is what keeps "the interval
-- between batches stays 6 s" true through a hitch; a collision re-anchors the clock
-- explicitly in lose_life, which is the spec's permanent shift.
local function spawn(sim)
  -- One batch, as a GRID: rows of at most cfg.USABLE columns, top row first, each row
  -- centred in the usable middle columns -- an 8-wide batch exactly fills them, and
  -- "only columns that have at least one spare column of margin from each screen edge
  -- are used" (config).
  local n = math.min(sim.batch_size + 1, cfg.MAX_BATCH)   -- 1,2,3..8 then HOLDS
  sim.batch_size = n
  -- TWO SPEC RULES THAT LOOK CONTRADICTORY, RESOLVED BY ONE DRAW.  "A batch spawns
  -- as a grid ... regular, evenly spaced formation" pins the SHAPE; "the seed controls
  -- the enemy start columns ... drawn from the seeded RNG at spawn time" pins that the
  -- columns are not fixed. A random WHOLE-COLUMN OFFSET of the row inside the usable
  -- columns satisfies both: the formation stays evenly spaced, the columns it lands on
  -- vary per batch, and every start column stays inside the middle 8 so the three-
  -- column sweep can never leave the screen (the margin rule's whole purpose). Drawn
  -- ONCE PER BATCH rather than per enemy, which is what keeps it a GRID.
  local first_off = sim.rng.range(0, cfg.USABLE - math.min(n, cfg.USABLE))
  local placed, row = 0, 0
  while placed < n do
    local wide = math.min(cfg.USABLE, n - placed)
    local first = cfg.USABLE_FROM + first_off   -- the row's seeded placement (see above)
    -- A batch wider than the usable span wraps to another row; clamp each row so it
    -- never spills past the middle columns the margin rule reserves.
    if first + wide - 1 > cfg.USABLE_TO then first = cfg.USABLE_TO - wide + 1 end
    for j = 0, wide - 1 do
      local col = first + j                        -- consecutive: an even grid, see above
      local dir = sim.rng.coin() and 1 or -1     -- SEEDED: the first zig-zag direction
      local x = centre(col)                  -- path: start column, then first direction
      sim.enemies[#sim.enemies + 1] = {
        colx = x, x = x,
        y = cfg.BATCH_Y + row * cfg.BATCH_ROW_SPACING,
        vy = cfg.FALL_SPEED,
        vx = dir * cfg.FALL_SPEED,               -- 45 degrees: fall sets both axes
        half = cfg.ENEMY_SIZE * 0.5,
      }
    end
    placed = placed + wide
    row = row + 1
  end
  sim.next_batch_at = sim.next_batch_at + cfg.SPAWN_INTERVAL
end

function SIM.tick(sim)
  if sim.state ~= "play" then return end
  -- Order is fixed so a batch appearing on a step boundary and a fire on the same
  -- boundary always resolve the same way: spawn, player, shot, entities, collisions.
  if sim.t >= sim.next_batch_at then spawn(sim) end
  move_player(sim)
  fire(sim)
  move_enemies(sim)
  move_bullets(sim)
  collide(sim)
  if sim.score >= cfg.WIN_SCORE then sim.state = "win" end
end

-- ------------------------------------------------------------- advance ----
-- The live driver: accumulate real dt, spend it in fixed steps.  A pause consumes NO
-- step, so pause "is an input event" rather than one large dt; and a stalled frame
-- costs at most cfg.MAX_STEPS steps, so no hitch can warp the recorded timeline.
-- WHY A PAUSED STEP STILL BURNS ITS QUOTA. Freezing sim.t instead looks cheaper and
-- silently breaks replay: sim.t stamps the log, so every input pressed while paused
-- lands on the SAME timestamp, the pause and unpause collapse into one drain, and the
-- playback runs the steps live play had parked in sim.acc -- the run and its replay
-- drift apart by exactly those steps (observed: 2 steps, 0.017 s, a visible 2 px
-- player offset that can change a later collision). Letting the STEP CLOCK advance while
-- the WORLD does not fixes both halves: the events pressed during a pause keep strictly
-- increasing stamps, so playback stays paused for exactly as long as the run was paused,
-- and no accumulated dt ever arrives as one fast-forward. This is the spec's sentence
-- "pause is an input event, not a gap in time ... it must not be represented as one
-- large dt" made operational: the pause is a flag on the step, never a big frame.
function SIM.advance(sim, dt)
  if sim.fatal or sim.state ~= "play" then return end
  if dt > 0 then sim.acc = sim.acc + dt end
  -- THE ACCUMULATOR IS BINARY FLOATING POINT AND dt IS 1/fps: at 144 fps a frame is
  -- 0.8333 of a step, and after thousands of frames adding and subtracting leaves acc
  -- a hair under SIM_STEP at the exact moment the NEXT step was due. Observed: a
  -- recorded 24262-step win replayed at 144 fps STOPPED at 24261, score 199 -- the
  -- final step of the run, and the point that won it, lost to a rounding residue.
  -- A tolerance of 1e-12 s against an 8.3 ms step cannot steal a step; snapping the
  -- residue back to zero stops the drift accumulating in the other direction.
  local EPS = 1e-12
  local budget = cfg.MAX_STEPS
  while sim.acc + EPS >= cfg.SIM_STEP and budget > 0 do
    -- A frame coarser than SIM_STEP drains SEVERAL STEPS AT ONCE, and the game can END
    -- part way through one. Keep stepping after that would advance a dead world: steps
    -- and sim.t would disagree with the SAME run under a finer rate by up to a frame,
    -- for no observable reason. The step on which the terminal state was reached is
    -- then a rate-invariant fact, which is what a replay listing wants to quote.
    if sim.state ~= "play" then break end
    -- Recompute the boundary from the step count instead of accumulating it, so both
    -- drivers land on the SAME number for the same step: that is the replay contract.
    local boundary = sim.tau + sim.steps * cfg.SIM_STEP
    sim.li = SIM.drain(sim, sim.rec, sim.li, boundary)
    sim.acc = sim.acc - cfg.SIM_STEP
    sim.steps = sim.steps + 1
    sim.t = sim.tau + sim.steps * cfg.SIM_STEP
    if sim.paused then
      -- The BATCH CLOCK waits with the world: without this, t would outrun next_batch_at
      -- during the pause and a burst of batches would arrive the moment play resumed.
      sim.next_batch_at = sim.next_batch_at + cfg.SIM_STEP
    else
      SIM.tick(sim)
    end
    budget = budget - 1
  end
  -- A hitch's leftover debt is dropped rather than carried: the same stall measured in
  -- real seconds on both drivers is the same number of steps, so this cannot desync a
  -- replay -- it only bounds how far one frame can move the world.
  if budget <= 0 and sim.acc > cfg.SIM_STEP then sim.acc = 0 end
  if sim.acc < 0 and sim.acc > -EPS then sim.acc = 0 end
end

-- ------------------------------------------------------------------- ser ----
-- Text, one event per line, tab-separated: the file is diffable and hand-editable,
-- and the seed is the FIRST field so "the seed plus the input/timing log" is visible
-- at the top of the file the spec says it is.
function SIM.dump(sim)
  local out = { string.format("%s\t%d", cfg.REPLAY_FORMAT, sim.seed) }
  for i = 1, #sim.rec do
    local e = sim.rec[i]
    out[#out + 1] = string.format("%s\t%s\t%d",
      string.format(cfg.REPLAY_TIME_PRECISION, e.t), e.a, e.f)
  end
  return table.concat(out, "\n") .. "\n"
end

function SIM.parse(text)
  local head_seen, seed, events, n = false, nil, {}, 0
  for line in (tostring(text or "") .. "\n"):gmatch("([^\n]*)\n") do
    if line:match("^%s*$") then
      -- blank line tolerated
    elseif not head_seen then
      local tag, seedstr = line:match("^(%S+)%s+(%S+)%s*$")
      if tag ~= cfg.REPLAY_FORMAT then
        return nil, "first line must start with " .. cfg.REPLAY_FORMAT
      end
      seed = math.floor(tonumber(seedstr) or 0)
      head_seen = true
    else
      local t, a, f = line:match("^([%d%.]+)%s+([%w_]+)%s+([01])%s*$")
      if t and a then
        n = n + 1
        if n > cfg.REPLAY_EVENT_CAP then return nil, "log too long" end
        events[n] = { t = tonumber(t), a = a, f = tonumber(f) }
      end
    end
  end
  if not head_seen then return nil, "empty file" end
  -- A ZERO-EVENT log is valid, not corrupt: the seed alone determines the whole run,
  -- so a hands-off win or loss replays faithfully (spec: "playing that file back must
  -- reproduce what happened in the game").  The old "no input events" rejection made
  -- every input-less loss unplayable -- the file saved fine, then the menu refused it.
  return { seed = seed, events = events }
end

return SIM

-- ONE PLACE FOR EVERY NUMBER AND EVERY OPEN QUESTION.
--
-- SPECIFICATIONS.md settles the RULES and defers the numeric constants to testing
-- ("Deferred to Testing"), with the constraint that they must live as named constants
-- HERE rather than as literals scattered through the code.  Change difficulty by
-- editing this file only; src/sim.lua reads these values once at boot and never
-- writes to this table afterwards (cfg is frozen after derived values are computed).
--
-- THE THREE OPEN QUESTIONS IN THE SPEC ARE ANSWERED HERE:
--   1. Menu option set -> CONTROLS ONLY, IN MEMORY.  "Change the options" rebinds the
--      three key roles and nothing else.  Nothing is persisted across launches, so the
--      replay format stays a pure (seed, input log) pair: had the options exposed fall
--      speed or column count, those would have become part of the replay contract.
--      See src/controls.lua for the legal-key list (all printable single chars).
--   2. Exit code for menu Exit -> cfg.EXIT_CODE = 0.  A CI harness gets a stable value
--      and "the player quit on purpose" is not an error.  Non-zero codes are reserved
--      for real failures: 1 for a fatal runtime error (see main.lua's errorhandler).
--   3. First batch anchor -> t = SPAWN_INTERVAL (the first 6-second tick).  Nothing
--      about a batch exists at t=0 in the recorded replay either, so the anchor is
--      symmetric with the "1 second after a clear" rule (which is written as an
--      explicit offset) and the first batch can never arrive before a 45-degree bounce
--      is possible (see BOUNCE_FLOOR).
--
-- WHY A FIXED SIM_STEP: the spec demands the sim be a pure function of (seed, input
-- log).  Frame dt is not reproducible, so src/sim.lua steps a fixed clock (SIM_STEP)
-- and every physics move is dt-scaled by that step.  Input events are timestamped on
-- that same grid, which is what makes a replay byte-reproducible on any frame rate.

local math = math

local cfg = {}

-- ---------------------------------------------------------------- playfield ----
-- 224 x 256, the size conf.lua already opens (the arcade's 224x288 minus the HUD band,
-- which SPECIFICATIONS.md defers: the player clamps to the SCREEN, so the score/lives
-- text below shares play space with the ship).
cfg.BASE_W, cfg.BASE_H = 224, 256
cfg.SCALE_MIN = 2          -- integer only: 16px art smears at a fractional zoom
cfg.SCALE_MAX = 4

-- ---------------------------------------------------------------- columns ----
-- Column spacing and enemy size are a matched pair: an enemy is a quarter of its
-- column, and its zig-zag reaches one column left and right of its own.
cfg.COLS = 10              -- spec's worked example: "with 10 columns, enemies spawn
--                            only in the middle 8" -> COLS - 2 = 8 = MAX_BATCH.
cfg.SPACING = cfg.BASE_W / cfg.COLS                  -- 22.4 px
cfg.EDGE_COLUMNS = 1       -- spare columns at each edge (the spawn restriction)

-- ------------------------------------------------------------------ sizes ----
cfg.ENEMY_SIZE = cfg.SPACING / 4   -- 5.6 px hitbox square (art lands later and will
cfg.PLAYER_SIZE = cfg.ENEMY_SIZE   -- "the player is the same size as an enemy"
cfg.BULLET_W, cfg.BULLET_H = 2, 6  -- the sprite is 16px, the hitbox is not
cfg.SPRITE_SCALE = 1               -- draw the 16px cells 1:1.  The drawn sprite is wider
--                            -- than the hitbox ON PURPOSE: SPECIFICATIONS.md says the
--                            -- art will be fixed to match the hitboxes when it lands,
--                            -- so the hitbox stays authoritative and no art-driven
--                            -- collision tuning is needed now.

-- ---------------------------------------------------------------- physics ----
cfg.FALL_SPEED = 14      -- px/s.  At 45 degrees this IS the horizontal speed too,
--                            so it sets congestion (spawn rate x fall duration ~ 14
--                            enemies on screen) and how much lateral dodge a batch
--                            buys the player.  THE OTHER HALF OF THE DIFFICULTY DIAL.
cfg.PLAYER_SPEED = 130   -- px/s, normalised: an 8-way diagonal is not 1.41x faster
cfg.BULLET_SPEED = 384   -- px/s upward; 0.67 s to cross the screen

-- --------------------------------------------------------------- shooting ----
cfg.MAX_BULLETS = 3      -- live bullets allowed at once
cfg.FIRE_LOCKOUT = 0.3   -- seconds between successive fires

-- ---------------------------------------------------------------- spawning ----
cfg.SPAWN_INTERVAL = 6   -- settled by the spec: one constant interval
cfg.FIRST_BATCH_AT = cfg.SPAWN_INTERVAL      -- OPEN QUESTION 3, see header
cfg.CLEAR_DELAY = 1      -- settled: pause spawning 1 s after a screen clear
cfg.MIN_BATCH, cfg.MAX_BATCH = 1, 8          -- the ramp: 1,2,3..8, holds at 8
cfg.BATCH_ROW_SPACING = cfg.SPACING * 0.75   -- row-to-row drop inside one batch (a batch
cfg.BATCH_ROWS_MAX = 8  -- wider than USABLE, so a batch wraps to another row: config
--                            -- only sets the drop, never how many rows appear
-- An enemy's own column may not sit closer than EDGE_COLUMNS from either edge, so
-- a batch of N spreads over the usable middle columns and each row holds at most
-- USABLE columns of them.
cfg.USABLE_FROM = cfg.EDGE_COLUMNS          -- 0-based column index
cfg.USABLE_TO = cfg.COLS - 1 - cfg.EDGE_COLUMNS
cfg.USABLE = cfg.USABLE_TO - cfg.USABLE_FROM + 1   -- 8 with COLS = 10

-- A batch's top row must be far enough below the top edge that the first leg of the
-- zig-zag has room to bounce before it would dive out of the screen (see sim.lua).
cfg.BOUNCE_FLOOR = cfg.SPACING * 0.5 + 1
cfg.BATCH_Y = math.max(cfg.BOUNCE_FLOOR, 12)   -- top row centre on spawn
cfg.OFFSCREEN_DESPAWN = 4  -- s an enemy keeps falling, fully below the bottom edge

-- ----------------------------------------------------------------- timing ----
cfg.SIM_STEP = 1/120     -- the sim clock; one fixed step per 8.33 ms of real time
cfg.MAX_STEPS = 8        -- catch-up cap: a stalled frame cannot warp the sim
cfg.WIN_SCORE = 200      -- reached -> win (cumulative across all 3 lives)
cfg.START_LIVES = 3
cfg.REPLAY_MAX_TIME = 1800 -- s of sim a replay may run before playback gives up
cfg.EXIT_CODE = 0          -- OPEN QUESTION 2: menu Exit's process code

-- ------------------------------------------------------------------- rng ----
-- NO BIT OPERATORS: a LÖVE build's Lua is LuaJIT, whose dialect is Lua 5.1 plus the
-- `bit` MODULE.  `>>`, `&` and `~` are NOT OPERATORS there (they arrive with Lua 5.3 /
-- LuaJIT 3.0) and whether require("bit") resolves at all depends on how the build was
-- linked, so the mix lives in PLAIN ARITHMETIC: * and % exist everywhere.
cfg.RNG_MOD = 2147483647     -- 2^31-1, PRIME: the classic "minimal LCM" modulus.  The
--                            -- state never leaves 31 BITS, so every product stays under
--                            -- 2^53 and is EXACT in a double build AND in an int64 one
--                            -- (a xorshift64 state overflows into double territory, where
--                            -- the low bits stop being a portability guarantee, and a
--                            -- replay must not depend on how a build promotes an overflow).
cfg.RNG_MUL = 16807          -- a primitive root mod RNG_MOD -> full period MOD-1, and
--                            -- < 2^15 so state * mul < 2^46 with room to spare.
cfg.RNG_SEED_MUL = 1103515   -- seed hash multiplier.  NOT Knuth's 2654435761: an epoch
--                            -- second times that is ~5e18, which a DOUBLE build ROUNDS
--                            -- and an int64 build does not -- the same clock second would
--                            -- then seed DIFFERENTLY and two "identical" runs diverge.
cfg.RNG_BIAS = 12345         -- additive scramble at seeding (the state may never be 0)

-- ------------------------------------------------------------ persistence ----
cfg.SAVE_FOLDER = "saves"    -- <game dir>/saves, each name raw UTC seconds (no
--                            -- extension, no separators), so a text-sorted listing is
--                            -- chronological AND a save is named by its own seed.
cfg.SAVE_PROBE = ".probe"    -- written then listed then read back at boot: proof
--                            -- that the write path and the listing path are one folder.
cfg.SAVE_NAME_MIN = 1000000000  -- a name must look like epoch seconds; other files are
--                            -- listed but pushed to the end of the menu.
cfg.REPLAY_FORMAT = "G1"     -- version tag on the replay's first line
cfg.REPLAY_TIME_PRECISION = "%.6f"  -- event timestamps.  sim.lua matches an event to a
--                            -- step when it is within HALF A STEP of the step boundary,
--                            -- which absorbs this rounding: an input can never move by
--                            -- a whole step between record and playback.
cfg.REPLAY_EVENT_CAP = 200000 -- refuse a replay whose log is absurdly long (corrupt)

-- --------------------------------------------------------------- presentation
cfg.TITLE = "Galaga-like"
-- Win/loss and replay-end messages are "a simple text message for the time being":
-- the spec fixes that they are TRANSIENT STATES, not process exits, but not their
-- duration, so it is a named constant here and arrows/Enter leave it early.
cfg.HOLD_RESULT = 3    -- s the WIN / GAME OVER banner sits before the menu returns
cfg.HOLD_NOTICE = 2.5  -- s a transient notice line (a refused rebind, a fatal error)
cfg.HOLD_REPLAY = 1.5  -- s "REPLAY FINISHED" before the menu returns (no looping)
cfg.PAL = {
  -- main.lua draws text and sprites in `white` and drops the field into `ink`; both
  -- names are USED by the renderer, so they live here with the rest of the palette
  -- rather than being invented at the call site (a missing name once reached
  -- palette.set(nil), which crashed the menu on a colour LOOKUP typo).
  white     = { 255, 255, 255, 255 },
  ink       = {  16,  16,  24, 255 },
  bg        = { 12,  12,  18, 255 },
  player    = { 255, 255, 255, 255 },
  enemy     = { 255, 255, 255, 255 },   -- tinted from the palette below
  bullet    = { 255, 255, 255, 255 },
  score     = {  96, 208, 240, 255 },
  life      = {  96, 224,  96, 255 },
  menu      = {  64, 208, 240, 255 },
  cursor    = { 248, 224,  64, 255 },
  dim       = { 140, 140, 150, 255 },
  warn      = { 224,  96,  96, 255 },
  banner    = { 248, 160,  32, 255 },
}

return cfg

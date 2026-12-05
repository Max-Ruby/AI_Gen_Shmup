# SPECIFICATIONS

Authored from the user's brief. This file is the source of truth for game design;
anything not listed here is either still open (see **Open Questions**) or explicitly
out of scope (see **Out of Scope**).

## Scope / Fidelity
- Low fidelity to Galaga. It is **not** an arcade-perfect reproduction; Galaga only
  defines the genre.
- The game is a **simple shmup** (top-down vertical shooter).

## Genre Mechanics (the basics)
- A player ship the user controls.
- The player can move in **8 directions**: up, up-left, left, down-left, down,
  down-right, right, up-right — 45° from each other.
- **Diagonal speed is normalised**: all 8 directions move at the same magnitude
  (no 1.41× diagonal speed boost).
- The player has a **set number of lives**.
- The player shoots at enemy ships that spawn from the **top of the screen**.
- A shot travels **up** the screen.
- Every enemy travels **down** toward the player.

## Player
- **Lives: 3** at start.
- **Starting position: bottom-middle of the screen.**
- Collision with an enemy: **lose one life**, then the screen clears (see Screen
  Clear) and the player is **returned to the starting position**.
- **Losing the last life is the loss condition** (game over, player does not win).
- The player **clamps at the bounds of the screen** (no wrap, no leaving the playfield).
- **The clamp is on the player's hitbox edges, not its centre:** the bottom and
  sides of the hitbox cannot go off-screen, so the player is always **entirely
  inside** the playfield.
- **Score persists across a life loss** — points already banked are kept (see Screen
  Clear). 200 is therefore cumulative across all 3 lives, not per-life.
- Movement is dt-scaled (see Timing).

## Screen Clear
On a player/enemy collision, after the life is deducted:
- **All enemies are removed.**
- **All bullets are removed.**
- The **player is returned to the starting position** (bottom-middle).
- The **spawn batch size resets to 1** (see Enemies).
- **The score is NOT reset** — points already banked survive the clear.
- **Spawning pauses: wait 1 second before spawning new enemies.** The first post-
  collision batch appears one second after the clear, not immediately.
- **The spawn clock shifts permanently.** The batch after that one arrives **6
  seconds after it**, and the 6-second cadence continues from there — the clear
  moves the whole remaining schedule, it does not insert a one-off gap.
- The clear takes no input to end it: the 1 second is **simulation time**, so it
  must be expressible in a replay as elapsed time with no input applied.
- Bullets and enemies are removed, so **any shot in flight is lost**; points come
  only from enemies actually destroyed before the collision.

## Shooting
- Maximum **3 player bullets on screen at any one time**.
- Minimum **0.3 seconds between successive fires** (fire-rate lockout).
- Bullets travel upward.
- **One bullet destroys exactly one enemy** (no piercing: a bullet is consumed
  by the first enemy it hits and cannot take out a second).
- **A bullet despawns when it hits the top of the screen.** Despawn is what frees
  its slot in the 3-bullet budget: without it three shots would permanently
  exhaust the player and the 0.3s lockout would be moot.

## Enemies
- **One enemy type** only, for now.
- Enemies spawn from the top of the screen **every 6 seconds** (one constant
  interval, independent of the batch-size ramp).
- **The interval is constant, the phase is not:** a collision re-anchors the
  schedule (see Screen Clear), so batch times are 6 s apart **within a segment**
  but the segments themselves start at collision-dependent moments.
- Spawn batch size ramps: **1 enemy, then 2, then 3, ... up to 8 enemies spawning
  at once.**
- **The batch size climbs to 8 and then holds at 8.**
- **A player collision resets the batch size back to 1.** Difficulty is therefore
  self-limiting: every hit restarts the ramp from a single enemy.
- **Nothing else resets the ramp.** The batch size resets **only on a new game and
  on a collision** — not when the screen empties, not when a life is lost without a
  collision, and not merely by passing through the menu mid-run.
- Enemies spawn in a **clear grid** (regular, evenly spaced formation).
- A batch spawns **as a grid** — the N enemies of one batch appear together as a
  grid formation.
- Enemies move **downward, somewhat slowly**, in a **zig-zag** path toward the
  player.
- **The zig-zag is a bounce at a constant 45°: an enemy travels down-left or down-
  right.** At 45° the horizontal speed equals the fall speed, so fall speed alone sets
  both axes. It bounces rather than weaving sinusoidally.
- **The bounce surface is a straight line running down the middle of each column.**
  An enemy moves **one column** one way, then **two columns** the other way, then
  **two columns** back, repeating. Because it starts at its own column's centre
  line, the first leg is half the length of every later leg.
- **Each enemy chooses its first zig-zag direction (left or right) at random**, seeded
  by the run seed. That first direction is the only randomness in the path: the
  phase relative to its own column centre is fixed, so enemies in a batch are
  **mirrored**, never offset in phase.
- Enemies destroyed by a shot award **1 point each**.
- **Enemies are about a quarter the size of their column, and the player is the
  same size as an enemy.** Sizes are expressed as a fraction of a column, so the
  pixel value follows from the column spacing chosen during testing.
- **Crossing enemies simply pass through each other** — no bouncing, merging,
  deflection or scoring when two enemies occupy the same space.
- **An enemy oscillates across exactly three columns**: its own and one neighbour
  on either side, alternating sides each leg, and it returns to its own column
  centre line every two legs.
- **Geometry that follows:** each leg covers two columns of lateral travel (the
  first half-leg covers one), so at 45° a full bounce period equals **two
  column spacings of fall**, and each leg equals one column spacing of fall.
- **The one-spare-column spawn margin is comfortably sufficient:** an enemy that
  bounces out to the outermost permitted centre line has its body, a quarter of a
  column wide, still **three-eighths of a column clear of the screen edge**. The
  edge phase-out rule is therefore a safety net that normal play should not reach.
- **Spawn columns are restricted so an enemy can never leave the screen:** only
  columns that have at least one spare column of margin from each screen edge are
  used. Brief example: with 10 columns, enemies spawn only in the **middle 8**.
- **If an enemy does reach a screen edge it phases out of the screen, so the player
  cannot hit it** (it becomes non-collidable once it is off-screen). This is a
  safety net; the spawn-column rule is what keeps it from being a normal path.
- **An enemy that reaches the bottom of the screen moves past it and despawns after
  4 seconds.** It is not deleted at the bottom edge and does not linger below the
  player indefinitely.
- **The 4-second despawn timer starts only once the enemy has moved COMPLETELY below
  the bottom edge** (not when it first touches it, and not from spawn time).
- **An enemy stays collidable until it despawns** — including while it is below the
  screen. It is not shootable there (shots only travel up), and because the player
  clamps **by hitbox edges** it can never be below the bottom edge either. The two
  rules are therefore compatible: **no enemy can hit the player while entirely
  off-screen**.

## Win / End Condition
- On reaching **200 points, the game ends and the player wins**.
- **Losing the last of the 3 lives ends the game as a loss.**
- **Win and loss are shown as a simple text message for the time being.**
- **On either win or loss the game returns to the start menu** (see Game Flow).
- **No bonus stages.**

## Game Flow / Start Menu
- The game has a **start menu**, and both win and loss route back to it.
- Menu actions the user specified:
  - **Start the game**
  - **Exit the game**
  - **Change the options** (settings, including control remapping — see Controls)
  - **View a replay** — the menu **lists the replay files in the saves folder
    and the player selects one with the arrow keys and Enter** (see Replay). Only
    the **filename** is shown for now. **If the folder is empty, the menu shows the
    text "no replays"**. **When a replay finishes the game returns to the main
    menu** — it does not loop — and **pause is unavailable during playback**. **
    Playback never writes a new save file**, so the saves folder does not grow when
    replays are viewed.
  - Choosing **Exit** closes the game.
- Win and loss are therefore **transient states, not process exits**: the text message
  shows, then the start menu returns. Only the menu's **Exit** action ends the
  program, and **exiting the menu closes the game**.
- **Menu navigation: arrow keys move the selection, Enter selects.** Esc is
  **pause only during play**, not a menu key. **Z selects the highlighted row as well**
  (the menu's default select key); it stays remappable because key roles are state-scoped,
  and note that the Enter key reaches `love.keypressed` under LÖVE's own name **return**.
- Consequence: **the same arrow keys mean different things by game state** (movement
  while playing, menu navigation while on the menu), so input handling must be
  scoped by state, not global.
- Consequence: the run state must fully reset on leaving the menu (score, lives,
  enemies, bullets, batch size back to 1, RNG reseeded), since a player can start
  several runs in one process.

## Timing / Physics
- **All physics are dt-scaled.**
- **Pause is an input event**, not a gap in time: it is recorded in the replay like
  any other input (see Replay). It must not be represented as one large `dt`.
- **Pause is unavailable during replay playback** — playback is not pausable, so
  live play is the only pausable state and the recorded input log can never contain
  a pause taken during playback.

## Determinism / Replay
- Runs are seeded.
- **Replay file contents: the seed plus the input/timing log** (which inputs, when
  they occur, and pauses as recorded inputs). Playing that file back must reproduce
  what happened in the game.
- Implication: the simulation must be a pure function of `(seed, input log)`. No
  game state is stored in the replay; state is derived on playback.
- Implication: pausing must not consume simulation time, and must be logged so
  playback reproduces the same paused boundaries.
- **Seeding surface (what the seed controls):** the **enemy start columns** and each
  enemy's **initial zig-zag direction (left/right)**. Every other behaviour is
  deterministic from the spec, so the seed only needs to cover those two.
- Consequence: a replay is reproducible only if enemy column and zig-zag direction
  are drawn from the seeded RNG at spawn time, never from wall-clock time or from
  unseeded `math.random`.
- **Replay files live in a subfolder named `saves` inside the game directory, and
  each filename is a raw UTC timestamp number** — no extension, no separators,
  no decoration. Example: `1762046125`.
- **Sort-order consequence:** because the name is a raw epoch-style number, a
  text-sorted listing is chronological as long as every name has the same digit
  count, which holds for seconds-since-epoch until 2286.
- **Build-specific consequence:** `love.filesystem.write` does **not** land in the
  game directory on this build — it targets the identity directory, which `conf.lua`
  pins to `~/.local/share/love/galaga_like`. Writing to `<game dir>/saves` needs a
  physical path such as `love.filesystem.getSourceBaseDirectory()` with ordinary
  file I/O, and the folder must be created before the first write. **Which directory
  is meant is being left to debugging**, but the write path and the listing path
  must end up the same folder — writing to one and listing the other yields an
  always-"no replays" menu.
- **Filename collisions are accepted.** A raw-seconds name is unique only to the
  second, so two runs finishing in the same second share a name and **the later
  file replaces the earlier one**; overwriting is the intended behaviour.
- Replays are reached from the **start menu's "View a replay" action** (see Game
  Flow): the folder is scanned and its files are listed as menu entries, showing
  the **filename only** for now.
- **Replays are written on win or loss only. A run abandoned through the menu is
  NOT saved**, so an aborted run leaves no artifact at all.
- **Seed source: `os.time`** — a fresh run seeds the RNG from the current clock
  second. The seed is never shown to the player.
- **Consequence: the seed and the replay filename are the same kind of number**
  (a UTC second), so a save file is effectively named by its seed and a developer
  reading the folder can reseed a run from the filename alone.
- **Consequence of second resolution:** two runs started within the same second get
  an identical seed, and therefore an identical enemy layout.
- **Constraint this imposes: the clock must be read ONCE, at run start, to seed
  the RNG** — never per-decision at spawn time. A per-spawn clock read would make
  playback diverge, because replay re-seeds from the stored seed rather than
  matching the wall-clock moment of the original spawn.
- **Constraint this imposes: the clock must be read ONCE, at run start, to seed
  the RNG** — never per-decision at spawn time. A per-spawn clock read would make
  playback diverge, because replay re-seeds from the stored seed rather than
  matching the wall-clock moment of the original spawn.
- **Reproducing a run requires the written replay file, and abandoned runs are
  unrecoverable** — no separate seed channel is required.

## Controls
- **Keyboard-only** for now.
- Controls **must be user-remappable**, defaulting to:
  - **Arrow keys** — movement (8 directions)
  - **Z** — shoot
  - **Esc** — pause
- **Enter** — selects a menu entry (see Game Flow).
- **Z** — also selects the highlighted menu entry by default (see Game Flow).
- Remapping is reached from the start menu's **Change the options** action (see
  Game Flow).
- Key roles are **state-scoped**: arrows mean movement in play and menu navigation
  on the menu; Esc is pause in play only.

## Art & Sprites
- Existing sprites were produced by a predecessor; do **not** over-analyze them.
- The user will supply final art later.

## Balance Constraint (derived, not from the brief)
- **Kill rate is capped at 3.33 shots/second**: max 3 live bullets plus the 0.3s
  fire lockout means at most one new shot every 0.3s. 200 points therefore needs
  **≥60 seconds of play** and a perfect run tolerates **no wasted shots**.
- Consequence: the **spawn interval must average under ~3.3 enemies/second** while
  the ramp is at its 8-enemy ceiling, or enemies accumulate faster than they can
  ever be destroyed.
- Mitigation the brief already provides: the **batch size resets to 1 on collision**,
  so pressure is relieved after every hit. The surviving risk is the steady state
  at the 8-enemy ceiling between hits.
- **Score persistence makes the win condition cumulative**: 3 lives share one 200-point
  budget, so the real fail state is burning all 3 lives before 200, not failing a
  single life.
- **Each enemy sweeps three columns — its own and one neighbour on either side**,
  bouncing on column centre lines. Coverage is bounded (the player never chases an
  enemy more than one column from where it entered), but **no column is permanently
  safe**, since every enemy returns through its own centre twice per period.
- **Crossing enemies pass through and momentarily overlap.** Adjacent-column
  enemies on mirrored phase meet mid-leg, and a quarter-column body makes that
  overlap total; with one enemy type it reads as one enemy and has no gameplay
  effect.
- **Difficulty therefore lives almost entirely in fall speed, spawn interval and
  column spacing.** With the weave amplitude fixed at one column by rule, those
  three numbers are the whole difficulty dial; moving them is a design decision,
  not tuning noise.
- **Points are only ever earned, never refunded — and they are perishable.** An
  enemy the player fails to shoot is a point that can never be recovered, since no
  enemy re-enters and the score never increments without a kill. With 3 lives sharing
  one 200-point budget under a 3.33 shots/second ceiling, the **number of enemies
  that spawn during the run is a hard requirement**: if all lives are lost before
  enough enemies have appeared to be shot, 200 is unreachable and the game cannot
  be won at all. Spawn interval and fall speed jointly set that population.
- **Bottom-camping is a live strategy, not a blocked one:** enemies pass the bottom
  and drain away, so a player hugging the bottom only has to handle enemies entering
  its own column or one adjacent column. Every other enemy costs the player nothing
  but yields no points either, which **lengthens** the run toward 200 rather than
  ending it.
- **With 6-second spawning, the spawn rate becomes the binding limit, not the
  shot cap.** At the 8-enemy ceiling that is **1.33 enemies/second** against a
  **3.33 shots/second** kill cap, so the player has roughly **2.5× the headroom**
  needed and a perfect run is comfortably possible.
- **Minimum run length is now computable: about 3 minutes.** Cumulative batch
  size reaches 200 only at the **29th spawn batch** (1+2+...+8 = 36, then +8 per
  batch ⇒ 36 + 8·(k−8) ≥ 200 at k = 29). Batches start 6 s apart, so the 200th
  killable enemy does not exist until **t = 168 s**, plus the time for it to fall
  to the player. **A win cannot happen before roughly 170–200 s of play.**
- **Screen population at steady state depends on fall speed alone:** spawn rate
  1.33/s × fall duration (256 px ÷ v). At v = 32 px/s that is ~11 enemies on screen;
  at v = 16 px/s, ~21. Only one free number moves this, because 45° zig-zag ties
  horizontal speed to vertical.
- **The collision reset is a long cool-down:** after each hit the ramp restarts
  at 1, so roughly **48 s** (8 batches × 6 s) of low pressure precede a return to
  the 8-enemy ceiling. The **1-second** post-clear pause is the only change to that
  cadence, and because the shift is **permanent** the pre-collision schedule is
  gone for good.
- **Consequence for tests: batch arrival times are not fixed multiples of 6 s.**
  They are 6 s apart only within a collision-free stretch, so a test must locate
  batches relative to the last collision (or to a recorded replay event), never
  by asserting absolute spawn times.
- **The ~170–200 s minimum win time is a collision-free ideal.** Every collision
  costs the 1 second plus the re-ramp's lost enemies, so any hit pushes a win later
  than that floor.
- Testing consequence: **a full win takes ≥29 spawn batches of real simulation**,
  so tests that must reach the win state should drive it from a replay log or
  fast-forward the clock, not wait in real time.

## Open Questions (still to be specified)
Only **three design-level questions** remain. Everything else has been answered, moved
 to **Deferred to Testing** below, or pushed to the debugging/art phase under **Out
 of Scope**.

1. **Menu option set** — what "change the options" exposes (controls only, or
   speeds and difficulty too), whether changes persist between runs or across
   launches, and which keys are legal for remapping. This is the last item that
   changes behaviour rather than tuning: a persisted option set is extra state the
   replay format has to account for, while a controls-only, in-memory option set is
   not.
2. **Exit code for menu Exit** — Exit closes the game, but the code the process
   returns is unspecified, and a CI harness needs a stable value.
3. **When does the first batch of a run spawn — at t = 0, or at the first 6-second
   tick?** The permanent-shift rule anchors the schedule after a collision but says
   nothing about the anchor at run start. It sets how long the player sits with no
   enemies on screen, and it is the one timing constant a replay must still agree
   on.

## Deferred to Testing (numeric constants)
The user will settle these during testing, so they must exist as **named constants in
one place** rather than literals scattered through the code, or testing will mean
editing many files.

- ~~Spawn interval between batches~~ — **settled: 6 seconds.**
- ~~Respawn delay after a clear~~ — **settled: 1 second.**
- Enemy fall speed (px/second) — currently "somewhat slowly". **Because the zig-zag
  is 45°, this one number sets horizontal speed as well.**
- ~~Zig-zag leg duration~~ — **settled: a 45° constant-speed bounce**; the leg length
  follows from the fall speed and the column spacing.
- Player speed (px/second) — normalised, clamped by hitbox edges.
- Shot speed (px/second).
- ~~Player and enemy hitbox sizes~~ — **settled as a ratio: enemy = a quarter of
  its column, player = the same size as an enemy.** Only the pixel value follows
  from the column spacing below.
- Column count, spacing, edge margin and batch vertical offset — constrained by the
  "enemies spawn only in columns with one spare column at each edge" rule, and now
  also by enemy size, since a ¼-column enemy and the column spacing must be set
  together.

**Constraint testing must respect (not a free number):** with the spawn interval
**fixed at 6 s** and enemy size **fixed at a quarter column**, the difficulty dial
collapses to **fall speed and column spacing** alone. 6 s already satisfies the supply constraint (1.33 enemies/second
versus a 3.33 shots/second kill cap), so no choice of fall speed can make 200
unreachable — fall speed instead controls **screen congestion and run length**, and
45° zig-zag means it silently controls horizontal drift at the same time. A
hitbox size larger than the column spacing would make the one-column lane rule
meaningless, so hitbox and column spacing are also a matched pair.

## Out of Scope (explicitly deferred)
- **Presentation/art**: decided outside this discussion; final art arrives later. In
  particular the **mismatch between the drawn 16×16 sprites and the quarter-column
  hitboxes** is settled by plan: the art will be fixed to match the hitboxes when it
  lands, so the hitbox sizes specified here stay authoritative and no art-driven
  collision tuning is needed now.
  The start menu's **action set is in scope** (specified in Game Flow); only its
  layout, wording and visuals are deferred. Same for the win/loss text message,
  which is currently a plain text string.
- **Audio**: not mentioned in the brief.
- **HUD placement**: whether the playfield is the whole 224×256 and where the score,
  lives count and menu text sit is presentation, deferred with the rest; note the
  player clamps to the **screen** bounds, so any HUD overlay currently shares play
  space with the ship.
- **Module layout**: the current `src/` organisation may be ignored.
- **Test suite**: the user will develop it later; the numeric constants in
  **Deferred to Testing** above are its tuning surface.
- **Debugging-phase items**: where the `saves` folder physically resolves (game
  directory versus the LÖVE identity directory) is to be sorted out while debugging
  rather than specified now — see the build-specific note under Determinism / Replay.

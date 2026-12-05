-- Shared palette + the colour-convention guard.
--
-- WHY THIS FILE EXISTS: this LÖVE build takes colours as 0..1 FLOATS and CLAMPS
-- anything above 1 (verified: setColor(255,0,0,255) -> getColor() == 1,0,0,1, which
-- looks fine, but setColor(128,128,0,255) ALSO -> 1,1,0,1).  So 0-255 arcade-style
-- constants silently collapse to white/black instead of erroring -- procedural sprites
-- "drew nothing" only because the background and every mid-tone both became white.
-- Every renderer in this project therefore funnels colours through set() below rather
-- than calling love.graphics.setColor directly.

-- 0-255 authoring values (matches tools/gen_placeholders.py -> assets/palette.json)
local PAL = {
  white   = {255, 255, 255, 255};
  red     = {224,  64,  64, 255};
  orange  = {248, 160,  32, 255};
  yellow  = {248, 224,  64, 255};
  cyan    = { 64, 208, 240, 255};
  magenta = {224,  96, 208, 255};
  green   = { 96, 224,  96, 255};
  blue    = { 64,  96, 240, 255};
  ink     = { 16,  16,  24, 255};
  -- Translucent tints MUST be authored in 0..1: an entry whose RGB are all <= 1
  -- (black) cannot be told apart from 0-255 by the max()>1 rule, so {0,0,0,128} would
  -- be read as 0..1 and clamp to opaque.  Author the whole colour in one convention.
  shadow  = {  0,   0,   0, 0.5};
  ghost   = {   1,   1,   1, 0.375};
}

local g = love.graphics

-- Accept BOTH conventions and normalise; do not trust the caller to know which one
-- THIS build wants (a future session writing 0-255 constants must not get white blobs).
-- RULE: a colour is authored ENTIRELY in 0-255 or ENTIRELY in 0..1.  max(rgb) > 1
-- decides which.  {255,255,255,0.5} therefore means opaque-white-RGB + half alpha
-- only in the sense that the alpha is read as a fraction; keep both halves of a colour
-- in the SAME convention and never mix 128-alpha with 0-255 RGB in one entry.
local function to_floats(r, gg, b, a)
  -- A MISSING channel is a colour-LOOKUP typo, not a reason to kill the game: a nil
  -- reaching math.max is "attempt to compare two nil values", which took the whole
  -- options screen down over one absent palette name.  Default it to the visible
  -- extreme (white) so the mistake is OBVIOUS on screen instead of fatal.
  r, gg, b = r == nil and 255 or r, gg == nil and 255 or gg, b == nil and 255 or b
  -- Same rule as placeholders.col: max(rgb) > 1 means 0-255 authoring.  An alpha <= 1
  -- sitting next to 0-255 channels is read as an already-normalised fraction.
  if math.max(r, gg, b) > 1 then
    if a == nil then a = 1 elseif a > 1 then a = a / 255 end
    return r / 255, gg / 255, b / 255, a
  end
  return r, gg, b, a or 1
end

-- set(c) with a palette entry OR set(r, g, b[, a]) with loose numbers.
local function set(c, ...)
  if type(c) == "table" then
    local r, gg, b, a = to_floats(c[1], c[2], c[3], c[4])
    g.setColor(r, gg, b, a)
    return
  end
  local r, gg, b, a = to_floats(c, ...)
  g.setColor(r, gg, b, a)
end

-- Multiply a palette colour toward another (hit-flash, fade, stun tint) in 0-255 space
-- where the maths is legible, then normalise once on the way out.
local function blend(a, b, k)
  k = math.max(0, math.min(1, k or 0))
  return {
    math.floor(a[1] + (b[1] - a[1]) * k + 0.5),
    math.floor(a[2] + (b[2] - a[2]) * k + 0.5),
    math.floor(a[3] + (b[3] - a[3]) * k + 0.5),
    -- alpha is deliberately NOT interpolated: a fading sprite should stay opaque, and
    -- a 0-255 alpha lerp is the second most common source of "why is my sprite gone".
    a[4],
  }
end

-- Same normalisation for the clear colour: setBackgroundColor has the same 0..1 rule
-- (the gallery background (12,12,18) clamped to WHITE, which is why procedural sprites
-- appeared to "draw nothing" -- white shapes on a white clear colour).
local function bg(c, ...)
  if type(c) == "table" then
    local r, gg, b, a = to_floats(c[1], c[2], c[3], c[4])
    g.setBackgroundColor(r, gg, b, a)
    return
  end
  local r, gg, b, a = to_floats(c, ...)
  g.setBackgroundColor(r, gg, b, a)
end

-- Tripwire for the clamp bug: a mid-tone must NOT read back as pure white.
local function selftest()
  local fails = 0
  local function check(cond, msg)
    if not cond then io.write("FAIL palette: " .. msg .. "\n"); fails = fails + 1 end
  end
  set(PAL.yellow)
  local r, gg, b, a = g.getColor()
  check(r <= 1.0 and gg <= 1.0 and b <= 1.0, "getColor must stay in 0..1")
  check(b > 0.05, "yellow must not read back as white (0-255 values were clamped)")
  set(PAL.shadow)
  local _, _, _, a2 = g.getColor()
  check(a2 > 0.3 and a2 < 0.7, "shadow alpha must read back as ~0.5, not clamp to 1")
  set(PAL.white)
  local wr, wg, wb = g.getColor()
  check(wr == 1 and wg == 1 and wb == 1, "white must be 1,1,1")
  return fails
end

return { PAL = PAL, set = set, bg = bg, blend = blend, selftest = selftest, to_floats = to_floats }

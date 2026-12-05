-- Procedural placeholder sprites: NO PNG files needed at all.
-- Same 16x16 footprint and palette as tools/gen_placeholders.py, so switching
-- between "draw it now" (this file) and "it's a baked sheet" (src/art.lua) is a
-- one-line swap at the call site:  local art = require("src.placeholders")
--
-- Verified against THIS LÖVE 11.5 build: love.graphics.triangle does NOT exist
-- (use polygon), love.graphics.drawText does NOT exist (use print), and only
-- the American spelling setColor is available.  Mesh/vertex-buffer API (11.x+)
-- is absent -- stay on the quad/canvas API.
--
-- COLOURS here are authored 0-255 but THIS build wants 0..1 floats and CLAMPS
-- anything >1, so a raw setColor(224,64,64,255) is silently WHITE.  col() below is
-- the normaliser; never call love.graphics.setColor directly from a sprite shape.
-- (This file keeps its OWN copy of the palette -- same numbers as assets/palette.json
-- and src/palette.lua -- so a renderer can be dropped into any project without imports;
-- gallery.selftest compares the two palettes and catches drift.)

local PALETTE = {
  white   = {255, 255, 255, 255};
  red     = {224,  64,  64, 255};
  orange  = {248, 160,  32, 255};
  yellow  = {248, 224,  64, 255};
  cyan    = { 64, 208, 240, 255};
  magenta = {224,  96, 208, 255};
  green   = { 96, 224,  96, 255};
  blue    = { 64,  96, 240, 255};
  ink     = { 16,  16,  24, 255};
}

local g = love.graphics

local function col(c)
  -- A colour is authored ENTIRELY in 0-255 or ENTIRELY in 0..1; max(rgb) > 1 is what
  -- tells the two apart.  An alpha <= 1 next to 0-255 channels is ambiguous and is
  -- read as 0..1 (already a fraction) -- that is how PAL.shadow {0,0,0,0.5} works.
  local a = c[4]
  if math.max(c[1], c[2], c[3]) > 1 then
    g.setColor(c[1] / 255, c[2] / 255, c[3] / 255, (a == nil or a > 1) and (a or 255) / 255 or a)
  else
    g.setColor(c[1], c[2], c[3], a or 1)
  end
end
local function poly(...) g.polygon("fill", ...) end

-- Local sprite space: x,y handed to draw() is the TOP-LEFT of the cell, and shapes
-- below are authored in cell-local coords where (0,0) = that same top-left corner. 16x16
-- cell, scale grows down/right from x,y -- byte-for-byte the contract src/art.lua.draw
-- advertises, which is what lets baked art replace procedural art at the call site.
-- draw() owns push/translate/scale/pop, so a shape never touches the transform matrix
-- (a shape that pops on its own would corrupt the caller's state for the rest of the frame).
local function cell(x, y, scale, f)
  g.push("all")
  g.translate(x, y)
  if scale and scale ~= 1 then g.scale(scale, scale) end
  f()
  g.pop("all")
end

-- --- player: nose-up triangle + wings, 3 thrust frames ----------------------
local function player(frame)
  frame = frame or 0
  col(PALETTE.white);  poly(8, 1, 2, 13, 13, 13)
  col(PALETTE.cyan);   poly(8, 3, 5, 12, 11, 12)
  col(PALETTE.blue);   g.rectangle("fill", 1, 12, 14, 2)   -- wings span x 1..15
  if frame > 0 then
    col(PALETTE.orange); g.rectangle("fill", 6, 14, 4, 1 + frame)
    col(PALETTE.yellow); g.rectangle("fill", 7, 14, 2, frame)
  end
end

-- --- bee: circle body + bands + flapping wing triangles ---------------------
local function bee(frame)
  frame = frame or 0
  col(PALETTE.yellow); g.circle("fill", 8, 8, 5)
  col(PALETTE.ink)
  for _, bx in ipairs({4, 7, 10}) do g.rectangle("fill", bx, 4, 2, 9) end
  local wy = (frame == 0) and 3 or 5
  col(PALETTE.white)
  poly(4, 8, 1, wy, 7, wy)
  poly(12, 8, 9, wy, 15, wy)
end

-- --- butterfly: mirrored wing triangles, spread oscillates ------------------
local function butterfly(frame)
  frame = frame or 0
  local w = (frame == 0) and 6 or 4
  col(PALETTE.magenta)
  poly(8, 8, 8 - w, 2, 8 - w, 13)
  poly(8, 8, 8 + w, 2, 8 + w, 13)
  col(PALETTE.white); g.rectangle("fill", 7, 4, 2, 9)
  col(PALETTE.yellow); g.circle("fill", 8, 3, 1)
end

-- --- diver: DOWN-pointing triangle + speed streaks -------------------------
local function diver(frame)
  frame = frame or 0
  col(PALETTE.green);  poly(8, 14, 2, 3, 14, 3)
  col(PALETTE.ink);    poly(8, 12, 5, 5, 11, 5)
  local s = (frame == 0) and 1 or 2
  col(PALETTE.white)
  g.rectangle("fill", 2, 1, 2, 1 + s)
  g.rectangle("fill", 12, 1, 2, 1 + s)
end

-- --- fx: concentric expanding arcs ---------------------------------------
local function explosion(frame)
  frame = frame or 0
  local order = {PALETTE.white, PALETTE.yellow, PALETTE.orange, PALETTE.red, PALETTE.red, PALETTE.ink}
  local r = 2 + frame
  g.setLineWidth(math.max(1, 3 - frame * 0.4))
  col(order[math.min(frame + 1, #order)])
  g.arc("line", 8, 8, r, r + 0.001, 0, math.pi * 2)
  if frame < 3 then
    col(order[math.min(frame + 2, #order)])
    g.arc("line", 8, 8, math.max(1, r - 2), math.max(1, r - 2) + 0.001, 0, math.pi * 2)
  end
  if frame == 5 then
    col(PALETTE.orange)
    for _, p in ipairs({{3, 4}, {12, 5}, {5, 12}, {11, 11}}) do
      g.rectangle("fill", p[1], p[2], 1, 1)
    end
  end
end

local function bullet()
  col(PALETTE.white);  g.rectangle("fill", 7, 2, 2, 8)
  col(PALETTE.yellow); g.rectangle("fill", 7, 0, 2, 2)
end

local function star()
  col(PALETTE.white); g.rectangle("fill", 7, 7, 2, 2)
end

-- Call-site API mirrors what src/art.lua will expose, so the two are drop-in:
--   art.draw("player", x, y, frame)   art.SCALE / art.CELL used by HUD/tests
local SHAPES -- declared here so keys_hint() below can close over it
local SHAPES_ = { player = player, bee = bee, butterfly = butterfly,
                 diver = diver, explosion = explosion, bullet = bullet,
                 star = star }
SHAPES = SHAPES_

local function keys_hint()
  local names = {}
  for k in pairs(SHAPES) do names[#names + 1] = k end
  table.sort(names)
  return " (have: " .. table.concat(names, ", ") .. ")"
end

return {
  CELL = 16,
  palette = PALETTE,
  -- draw(kind, x, y, frame, scale): x,y = TOP-LEFT of the cell, matching drawq(),
  -- so swapping in the baked sheet (src/art.lua) changes nothing at the call site.
  draw = function(kind, x, y, frame, scale)
    local shape = assert(SHAPES[kind],
      "placeholders: unknown sprite '" .. tostring(kind) .. "'" .. keys_hint())
    cell(x, y, scale or 1, function() shape(frame or 0) end)
  end,
}


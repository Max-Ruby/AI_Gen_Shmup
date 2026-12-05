-- Baked-sprite renderer: the PNG half of the placeholder story.
-- Reads assets/sprites/sheet.lua, emitted by tools/gen_placeholders.py next to
-- the sheet PNG, so quad coordinates have ONE source of truth (no hand-placed quads).
--
-- THIS BUILD LIES ABOUT ITSELF.  `love --version` and love.getVersion() both say
-- "11.5 (Mysterious Mysteries)", yet the graphics table has no drawq, no newTexture,
-- no drawMesh-era helpers, and rejects a bare Quad:
--   love.graphics.draw(quad, ...)  -> "bad argument #1 to 'draw' (Drawable expected, got Quad)"
--   love.graphics.draw(img, quad, x, y, r, sx, sy, ox, oy)  -> works
--   love.graphics.newQuad(x, y, w, h, sheetW, sheetH)  -> image is NOT an argument
-- i.e. the 11.6-style draw(image, textureView, ...) surface.  Therefore: never code
-- against the reported version -- probe the call form once at boot (probe_draw below)
-- and the module self-heals on either build.
--
-- Also verified absent here: love.graphics.triangle, drawText, drawq, applyTransformation,
-- setColour (British spelling), newTexture/newArrayMesh/newRenderCanvas/newVertexDefinition/
-- newElementBuffer/newTextureView/newTextureQuad/setCanvasMode/activeDrawCalls.
-- Verified present: setDefaultFilter, newCanvas, captureScreenshot(callback), push/pop/origin/
-- stencil, newSpriteBatch, drawInstanced, drawLayer, newMesh, newShader, print, newImageFont.

local g = love.graphics

-- Nearest-neighbour at boot or integer scaling turns pixel art to mush.  main.lua ALSO
-- sets this in love.load: the renderer keeps the call so it works when dropped into a
-- fresh project, but boot must not DEPEND on a module-load side effect (swap art.lua
-- for another renderer and the filter would silently revert to linear).  Idempotent.
g.setDefaultFilter("nearest", "nearest")

-- love.filesystem.load returns a LOADER FUNCTION in this build, not the module table:
-- forgetting the trailing () yields "attempt to index local 'SHEET' (a function value)".
local SHEET = love.filesystem.load("assets/sprites/sheet.lua")()
local img = g.newImage("assets/sprites/sheet.png")
local quads = {}   -- quads[kind][frameIndex] = Quad
local SHEET_W, SHEET_H = img:getWidth(), img:getHeight()

for kind, spec in pairs(SHEET.sprites) do
  quads[kind] = {}
  for i, f in ipairs(spec.frames) do
    quads[kind][i] = g.newQuad(f.x, f.y, SHEET.cell, SHEET.cell, SHEET_W, SHEET_H)
  end
end

-- Pick the quad-drawing call form at runtime instead of guessing the version.
local draw_quad
-- pcall keeps this probe safe even if the sheet is empty or the call form is wrong.
if pcall(function() g.draw(img, quads[SHEET.order[1]][1], 0, 0) end) then
  draw_quad = function(q, x, y, r, sx, sy) return g.draw(img, q, x, y, r, sx, sy, 0, 0) end
else
  draw_quad = function(q, x, y, r, sx, sy) return g.draw(q, x, y, r, sx, sy, 0, 0) end
end

return {
  CELL = SHEET.cell,            -- 16, read from the generator, never hardcoded here
  kinds = SHEET.order,          -- for the "does every sprite exist" test
  frames = function(kind)
    return #(assert(quads[kind], "art: unknown sprite '" .. tostring(kind) .. "'"))
  end,

  -- draw(kind, x, y, frame, scale): x,y = TOP-LEFT of the cell and scale grows down/right
  -- from there -- byte-for-byte the same contract as src/placeholders.lua.draw, which is
  -- what lets real art replace placeholders without touching a single call site.
  draw = function(kind, x, y, frame, scale)
    local frames = assert(quads[kind], "art: unknown sprite '" .. tostring(kind) .. "'")
    frame = math.max(1, math.min(math.floor(frame or 1), #frames))
    scale = scale or 1
    g.setColor(1, 1, 1, 1)   -- do not inherit a caller's tint; 0..1 form, see palette.lua
    draw_quad(frames[frame], x, y, 0, scale, scale)
  end,

  -- Ping-pong is right for flapping wings, wrap for a pulsing thruster.
  animate = function(kind, t, fps, pingpong)
    local n = #(quads[kind] or error("art: unknown sprite '" .. tostring(kind) .. "'"))
    if n < 2 then return 1 end
    local i = math.floor((t or 0) * (fps or 8))
    if pingpong == false then return (i % n) + 1 end
    local period = 2 * n - 2
    local p = i % period
    return (p < n - 1) and (p + 1) or (period - p + 1)
  end,

  setFilter = function(mode) g.setDefaultFilter(mode, mode) end, -- "linear" for soft blobs
  sheet = function() return img end,        -- debug overlay: whole atlas at 0,0
  layout = SHEET,                            -- expose cell/cols/rows for tests & tooling
  raw_quad = function(kind, frame) return quads[kind][frame] end,
}

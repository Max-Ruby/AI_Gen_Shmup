-- Placeholder gallery: draws every sprite twice -- once from love.graphics
-- primitives (src/placeholders.lua), once from the baked PNG sheet (src/art.lua) --
-- so both placeholder paths are visually diffable before any real art exists.
--
-- The two renderers MUST expose an identical call signature, because the day
-- real art arrives I want to swap `ph.draw` -> `art.draw` at each call site and
-- touch nothing else.  selftest() below is what enforces that contract.

local KINDS = { "player", "bee", "butterfly", "diver", "explosion", "bullet", "star" }
-- 7 rows x (16 * SCALE + gap) MUST fit the window or sprites silently
-- scroll off-screen: SCALE 4 needs 536px of height. Grid is drawn at 2x, and one
-- selected sprite is blown up in the inset for pixel-level inspection at 5x -- 6x
-- pushed the LOWER copy (the procedural one) past the 330px window edge, so the
-- comparison I take screenshots for was off-screen.  Geometry is checked by arithmetic
-- in the draw() comment below rather than by eye.
local SCALE, ZOOM = 2, 5

local A, P, t, sel, PAL = nil, nil, 0, 1, nil

-- ALL colours go through PAL (src/palette.lua): this build wants 0..1 floats and
-- CLAMPS 0-255 values, so a raw love.graphics.setColor(140,140,140,255) is WHITE.
local function label(x, y, s)
  PAL.set(140, 140, 140, 255)
  love.graphics.print(s, x, y)
end

-- ROW = sprite height at SCALE + room for the per-row label + a gap.  Labels are drawn
-- ABOVE their row now: the explosion row has 6 frames whose sprites reach x=242, and an
-- inline label used to be drawn there, so text and sprites overwrote each other.
-- Budget: row_y(7) = 18 + 6*44 = 282, +32px sprite = 314 <= 330 window height.
local ROW = 16 * SCALE + 12
local function row_y(i) return 18 + (i - 1) * ROW end

return {
  -- palette is INJECTED by main.lua rather than require()d here: the gallery is
  -- loaded through love.filesystem.load, and an explicit arg keeps load order obvious.
  init = function(art, ph, palette)
    A, P, PAL, t = art, ph, palette, 0
    PAL.bg({12, 12, 18, 255})
  end,

  update = function(dt) t = t + dt end,

  -- Contract check, run under --test / --shot so a broken swap fails LOUD and EARLY
  -- instead of showing up as a blank sprite at runtime.
  selftest = function(art, ph, palette)
    local fail = 0
    local function expect(cond, msg)
      if not cond then io.write("FAIL " .. msg .. "\n"); fail = fail + 1 end
    end
    expect(ph.CELL == art.CELL, "CELL mismatch: procedural " .. ph.CELL .. " vs sheet " .. art.CELL)
    expect(ph.palette ~= nil and art.CELL == 16, "expected a 16px grid")
    -- The two palette copies (src/palette.lua vs placeholders.PALETTE) must agree,
    -- otherwise the procedural and baked columns drift apart in colour.
    -- Iterate the PROCEDURAL copy: src/palette.lua is allowed to hold extras (shadow,
    -- ghost) that no sprite uses, so only a mismatch on a shared name is a failure.
    for name, own in pairs(ph.palette) do
      local c = palette.PAL[name]
      expect(c ~= nil and c[1] == own[1] and c[2] == own[2] and c[3] == own[3],
        "palette drift on '" .. name .. "': procedural " .. table.concat(own, ",") ..
          " vs sheet " .. (c and table.concat(c, ",") or "MISSING"))
    end
    -- Colour-convention tripwire: catches the 0-255 clamp bug before I waste a
    -- screenshot session on sprites that are actually being drawn, in white.
    expect(palette.selftest() == 0, "palette.selftest failed (0-255 colours being clamped)")
    for _, kind in ipairs(KINDS) do
      local ok_proc = pcall(function() P.draw(kind, 0, 0, 0, 1) end)
      expect(ok_proc, "procedural draw('" .. kind .. "') must not error")
      local ok_baked, baked_frames = pcall(function() return art.frames(kind) end)
      expect(ok_baked and baked_frames >= 1, "sheet must contain '" .. kind .. "'")
      -- frame counts must agree or animation desyncs between the two paths
      if ok_baked then
        local ok_all = pcall(function()
          for f = 0, baked_frames - 1 do P.draw(kind, 0, 0, f, 1) end
        end)
        expect(ok_all, "procedural must cover all " .. baked_frames ..
          " baked frames of '" .. kind .. "'")
      end
    end
    -- every frame the sheet advertises must be drawable from inside a render pass
    for _, kind in ipairs(KINDS) do
      for f = 1, art.frames(kind) do
        local ok, err = pcall(function() A.draw(kind, 4, 4, f, 1) end)
      expect(ok, "sheet frame " .. f .. " of '" .. kind .. "' not drawable: " .. tostring(err))
      end
    end
    io.write(("gallery: %d sprites, cells %dpx, %s\n"):format(
      #KINDS, A.CELL, fail == 0 and "contract OK" or (fail .. " FAILURES")))
    love.event.quit(fail == 0 and 0 or 1)
  end,

  draw = function()
    label(8, 3, "LEFT procedural | RIGHT baked sheet.png  (up/down switch the zoom inset)")
    for i, kind in ipairs(KINDS) do
      local y = row_y(i)
      local n = A.frames(kind)
      for f = 0, n - 1 do
        -- animate the flapping frames a little so motion is visible in screenshots
        local frame = (t * 8 + f) % n
        P.draw(kind, 8 + f * (16 * SCALE + 6), y, math.floor(frame), SCALE)
      end
      label(8, y - 11, kind .. "  frames=" .. n)
      for f = 1, n do
        local frame = math.floor((t * 8 + (f - 1)) % n) + 1
        A.draw(kind, 268 + (f - 1) * (16 * SCALE + 6), y, frame, SCALE)
      end
    end
    PAL.set(255, 0, 0, 255)
    love.graphics.setLineWidth(1)
    love.graphics.line(260, 0, 260, love.graphics.getHeight()) -- seam between systems
    PAL.set(90, 90, 90, 255)
    for i = 1, #KINDS - 1 do
      love.graphics.line(0, row_y(i) + ROW - 5, love.graphics.getWidth(), row_y(i) + ROW - 5)
    end
    -- selected-kind blowup: lets me inspect one sprite's pixels from a screenshot
    local kind = KINDS[sel]
    -- Inset hugs the right edge: 396 + (16*5+8) = 484, 28px of slack.  It is drawn LAST
    -- so it sits ON TOP of the right-column sprites it overlaps, and the opaque backing
    -- rect keeps sheet and procedural copies from reading as one blob.  Labels are one
    -- word each for the same reason -- anything longer runs off 512px.
    local zx, zy, zw = 396, 92, 16 * ZOOM + 8   -- lower copy: 92+88+14+88 = 282 <= 330
    PAL.set(64, 64, 64, 255)
    love.graphics.rectangle("fill", zx - 4, zy - 4, zw + 8, zw + 8)
    label(zx, zy - 11, "sheet")
    A.draw(kind, zx, zy, math.floor((t * 6) % A.frames(kind)) + 1, ZOOM)
    P.draw(kind, zx, zy + zw + 14, math.floor((t * 6) % A.frames(kind)), ZOOM)
    label(zx, zy + zw + 4, "procedural")
  end,

  keypressed = function(k)
    if k == "up" then sel = sel % #KINDS + 1
    elseif k == "down" then sel = (sel - 2) % #KINDS + 1 end
  end,
}

-- LÖVE reads conf.lua BEFORE main.lua, and only from the game root: run `love .`,
-- never `love main.lua` (this build rejects the file form with "Make sure a folder
-- exists at the specified path").  t.args is available here, so the window can match
-- the mode being launched -- captureScreenshot grabs the WINDOW, not a canvas, so a
-- window that is too small silently clips what you are trying to look at.

-- THE ONE LINE THAT MOVES EVERY RELATIVE love.filesystem PATH.  Without it,
-- love.filesystem.getSourceBaseDirectory() refuses to work, and src/persist.lua then
-- has no way to reach <game dir>/saves with ordinary file I/O -- it drops to the
-- identity directory instead (see persist.lua's probe).  Wrapped in pcall because
-- conf.lua runs before the filesystem module is fully attached on some builds.
pcall(function()
  love.filesystem.setRequirePath("?.lua;?/init.lua;src/?.lua;lib/?.lua")
end)

-- 224x256 is the authentic base (SPECIFICATIONS.md's balance maths assumes a 256 px
-- fall).  The window is that playfield at an INTEGER scale, because 16px art turns to
-- mush at a fractional one; --scale N picks it, and main.lua re-derives the same number
-- from the window it actually got, so the two files can never disagree about the zoom.
local function window_scale(args)
  for i, a in ipairs(args or {}) do
    if a == "--scale" then
      local n = tonumber(args[i + 1])
      if n then
        n = math.floor(n)
        if n < 1 then n = 1 elseif n > 4 then n = 4 end
        return n
      end
    end
  end
  return 3   -- 672x768: portrait, and the arcade feel survives at 1:1 pixel grouping
end

function love.conf(t)
  -- Where love.filesystem.write lands: ~/.local/share/love/galaga_like.  The spec
  -- pins this identity ON PURPOSE ("conf.lua pins it to ~/.local/share/love/galaga_like")
  -- and leaves which directory the saves folder really means to debugging; persist.lua
  -- resolves and PROVES one folder at boot, then prints it.
  t.identity = "galaga_like"
  t.window.title = "Galaga-like"
  t.window.width, t.window.height = 224 * window_scale(t.args), 256 * window_scale(t.args)
  t.window.displaymode = "resizable"   -- the playfield is letterboxed, never stretched
  t.window.resizable = true            -- dragging the window rescales the scene at boot
  t.window.vsync = 1                   -- dt still drives everything; 0 would only spin
  t.window.msaa = 0                    -- antialiasing on 1x pixel groups = blur
  t.modules.audio, t.modules.joystick, t.modules.physics = false, false, false
  t.modules.threading = false          -- dt-scaled stepping needs no extra thread
  t.console = true                   -- the saves-folder and replay diagnostics go here
  -- Exit code for the menu's Exit action: 0, and stable for a CI harness (see
  -- SPECIFICATIONS.md's open question 2 and cfg.EXIT_CODE in src/config.lua).
end

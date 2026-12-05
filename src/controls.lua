-- KEY ROLES, THE DEFAULT MAP, AND WHAT THE OPTIONS SCREEN WILL ACCEPT.
--
-- SPECIFICATIONS.md: controls must be user-remappable, defaulting to arrows / Z / Esc,
-- the roles are state-scoped (arrows move in play and navigate the menu; Esc pauses in
-- play only), and remapping is reached from the menu's "change the options" action.
-- Roles are therefore DATA, not literals at call sites: sim.lua and main.lua both ask
-- this module what a physical key means, so a remap cannot leak between states.
--
-- REPLAY CONSEQUENCE: the input log records ROLES ("move_left", "fire", "pause"),
-- never physical keys.  A recording made with arrows+Z still plays back after the
-- controls have been rebound in the same session, which is what makes an in-memory
-- option set safe for the replay contract.  (Physical keys would have forced the
-- bindings into the replay format -- see OPEN QUESTION 1 in src/config.lua.)
--
-- LEGAL KEYS: any single printable character (letters, digits, punctuation), plus the
-- four named specials.  A role can always be unbound by setting it to nil, EXCEPT "fire"
-- -- with no fire key the player cannot reach 200, so the options screen refuses it.
-- Two roles may not share a key while the game needs to tell them apart: "fire" and
-- "pause" must be distinct from each other and from any movement key.  The MENU shares
-- the arrows and Enter with play by design ("the same arrow keys mean different things
-- by game state"), so up/down/left/right and enter are bound here and not remappable;
-- a future menu rebind would only need another ROLE entry.

local ctl = {}

-- Canonical role names.  Movement is split into four ROLES rather than one "move"
-- because LÖVE reports keypressed per physical key: two pressed movement keys are
-- exactly one 8-way direction, and the vector comes from the SET of pressed roles.
ctl.ROLES = { "move_up", "move_down", "move_left", "move_right", "fire", "pause" }

-- Menu-only keys (not roles: they are navigation, not gameplay, and the spec pins
-- them to arrows + Enter).  Enter is listed for the options screen's own use.
ctl.MENU_KEYS = { up = true, down = true, left = true, right = true, enter = true }

ctl.PRESETS = {
  -- Default, straight from the spec.
  arrows = { move_up = "up", move_down = "down", move_left = "left",
             move_right = "right", fire = "z", pause = "escape" },
  -- WASD-style for a left hand on the letters; X fires, F1 pauses so it can never
  -- collide with a letter the player is mid-hold on.
  wasd = { move_up = "w", move_down = "s", move_left = "a",
             move_right = "d", fire = "space", pause = "kp_equals" },
  -- Single-hand: fire and pause on the right of the movement cluster.
  ijk = { move_up = "i", move_down = "k", move_left = "j",
             move_right = "l", fire = "u", pause = "o" },
}

-- A fresh copy, so a session's edits never poison the shipped default.
function ctl.defaults()
  local out = {}
  for _, role in ipairs(ctl.ROLES) do out[role] = ctl.PRESETS.arrows[role] end
  return out
end

ctl.bindings = ctl.defaults()   -- mutated in place by the options screen

-- LÖVE's own key names.  Anything not here is either a single printable character (a
-- legal binding) or nonsense.  The four arrows and enter are here only so the guard
-- below can REFUSE them: the menu navigation keys are pinned by the spec.
local RESERVED = { up = true, down = true, left = true, right = true, enter = true }
-- LÖVE's OWN NAMES for the NON-PRINTABLE keys. A PRINTABLE key arrives from LÖVE as the
-- character itself, so it needs no name here -- which is also why the free-key list below
-- can enumerate ordinary ASCII. "end" is QUOTED because it is a Lua keyword and a bare
-- `end = true` inside a table literal is a syntax error.
local NAMED = { escape = true, space = true, tab = true, minus = true, period = true,
  delete = true, insert = true, home = true, ["end"] = true, pageup = true, pagedown = true,
  printscreen = true, pause = true, application = true, mode = true, numlock = true,
  scrolllock = true, capslock = true,
  kp_enter = true, kp_add = true, kp_subtract = true, kp_multiply = true,
  kp_divide = true, kp_equals = true, kp_decimal = true }
for n = 1, 12 do NAMED["F" .. n] = true end      -- F1..F12 are keys LÖVE can deliver

local valid_role = {}
for _, r in ipairs(ctl.ROLES) do valid_role[r] = true end

-- physical key -> role (nil for a key that means nothing to the game), rebuilt on
-- every rebind.  O(roles), not O(frames): the map is read on every keypressed.
local role_of = {}
local function rebuild()
  role_of = {}
  for _, role in ipairs(ctl.ROLES) do
    local key = ctl.bindings[role]
    if key then role_of[key] = role end
  end
end
rebuild()

function ctl.role(key) return role_of[key] end

function ctl.set(role, key)
  if not valid_role[role] then return false, "unknown role " .. tostring(role) end
  if key == nil or key == false then
    if role == "fire" then return false, "fire must stay bound" end
    ctl.bindings[role] = nil
    rebuild()
    return true
  end
  if type(key) ~= "string" then return false, "a binding must be a key name" end
  if RESERVED[key] then return false, key .. " is reserved for menu navigation" end
  -- A PRINTABLE single character (LÖVE reports the character itself) or one of its names.
  -- Lua pattern classes are prefixed with % -- %w alphanumeric, %p printable punctuation --
  -- and Lua has NO [bracketed] classes. The test here was written as one: key:match("%[%w%p]")
  -- asks for a literal '[', an alphanumeric, a punctuation mark and a ']', so it matched
  -- NOTHING, and every letter, digit and symbol was refused as "not a bindable key" while
  -- the free-keys list offered them. The validator and the list must agree; now they do.
  local printable = #key == 1 and (key:match("%w") ~= nil or key:match("%p") ~= nil)
  local ok_key = (NAMED[key] ~= nil) or (key == " ") or printable
  if not ok_key then return false, "not a bindable key: " .. key end
  for _, r in ipairs(ctl.ROLES) do
    if r ~= role and ctl.bindings[r] == key then
      return false, key .. " is already " .. r
    end
  end
  ctl.bindings[role] = key
  rebuild()
  return true
end

-- The keys a player can bind that are not already taken by a role or by the menu.
function ctl.free()
  local taken, out = {}, {}
  for _, role in ipairs(ctl.ROLES) do
    local k = ctl.bindings[role]
    if k then taken[k] = true end
  end
  for k in pairs(ctl.MENU_KEYS) do taken[k] = true end
  for i = 33, 126 do                       -- printable ASCII, minus everything taken
    local k = string.char(i)
    if not taken[k] then out[#out + 1] = k end
  end
  if not taken[" "] then out[#out + 1] = "space" end
  return out
end

return ctl

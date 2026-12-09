-- Behavioural tests for hyprhelix.lua, run against the Hyprland mock.
local Mock = require("mock_hyprland")

-- Fresh module + fresh mock per test. By default, enter normal mode first.
local function setup(opts, enter)
  local h = Mock.new()
  _G.hl = h.hl
  package.loaded["hyprhelix"] = nil
  require("hyprhelix").setup(opts)
  if enter ~= false then
    h:press("super+escape")
    h:clear()
  end
  return h
end

local NORMAL, GOTO, REPLACE = "helix_normal", "helix_goto", "helix_replace"

local function read_source()
  local f = assert(io.open(ROOT .. "/hyprhelix.lua", "r"))
  local src = f:read("a")
  f:close()
  return src
end

-------------------------------------------------------------------------------
describe("registration", function()
  it("defines the three submaps", function()
    local h = setup(nil, false)
    for _, name in ipairs({ NORMAL, GOTO, REPLACE }) do
      truthy(h.submaps[name], "missing submap " .. name)
    end
  end)

  it("goto and replace are one-shot and return to normal mode", function()
    local h = setup(nil, false)
    eq(h.submaps[GOTO].ret, NORMAL)
    eq(h.submaps[REPLACE].ret, NORMAL)
    falsy(h.submaps[NORMAL].ret)
  end)

  it("binds the toggle globally, and again inside normal mode to leave", function()
    local h = setup(nil, false)
    truthy(h:find("global", "SUPER + Escape"), "no global toggle")
    truthy(h:find(NORMAL, "SUPER + Escape"), "no leave-toggle in normal mode")
  end)

  it("every submap swallows plain and Shift-only keys (catchall + SHIFT catchall)", function()
    local h = setup(nil, false)
    for _, name in ipairs({ NORMAL, GOTO, REPLACE }) do
      truthy(h:find(name, "catchall"), name .. ": no catchall")
      truthy(h:find(name, "SHIFT + catchall"), name .. ": no SHIFT + catchall")
    end
  end)

  it("registers no duplicate binds", function()
    local h = setup(nil, false)
    local seen = {}
    for _, b in ipairs(h.binds) do
      local id = b.submap .. "|" .. b.id
      falsy(seen[id], "duplicate bind: " .. id)
      seen[id] = true
    end
  end)

  it("never binds send_shortcut directly (multi-mod binds are built at call time)", function()
    local h = setup(nil, false)
    for _, b in ipairs(h.binds) do
      truthy(b.kind == "function" or b.kind == "submap",
        string.format("%s/%s binds dispatcher kind '%s'", b.submap, b.source, b.kind))
    end
  end)

  it("uses only real-looking keysym names", function()
    local named = {
      escape = true, left = true, right = true, up = true, down = true,
      semicolon = true, catchall = true, space = true, period = true, comma = true,
      minus = true, slash = true, apostrophe = true, equal = true,
      bracketleft = true, bracketright = true, backslash = true, grave = true,
    }
    local h = setup(nil, false)
    for _, b in ipairs(h.binds) do
      if #b.key > 1 then
        truthy(named[b.key], string.format("suspicious key name '%s' in %s", b.key, b.submap))
      end
    end
  end)

  it("registers a window.active handler", function()
    local h = setup(nil, false)
    eq(#h.handlers["window.active"], 1)
  end)

  it("motions and line-select repeat when held; destructive edits do not", function()
    local h = setup(nil, false)
    for _, k in ipairs({ "h", "j", "k", "l", "w", "b", "e", "x", "left", "right", "up", "down" }) do
      truthy(h:find(NORMAL, k).opts.repeating, k .. " should repeat")
    end
    for _, k in ipairs({ "d", "c", "y", "p", "i", "a" }) do
      falsy(h:find(NORMAL, k).opts.repeating, k .. " must not repeat")
    end
  end)

  it("source contains nothing that can block the compositor", function()
    local src = read_source()
    for _, banned in ipairs({ "os.execute", "io.popen", "os.sleep", "io.read", "socket", "while true" }) do
      falsy(src:find(banned, 1, true), "hyprhelix.lua must not use " .. banned)
    end
  end)
end)

-------------------------------------------------------------------------------
describe("mode switching", function()
  it("toggle enters normal mode and leaves it again", function()
    local h = setup(nil, false)
    h:press("super+escape"); eq(h.current, NORMAL)
    h:press("super+escape"); eq(h.current, "global")
  end)

  it("honours a custom toggle key (and drops the default)", function()
    local h = setup({ toggle = "SUPER + E" }, false)
    truthy(h:find("global", "SUPER + E"))
    falsy(h:find("global", "SUPER + Escape"))
    h:press("super+e"); eq(h.current, NORMAL)
    h:press("super+e"); eq(h.current, "global")
  end)

  it("does nothing in the global submap (keys reach the app)", function()
    local h = setup(nil, false)
    eq(h:keys("l", "shift+q", "escape"), "PASSTHRU(l) PASSTHRU(shift+q) PASSTHRU(escape)")
  end)

  it("swallows unbound plain and Shift keys in normal mode", function()
    local h = setup()
    eq(h:keys("q", "shift+q", "f", "t", "slash", "backspace", "return", "tab", "shift+z"), "")
  end)

  it("lets Ctrl / Alt / Super combos through to the app", function()
    local h = setup()
    eq(h:keys("ctrl+c", "alt+x", "super+t"), "PASSTHRU(ctrl+c) PASSTHRU(alt+x) PASSTHRU(super+t)")
  end)

  it("window focus change leaves normal mode", function()
    local h = setup()
    h:emit("window.active")
    eq(h.current, "global")
  end)

  it("window focus change does not touch someone else's submap", function()
    local h = setup(nil, false)
    h.hl.define_submap("resize", function() end)
    h.current = "resize"
    h:emit("window.active")
    eq(h.current, "resize")
  end)

  it("focus change after leaving normal mode by hand is a no-op", function()
    local h = setup()
    h:press("super+escape")
    h.hl.define_submap("resize", function() end)
    h.current = "resize"
    h:emit("window.active")
    eq(h.current, "resize")
  end)

  it("entering normal mode again starts from a clean state", function()
    local h = setup()
    h:press("l")                    -- leaves a tracked selection and a head side
    h:press("super+escape")         -- leave
    h:press("super+escape"); h:clear()
    eq(h:keys("h"), "SHIFT+Left", "no stale collapse after re-entering")
  end)

  it("notify is off by default and announces both modes when on", function()
    local quiet = setup(nil, false)
    quiet:press("super+escape"); quiet:press("super+escape")
    eq(#quiet.execs, 0)

    local loud = setup({ notify = true }, false)
    loud:press("super+escape"); loud:press("super+escape")
    eq(#loud.execs, 2)
    truthy(loud.execs[1]:find("NORMAL", 1, true))
    truthy(loud.execs[2]:find("INSERT", 1, true))
    truthy(loud.execs[1]:find("notify-send", 1, true))
  end)
end)

-------------------------------------------------------------------------------
describe("motions", function()
  local cases = {
    { "h", "SHIFT+Left" }, { "l", "SHIFT+Right" }, { "j", "SHIFT+Down" }, { "k", "SHIFT+Up" },
    { "left", "SHIFT+Left" }, { "right", "SHIFT+Right" }, { "down", "SHIFT+Down" }, { "up", "SHIFT+Up" },
    { "w", "CTRL+SHIFT+Right" }, { "e", "CTRL+SHIFT+Right" }, { "b", "CTRL+SHIFT+Left" },
    { "shift+w", "CTRL+SHIFT+Right" }, { "shift+e", "CTRL+SHIFT+Right" }, { "shift+b", "CTRL+SHIFT+Left" },
  }
  for _, c in ipairs(cases) do
    it("'" .. c[1] .. "' sends " .. c[2], function()
      local h = setup()
      eq(h:keys(c[1]), c[2])
    end)
  end

  it("collapses toward the caret before the next motion (head tracking)", function()
    eq(setup():keys("l", "h"), "SHIFT+Right Right SHIFT+Left")
    eq(setup():keys("h", "l"), "SHIFT+Left Left SHIFT+Right")
    eq(setup():keys("j", "k"), "SHIFT+Down Right SHIFT+Up")
    eq(setup():keys("k", "j"), "SHIFT+Up Left SHIFT+Down")
    eq(setup():keys("w", "b"), "CTRL+SHIFT+Right Right CTRL+SHIFT+Left")
    eq(setup():keys("b", "w"), "CTRL+SHIFT+Left Left CTRL+SHIFT+Right")
  end)

  it("applies count prefixes", function()
    eq(setup():keys("3", "w"), rep("CTRL+SHIFT+Right", 3))
    eq(count(setup():keys("1", "2", "j"), "SHIFT+Down"), 12)
  end)

  it("consumes the count after one command", function()
    eq(setup():keys("3", "j", "j"), rep("SHIFT+Down", 3) .. " Right SHIFT+Down")
  end)

  it("caps counts at max_count", function()
    eq(count(setup():keys("9", "9", "9", "j"), "SHIFT+Down"), 100)
    eq(count(setup({ max_count = 5 }):keys("9", "j"), "SHIFT+Down"), 5)
  end)

  it("'0' is line start without a count and a digit with one", function()
    eq(setup():keys("0"), "SHIFT+Home")
    eq(count(setup():keys("1", "0", "j"), "SHIFT+Down"), 10)
  end)

  it("escape drops a pending count", function()
    eq(setup():keys("3", "escape", "j"), "SHIFT+Down")
  end)

  it("escape collapses the selection", function()
    eq(setup():keys("l", "escape"), "SHIFT+Right Right")
    eq(setup():keys("h", "escape"), "SHIFT+Left Left")
    eq(setup():keys("escape"), "", "nothing selected, nothing sent")
  end)
end)

-------------------------------------------------------------------------------
describe("goto (g prefix)", function()
  local cases = {
    { "h", "SHIFT+Home",      "gh" },
    { "s", "SHIFT+Home",      "gs" },
    { "l", "SHIFT+End",       "gl" },
    { "g", "CTRL+SHIFT+Home", "gg" },
    { "e", "CTRL+SHIFT+End",  "ge" },
  }
  for _, c in ipairs(cases) do
    it(c[3] .. " sends " .. c[2], function()
      local h = setup()
      eq(h:keys("g", c[1]), c[2])
      eq(h.current, NORMAL, "one-shot: back in normal mode")
    end)
  end

  it("'g' alone enters the goto submap", function()
    local h = setup()
    h:press("g")
    eq(h.current, GOTO)
  end)

  it("unknown key, Shift key or Escape swallow and return to normal", function()
    for _, k in ipairs({ "q", "shift+q", "escape" }) do
      local h = setup()
      eq(h:keys("g", k), "", k)
      eq(h.current, NORMAL, k)
    end
  end)

  it("a goto motion collapses the previous selection first", function()
    eq(setup():keys("l", "g", "l"), "SHIFT+Right Right SHIFT+End")
  end)
end)

-------------------------------------------------------------------------------
describe("pending counts", function()
  -- Commands that don't take a count must discard it, or "3d" then "j" would
  -- move three lines. "q" is an unmapped key: it cancels goto / replace submaps.
  local plain_commands = {
    "d", "y", "p", "shift+p", "shift+r", "shift+j", "shift+5", "semicolon", "v", "g", "r",
  }
  for _, cmd in ipairs(plain_commands) do
    it("'" .. cmd .. "' discards a pending count", function()
      local h = setup()
      h:press("3")
      h:press(cmd)
      if h.current ~= NORMAL then h:press("q") end
      eq(h.current, NORMAL)
      eq(count(h:keys("j"), "SHIFT+Down"), 1)
    end)
  end

  it("a goto motion discards a pending count too", function()
    eq(setup():keys("3", "g", "l", "j"), "SHIFT+End Right SHIFT+Down")
  end)

  it("count-taking commands still use it: x, u, U and motions", function()
    eq(count(setup():keys("4", "x"), "SHIFT+Down"), 4)
    eq(count(setup():keys("4", "u"), "CTRL+z"), 4)
    eq(count(setup():keys("4", "shift+u"), "CTRL+SHIFT+z"), 4)
    eq(count(setup():keys("4", "l"), "SHIFT+Right"), 4)
  end)
end)

-------------------------------------------------------------------------------
describe("extend (select) mode", function()
  it("keeps the anchor while extending", function()
    eq(setup():keys("v", "l", "l", "h"), "SHIFT+Right SHIFT+Right SHIFT+Left")
  end)

  it("v again returns to collapse-then-select behaviour", function()
    eq(setup():keys("v", "l", "v", "l"), "SHIFT+Right Right SHIFT+Right")
  end)

  it("escape leaves extend mode", function()
    eq(setup():keys("v", "l", "escape", "l"), "SHIFT+Right Right SHIFT+Right")
  end)
end)

-------------------------------------------------------------------------------
describe("line selection (x)", function()
  it("selects the line from its start", function()
    eq(setup():keys("x"), "Home SHIFT+Down")
  end)
  it("extends by another line on repeat", function()
    eq(setup():keys("x", "x"), "Home SHIFT+Down SHIFT+Down")
  end)
  it("applies counts", function()
    eq(setup():keys("3", "x"), "Home " .. rep("SHIFT+Down", 3))
  end)
  it("collapses a character selection before selecting the line", function()
    eq(setup():keys("l", "x"), "SHIFT+Right Right Home SHIFT+Down")
  end)
  it("a following motion collapses a linewise selection toward its end", function()
    eq(setup():keys("x", "h"), "Home SHIFT+Down Right SHIFT+Left")
  end)
end)

-------------------------------------------------------------------------------
describe("edits", function()
  it("d cuts, selecting one character first when nothing is selected", function()
    eq(setup():keys("d"), "SHIFT+Right CTRL+x")
  end)
  it("d cuts an existing selection as is", function()
    eq(setup():keys("w", "d"), "CTRL+SHIFT+Right CTRL+x")
  end)
  it("d clears selection state, so the next motion does not collapse", function()
    eq(setup():keys("d", "l"), "SHIFT+Right CTRL+x SHIFT+Right")
  end)
  it("d also leaves extend mode", function()
    eq(setup():keys("v", "l", "d", "l"), "SHIFT+Right CTRL+x SHIFT+Right")
  end)

  it("y copies and restores the caret when it had to select a char", function()
    eq(setup():keys("y"), "SHIFT+Right CTRL+c Left")
    eq(setup():keys("y", "l"), "SHIFT+Right CTRL+c Left SHIFT+Right")
  end)
  it("y keeps an existing selection", function()
    eq(setup():keys("w", "y"), "CTRL+SHIFT+Right CTRL+c")
    eq(setup():keys("w", "y", "l"), "CTRL+SHIFT+Right CTRL+c Right SHIFT+Right")
  end)

  it("p pastes after the selection / cursor", function()
    eq(setup():keys("p"), "Right CTRL+v")
    eq(setup():keys("w", "p"), "CTRL+SHIFT+Right Right CTRL+v")
  end)
  it("P pastes before the selection / cursor", function()
    eq(setup():keys("shift+p"), "CTRL+v")
    eq(setup():keys("w", "shift+p"), "CTRL+SHIFT+Right Left CTRL+v")
  end)
  it("R replaces the selection with the clipboard", function()
    eq(setup():keys("shift+r"), "SHIFT+Right CTRL+v")
    eq(setup():keys("w", "shift+r"), "CTRL+SHIFT+Right CTRL+v")
  end)

  it("u undoes (with counts) and U redoes", function()
    eq(setup():keys("u"), "CTRL+z")
    eq(setup():keys("3", "u"), rep("CTRL+z", 3))
    eq(setup():keys("shift+u"), "CTRL+SHIFT+z")
  end)
  it("redo is configurable", function()
    eq(setup({ redo = { mods = "CTRL", key = "y" } }):keys("shift+u"), "CTRL+y")
  end)

  it("% selects everything", function()
    eq(setup():keys("shift+5"), "CTRL+a")
    eq(setup():keys("shift+5", "d"), "CTRL+a CTRL+x")
  end)

  it("; collapses the selection and is a no-op with none", function()
    eq(setup():keys("l", "semicolon"), "SHIFT+Right Right")
    eq(setup():keys("h", "semicolon"), "SHIFT+Left Left")
    eq(setup():keys("semicolon"), "")
  end)

  it("J joins with the next line", function()
    eq(setup():keys("shift+j"), "End Delete space")
  end)
end)

-------------------------------------------------------------------------------
describe("entering insert mode", function()
  local cases = {
    { "c",       "SHIFT+Right CTRL+x" },
    { "i",       "" },
    { "a",       "Right" },
    { "shift+i", "Home" },
    { "shift+a", "End" },
    { "o",       "End Return" },
    { "shift+o", "Home Return Up" },
  }
  for _, c in ipairs(cases) do
    it("'" .. c[1] .. "' sends [" .. c[2] .. "] and leaves normal mode", function()
      local h = setup()
      eq(h:keys(c[1]), c[2])
      eq(h.current, "global")
    end)
  end

  it("c cuts an existing selection", function()
    eq(setup():keys("w", "c"), "CTRL+SHIFT+Right CTRL+x")
  end)

  it("i inserts at the start of a selection", function()
    eq(setup():keys("l", "i"), "SHIFT+Right Left")
  end)

  it("o and O use the configurable newline key", function()
    local nl = { mods = "SHIFT", key = "Return" }
    eq(setup({ newline = nl }):keys("o"), "End SHIFT+Return")
    eq(setup({ newline = nl }):keys("shift+o"), "Home SHIFT+Return Up")
  end)

  it("state is clean on re-entry after an insert-command", function()
    local h = setup()
    h:press("l"); h:press("a")      -- insert mode via 'a'
    h:press("super+escape"); h:clear()
    eq(h:keys("h"), "SHIFT+Left")
  end)
end)

-------------------------------------------------------------------------------
describe("replace (r prefix)", function()
  it("'r' enters the replace submap", function()
    local h = setup()
    h:press("r")
    eq(h.current, REPLACE)
  end)

  it("replaces one character and returns to normal mode", function()
    local h = setup()
    eq(h:keys("r", "x"), "SHIFT+Right x SHIFT+Left")
    eq(h.current, NORMAL)
  end)

  it("handles every letter, upper and lower case", function()
    for c in ("abcdefghijklmnopqrstuvwxyz"):gmatch(".") do
      eq(setup():keys("r", c), "SHIFT+Right " .. c .. " SHIFT+Left", "lower " .. c)
      eq(setup():keys("r", "shift+" .. c), "SHIFT+Right SHIFT+" .. c .. " SHIFT+Left", "upper " .. c)
    end
  end)

  it("handles digits", function()
    for c in ("0123456789"):gmatch(".") do
      eq(setup():keys("r", c), "SHIFT+Right " .. c .. " SHIFT+Left", c)
    end
  end)

  it("handles common punctuation by keysym name", function()
    for _, name in ipairs({ "space", "period", "comma", "minus", "slash", "semicolon",
                            "apostrophe", "equal", "bracketleft", "bracketright",
                            "backslash", "grave" }) do
      eq(setup():keys("r", name), "SHIFT+Right " .. name .. " SHIFT+Left", name)
    end
  end)

  it("does not add another selected char when a selection already exists", function()
    eq(setup():keys("w", "r", "x"), "CTRL+SHIFT+Right x SHIFT+Left")
  end)

  it("leaves a selection on the new character (caret on its left)", function()
    eq(setup():keys("r", "x", "l"), "SHIFT+Right x SHIFT+Left Left SHIFT+Right")
  end)

  it("escape or an unmapped key cancels without sending anything", function()
    for _, k in ipairs({ "escape", "shift+5", "shift+1" }) do
      local h = setup()
      eq(h:keys("r", k), "", k)
      eq(h.current, NORMAL, k)
    end
  end)
end)

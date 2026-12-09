-- ~/.config/hypr/hyprhelix.lua
--
-- HyprHelix: Helix-style normal mode for ANY text field, implemented as a Hyprland submap.
-- Requires Hyprland >= 0.55 (Lua config). Written to run on Lua 5.4 and 5.5.
--
-- How it works
--   * `toggle` (default SUPER+Escape) enters the "helix_normal" submap.
--   * In that submap every plain / Shift key is bound, so typing never reaches the
--     app. Keys are translated into ordinary editing shortcuts (Shift+Arrows,
--     Ctrl+X, ...) with hl.dsp.send_shortcut, so it works in any toolkit.
--   * Ctrl / Alt / Super combos are NOT swallowed, so app shortcuts and your
--     universal global binds still work.
--   * Hyprland cannot see inside the app, so it can't know where the caret or
--     selection really is. Selection state is tracked here; see "Limitations".
--
-- Usage (hyprland.lua):
--     require("hyprhelix").setup()
--     -- or: require("hyprhelix").setup({ toggle = "SUPER + E", notify = true })

local M = {}

local defaults = {
  toggle    = "SUPER + Escape",                      -- enter AND leave normal mode
  redo      = { mods = "CTRL + SHIFT", key = "z" },  -- use { mods = "CTRL", key = "y" } for apps that want it
  newline   = { mods = "", key = "Return" },         -- use mods = "SHIFT" for chat boxes that send on Enter
  max_count = 100,                                   -- cap for count prefixes like 50j
  notify    = false,                                 -- notify-send on mode change
}

local function merge(base, over)
  local out = {}
  for k, v in pairs(base) do out[k] = v end
  for k, v in pairs(over or {}) do out[k] = v end
  return out
end

function M.setup(opts)
  local cfg = merge(defaults, opts)

  local SUB = { normal = "helix_normal", go = "helix_goto", replace = "helix_replace" }

  ---------------------------------------------------------------------------
  -- State
  ---------------------------------------------------------------------------
  -- head: which end of the selection the caret is on. "R" = right end, "L" = left.
  local st = { active = false, count = 0, sel = false, head = "R", extend = false, linewise = false }

  local function reset_state()
    st.count, st.sel, st.head, st.extend, st.linewise = 0, false, "R", false, false
  end

  local function take_count()
    local n = st.count > 0 and st.count or 1
    st.count = 0
    return math.min(n, cfg.max_count)
  end

  -- Commands that don't use a count must discard a pending one, otherwise
  -- "3d" followed by "j" would move three lines.
  local function plain(fn)
    return function()
      st.count = 0
      fn()
    end
  end

  ---------------------------------------------------------------------------
  -- Primitives
  ---------------------------------------------------------------------------
  -- Always go through hl.dispatch() inside a function: the dispatcher object is
  -- then built at call time (hl.bind(..., hl.dsp.send_shortcut{multi-mod}) has
  -- been reported to fail with "key not found" on some builds).
  local function send(mods, key)
    hl.dispatch(hl.dsp.send_shortcut({ mods = mods, key = key }))
  end

  local function with_shift(mods)
    if mods == "" then return "SHIFT" end
    return mods .. " + SHIFT"
  end

  local function announce(text)
    if cfg.notify then
      hl.exec_cmd(string.format(
        "notify-send -t 700 -h string:x-canonical-private-synchronous:hyprhelix-mode 'HyprHelix: %s'", text))
    end
  end

  -- Collapse the (tracked) selection onto the caret end, like Helix does before a motion.
  local function collapse()
    if st.sel then send("", st.head == "R" and "Right" or "Left") end
    st.sel, st.linewise = false, false
  end

  -- Helix always has at least a 1-char selection; emulate that for d / c / y / R.
  local function ensure_sel()
    if not st.sel then
      send("SHIFT", "Right")
      st.sel, st.head = true, "R"
    end
  end

  ---------------------------------------------------------------------------
  -- Mode switching
  ---------------------------------------------------------------------------
  local function to_normal()
    reset_state()
    st.active = true
    hl.dispatch(hl.dsp.submap(SUB.normal))
    announce("NORMAL")
  end

  local function to_insert()
    reset_state()
    st.active = false
    hl.dispatch(hl.dsp.submap("reset"))
    announce("INSERT")
  end

  ---------------------------------------------------------------------------
  -- Motions (select-first, like Helix: the motion creates/extends a selection)
  ---------------------------------------------------------------------------
  local function move(head, mods, key, n)
    if not st.extend then collapse() end
    for _ = 1, n do send(with_shift(mods), key) end
    st.sel, st.head, st.linewise = true, head, false
  end

  local function select_line(n)
    if not (st.sel and st.linewise) then
      collapse()
      send("", "Home")
    end
    for _ = 1, n do send("SHIFT", "Down") end
    st.sel, st.head, st.linewise = true, "R", true
  end

  -- { head side after the move, base mods, key }
  local MOTIONS = {
    h = { "L", "",     "Left"  },
    l = { "R", "",     "Right" },
    j = { "R", "",     "Down"  },
    k = { "L", "",     "Up"    },
    w = { "R", "CTRL", "Right" },
    e = { "R", "CTRL", "Right" },
    b = { "L", "CTRL", "Left"  },
  }

  ---------------------------------------------------------------------------
  -- Edits
  ---------------------------------------------------------------------------
  local function cut()
    ensure_sel()
    send("CTRL", "x")
    st.sel, st.linewise, st.extend = false, false, false
  end

  local function copy()
    local had = st.sel
    ensure_sel()
    send("CTRL", "c")
    if not had then            -- we only selected a char to copy it; put the caret back
      send("", "Left")
      st.sel = false
    end
  end

  local function paste_after()
    send("", "Right")          -- caret to the end of the selection / past the char under cursor
    send("CTRL", "v")
    st.sel, st.linewise = false, false
  end

  local function paste_before()
    if st.sel then send("", "Left") end
    send("CTRL", "v")
    st.sel, st.linewise = false, false
  end

  local function newline()
    send(cfg.newline.mods, cfg.newline.key)
  end

  ---------------------------------------------------------------------------
  -- Submap: goto (g-prefix). Returns to normal after ONE key.
  ---------------------------------------------------------------------------
  hl.define_submap(SUB.go, SUB.normal, function()
    local function goto_key(name, head, mods, key)
      hl.bind(name, function() move(head, mods, key, 1) end)
    end
    goto_key("h", "L", "",     "Home")   -- gh: line start
    goto_key("s", "L", "",     "Home")   -- gs: first non-blank (approximated by Home)
    goto_key("l", "R", "",     "End")    -- gl: line end
    goto_key("g", "L", "CTRL", "Home")   -- gg: start of text
    goto_key("e", "R", "CTRL", "End")    -- ge: end of text
    hl.bind("escape",   function() end)
    hl.bind("catchall", function() end)
    hl.bind("SHIFT + catchall", function() end)
  end)

  ---------------------------------------------------------------------------
  -- Submap: replace (r-prefix). Next printable key replaces the selection.
  -- Hyprland binds can't report WHICH key hit a catchall, so each key is bound.
  -- (US layout names for punctuation; extend the table for your layout.)
  ---------------------------------------------------------------------------
  hl.define_submap(SUB.replace, SUB.normal, function()
    local function replace_with(mods, key)
      ensure_sel()
      send(mods, key)                    -- typing over a selection replaces it
      send("SHIFT", "Left")              -- re-select the new char, Helix-style
      st.sel, st.head, st.linewise = true, "L", false
    end

    for c in ("abcdefghijklmnopqrstuvwxyz"):gmatch(".") do
      hl.bind(c,              function() replace_with("", c) end)
      hl.bind("SHIFT + " .. c, function() replace_with("SHIFT", c) end)
    end
    for c in ("0123456789"):gmatch(".") do
      hl.bind(c, function() replace_with("", c) end)
    end
    for _, name in ipairs({ "space", "period", "comma", "minus", "slash", "semicolon",
                            "apostrophe", "equal", "bracketleft", "bracketright",
                            "backslash", "grave" }) do
      hl.bind(name, function() replace_with("", name) end)
    end
    hl.bind("escape",   function() end)
    hl.bind("catchall", function() end)
    hl.bind("SHIFT + catchall", function() end)
  end)

  ---------------------------------------------------------------------------
  -- Submap: normal
  ---------------------------------------------------------------------------
  hl.define_submap(SUB.normal, function()
    -- hjkl, w/b/e (W/B/E behave the same), arrows; hold-to-repeat enabled
    for name, m in pairs(MOTIONS) do
      local fire = function() move(m[1], m[2], m[3], take_count()) end
      hl.bind(name, fire, { repeating = true })
      if name == "w" or name == "e" or name == "b" then
        hl.bind("SHIFT + " .. name, fire, { repeating = true })
      end
    end
    local ARROWS = { left = MOTIONS.h, right = MOTIONS.l, up = MOTIONS.k, down = MOTIONS.j }
    for name, m in pairs(ARROWS) do
      hl.bind(name, function() move(m[1], m[2], m[3], take_count()) end, { repeating = true })
    end

    -- count prefix
    for digit = 1, 9 do
      hl.bind(tostring(digit), function()
        st.count = math.min(st.count * 10 + digit, cfg.max_count)
      end)
    end
    hl.bind("0", function()
      if st.count > 0 then st.count = st.count * 10
      else move("L", "", "Home", 1) end            -- convenience: bare 0 = line start
    end)

    hl.bind("g", plain(function() hl.dispatch(hl.dsp.submap(SUB.go)) end))
    hl.bind("r", plain(function() hl.dispatch(hl.dsp.submap(SUB.replace)) end))

    -- selection
    hl.bind("x", function() select_line(take_count()) end, { repeating = true })
    hl.bind("SHIFT + 5", plain(function()          -- %  (US layout) select all
      send("CTRL", "a"); st.sel, st.head, st.linewise = true, "R", false
    end))
    hl.bind("semicolon", plain(collapse))                       -- ;  collapse selection
    hl.bind("v", plain(function() st.extend = not st.extend end))  -- v  toggle extend ("select") mode
    hl.bind("escape", function()                                -- esc: collapse, drop count / extend
      collapse(); st.count, st.extend = 0, false
    end)

    -- edits
    hl.bind("d", plain(cut))
    hl.bind("y", plain(copy))
    hl.bind("p", plain(paste_after))
    hl.bind("SHIFT + p", plain(paste_before))
    hl.bind("SHIFT + r", plain(function()                       -- R  replace with clipboard
      ensure_sel(); send("CTRL", "v"); st.sel = false
    end))
    hl.bind("u", function() for _ = 1, take_count() do send("CTRL", "z") end; st.sel = false end)
    hl.bind("SHIFT + u", function()
      for _ = 1, take_count() do send(cfg.redo.mods, cfg.redo.key) end
      st.sel = false
    end)
    hl.bind("SHIFT + j", plain(function()          -- J  join with next line
      send("", "End"); send("", "Delete"); send("", "space")
      st.sel, st.linewise = false, false
    end))

    -- enter insert mode
    hl.bind("c", function() cut(); to_insert() end)
    hl.bind("i", function() if st.sel then send("", "Left") end; to_insert() end)
    hl.bind("a", function() send("", "Right"); to_insert() end)
    hl.bind("SHIFT + i", function() send("", "Home"); to_insert() end)
    hl.bind("SHIFT + a", function() send("", "End");  to_insert() end)
    hl.bind("o", function() send("", "End"); newline(); to_insert() end)
    hl.bind("SHIFT + o", function() send("", "Home"); newline(); send("", "Up"); to_insert() end)

    -- leave with the same key that entered
    hl.bind(cfg.toggle, to_insert)

    -- swallow everything else that would type text (plain and Shift-only keys).
    -- Ctrl/Alt/Super combos deliberately pass through to the app.
    hl.bind("catchall", function() end)
    hl.bind("SHIFT + catchall", function() end)
  end)

  ---------------------------------------------------------------------------
  -- Global entry point + safety net
  ---------------------------------------------------------------------------
  hl.bind(cfg.toggle, to_normal)

  -- Don't leave the user stuck in a submap that swallows typing when focus moves.
  hl.on("window.active", function()
    if st.active then to_insert() end
  end)
end

return M

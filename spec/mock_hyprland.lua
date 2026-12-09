-- spec/mock_hyprland.lua
--
-- A small in-memory model of the parts of Hyprland's Lua API (`hl.*`) that
-- hyprhelix.lua uses, plus the keybind rules that matter for correctness:
--
--   * a bind matches only when the modifier set is EXACTLY equal, so a plain
--     `catchall` does not see Shift+key (a `SHIFT + catchall` bind is needed);
--   * specific binds win over `catchall`;
--   * binds only fire in the submap they were defined in, unless they carry
--     `submap_universal = true`;
--   * `hl.define_submap(name, return_to, fn)` returns to `return_to` after any
--     bind in that submap fires;
--   * argument validation is strict (unknown modifiers / flags / submaps raise),
--     so typos fail in tests instead of silently in a compositor.
--
-- It is a test double, not a re-implementation of Hyprland. Keep it boring.

local Mock = {}

local MOD_ORDER = { "CTRL", "SHIFT", "ALT", "SUPER" }
local MOD_ALIASES = {
  ctrl = "CTRL", control = "CTRL", shift = "SHIFT", alt = "ALT",
  super = "SUPER", meta = "SUPER", mod4 = "SUPER", win = "SUPER",
}
local VALID_FLAGS = {
  locked = true, release = true, click = true, drag = true, long_press = true,
  repeating = true, non_consuming = true, mouse = true, transparent = true,
  ignore_mods = true, separate = true, description = true, bypass = true,
  submap_universal = true, device = true, devices = true, allow_input_capture = true,
}

local function fail(msg) error(msg, 0) end

local function canon_mods(set)
  local out = {}
  for _, m in ipairs(MOD_ORDER) do
    if set[m] then out[#out + 1] = m end
  end
  return table.concat(out, "+")
end

-- "CTRL + shift" -> "CTRL+SHIFT"
local function parse_mod_list(str, where)
  if str == nil or str == "" then return "" end
  if type(str) ~= "string" then fail(where .. ": mods must be a string") end
  local set = {}
  for part in str:gmatch("[^+%s]+") do
    local canon = MOD_ALIASES[part:lower()]
    if not canon then fail(where .. ": unknown modifier '" .. part .. "'") end
    set[canon] = true
  end
  return canon_mods(set)
end

-- "SUPER + SHIFT + Q" -> "SUPER+SHIFT", "q"
local function parse_keys(keys, where)
  if type(keys) ~= "string" or keys == "" then fail(where .. ": keys must be a non-empty string") end
  local parts = {}
  for p in keys:gmatch("[^+]+") do parts[#parts + 1] = p:match("^%s*(.-)%s*$") end
  local key = table.remove(parts)
  if not key or key == "" then fail(where .. ": no key in '" .. keys .. "'") end
  return parse_mod_list(table.concat(parts, "+"), where), key:lower()
end

function Mock.canon(keys)
  local mods, key = parse_keys(keys, "canon")
  return mods .. ":" .. key
end

function Mock.new()
  local self = {
    binds = {},       -- every registered bind, in order
    submaps = {},     -- name -> { name, ret }
    log = {},         -- what the "app" received / observable effects, in order
    execs = {},       -- hl.exec_cmd calls
    handlers = {},    -- event name -> list of callbacks
    current = "global",
    history = {},     -- submaps entered via dispatch, in order
  }
  local building = "global"
  local hl = { dsp = {} }
  self.hl = hl

  -- ---- dispatchers -----------------------------------------------------------
  function hl.dsp.send_shortcut(t)
    if type(t) ~= "table" then fail("send_shortcut: expected a table") end
    if type(t.key) ~= "string" or t.key == "" then fail("send_shortcut: key not found") end
    return { kind = "send", mods = parse_mod_list(t.mods, "send_shortcut"), key = t.key }
  end

  function hl.dsp.submap(name)
    if type(name) ~= "string" or name == "" then fail("submap: name must be a non-empty string") end
    return { kind = "submap", name = name }
  end

  function hl.dispatch(d)
    if type(d) ~= "table" or not d.kind then fail("hl.dispatch: not a dispatcher") end
    if d.kind == "send" then
      self.log[#self.log + 1] = (d.mods ~= "" and (d.mods .. "+") or "") .. d.key
    elseif d.kind == "submap" then
      if d.name ~= "reset" and not self.submaps[d.name] then
        fail("submap: unknown submap '" .. d.name .. "'")
      end
      self.current = (d.name == "reset") and "global" or d.name
      self.history[#self.history + 1] = self.current
    else
      fail("hl.dispatch: unsupported dispatcher kind '" .. tostring(d.kind) .. "'")
    end
  end

  function hl.exec_cmd(cmd)
    if type(cmd) ~= "string" then fail("exec_cmd: command must be a string") end
    self.execs[#self.execs + 1] = cmd
  end

  function hl.on(event, fn)
    if type(event) ~= "string" or type(fn) ~= "function" then fail("hl.on: (string, function) expected") end
    self.handlers[event] = self.handlers[event] or {}
    table.insert(self.handlers[event], fn)
  end

  -- ---- binds & submaps ---------------------------------------------------------
  function hl.bind(keys, action, opts)
    local mods, key = parse_keys(keys, "hl.bind")
    local kind
    if type(action) == "function" then
      kind = "function"
    elseif type(action) == "table" and action.kind then
      kind = action.kind
    else
      fail("hl.bind: dispatcher must be a function or an hl.dsp.* object")
    end
    opts = opts or {}
    if type(opts) ~= "table" then fail("hl.bind: flags must be a table") end
    for flag in pairs(opts) do
      if not VALID_FLAGS[flag] then fail("hl.bind: unknown flag '" .. tostring(flag) .. "'") end
    end
    self.binds[#self.binds + 1] = {
      submap = building, mods = mods, key = key, id = mods .. ":" .. key,
      action = action, kind = kind, opts = opts,
      universal = opts.submap_universal == true, source = keys,
    }
  end

  function hl.define_submap(name, a, b)
    local fn, ret = b, a
    if b == nil then fn, ret = a, nil end
    if type(name) ~= "string" or name == "" or name == "reset" then fail("define_submap: bad name") end
    if type(fn) ~= "function" then fail("define_submap: missing function") end
    if ret ~= nil and type(ret) ~= "string" then fail("define_submap: return target must be a string") end
    local previous = building
    building = name
    self.submaps[name] = { name = name, ret = ret }
    local ok, err = pcall(fn)
    building = previous
    if not ok then error(err, 0) end
  end

  -- ---- simulation helpers ------------------------------------------------------
  -- Press a key the way Hyprland would route it. `keys` uses bind syntax,
  -- e.g. "l", "shift+p", "SUPER + Escape".
  function self:press(keys)
    local mods, key = parse_keys(keys, "press")
    local from = self.current

    local function matching(k)
      local out = {}
      for _, b in ipairs(self.binds) do
        if (b.submap == from or b.universal) and b.mods == mods and b.key == k then
          out[#out + 1] = b
        end
      end
      return out
    end

    local hit = matching(key)
    if #hit == 0 then hit = matching("catchall") end

    local passthru = (#hit == 0)
    for _, b in ipairs(hit) do
      if b.opts.non_consuming then passthru = true end
      if b.kind == "function" then b.action() else hl.dispatch(b.action) end
    end
    if passthru then self.log[#self.log + 1] = "PASSTHRU(" .. keys .. ")" end

    local def = self.submaps[from]
    if #hit > 0 and def and def.ret and self.current == from then
      self.current = (def.ret == "reset") and "global" or def.ret
    end
  end

  -- Clear the log, press each key, return the log as one space-joined string.
  function self:keys(...)
    self.log = {}
    for _, k in ipairs({ ... }) do self:press(k) end
    return table.concat(self.log, " ")
  end

  function self:clear() self.log = {} end

  function self:emit(event, ...)
    for _, fn in ipairs(self.handlers[event] or {}) do fn(...) end
  end

  -- First bind registered for `keys` in `submap`, or nil.
  function self:find(submap, keys)
    local mods, key = parse_keys(keys, "find")
    for _, b in ipairs(self.binds) do
      if b.submap == submap and b.mods == mods and b.key == key then return b end
    end
  end

  function self:binds_in(submap)
    local out = {}
    for _, b in ipairs(self.binds) do
      if b.submap == submap then out[#out + 1] = b end
    end
    return out
  end

  return self
end

return Mock

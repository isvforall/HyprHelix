-- spec/runner.lua -- a tiny dependency-free test runner (describe / it / eq).
-- No LuaRocks, no busted: it runs on any Lua >= 5.4 with nothing installed,
-- which keeps CI trivial and lets us test against the newest Lua releases.

local T = { tests = {}, path = {} }

function describe(name, fn)
  T.path[#T.path + 1] = name
  fn()
  T.path[#T.path] = nil
end

function it(name, fn)
  T.tests[#T.tests + 1] = { name = table.concat(T.path, " > ") .. " > " .. name, fn = fn }
end

local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  if type(v) == "table" then
    local parts = {}
    for i, x in ipairs(v) do parts[i] = fmt(x) end
    return "{" .. table.concat(parts, ", ") .. "}"
  end
  return tostring(v)
end

local function deep_eq(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  if #a ~= #b then return false end
  for i = 1, #a do
    if not deep_eq(a[i], b[i]) then return false end
  end
  return true
end

function eq(got, want, label)
  if not deep_eq(got, want) then
    error(string.format("%sexpected %s\n          got      %s",
      label and (label .. ": ") or "", fmt(want), fmt(got)), 2)
  end
end

function truthy(v, label)
  if not v then error(label or "expected a truthy value", 2) end
end

function falsy(v, label)
  if v then error(label or "expected a falsy value", 2) end
end

function raises(fn, plain_pattern)
  local ok, err = pcall(fn)
  if ok then error("expected an error, but none was raised", 2) end
  if plain_pattern and not tostring(err):find(plain_pattern, 1, true) then
    error(string.format("expected error containing %q, got %q", plain_pattern, tostring(err)), 2)
  end
end

-- Space-joined repetition: rep("x", 3) -> "x x x"
function rep(s, n)
  local out = {}
  for i = 1, n do out[i] = s end
  return table.concat(out, " ")
end

-- How many times a plain substring occurs.
function count(haystack, needle)
  local n, from = 0, 1
  while true do
    local s, e = haystack:find(needle, from, true)
    if not s then return n end
    n, from = n + 1, e + 1
  end
end

function T.run(filter)
  io.write("Lua: ", _VERSION, "\n")
  local passed, failed, ran = 0, 0, 0
  for _, t in ipairs(T.tests) do
    if not filter or t.name:find(filter, 1, true) then
      ran = ran + 1
      local ok, err = pcall(t.fn)
      if ok then
        passed = passed + 1
        io.write(string.format("ok     %3d - %s\n", ran, t.name))
      else
        failed = failed + 1
        io.write(string.format("NOT OK %3d - %s\n        %s\n", ran, t.name, tostring(err)))
      end
    end
  end
  io.write(string.format("\n%d passed, %d failed, %d total\n", passed, failed, ran))
  if ran == 0 then
    io.write("error: no tests ran (bad filter?)\n")
    return false
  end
  return failed == 0
end

return T

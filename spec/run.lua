-- Usage:  lua spec/run.lua [name-filter]
-- Exits non-zero if any test fails (or if no tests ran).

local script = (arg and arg[0]) or "spec/run.lua"
local dir = script:match("^(.*)/[^/]*$") or "."
ROOT = dir .. "/.."
package.path = ROOT .. "/?.lua;" .. dir .. "/?.lua;" .. package.path

local T = require("runner")
dofile(dir .. "/mock_spec.lua")
dofile(dir .. "/hyprhelix_spec.lua")

os.exit(T.run(arg and arg[1]) and 0 or 1)

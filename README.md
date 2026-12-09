# HyprHelix

Helix-style **normal mode for any text field** on Hyprland, written as a Lua module
for the Lua config introduced in Hyprland 0.55.

## Install

Copy `hyprhelix.lua` next to your `hyprland.lua` (`~/.config/hypr/`), then:

```lua
require("hyprhelix").setup()
-- require("hyprhelix").setup({ toggle = "SUPER + E", notify = true })
```

`SUPER + Escape` enters normal mode; the same key leaves it. See the header of
`hyprhelix.lua` for how it works and its limitations. Options:

| option      | default                                  | meaning                                           |
|-------------|------------------------------------------|---------------------------------------------------|
| `toggle`    | `"SUPER + Escape"`                       | enter / leave normal mode                         |
| `redo`      | `{ mods = "CTRL + SHIFT", key = "z" }`   | what `U` sends                                    |
| `newline`   | `{ mods = "", key = "Return" }`          | what `o` / `O` send (use `SHIFT` for chat boxes)  |
| `max_count` | `100`                                    | cap for count prefixes such as `50j`              |
| `notify`    | `false`                                  | `notify-send` on mode change                      |

## Tests

No dependencies; any Lua >= 5.4:

```sh
make test                          # or: lua spec/run.lua
make test LUA=/path/to/lua5.5
make test-only FILTER="motions"    # run a subset by name
```

The suite runs against `spec/mock_hyprland.lua`, a small model of the `hl.*` API and of
Hyprland's keybind rules (exact-modifier matching, `catchall`, universal binds, submap
auto-return, strict argument validation). `spec/mock_spec.lua` tests the mock itself.

What the tests can't tell you is whether a real app reacts to the synthetic shortcuts the
way the model assumes (e.g. that `Right` collapses a selection). That needs a real session.

## CI

`.github/workflows/ci.yml` builds Lua 5.4.9 and 5.5.1 from pinned commits of the official
mirror and runs the suite on both. Actions are pinned by SHA; Dependabot keeps them fresh.
Require the **CI passed** check in branch protection.

# SLib

Shared library for Lua 5.4 Palworld mods running on UE4SS 4. **API 1.12**. Smart Utility uses this library on Palworld Steam for Windows 1.1 (build 27199634).

[Illustrated catalog, LuaLS setup and migration guide](docs/ADOPTION.md) · [Standalone mod](examples/SLibDemo/Scripts/main.lua) · [Measured costs](docs/ADOPTION.md#inventory-costs)

## Installation

Install one copy in `Mods/NativeMods/UE4SS/Mods/SLib` alongside the mods that use it. Keep the name `SLib`. The folder contains `enabled.txt`, `Scripts/main.lua`, and `Scripts/SLib/`. The framework starts without running any loops or modifying saves.

With the game closed, run `pwsh -File .\Deploy-Mod.ps1` from the repository. Use `-PalworldDir` to change the destination and `-Link` to create a junction for development. The script deploys the runtime files only.

## Using SLib in a Mod

Each mod loads the modules in its own Lua state. This preamble in `Scripts/main.lua` works regardless of startup order.

```lua
local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or "."
package.path = root .. "/../SLib/Scripts/?.lua;" .. package.path
local ok, version = pcall(require, "SLib.version")
if not ok or version.major ~= 1 then
    print("[Example] SLib 1.x required.\n")
    return
end
local ue = require("SLib.ue4ss_read")
local context = require("SLib.context")
```

| Module | Usage |
| --- | --- |
| `journal`, `i18n` | [Validated data files, interrupted writes, localized strings and numbers](docs/ADOPTION.md#data-and-localization). |
| `pal_controls`, `pal_status`, `pal_picker` | [Pal portraits, status, native previews and sortable lists](docs/CONTROLS.md#pal-controls). |
| `pals`, `hud`, `targets`, `shortcuts`, `input`, `gestures` | [InstanceId lookups, HUD ownership, tracking and input](docs/CONTROLS.md). |
| `session`, `item_transfer` | [Capture operation identities, stage a transfer and confirm by observation](docs/SESSIONS.md). |
| `context` | `get_context()` resolves the local host, the pawn, the containers, and their identities. `menu_open(ctx)` and `culture()` read game state. |
| `ue4ss_read` | Guarded reads, validity checks, addresses, and cursor coordinates. `viewport(layout, pc)` returns the DPI-adjusted size. `project(layout, pc, point, w, h)` filters out off-screen points. |
| `widgets`, `style`, `color` | UMG construction, deferred buttons, `style.window(ui, width, height)` with a fallback background, headers, labels, and sRGB conversion. `ui` provides `tree`, `panel`, and `pc`. Call `widgets.release(ui)` when tearing down the buttons. |
| `pal_ui` | Since version 1.1, reuses the gradient and headers from the Palbox and party screens, cards, portraits, favorites, and equipment headers. `character_slot` creates a preview for a species. The calling mod handles input and validates swaps. |
| `inventory_layout` | Finds the player page, checks equipment and Quick Stack visibility, and measures slot geometry and anchors near the native section. |
| `inventory` | Buttons bound to native slots, mouse hooks, drag validation, a transfer channel, and texture reads. Register one set of handlers per Lua state. Use `checked_pair` to reread both endpoints before submitting a transfer. |
| `inventory_view` | [Mount a section, handle gestures, and coordinate mods](docs/INVENTORY.md). Use one controller per Lua state. |
| `spheres`, `sphere_stock` | A catalog and an optional stock reader. `publish("Example.stock", ctx)` makes `Example/Scripts/Example/stock.lua` available. The module returns a function that reads the total for each type. `publish("Example.stock", nil)` withdraws that publication. |
| `darn_menu`, `hud_toast` | One-time import, registration by mod name, and settings restoration. `connect(root, log, name)` uses the mod's DarnToasts channel and fallback HUD. |

Call the engine on the GameThread. Defer actions from hooks and reread the context before every operation. An unavailable read cannot establish that a slot is empty. Mods exchange strings, counters, and booleans through [ModRef](https://docs.ue4ss.com/v4.0.0/lua-api/classes/mod.html). UObjects stay in their original Lua state.

Version 1.9 adds scoped session checks, deferred transfers and [stock contributions per container](docs/SESSIONS.md#sphere-stock). It retains the native inventory icon loading fix.

Version 1.8 adds [declarative slots and collapsible grids](docs/INVENTORY.md#declare-slots-and-a-collapsible-grid), a compact second position and reservation diagnostics. Existing 1.6 and 1.7 calls remain supported. Each Lua state can clear its own `set_busy` or `block_resize` flag independently. For a new integration, use `inventory.session(owner, ctx)` or the session provided by `inventory_view`. Coordination requires sequential calls on the GameThread. The stock reader selects one total for the active player.

To reuse the style of an open screen, set `ui.screen`, `ui.team`, and `ui.design` (with `width` and `height`), then set `ui.head = pal_ui.party_head(ui)`. Call `party_backdrop(ui)` in the Palbox and `party_header(ui, title)` on both screens. The models returned by `party_head` and `card_style` belong to the current screen. Read them again each time it opens and release the widgets when switching worlds.

Starting with version 1.4, call `inventory_layout.watch_page(wake)` once when the mod starts. Defer the mount requested by `wake(page)` to the next `EngineTick`. Recheck the session, then call `inventory_layout.find_page(ctx.pc, page)` to validate that page alone. Keep the periodic search without a second argument as a fallback, especially if the game shows a tab again without rebuilding it.

In version 1.6, `inventory_layout.target(ui, matcher)` accepts a role or a `matcher(role)` function to extend the drop area of compatible slots. The `spheres` catalog uses Palworld 1.1 capture powers.

Version 1.5 accepts an optional second callback, `watch_page(wake, setup)`. The Blueprint calls `setup(page)` once the slots are bound and before the cursor is enabled. Defer the visual mount to the next `ProcessEvent` so it appears in the first Slate render. Cancel any pending mount for the same page and keep user actions on the GameThread outside this callback. If `Setup` is unavailable, creation and `Construct` still report the page to `wake`. Inventory buttons reuse textures already in memory while the native icon load runs.

Starting with version 1.3, `inventory.lift_slot(model, slot)` picks up the entire stack with the native cursor. Call it on the GameThread after rechecking the slot and its contents. It rejects an empty slot or a cursor that is already holding something to prevent accidental transfers.

Starting with version 1.2, `pal_ui.equipment_section(ui, ref, title, button)` adds a section to the left of the `ref` equipment slot. Provide the inventory page in `ui.page`, its tree in `ui.tree`, and a button already bound to its item. The section reuses the adjacent row's structure and font. The consumer must remove the returned panel when the screen closes. If the structure is unknown, the function returns `nil` and the button remains available for a fallback display.

## Offline Development

Clone `Palworld-SLib` next to the consumer repositories or point `SLIB_ROOT` at this checkout. `native/palworld_1_0_5.hpp` retains strict checks for the original build. For Steam build 27199634, include `native/palworld_1_1.hpp` after validating the consumer's native addresses. Each module targets a single build.

The in-game test engine covers UEBridge, save reads, archives, and `Driver.menu_call`. See the [shared live test procedure](https://github.com/Scheigster/Palworld-Mods/blob/main/docs/LIVE_TESTS.md) and the `palworld_live` package in `Palworld-Mods/tools/live_test/`.

Tests require Python 3.12, pytest, and lupa. `python -m pytest -q tests` uses isolated Lua states. Consumer builds pin the SLib revision in their CI configuration.

## License

The mod uses the [Palworld Mod License 1.0](LICENSE).

Bundled [json.lua v0.1.2](https://github.com/rxi/json.lua/tree/v0.1.2) retains its own MIT notice.

## Offline quality checks

Use Python 3.12 and PowerShell 7.4.6 or newer on Windows or Linux x64. From a fresh clone run

```pwsh
python -m venv .venv-dev
./.venv-dev/Scripts/Activate.ps1
python -m pip install -r requirements-dev.txt
git config --local core.hooksPath .githooks
git hook run pre-commit
```

On Linux activate with `./.venv-dev/bin/Activate.ps1`. The workspace setup also installs the hooks.
The first check downloads verified StyLua, PSScriptAnalyzer, LuaLS and UE4SS types into ignored storage.
Run `python tools/check_commit.py` to reproduce CI against the index, including partial commits.
The hook checks formatting and diagnostics without editing files. CI also runs the test suites.
Each reviewed entry in `tools/luals-baseline.txt` or `tools/pssa-baseline.txt` permits one matching finding.
New occurrences and all errors block commits. Remove obsolete entries after fixes.

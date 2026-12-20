# Adopting SLib 1.11

## Illustrated catalog

[SLibDemo](../examples/SLibDemo/Scripts/main.lua) is a standalone UE4SS mod. With the game closed, install SLib 1.11 and copy the [SLibDemo folder](../examples/SLibDemo) alongside it under UE4SS Mods. Keep both folder names. Restart, open Inventory, click **Try +**, and pick a sphere. Click **Try -** to collapse. Remove SLibDemo with the game closed. It has no hotkey, save file, real item binding or dependency on another consumer.

| Reference | Preview slot | Contextual hint | Selected sample |
| --- | --- | --- | --- |
| ![Bag edge beside the weapon column](images/before.png) | ![Try plus and an empty sphere slot](images/folded.png) | ![Pick one above four choices](images/expanded.png) | ![Giga caption and yellow preview](images/after.png) |

These are matching 240 × 325 pixel crops from the live game. Open them at original size to inspect the compact labels. The hint uses the native section heading. It belongs to the grid, so folding the grid also removes the hint. The selection lives only on the current page. The example uses the existing section and button APIs, with no asset paths or Blueprint lookups.

| Need | Start here | Keep in your mod |
| --- | --- | --- |
| One slot and a folding grid | [inventory_view.declare](INVENTORY.md#declare-slots-and-a-collapsible-grid), up to nine choices | A unique owner, item keys, labels and click policy |
| Real items and native gestures | [inventory_view.new and inventory](INVENTORY.md) | Storage, transfer rules, owner checks and readback |
| A delayed command or stock count | [session, item_transfer, sphere_stock](SESSIONS.md) | Identity fields, confirmation predicate and provider scope |
| A portrait or searchable list | [pals, pal_controls, pal_status, pal_picker](CONTROLS.md#pal-controls) | Eligibility, ranking, sorting and localized labels |
| A world target or shortcut | [hud, targets, shortcuts](CONTROLS.md#hud) | Target choice and action semantics |
| Plain data or translated messages | [journal and i18n](#data-and-localization) | Schema, path, translations and fallback language |

## Compatibility and migration

The live reference is Palworld Steam for Windows 1.1 build 27199634, UE4SS 4.0.0, Lua 5.4. The exercise used a reserved solo copy. It does not certify co-op, remote clients, servers or other builds. An API minimum does not establish native binary compatibility.

| Consumer or feature | Minimum SLib 1.x | Upgrade |
| --- | --- | --- |
| Declared inventory sections | 1.8 | Keep existing row numbers, signatures and ownership. |
| Sphere Pouch and session or transfer APIs | 1.9 | No schema or native module changes for 1.11. Keep the matching lab binaries and pack on saves that use them. |
| Previous Smart Utilities, Pal controls and HUD | 1.10 | Existing APIs remain available. No change to bindings or gameplay. |
| Current Smart Utilities and SLibDemo | 1.11 | Install the library first. Update the startup guard, deployment guard and pinned CI checkout together. |
| Base Monitor and Pal Dumper | Independent | Their adapters can keep working independently. [The comparison probe](../tools/pal_consumers.lua) exercises the optional Pal readers. |

1. Close Palworld, back up the consumer directory and install **one** SLib beside the mods. Use the [startup check](../examples/SLibDemo/Scripts/main.lua) before loading a new module. SLib loads in the consumer's Lua state. Requiring a module schedules nothing.
2. Keep Smart Utilities data beside Scripts. Retain the original world and player keys, tool file names, schema and any backup. Replace local journal and codec imports with `SLib.journal`. Keep legacy pickaxe parsing and gameplay reconciliation in the consumer. No save conversion is required.
3. Replace the language column lookup with `i18n.catalog`. Keep the existing translation tables and substitute tool names and unbound hints in the consumer. DarnMenu already reads the culture. Use the same language for numbers.
4. Keep the existing inventory watcher and fallback policy if you have one. SLibDemo instead starts a 150 ms refresh only while a page is active. Its watcher relies on the page setup notification. A missed setup can delay the demo until the next opening. Use `idle()` between reads, change the signature when displayed content changes, and close the controller on teardown. Recheck session identity before deferred work.

## Data and localization

```lua
local journal = require("SLib.journal")
local i18n = require("SLib.i18n")
local t = i18n.catalog({ picked = { "Choix %s", "Picked %s" } }, { "fr", "en" }, "en")

local function valid(r)
    return r.version == 1 and type(r.choice) == "string" and r.choice ~= ""
end

local function select_sample(path, culture, choice)
    local ok, previous = pcall(journal.load, path, valid)
    if not ok then return nil, previous end
    if not previous or previous.choice ~= choice then
        if not journal.save(path, { version = 1, choice = choice }, valid, true) then
            return nil, "Write failed"
        end
    end
    return t(culture, "picked", choice)
end
```

- Use one writer per path. The validator must return true for a valid decoded record. A missing primary and backup mean no previous commit. An invalid or unreadable primary raises on load and blocks saving, even if an older backup exists. Never treat a read error as an empty inventory. `journal.read(path)` reads exactly one file for legacy import.
- A successful save validates the encoded round trip and the prior commit, writes and closes `.tmp`, moves the primary to `.bak`, then promotes the temporary file. Only a **missing** primary permits promotion of a validated backup. A temporary file alone is uncommitted. The last argument keeps the previous generation after a successful update. Remove the backup before deleting a primary intentionally. This protects the rename gap, with no multi-writer locking or power-loss durability guarantee.
- The limit is 1 MiB per JSON file. Use plain Lua tables of string keys or dense arrays, finite numbers, booleans and strings. Store stable IDs. Userdata, metatables, cycles, functions, mixed keys, sparse arrays, JSON null and duplicate object keys are rejected. Empty tables encode as arrays. The [MIT codec](../Scripts/SLib/json.lua) adapts [rxi/json.lua 0.1.2](https://github.com/rxi/json.lua/tree/v0.1.2) for Lua 5.4 integer precision and these journal constraints.
- Language codes use lower-case base names. `FR_ca` selects `fr`. The catalog tries the selected column, then the configured fallback on a missing entry or formatting error, then the key itself. Use Lua format strings and escape literal percent signs as `%%`. `i18n.decimal("fr-FR", 2.5)` returns `2,5`. The optional third argument sets decimal places. Other languages use a point.

## LuaLS

Set Lua 5.4 as the runtime and add the library's Scripts directory to the language server workspace. For sibling checkouts, merge these settings into your consumer's LuaLS configuration.

```json
{
  "runtime.version": "Lua 5.4",
  "runtime.path": ["?.lua", "Scripts/?.lua"],
  "workspace.library": ["../Palworld-SLib/Scripts"]
}
```

The annotations live with the implementations. Start with [SLib.Context](../Scripts/SLib/context.lua), [SLib.Panel and SLib.Sections](../Scripts/SLib/inventory_view.lua), [SLib.PickerPolicy](../Scripts/SLib/pal_picker.lua), [SLib.Pal](../Scripts/SLib/pals.lua), [SLib.Transfer](../Scripts/SLib/item_transfer.lua), [SLib.Validator](../Scripts/SLib/journal.lua) and [SLib.Translate](../Scripts/SLib/i18n.lua). Reflected engine members remain dynamic. Use UE4SS declarations for engine APIs. The optional [demo host declarations](../types/demo_host.lua) cover only the example's scheduler when no SDK is available. Keep them out of the deployed mod.

## Inventory costs

The [one-shot probe](../tools/inventory_cost.lua) uses the same [two-row consumer](../tools/inventory_demo.lua) in a dedicated UEBridge state with the demo mod absent. Follow the [shared live procedure](https://github.com/Scheigster/Palworld-Mods/blob/main/docs/LIVE_TESTS.md) and [vanilla UI procedure](https://github.com/Scheigster/Palworld-Mods/blob/main/docs/VANILLA_UI.md). On the GameThread pass a verified context and the absolute path of inventory_demo.lua to the loaded probe chunk. Run with the local inventory already visible. The probe temporarily counts three engine functions in that state, restores them and closes its panel. It reports iterations, StaticFindObject calls, StaticConstructObject calls, FindAllOf calls and elapsed milliseconds.

December 18, 2026. English, 2560 × 1440, viewport scale 1.333, Smart Utilities and Sphere Pouch installed. The reference page was the local controller's WBP_InventoryEquipment_C, CanvasPanel root, Canvas_EquipmentSlots, with a 76 × 76 Head slot under a SizeBox and a 28-unit header. The added VerticalBox copies the neighboring row and uses its parent transform.

| Probe phase | 1.10 static lookups | 1.11 static lookups | Constructions in either version | 1.10 → 1.11 elapsed |
| --- | ---: | ---: | ---: | --- |
| 10,000 inactive calls | 0 | 0 | 0 | 0 → 0–1 ms |
| 20 repeated setup notifications | 0 | 0 | 0 | 18 → 7–11 ms |
| 10 unchanged full polls | 0 | 0 | 0 | 7 → 6 ms |
| 5 warm close and remount cycles | 155 | 25 | 120 | 47 → 37–41 ms |

No phase required FindAllOf. The probe supplies the page and context. This measures the Lua mount path, excluding game menu creation, rendering and context lookup. One reference and two updated batches used os.clock with millisecond granularity. Treat counts as the reproducible result. The first instrumented 1.11 mount used 13 lookups, then five per warm mount. Only live UMG class references, the widget library and the small button class are reused. The active page passes one ownership and visibility check per repeated setup. Each new tree still gets fresh children.

The standalone run was separate. UMG clicks selected Giga, Hyper, Ultra and Mega. Folding left one demo slot. Closing released all demo claims. Reopening restored the folded state, with a different reservation order. Each row negotiates independently, so the preview and grid can occupy different columns. Quick Stack reduced the equipment canvas from 18 children to 11 and restored the folded layout on return. No physical input or co-op was exercised.

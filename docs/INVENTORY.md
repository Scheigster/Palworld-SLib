# Shared Inventory with SLib 1.8

Install one copy of SLib. Check that `version.major == 1` and `version.minor >= 8` before loading this API. Each mod runs in its own Lua state. Call the engine and update reservations on the GameThread.

## Declare Slots and a Collapsible Grid

The [independent demo](../tools/inventory_demo.lua) uses only public SLib calls. Run it from a separate Lua state with SLib on the module path. It creates no containers, transfers no items and records no save data. In a mod, replace the demo factory with the same `view.declare` call and a unique owner.

```lua
local context = require("SLib.context")
local demo = dofile(demo_path)
local panel = demo(function(key, ui) print("Selected " .. key) end)
local function refresh()
    local ctx = context.get_context()
    if not ctx or not ctx.pc.bShowMouseCursor then return panel.close() end
    panel.poll(ctx, false, refresh)
end
```

Call `refresh` from the mod's existing GameThread poll and `panel.close()` on map departure. Use one controller per Lua state. Each entry in `slots` specifies a distinct equipment `row`, a short `title`, a unique `key` and an `empty_icon` (Palworld static item ID). A slot with a `grid` toggles its contents on click. Give the grid its own row and title, and one to nine keyed items with empty icons. The grid occupies a single section, with up to three tiles per side. Folding releases its row. Quick Stack retires all sections. A button click is deferred out of ProcessEvent and checked against the live session and mounted cell before `activate(key, ui)` runs.

Omitting `read` creates a static preview with dimmed icons. For live content, supply `read(ui)` as below. Set a fresh `ui.state` with a static item ID for each occupied key and `false` for each confirmed empty key, including the toggle. Missing values hide the view. Change the signature whenever binding or content changes. These buttons select keys. For native item gestures, use the lower-level controller below. Validate live endpoints before any gameplay action.

```lua
local function read(ui)
    local snapshot, revision = read_inventory(ui.ctx)
    if not snapshot or not revision then return nil, "Inventory unavailable" end
    ui.state = snapshot
    return revision
end
```

## Display a Slot

This example displays a read-only slot supplied by the mod. `read_slot(ctx)` returns a valid native slot and a stable signature that changes when the container, slot, or contents change. `generation()` returns a Lua token already known to the mod. Renew it whenever the session or possession changes and return `nil` during transitions. Creation notifications should use the existing token without querying the engine to compute it.

```lua
local inventory = require("SLib.inventory")
local context = require("SLib.context")
local view = require("SLib.inventory_view")

local function attach(read_slot, generation)
    local panel = view.new({
        owner = "ExampleMod",
        rows = { 2 },
        read = function(ui)
            local slot, signature = read_slot(ui.ctx)
            if not slot or not signature then return nil, "Slot unavailable" end
            ui.state = { slot = slot }
            return signature
        end,
        draw = function(ui, row)
            local button = inventory.inventory_button(ui, function() return ui.state.slot end)
            view.cell(ui, { row = row, native = button, can_drag = false }, "Reserve")
        end,
    })

    local function refresh(page, setup)
        local ctx = context.get_context()
        if not ctx or not generation() then return panel.close() end
        if not setup and not ctx.pc.bShowMouseCursor then
            if page then return "pending" end
            return panel.close()
        end
        return panel.poll(ctx, false, refresh, page)
    end

    panel.watch(generation, refresh)
    return panel, refresh
end

return attach
```

- Create the controller once. The mod keeps its own loop. Call `refresh()` periodically even without a notification, and call `panel.close()` when leaving the map. Smart Utilities checks every 900 ms outside inventory and every 150 ms while it is open. It skips a full read when `panel.idle()` is sufficient.
- `watch` prioritizes `Setup` before the first render, even when the cursor is hidden. It defers mounting through `ProcessEvent` when available and through `EngineTick` otherwise. A `"pending"` response triggers one retry. Pass a third argument `defer(fn, setup)` to wrap `view.defer` in the mod's error handler.
- `inventory.inventory_button` lets the native slot finish loading its icon asynchronously. Leave an empty brush alone while loading. After a world reload, `StaticFindObject` can return a valid texture before its render resource exists. Assigning it to the brush at that point can crash Slate.
- `poll(ctx, busy, refresh, page, ...)` validates the local page. Without a candidate page, it looks for the visible tab. Extra arguments go to `read(ui, ...)`. Return a new `ui.state` table on every read so previous snapshots stay intact. If a read is unavailable, the view hides the slots. Quick Stack suspends the view, releases the rows, and cancels input.
- Rows 1 through 4 correspond to `Head`, `Body`, `Shield`, and `Glider`. The first requester keeps the normal position. The second uses a compact section between the bag and weapons. A third waits. Each full poll retries missing positions and moves a secondary section back when the primary becomes free. A press, drag or pending action delays repositioning. `ui.claimed[row]` indicates either position and `ui.columns[row]` is 1 or 2. Only the primary should capture QuickEquip. A native section inherits its parent's transform. On the fallback canvas, only the artwork scales, and the clickable area uses the measured size.
- If the native button is unavailable, use the optional fourth argument to `view.cell`, a `fallback(ui, cell)` function. Draw in `cell.art` at 92 × 92, attach the button to `cell.outer`, and return the button and its CanvasPanelSlot. `highlight(cell)` handles focus, `changed(ui, cell)` requests a redraw, and `mounted(ui, source)` supports diagnostics. Buttons created by `SLib.widgets.button` with the same `ui` are unregistered when the view is unmounted.

## Add Interactions

Pass the relevant callbacks to `view.new`. It uses the single set of `inventory.install_input` hooks in that Lua state. Call `panel.sample(pc)` at the input sampling rate on the GameThread. Forward Escape to `panel.cancel_drag()`. If needed, forward right-clicks consumed by the game to `panel.right_click(ui)` on the GameThread.

| Callback | Mod Contract |
| --- | --- |
| `free(ui)` | Confirm that the native cursor allows the action. Required for QuickEquip, removal, and outgoing drags. |
| `click(ui, cell)`, `quick(ui, widget)` | Return a function to run after the hook, or `nil` to ignore the input. Recheck the slot binding. QuickEquip is reserved for that press and restored on release, exit, or cancellation. |
| `pickup(ui, widget)` | Return a table describing the compatible source. Its `matcher` field contains a role or a predicate on `cell.role` for the extended drop area. SLib keeps the snapshot, button, and operation. |
| `drop(ui, role, drag)` | Validate the role and source of `drag.snapshot`. If there is no drag, check the native cursor. |
| `destination(ui, cell, snapshot, widget)` | For a `can_drag` slot, capture the target of the outgoing drag. Return a function that validates and submits the operation later, or `nil`. |
| `cell.remove` | A function taking no arguments for a right-click on an occupied slot. |

Selection callbacks must leave transfers to the mod. The mod decides compatibility, quantity, whether to move or swap, and how to confirm the operation with the server. The view cancels stale callbacks and restores buttons. Use a `ui` only while `panel.current(ui)` and `panel.live(ui)` both return true.

## Coordinate and Recheck

The view provides `ui.session`. Outside the view, create `local guard = inventory.session("ExampleMod.Storage", ctx)` once, with a stable and unique name. The context identifies the world, player, party container, controller, pawn, and Palbox. Replacing a session for the same owner invalidates its old callbacks. Call `guard:close()` at the end, including on error.

```lua
local function send(guard, ctx, a, b, identify, request)
    if not guard:begin() then return false end
    local ok, err = pcall(function()
        local from, to = inventory.checked_pair(ctx, a, b, identify)
        request(from, to)
    end)
    guard:finish()
    return ok, err
end
```

Here, `request` runs synchronously. For a deferred transfer, hold the reservation until readback or cancellation, and verify the ticket and session before each callback. Resolve the context and both live slots again. For each endpoint, provide `{slot=liveSlot, container=guid, index=i, count=n, id=expected}` with the expected values captured at the start. Obtain `guid` from `context.guid`. `identify(itemId)` must distinguish dynamic instances. An empty slot requires `count=0`, `id=nil`, a quantity read of zero, and `IsEmpty() == true`. Any mismatch raises an error. If the native manager is available, it must resolve the same two objects. Validate the mod's own rules before submitting and check the final identities afterward.

- `guard:gesture(true)` reserves an interaction and `guard:gesture(false)` cancels it. The view does this for captured presses, drags starting from its slots, and accepted drops. Mods can observe the same drag starting from the bag. Release the gesture before calling `begin()`.
- `guard:claim("Modifier")` and `guard:release("Modifier")` reserve another anchor by its shared name. `guard:block_resize(true)` protects the containers until `false` or `close()`. Check `inventory.resize_blocked(ctx)` before shrinking a container.
- Version 1.6 calls `set_busy(bool)` and `block_resize(bool)` remain global and independent per Lua state. Reads without a context aggregate all owners. Legacy writes do not signal the end of a session automatically. Release each guard explicitly.
- Only scalar values pass through ModRef. The registry uses sequential reads and writes on the GameThread. Its guarantees depend on mods following the protocol on that thread.
- `local withdraw = require("SLib.sphere_stock").publish("Example.stock", ctx)` publishes a total that includes the bag. The reader uses the most recent provider for the session. Withdrawing it reactivates the previous provider. For deferred cancellation, call `withdraw()` if available to withdraw that specific generation. The legacy `publish("Example.stock", nil)` form withdraws the module's current publication in its Lua state.

## Inspect Reservations

```lua
local d = inventory.diagnostics(ctx)
for _, c in ipairs(d.claims) do print(c.owner, c.resource) end
for _, r in ipairs(d.refusals) do
    print(r.owner, r.resource, r.reason, r.blocker, r.held)
end
```

Each call returns fresh Lua tables. Omit `ctx` for all sessions. The `scope` field identifies the session. Legacy owners such as `#2` have global scope `*`. Resources include `resize`, `gesture`, `busy` and `anchor:Head` through `anchor:Glider`. The suffix `:2` is reserved for the compact position. The view handles both positions. For manual placement, `guard:place("Head")` returns 1, 2 or nil. Release the corresponding name with `guard:release("Head")` or `guard:release("Head:2")`.

Refusals retain the last rejected acquisition per requester until its session closes or is replaced. An earlier refusal can coexist with a successful fallback or retry. Check current claims for live occupancy. `claim`, `begin` and `gesture` return false with a reason and, for contention, the blocking owner. The reasons are `occupied`, `running`, `dragging` and `stale`. Superseded sessions return `stale` without writing to the replacement's history. A read-only availability check leaves history intact.

All participating states must run on the GameThread and use distinct stable owner names. ModRef provides no atomic compare-and-swap. Off-thread mutations can lose updates. A mod bypassing SLib can still overlap a section or handle the same input. A consumer that stops polling must close its controller to release its claims.

## Unreal Objects and the Save Registry

`inventory.slot_referencer(existing)` creates or reuses a rooted transient ObjectReferencer. Keep one referencer per lifetime. Smart Utilities puts new WeaponLoadout slots in `ReferencedObjects`, checks each address, and clears the references after confirming evacuation or rollback. The referencer protects the objects from Unreal GC without registering any GUID with the save manager.

In Sphere Pouch at commit `9133555`, the empty standalone parent can be created without deserializing a pouch. The load hook marks `equipmentId` only for the first restored pouch. If the parent later loses its registration, `su_owner_ready` fails before `bindGrants` even if the objects are still valid. Simulating removal from the registry reproduces this sequence. The cause of the removal and the timing of Palworld's container collection remain undetermined. The native owner module must verify the collection cycle and whether the empty parent persists. SLib must treat missing storage as unavailable and leave recovery to the owner module.

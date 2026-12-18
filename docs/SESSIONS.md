# Sessions and item transfers in SLib 1.9

## Capture only the identities the operation needs

```lua
local sessions = require("SLib.session")
local scope = sessions.capture(ctx, "holder_id", "box_id")
if not scope then return end
later(400, function()
    local fresh = adapter.get_context()
    if pending ~= ticket or not scope:matches(fresh) then return end
    finish(fresh)
end)
```

Capture requires the world, player, controller ID, party container token, pawn ID and each named field. It copies scalar identities only. Read a fresh context on the GameThread and check the operation ticket separately to reject superseded callbacks even if the same pawn returns. Keep map transitions, menu state, inventory addresses, authority and domain checks in the consumer.

For a dismount, pass the previously verified rider ID as the second argument to `scope:matches(fresh, rider)`. This accepts only the captured pawn or that rider. Check the deployed Pal and actor again. Use `same_owner` only when deciding whether to rebind after possession changes. It ignores the pawn and keeps all other comparisons.

## One request per ticket

```lua
local moves = require("SLib.item_transfer")
local gate = moves.new(read)
local view = read()
local ticket = gate:prepare(view, "bag", 0, "box", 2, 4, valid_totals)
if ticket then
    ExecuteInGameThread(function()
        local moved, reason = gate:commit(ticket)
        report(moved, reason)
    end)
end
```

Keep one gate per operation stream. The reader returns a fresh snapshot and a send function. Snapshot `scope` identifies the owner, physical containers and any required page or cursor generation. Each area is a dense Lua array of stacks. Public indices start at zero. Supply the slot address, item ID, count and limit. An empty slot requires a confirmed zero count and no ID. Missing slots, changed addresses, unreadable counts and incompatible items invalidate the move. The amount is capped by destination space. An optional guard can check conservation across the entire inventory.

Cancel a prepared ticket with `gate:cancel(ticket)`. Dispatch rereads the snapshot and calls `send(from, to, n, swap)` at most once. The consumer must resolve both slots again and check permissions immediately before its native request. Use `stage(plan, validate)` for custom moves such as exchanging dynamic equipment. Supply frozen endpoints, amount `n` and a validator for both the original and expected final states. Preserve item-specific identity and contents in the validator.

For synchronous native results, `commit` combines `dispatch` and `confirm`. For delayed replication, call `dispatch` once and `confirm(ticket, more)` on subsequent GameThread turns. Only an unchanged pre-state with more attempts allowed yields `pending`. A changed session, a failed read or an inconclusive final check yields `uncertain` and locks the gate. Reconcile from authoritative state before starting another operation. A thrown callback can follow a successful move. Never retry a send.

`moves.observe(later, delays, read, matches, finish)` schedules only reads, returning a cancellation function. The scheduler resolves the owner for each attempt. A nil read aborts. The final callback gets the snapshot, owner, attempt and match result. Smart Utilities uses this for tools while retaining its journal, selection checks and diagnostics. Hold the inventory session claim through the last callback.

## Sphere stock

`sphere_stock.publish("Example.stock", ctx)` retains the historical total including Common. The latest matching total wins. Withdrawal restores the previous total. Its reader may additionally return a breakdown as a second result. An opaque total remains authoritative because its overlap is unknown.

`sphere_stock.publish("Reserve.stock", ctx, "containers")` publishes a reader returning only a breakdown. Key each part by the canonical container GUID (32 uppercase hex digits), including Common if the provider can operate alone. Return sparse maps of item IDs to nonnegative integer counts. Matching duplicate GUIDs contribute once. Conflicting readings, a breakdown inconsistent with its total, or a provider change during a read invalidate that read. With only container providers, the result covers the union they report.

As in earlier releases, errors thrown by a loaded provider reach its caller. Use a protected call and treat an error or nil result as unavailable stock. Keep the withdrawal closure for generation-safe cleanup. Reacquire `reader(ctx)` after changes. Only module names, session keys and generation IDs cross Lua states. Providers run in the reader's state and must verify the live owner. Use serialized GameThread callbacks for the cooperative registry.

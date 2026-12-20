# Pal controls, HUD and input in SLib 1.10

These modules are opt-in. Requiring them starts no timer and registers no hook. Run all UObject, UMG and shared-variable operations on the GameThread. Keep handles inside the current world and Lua state. Recheck the player, controller, pawn, container and intended IDs before acting on a delayed choice.

## Reading Pals

- `pals.inspect(container, index)` uses zero-based physical indices. A confirmed empty slot returns the slot and nil. An unavailable slot, ambiguous emptiness, invalid handle or missing InstanceId returns no slot. Never use a missing slot as a destination.
- `pals.read(handle, index)` returns a live summary with `stable_id` (InstanceId), handle, slot index, species ID, display name, level, rank, expedition and death flags. Localization, movement profiles, eligibility and ranking belong to the consumer. Passing true as the last optional argument to either reader also reads passives.
- `pals.find(container, hint, stable_id)` tries the hint first and checks handle identities after a sort. It returns slot, handle and actual index. The fallback is a linear identity scan without parameter reads. Use this for a preview, never as proof of uniqueness for a swap.
- `pals.details(entry, extract)` checks the current handle identity before calling `extract(parameter, handle)`. The first return value is forwarded. Nil means the entry or detail was unavailable. `pals.passives` returns the ordered, case-insensitively deduplicated IDs. An empty table is a successful read. `pals.vitals(entry)` returns normalized hp and food where available. Unknown values stay nil.

Read summaries on opening or changing a container. Filter first, then fetch the details needed for ranking. Reuse those rows for sorting and paging. During idle refresh, sample only the party or displayed workers. In a separate probe state, [pal_consumers.lua](../tools/pal_consumers.lua) compares Base Monitor workers and Pal Dumper exports to these readers. Supply the verified context as the chunk argument, with both mods' Scripts directories on package.path. This one-shot comparison intentionally runs the full export once. It returns counts only.

## Pal controls

Pass a view containing `pc`, `tree`, `panel`, `actions` and an optional `font_source`. Use the parent's local Slate units. Install `widgets.install()` once before creating buttons and call `widgets.release(view)` when retiring them. Clicks are deferred past ProcessEvent.

- `pal_controls.portrait(view, pal, x, y, size, selected, plus)` returns a native, species-only slot when available. It falls back to the species icon, then text or a plus. No second inventory slot is bound. Apply `locked`, `saddle`, `favorite(view, cell, index, x, y, size)` or `focus_frame` as needed. Keep the same cell table to replace a favorite. For bound native favorites the existing `pal_ui.favorite(slot, index)` remains available.
- `passive(view, id, x, y)` fits the native passive Blueprint into 138 × 21 units and returns false on failure. `hit_area(view, title, tooltip, x, y, width, height, click)` uses the CommonUI button's tooltip. `key_texture(caption)` and `keycap(view, x, center)` use a native key image when loaded. Supply caption, texture and key_width on the view for the text fallback.
- `pal_status.bar(view, source, x, y, width, height, food)` copies the neighbor's style and fill color. `update(bar, fraction)` hides an unknown reading and displays zero. `ring` and `tint_knockout` decorate deployed and unavailable portraits.

### Picker

Create a controller with `pal_picker.new(policy)`. The view supplies the parent canvas, menu, screen, header and last native party row (`head`, `last`), bounds (y, scale, center_y), language, current context, cells, busy flag and `current(view)`. Set `view.pick` to a new table with choices, page (1), column, ascending and passives. Each choice has a pal summary. The consumer may add its own fields.

| Policy callback | Contract |
| --- | --- |
| text(lang, key, ...) | Localize close, search, level, none, box_pick, box_stats, box_passives, box_no_passives, box_sort, box_name and metric labels. |
| columns(pick) | Two ordered {key, label} descriptors. Each row has numeric values under those keys and normalized values under key .. "_fraction". |
| search(rows, query), sort(rows, column, ascending) | Return the filtered list and sort the supplied list in place, respectively. The consumer chooses eligible rows and tie breakers. |
| action(view, pick, row) | Return tooltip and click callback. Omit the callback to disable selection. Revalidate the chosen InstanceId at execution. |
| get_context(), party_preview(ctx, pal), box_preview(ctx, index, id) | Resolve fresh context and native slot/handle pairs. The box preview may return a corrected index. |
| origin(cell, pick), optional icon(panel, pick, x, y, tint) | Identify the button to refocus and optionally draw the title icon. |

Call `draw(view, refresh)` when mounting, `align(view)` after a layout change, `update(view)` for query changes and `hover(view, optionalPartyCell)` for focus, details and cancel routing. `refresh(view)` rebuilds the host after close. Before replacing the parent call `release(view)`, release host buttons and remove the parent. The controller releases result buttons and clears only its own preview. The host owns the popup and header buttons.

## HUD

- `hud.interactions():anchor(pc, target)` resolves the local indicator. Reuse the resolver. A matching actor address returns the native vertical box and true. Otherwise use the returned HUD canvas, false and optional competing panel with `hud.avoid_interaction(panel, x, y, width, height, limit)`. Project only once.
- `hud.gauges(canvas, layout, pc)` reads both displayed maps and returns visible, projected candidates with actor, gauge, location (loc), boss, friendly and reticle offset. Choose a candidate in the mod. Compare both actor and gauge on every native update. Hide immediately on loss. Children inherit the gauge's transform. `hud.party(pc)`, `hud.weapons(pc, cached, containerAddress)` and `hud.mount(pc)` locate the local player's native widgets. Recheck ownership and attachment after travel.
- Use `hud.claim(parent, region)` before displaying a fixed overlay. The shared conventions are `party` on the party gauge, `weapons` on the weapon panel, `gauge` on either target gauge and `reticle` on the local HUD root. A refused claim returns nil. Hide and retry later. Native vertical lists already allocate separate rows.
- `hud.hide(row)` returns a counted opacity request. Call `request:refresh()` on native updates. A new nonzero native opacity supersedes the old one. The final release restores it only if the override is still active. Native visibility is never forced. Release each claim and request with `:release()` on hide, replacement and teardown, even if its UObject is invalid. Coordination requires cooperating mods and serialized GameThread calls.

## Input and target tracking

`shortcuts.resolve(cfg, actions)` fills linked keys, physical UE4SS keys, hotkeys, bindings and hints. Provide master_key, optional custom_master and mode_/key_ fields per action ID. Modes are off, custom and master (requires a linked action name). Custom values accept {key, modifiers}. Duplicate chords return nil, reason and a display-only draft. `conflicts(lang, cfg, native)` prioritizes duplicate peers over sorted native action names. Build the native map with `each_binding(record)`, including French number-row aliases. `caption` formats native keys. Use the top row for compact defaults.

`bind(spec, callback)` registers a physical key and optional modifiers. Marshal to the GameThread before checking `blocked(ctx, menu_open)` or calling the engine. `sample(pc, master, linked, tracking, reserved, digitCount)` returns down and a linked action, true for a competing chord, or false for no chord. A missing down reading cancels tracking. Combine physical and Unreal observations once per press. `arm(press, pending, holdMs, later, hold)` records a second tap and schedules an optional hold. Set allowed on entry and mark competing presses used. The hold callback must check the same press and session and return true when consumed. `release(press)` reports single or double once. Use `defer_tap(ticket, ms, later, take, single)` to run a pending single only if take still owns that ticket.

`targets.new(policy)` tracks a direct hit with `update(now, hit)` or ranks observations with `select(now, items, invalidById, evaluate)`. Times are monotonic seconds. Supply same(old, item), grace, delay and challenge(current, best) as needed. The evaluator returns a fresh scored candidate with an id or nil. Grace observations cannot be actionable. `suppress(id, now, duration)` expires on time or a different hit. Call `reset()` when leaving the session. The consumer decides line of sight, range, tool type, mount and sphere selection.

## Controller input (SLib 1.12)

On the GameThread, read `input.gamepad(pc)` for the local player's CommonUI mode. Recheck even when an actor stays selected. Treat nil as unavailable. `input.dash_hold()` returns the controller sprint setting, independently of the keyboard setting.

`input.bind(icon, action)` configures a native player key guide. To alternate between a custom keycap and that guide, retain the result of `input.keycap(pc, canvas, text, plate, icon, action, x, y, size)` for the lifetime of the canvas. Pass nil for the action to show the custom key again. A missing native glyph leaves the text visible. `input.stick_texture(pc)` resolves the left stick click from the local gauge's controller family.

`gestures.button{tap=180, click=300, gap=300, hold=350}` creates a pure Lua sampler. Call it with `input.frame_ms(pc)`, the button state from `shortcuts.held` and `input.both_edges(pc, key)` for a native FKey. It returns the gesture (`tap`, `double`, `hold` or nil) and a pending timestamp while tracking. Durations are inclusive in milliseconds. Use a fresh sampler after a menu, setting or session change and wait for neutral before arming.

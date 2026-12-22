local adapter = require("SLib.inventory")
local layout = require("SLib.inventory_layout")
local widgets = require("SLib.widgets")
local valid, safe, address = widgets.valid, widgets.safe, widgets.address
local input = {}

local function release(ui)
    if ui.reserved then
        ui.reserved = nil
        ui.session:gesture(false)
    end
end

local function reserve(ui)
    if ui.reserved or not ui.session:gesture(true) then
        return false
    end
    ui.reserved = true
    return true
end

local function restore_equip(ui)
    local press = ui.quick
    ui.quick = nil
    if press and valid(press.button) then
        pcall(function()
            press.button.IsEnableQuickEquip = true
        end)
    end
    if press then
        release(ui)
    end
    return press
end

function input.reset(ui)
    restore_equip(ui)
    release(ui)
    ui.pending = nil
    ui.drag, ui.dragging, ui.receiving, ui.cancel_drag = nil, false, false, true
end

local function native_cell(ui, widget)
    local id = address(widget)
    if not id then
        return
    end
    for _, c in ipairs(ui.cells) do
        if c.native and c.button_id == id then
            return c
        end
    end
end

local function receiving(ui, enabled)
    if ui.receiving == enabled then
        return
    end
    ui.receiving = enabled
    for _, c in ipairs(ui.cells) do
        if c.can_drag and valid(c.native) then
            pcall(function()
                c.native.IsEnableDragDrop = not enabled
            end)
        end
    end
end

function input.bind(view, options)
    local function ready(ui)
        return ui and not ui.busy and view.current(ui) and ui.session:available()
    end

    local function cancel(ui)
        ui.drag, ui.cancel_drag, ui.pending = nil, true, nil
        restore_equip(ui)
        release(ui)
        receiving(ui, false)
    end

    function view.cancel_drag()
        local ui = view.active_page()
        if not ui then
            return
        end
        -- Key bindings may run outside the GameThread. Invalidate the Lua
        -- ticket immediately, restore native button properties on the next tick.
        ui.drag, ui.cancel_drag, ui.pending = nil, true, nil
        ExecuteInGameThread(function()
            if view.active_page() == ui and ui.cancel_drag then
                cancel(ui)
            end
        end)
    end

    local function defer(ui, cell, fn)
        local ticket = {}
        ui.pending = ticket
        ExecuteInGameThread(function()
            if ui.pending ~= ticket then
                return
            end
            ui.pending = nil
            release(ui)
            if not ready(ui) or not view.live(ui) or (cell and ui.by_row[cell.row] ~= cell) then
                return cancel(ui)
            end
            fn()
        end)
    end

    local function begin_drag(ui, widget, operation)
        if not ready(ui) or not ui.state or not options.drop then
            return
        end
        local c = native_cell(ui, widget)
        if c then
            -- A native payload would let OnDrop click both endpoints.
            if
                not adapter.prepare_inventory_drag(operation, widget, c.panel)
                or not c.can_drag
                or not options.destination
                or not options.free(ui)
                or not reserve(ui)
            then
                return
            end
            ui.drag = { outgoing = c, sender = c.button_id, operation = address(operation), snapshot = ui.state }
        elseif options.pickup then
            local drag = options.pickup(ui, widget)
            if drag then
                drag.sender, drag.snapshot, drag.operation = address(widget), ui.state, address(operation)
                ui.drag = drag
            end
        end
    end

    local function drag_target(ui, drag)
        return layout.target(ui, drag and drag.matcher)
    end

    local function start_native(widget, _, operation)
        local ui = view.active_page()
        if not ui or not view.current(ui) then
            return
        end
        cancel(ui)
        if not ready(ui) then
            local c = native_cell(ui, widget)
            if c then
                adapter.prepare_inventory_drag(operation, widget, c.panel)
            end
            return
        end
        ui.cancel_drag = false
        receiving(ui, true)
        begin_drag(ui, widget, operation)
    end

    -- Slate can cancel an unhandled operation and report the mouse release
    -- before the queued game-thread edit runs. Freeze the first target only.
    local function defer_drop(ui, drag, c, submit)
        if
            not c
            or not ready(ui)
            or ui.cancel_drag
            or adapter.cancelled_drag(ui.pc)
            or (not drag.outgoing and not reserve(ui))
        then
            return cancel(ui)
        end
        drag.released = true
        defer(ui, c, function()
            if ui.drag ~= drag then
                return
            end
            ui.drag = nil
            if ui.cancel_drag or adapter.cancelled_drag(ui.pc) then
                return
            end
            if submit then
                if options.free(ui) then
                    submit()
                end
            else
                options.drop(ui, c.role, drag)
            end
        end)
    end

    local function native_drop(widget, _, operation)
        local ui = view.active_page()
        if not ui then
            return
        end
        receiving(ui, false)
        local drag = ui.drag
        if not drag or drag.released then
            return
        end
        if not valid(operation) or (drag.operation and drag.operation ~= address(operation)) then
            return cancel(ui)
        end
        local payload = adapter.inventory_payload(operation)
        if not drag.outgoing then
            local target = native_cell(ui, widget)
            if not payload or payload ~= drag.sender then
                return cancel(ui)
            end
            if target then
                defer_drop(ui, drag, target)
            end
            return
        end
        local c, state = drag.outgoing, drag.snapshot
        if not payload or payload ~= address(c.panel) then
            return cancel(ui)
        end
        local submit = options.destination(ui, c, state, widget)
        if submit then
            defer_drop(ui, drag, c, submit)
        else
            cancel(ui)
        end
    end

    -- Custom cells decline vanilla drops so the source receives cancellation
    -- even when Slate consumes the controller's mouse release.
    local function finish_native(widget)
        local ui = view.active_page()
        if not ui then
            return
        end
        receiving(ui, false)
        if not ui.drag or ui.drag.sender ~= address(widget) or ui.drag.released then
            return
        end
        local drag = ui.drag
        if drag.outgoing then
            return cancel(ui)
        end
        local c = drag_target(ui, drag)
        defer_drop(ui, drag, c)
    end

    function view.right_click(ui, _, cell)
        if not ready(ui) or ui.quick or not ui.state or not valid(ui.pc) then
            return
        end
        if cell and ui.by_row[cell.row] ~= cell then
            return
        end
        if ui.drag or ui.dragging then
            return cancel(ui)
        end
        local c = cell or layout.target(ui)
        if c and c.remove and options.free(ui) and view.live(ui) then
            c.remove()
        end
    end

    local function click(widget)
        local ui = view.active_page()
        if not ready(ui) or ui.drag or ui.dragging or not options.click then
            return
        end
        local c = native_cell(ui, widget)
        local submit = c and options.click(ui, c)
        if submit and reserve(ui) then
            defer(ui, c, function()
                if not ui.drag and not ui.dragging then
                    submit()
                end
            end)
        end
    end

    -- The vanilla button reads IsEnableQuickEquip in OnMouseButtonUp. Reserve
    -- just this right press, before the game can send a competing equip request.
    local function reserve_equip(ui, widget, id)
        if ui.drag or ui.dragging or ui.pending or not ui.signature or not options.quick then
            return
        end
        if
            not view.current(ui)
            or address(safe(function()
                return ui.page.CurrentSlot
            end)) ~= id
        then
            return
        end
        if ui.quick and ui.quick.id == id then
            return
        end
        restore_equip(ui)
        if safe(function()
            return widget.IsEnableQuickEquip
        end) ~= true then
            return
        end
        local submit = options.quick(ui, widget)
        if not submit or not reserve(ui) then
            return
        end
        if pcall(function()
            widget.IsEnableQuickEquip = false
        end) then
            ui.quick = { id = id, button = widget, submit = submit }
        else
            release(ui)
        end
    end

    local function release_mouse(widget, event)
        local ui = view.active_page()
        if not ui or not ui.quick or not adapter.right_button_event(event) then
            return
        end
        local press = restore_equip(ui)
        if press.id ~= address(widget) or not ready(ui) or not reserve(ui) then
            return
        end
        defer(ui, nil, function()
            if not ui.drag and not ui.dragging and options.free(ui) then
                press.submit()
            end
        end)
    end

    local function leave_button(widget)
        local ui = view.active_page()
        if ui and ui.quick and ui.quick.id == address(widget) then
            restore_equip(ui)
        end
    end

    local function preview_mouse(widget, event)
        local ui = view.active_page()
        if not ui or ui.busy then
            return
        end
        local id = address(widget)
        if not id then
            return
        end
        for _, c in ipairs(ui.cells) do
            if id == c.button_id or id == c.inner_id then
                if adapter.right_button_event(event) and ready(ui) then
                    defer(ui, c, function()
                        view.right_click(ui, "UMG", c)
                    end)
                end
                return
            end
        end
        if adapter.right_button_event(event) and ready(ui) then
            reserve_equip(ui, widget, id)
        end
    end

    function view.sample(pc)
        local ui = view.active_page()
        if not ui or ui.suspended then
            return
        end
        local down = adapter.right_click(pc)
        local left, released = adapter.left_mouse(pc)
        local dragging = valid(ui.widget_lib)
            and safe(function()
                return ui.widget_lib:IsDragDropping()
            end)
        local ended = ui.dragging and dragging == false
        if ended then
            receiving(ui, false)
        end
        if (dragging and not ui.dragging) or (left and not ui.left) then
            ui.cancel_drag = false
            if not ui.drag then
                local op = dragging
                    and safe(function()
                        return ui.widget_lib:GetDragDroppingContent()
                    end)
                local payload = valid(op) and safe(function()
                    return op.Payload
                end)
                begin_drag(ui, payload, op)
            end
        end
        if ui.drag and adapter.cancelled_drag(pc) then
            cancel(ui)
        end
        ui.dragging = dragging
        local dropping = ended or (left == false and (ui.left or (released and not ui.released)))
        ui.left, ui.released = left, released
        local clicked = down and not ui.right
        ui.right = down
        if not clicked and not dropping then
            return
        end
        local drag = ui.drag
        if dropping and drag and drag.released then
            return
        end
        if dropping then
            ui.drag = nil
            if drag then
                release(ui)
            end
        end
        if not ready(ui) then
            return
        end
        if dropping then
            if drag and drag.outgoing then
                return
            end
            if ui.cancel_drag or adapter.cancelled_drag(pc) then
                return
            end
            local c = drag_target(ui, drag)
            if c and options.drop and view.live(ui) then
                return options.drop(ui, c.role, drag)
            end
            return
        end
        view.right_click(ui)
    end

    local function panel_changed(sender)
        local ui = view.active_page()
        if not ui or not valid(sender) or address(sender) ~= address(ui.page) then
            return
        end
        ui.pending = nil
        ExecuteInGameThread(function()
            if view.active_page() == ui then
                cancel(ui)
                ui.refresh()
            end
        end)
    end

    return {
        start = start_native,
        drop = native_drop,
        finish = finish_native,
        preview = preview_mouse,
        click = click,
        release = release_mouse,
        leave = leave_button,
        panel_changed = panel_changed,
    }
end

return input

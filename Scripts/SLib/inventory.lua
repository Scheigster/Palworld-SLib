local ue = require("SLib.ue4ss_read")
local safe, is_valid, unwrap = ue.safe, ue.valid, ue.unwrap
local context = require("SLib.context")
local to_text, guid_to_string = context.to_text, context.guid
local adapter = {}

-- The native widget can finish the lift before the next game-thread poll.
-- Resolve its actual slot while the drag operation still owns the payload.
function adapter.inventory_slot(widget)
    if not is_valid(widget) then
        return
    end
    local slot = safe(function()
        local inner = widget.MyItemSlotWidget
        if is_valid(inner) then
            return inner.targetSlot
        end
    end)
    if not is_valid(slot) then
        slot = safe(function()
            local out = {}
            local result = widget:GetTargetSlot(out)
            return out.targetSlot or out.TargetSlot or result
        end)
    end
    if is_valid(slot) then
        return slot
    end
    return widget
end

local item_widgets = "/Game/Pal/Blueprint/UI/Thumbnails/Item/"
local slot_class = item_widgets .. "WBP_PalInGameMenuItemSlotButton.WBP_PalInGameMenuItemSlotButton_C"
local slot_button = item_widgets .. "Base/WBP_PalItemSlotButtonBase.WBP_PalItemSlotButtonBase_C:"

-- Setup binds the icon, weight, durability events and common HUD info window
-- to the very same UPalItemSlot, including a tool on loan to the loadout.
function adapter.inventory_button(ui, resolve)
    if not is_valid(ui.widget_lib) or not is_valid(ui.pc) then
        return
    end
    return safe(function()
        local cls = StaticFindObject(slot_class)
        if not is_valid(cls) then
            return
        end
        local btn = ui.widget_lib:Create(ui.pc, cls, ui.pc)
        if not is_valid(btn) or not is_valid(btn.MyItemSlotWidget) then
            return
        end
        local slot = resolve()
        if not is_valid(slot) then
            return
        end
        btn.IsEnableQuickEquip, btn.IsUsableSlot, btn.IsEnableDragDrop = false, false, false
        btn.bShouldDisplayItemInfo = true
        -- Let Setup finish the icon load. StaticFindObject can see a texture
        -- before Slate can safely read its render resource.
        btn:Setup(slot)
        local bound = btn.MyItemSlotWidget.targetSlot
        if is_valid(bound) and bound:GetAddress() == slot:GetAddress() then
            return btn
        end
    end)
end

local input_installed = false
function adapter.install_input(handlers, report_error)
    report_error = report_error or function(fmt, ...)
        print("[SLib] " .. fmt:format(...) .. "\n")
    end
    if input_installed then
        return
    end
    input_installed = true
    local function install(path, callback)
        local ok, err = pcall(RegisterHook, path, function(self, _, event, operation)
            local success, issue = pcall(callback, unwrap(self), event, unwrap(operation))
            if not success then
                report_error("Inventory input: %s", tostring(issue))
            end
        end)
        if not ok then
            report_error("Inventory hook %s: %s", path, tostring(err))
        end
    end
    -- OnDragCancelled is a delegate of UDragDropOperation. The source binds
    -- its exported Blueprint function to that delegate in OnDragDetected.
    install(slot_button .. "OnDragDetected", handlers.start)
    install(slot_button .. "OnDrop", handlers.drop)
    install(slot_button .. "OnDropCanceled_Internal", handlers.finish)
    install(slot_button .. "OnClicked_Internal", handlers.click)
    install(slot_button .. "OnPreviewMouseButtonDown", handlers.preview)
    install(slot_button .. "OnMouseButtonUp", handlers.release)
    install(slot_button .. "OnUnhovered_Internal", handlers.leave)
    install("/Script/UMG.UserWidget:OnPreviewMouseButtonDown", handlers.preview)
    install(
        "/Game/Pal/Blueprint/UI/UserInterface/MainMenu/InventoryEquipment/WBP_InventoryEquipment."
            .. "WBP_InventoryEquipment_C:ToggleQuickStackPanel",
        handlers.panel_changed
    )
end

function adapter.pointer_button(event)
    return safe(function()
        local lib = StaticFindObject("/Script/Engine.Default__KismetInputLibrary")
        if not is_valid(lib) then
            return false
        end
        local key = lib:PointerEvent_GetEffectingButton(unwrap(event))
        return to_text(key.KeyName)
    end)
end

function adapter.right_button_event(event)
    return adapter.pointer_button(event) == "RightMouseButton"
end

function adapter.lift_model(pc)
    local model = safe(function()
        if not is_valid(pc) then
            return
        end
        local utility = StaticFindObject("/Script/Pal.Default__PalUtility")
        if not is_valid(utility) then
            return
        end
        local hud = utility:GetHUDService(pc)
        if is_valid(hud) then
            return hud:GetLiftSlotModel()
        end
    end)
    if is_valid(model) then
        return model
    end
end

-- Normal selects the entire stack. With an occupied cursor the same call
-- would request a transfer, which must stay under the consumer's control.
function adapter.lift_slot(model, slot)
    if not is_valid(model) or not is_valid(slot) then
        return
    end
    return safe(function()
        if slot:IsEmpty() ~= false or model:IsLift() ~= false then
            return
        end
        model:SelectItemSlot(slot:GetSlotId(), 0)
        return model:IsLift() == true
    end)
end

function adapter.inventory_page_key(ui, ctx)
    local model = adapter.lift_model(ctx.pc)
    assert(is_valid(model) and model:IsLift() == false and ue.address(ui.pc) == ue.address(ctx.pc))
    assert(ue.address(ui.page:GetOwningPlayer()) == ue.address(ctx.pc))
    return table.concat({ ue.address(ui.page), ue.address(ui.canvas), ue.address(model) }, ":")
end

function adapter.inventory_payload(op)
    if is_valid(op) then
        return safe(function()
            return ue.address(op.Payload)
        end)
    end
end

function adapter.prepare_inventory_drag(op, button, panel)
    local original = adapter.inventory_payload(op)
    if not original or original ~= ue.address(button) then
        return
    end
    if not panel then
        return original
    end
    if not is_valid(panel) then
        return
    end
    return safe(function()
        op.Payload = panel
        local assigned = ue.address(op.Payload)
        if assigned == ue.address(panel) then
            return assigned
        end
        op.Payload = button
    end)
end

function adapter.inventory_drag_amount(pc, button, whole)
    local model = adapter.lift_model(pc)
    if not is_valid(model) then
        return
    end
    return safe(function()
        local lifted = model:IsLift()
        if lifted == false then
            local out = {}
            button:GetDisplayDragItemNum(out)
            local n = math.tointeger(out.DisplayNum)
            if n and n > 0 and n <= whole then
                return n
            end
            return
        end
        if lifted ~= true then
            return
        end
        local slot = adapter.inventory_slot(button)
        local source, actual = model.SourceItemSlotId, slot:GetSlotId()
        local info = model.SourceLiftItemInfo
        local id = guid_to_string(actual.ContainerId)
        local count = math.tointeger(info.Num)
        local held, live = info.ItemId, slot:GetItemId()
        if held.StaticId:ToString() ~= live.StaticId:ToString() then
            return
        end
        for _, key in ipairs({ "CreatedWorldId", "LocalIdInCreatedWorld" }) do
            local value = guid_to_string(held.DynamicId[key])
            if not value or value ~= guid_to_string(live.DynamicId[key]) then
                return
            end
        end
        if
            id
            and id == guid_to_string(source.ContainerId)
            and source.SlotIndex == actual.SlotIndex
            and count
            and count > 0
            and count <= whole
            and slot:GetStackCount() == whole
        then
            return count
        end
    end)
end

-- Keep a separate referencer for each lifetime. Its owner is responsible
-- for emptying ReferencedObjects after rollback or confirmed evacuation.
---@class SLib.SlotReferencer : UObject
---@field ReferencedObjects TArray<UObject>

---@param existing SLib.SlotReferencer?
---@return SLib.SlotReferencer
function adapter.slot_referencer(existing)
    if is_valid(existing) then
        ---@cast existing SLib.SlotReferencer
        return existing
    end
    local class = StaticFindObject("/Script/Engine.ObjectReferencer")
    local outer = StaticFindObject("/Engine/Transient")
    assert(is_valid(class) and is_valid(outer), "Missing slot referencer class or package")
    local flags = EObjectFlags.RF_Transient | EObjectFlags.RF_MarkAsRootSet
    local ref = StaticConstructObject(class, outer, 0, flags)
    assert(is_valid(ref), "Could not construct slot referencer")
    ---@cast ref SLib.SlotReferencer
    return ref
end

local function resolves_slot(manager, slot)
    if not is_valid(manager) or not is_valid(slot) then
        return nil
    end
    return safe(function()
        local out = {}
        local found = manager:TryGetSlot(slot:GetSlotId(), out)
        if found == false then
            return false
        end
        local resolved = found == true and out.Slot or found
        local id = ue.address(resolved)
        return id and id == ue.address(slot)
    end)
end

local function verify(endpoint, identify)
    local slot = endpoint.slot
    assert(is_valid(slot), "Missing item slot")
    local key = slot:GetSlotId()
    assert(
        endpoint.container
            and guid_to_string(key.ContainerId) == endpoint.container
            and endpoint.index
            and key.SlotIndex == endpoint.index,
        "Slot changed"
    )
    local count = endpoint.count
    assert(
        math.type(count) == "integer"
            and count >= 0
            and slot:GetStackCount() == count
            and slot:IsEmpty() == (count == 0),
        "Unknown or changed stack"
    )
    if count == 0 then
        assert(endpoint.id == nil, "Missing item")
    else
        assert(endpoint.id and identify(slot:GetItemId()) == endpoint.id, "Item changed")
    end
    return key
end

function adapter.checked_pair(ctx, source, target, identify, log, before_read)
    assert(
        source.count > 0 and (source.container ~= target.container or source.index ~= target.index),
        "Invalid transfer"
    )
    local manager = safe(function()
        local utility = StaticFindObject("/Script/Pal.Default__PalUtility")
        if is_valid(utility) then
            return utility:GetItemContainerManager(ctx.pc)
        end
    end)
    local from, to = resolves_slot(manager, source.slot), resolves_slot(manager, target.slot)
    if log then
        log("TryGetSlot: source=%s target=%s", tostring(from), tostring(to))
    end
    if is_valid(manager) then
        assert(from and to, "Item manager could not resolve the same slots")
    end
    if before_read then
        before_read()
    end
    return verify(source, identify), verify(target, identify)
end

function adapter.item_channel(ctx, swap)
    local method = swap and "RequestSwap_ToServer" or "RequestMove_ToServer"
    local fn = StaticFindObject("/Script/Pal.PalNetworkItemComponent:" .. method)
    assert(is_valid(fn), "Missing " .. method)
    local params = {}
    fn:ForEachProperty(function(prop)
        params[#params + 1] = to_text(prop:GetFName()):lower()
    end)
    local signature = table.concat(params, ",")
    local expected = swap and "requestid,slota,slotb" or "requestid,to,froms"
    assert(signature == expected, "Unexpected " .. method .. " parameters: " .. signature)
    local tx = safe(function()
        return ctx.pc:GetTransmitter()
    end) or ctx.pc.Transmitter
    assert(is_valid(tx), "Missing transmitter")
    local net = tx:GetItem()
    assert(is_valid(net), "Missing item network component")
    return net
end

function adapter.request_item_move(net, source, target, count, swap)
    local function part()
        return math.random(-2147483648, 2147483647)
    end
    local request = { A = part(), B = part(), C = part(), D = part() }
    if swap then
        net:RequestSwap_ToServer(request, source, target)
    else
        net:RequestMove_ToServer(request, target, { { SlotId = source, Num = count } })
    end
end

local input_keys = {}
local function key_down(pc, name)
    if not input_keys[name] then
        input_keys[name] = { KeyName = FName(name) }
    end
    return pc:IsInputKeyDown(input_keys[name])
end

local function pressed(pc, name)
    if type(name) ~= "string" then
        return false
    end
    return safe(function()
        return key_down(pc, name)
    end) or safe(function()
        return pc:WasInputKeyJustPressed(input_keys[name])
    end)
end

function adapter.left_mouse(pc)
    if not is_valid(pc) then
        return
    end
    local down = safe(function()
        return key_down(pc, "LeftMouseButton")
    end)
    if down == false then
        return false,
            safe(function()
                return pc:WasInputKeyJustReleased(input_keys.LeftMouseButton)
            end)
    end
    return down
end

function adapter.cancelled_drag(pc)
    return not is_valid(pc) or pressed(pc, "Escape") or pressed(pc, "RightMouseButton")
end

function adapter.right_click(pc)
    return is_valid(pc) and pressed(pc, "RightMouseButton")
end

adapter.key_down, adapter.pressed = key_down, pressed
local cached_item_mgr
function adapter.item_texture(image, item_id)
    if not is_valid(image) or type(item_id) ~= "string" then
        return false
    end
    if not is_valid(cached_item_mgr) then
        cached_item_mgr = safe(function()
            return FindFirstOf("PalItemIDManager")
        end)
    end
    if not is_valid(cached_item_mgr) then
        return false
    end
    local data = safe(function()
        return cached_item_mgr:GetStaticItemData(FName(item_id))
    end)
    if not is_valid(data) then
        return false
    end
    local ok = pcall(function()
        image:SetBrushFromSoftTexture(data.IconTexture, false)
    end)
    return ok == true
end

local coordination = require("SLib.inventory_coordination")
adapter.session = coordination.session
adapter.diagnostics = coordination.diagnostics
adapter.set_busy, adapter.busy = coordination.set_busy, coordination.busy
adapter.block_resize, adapter.resize_blocked = coordination.block_resize, coordination.resize_blocked

return adapter

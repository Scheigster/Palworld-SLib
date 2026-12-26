local widgets = require("SLib.widgets")
local ue = require("SLib.ue4ss_read")
local style = require("SLib.pal_controls")
local rgb = require("SLib.color").srgb_to_linear
local valid, safe, add = widgets.valid, widgets.safe, widgets.add
local rect, label = style.rect, style.label
local native = require("SLib.pal_ui")
local WIDTH = 520
local FULL = { height = 540, count = 6, pitch = 70, footer = 492 }
local CAMP = { height = 420, count = 5, pitch = 62, footer = 376 }
local PARTY_SLOT, BOX_SLOT = 0, 1
local CLOSE_TEXTURE = "/Game/Pal/Texture/UI/Main_Menu/T_btn_close.T_btn_close"
local white, muted = rgb(240, 246, 247), rgb(184, 199, 205)
local edge, focus = rgb(158, 177, 180, 0.32), rgb(0, 194, 248)
local speed, reserve = rgb(0, 194, 248), rgb(242, 151, 64)
local search_edge = rgb(129, 158, 163, 0.65)

local function focused(button)
    return valid(button)
        and safe(function()
                return button:HasKeyboardFocus() or button:HasFocusedDescendants()
            end)
            == true
end

local function highlighted(button)
    return widgets.hovered(button) or focused(button)
end

-- CommonUI routes the Palbox cancel actions before Slate edits the text.
local function editing(ui, active)
    if active and not ui.cancel_suspended and valid(ui.menu) then
        if safe(function()
            return ui.menu.IsEnableCancelAction
        end) == false then
            return
        end
        ui.cancel_suspended = pcall(function()
            ui.menu:ClearCancelAction()
        end)
    elseif not active and ui.cancel_suspended then
        ui.cancel_suspended = nil
        if valid(ui.menu) and safe(function()
            return ui.menu:IsActivated()
        end) ~= false then
            pcall(function()
                ui.menu:ResetCancelAction()
            end)
        end
    end
end

local function gauge(panel, source, x, y, value, fraction, color)
    label(panel, value and ("%g"):format(value) or "—", x, y, 108, 24, 14, white)
    local bar = widgets.construct(panel.tree, "/Script/UMG.ProgressBar")
    if not valid(bar) then
        return
    end
    if valid(source) then
        pcall(function()
            bar.WidgetStyle = source.WidgetStyle
        end)
    end
    pcall(function()
        bar:SetVisibility(3)
    end)
    pcall(function()
        bar:SetFillColorAndOpacity(color)
    end)
    pcall(function()
        bar:SetPercent(fraction)
    end)
    add(panel.panel, bar, x, y + 29, 108, 10, 3)
end

local function passives(panel, ids, y, lang, t)
    if not ids or #ids == 0 then
        label(panel, ids and t(lang, "box_no_passives") or "—", 204, y + 20, 281, 24, 12, muted)
        return
    end
    for i = 0, math.min(4, #ids) - 1 do
        local x, top = 204 + (i % 2) * 143, y + 9 + (i // 2) * 24
        if not style.passive(panel, ids[i + 1], x, top) then
            label(panel, "—", x, top, 138, 21, 12, muted)
        end
    end
end

local function option(panel, title, hint, x, y, w, h, action, background, pal)
    local frame, tint = native.card(panel, background, x, y, w, h)
    if not valid(frame) then
        frame = rect(panel, edge, x, y, w, h, 1)
        rect(panel, rgb(24, 35, 40), x + 1, y + 1, w - 2, h - 2, 2)
    end
    local button = style.hit_area(panel, title, nil, x, y, w, h, action)
    local wash = background and native.image(panel, background.base, x, y, w, h, 2)
    if valid(wash) then
        pcall(function()
            wash:SetColorAndOpacity(rgb(0, 194, 248, 0.12))
            wash:SetVisibility(1)
        end)
    end
    panel.options[#panel.options + 1] = {
        frame = frame,
        button = button,
        hint = hint,
        tint = tint,
        wash = wash,
        id = pal and pal.stable_id,
        index = pal and pal.slot_index,
    }
end

local function hovered_slot(ui)
    if valid(ui.menu) then
        return widgets.address(safe(function()
            return ui.menu.CachedLastHoveredSlot
        end))
    end
end

local function clear(ui)
    local preview, party_hover = ui.preview, ui.party_hover
    ui.preview, ui.party_hover, ui.hovered_choice = nil, nil, nil
    if party_hover then
        -- Only release our bindings if another native slot hasn't taken them over.
        if valid(ui.screen) and hovered_slot(ui) == party_hover then
            pcall(function()
                ui.screen:OnUnhoveredPartySlot_Internal()
            end)
        end
        return
    end
    if not preview or not valid(preview.detail) then
        return
    end
    -- A native hover may have taken over between two samples.
    local handle = safe(function()
        local out = {}
        local result = preview.detail:GetBindedHandle(out)
        return out.targetHandle or out.TargetHandle or result
    end)
    if widgets.address(handle) == preview.handle then
        pcall(function()
            preview.detail:SetEmpty()
        end)
    end
end

---@class SLib.PickerFilter
---@field title string
---@field checked boolean
---@field changed fun(checked: boolean)

---@class SLib.PickerPolicy
---@field text SLib.Translate
---@field get_context fun(): SLib.Context?
---@field columns fun(pick: table): {key: string, label: string}[]
---@field search fun(rows: table[], query: string, filtered?: boolean): table[]
---@field sort fun(rows: table[], column: string, ascending: boolean)
---@field action fun(ui: table, pick: table, row: table): string?, fun()?
---@field badge? fun(panel: table, row: table, x: number, y: number, size: number)
---@field origin fun(cell: table, pick: table): boolean
---@field icon? fun(panel: table, pick: table, x: number, y: number, tint: table): boolean?
---@field party_preview fun(ctx: SLib.Context, pal: SLib.Pal): SLib.Object?, SLib.Object?
---@field box_preview fun(ctx: SLib.Context, index: integer, id: string): SLib.Object?, SLib.Object?, integer?

---@class SLib.Picker
---@field draw fun(ui: table, refresh: fun())
---@field align fun(ui: table)
---@field update fun(ui: table, redraw?: boolean)
---@field hover fun(ui: table, choice?: table)
---@field release fun(ui: table)

---@param policy SLib.PickerPolicy
---@return SLib.Picker
local function new(policy)
    local picker = { clear = clear }
    local t = policy.text

    local function current(ui, pick, origin)
        if not ui.current(ui) or ui.busy or ui.pick ~= pick then
            return false
        end
        local ctx = policy.get_context()
        origin = origin or ui.ctx
        return ctx
            and origin
            and ctx.token == origin.token
            and ctx.pawn_id == origin.pawn_id
            and ctx.controller_id == origin.controller_id
            and ctx.box_id == origin.box_id
            and ctx.player == origin.player
            and ctx.world == origin.world
            and ctx.holder_id == origin.holder_id
    end

    local function show_detail(ui, item)
        if not valid(ui.screen) then
            return
        end
        local slot, handle, kind
        if item.row then
            slot, handle = policy.party_preview(ui.ctx, item.row.pal)
            kind = PARTY_SLOT
        else
            local index
            slot, handle, index = policy.box_preview(ui.ctx, item.index, item.id)
            if index then
                item.index = index
            end
            kind = BOX_SLOT
        end
        local id = widgets.address(handle)
        if not id or not valid(slot) then
            return
        end
        -- The party event also registers the PalStorageMenu actions and the bottom-right key guide.
        if item.row then
            local target = widgets.address(slot)
            if
                target
                and pcall(function()
                    ui.screen:OnHoveredPartySlot_Internal(slot)
                end)
                and hovered_slot(ui) == target
            then
                ui.party_hover = target
                return
            end
        end
        local detail = safe(function()
            return ui.screen.WBP_IngameMenu_PalBox_PalDetail
        end)
        if not valid(detail) then
            return
        end
        local ok = pcall(function()
            ui.screen["Display Pal Detail"](ui.screen, slot, kind)
        end)
        if not ok then
            ok = pcall(function()
                detail:BindFromHandle(handle)
            end)
        end
        if ok then
            ui.preview = { detail = detail, handle = id }
        end
    end

    function picker.hover(ui, choice)
        if valid(ui.close_art) then
            local active = highlighted(ui.close_button)
            if ui.close_active ~= active then
                ui.close_active = active
                pcall(function()
                    if active then
                        ui.close_art:AnmEvent_Hover()
                    else
                        ui.close_art:AnmEvent_Unhover()
                    end
                end)
            end
        end
        local typing = focused(ui.search)
        editing(ui, typing)
        for _, header in pairs(ui.headers or {}) do
            local hot = highlighted(header.button)
            if hot ~= header.hot and valid(header.wash) then
                header.hot = hot
                pcall(function()
                    header.wash:SetVisibility(hot and 3 or 1)
                end)
            end
        end
        if valid(ui.search_edge) then
            local active = typing or widgets.hovered(ui.search)
            if active ~= ui.search_active then
                ui.search_active = active
                pcall(function()
                    ui.search_edge:SetBrushColor(active and focus or search_edge)
                end)
            end
        end
        for _, item in ipairs(ui.options or {}) do
            if item.id and highlighted(item.button) then
                choice = item
                break
            end
        end
        for _, item in ipairs(ui.options or {}) do
            local hover = item == choice or (not item.id and highlighted(item.button))
            if hover ~= item.hover and valid(item.frame) then
                item.hover = hover
                if valid(item.wash) then
                    pcall(function()
                        item.wash:SetVisibility(hover and 3 or 1)
                    end)
                end
                if item.arrow then
                    pcall(function()
                        item.frame.ArrowHover:SetVisibility(hover and 3 or 1)
                    end)
                elseif item.tint then
                    pcall(function()
                        item.frame:SetColorAndOpacity(hover and focus or item.tint)
                    end)
                else
                    pcall(function()
                        item.frame:SetBrushColor(hover and focus or edge)
                    end)
                end
            end
        end
        if choice == ui.hovered_choice then
            return
        end
        picker.clear(ui)
        ui.hovered_choice = choice
        local hint = ui.results and ui.results.hint
        if valid(hint) then
            pcall(function()
                hint:SetText(FText(choice and choice.hint or ""))
            end)
        end
        if choice then
            show_detail(ui, choice)
        end
    end

    local function close_icon(ui, panel, x, size)
        local art = widgets.blueprint(ui.pc, "/Game/Pal/Blueprint/UI/UserInterface/MainMenu/WBP_Menu_btn")
        if
            valid(art)
            and valid(safe(function()
                return art.WBP_PalInvisibleButton
            end))
            and valid(add(panel.panel, art, x, 0, size, size, 3))
        then
            art:SetVisibility(3)
            ui.close_art = art
            return
        end
        rect(panel, edge, x, 0, size, size, 1)
        rect(panel, rgb(136, 49, 49), x + 1, 1, size - 2, size - 2, 2)
        local icon = widgets.construct(ui.tree, "/Script/UMG.Image")
        local source = native.child(
            safe(function()
                return ui.screen.WBP_Menu_btn.WidgetTree.RootWidget
            end),
            "Close"
        ) or safe(function()
            return ui.screen.Close
        end)
        local painted = valid(icon)
            and valid(source)
            and pcall(function()
                icon:SetBrush(source.Brush)
            end)
        if valid(icon) and not painted then
            local texture = safe(function()
                return StaticFindObject(CLOSE_TEXTURE)
            end)
            painted = valid(texture)
                and pcall(function()
                    icon:SetBrushFromTexture(texture, false)
                end)
        end
        if painted then
            pcall(function()
                icon:SetVisibility(3)
            end)
            add(panel.panel, icon, x + 2, 2, 24, 24, 3)
        else
            label(panel, "×", x, 0, size, size, 18, white)
        end
    end

    local function close_button(ui, panel, refresh)
        local x, size = WIDTH - 28, 28
        close_icon(ui, panel, x, size)
        local close, pick = t(ui.lang, "close"), ui.pick
        ui.close_button = style.hit_area(panel, close, close, x, 0, size, size, function()
            if not current(ui, pick) then
                return
            end
            ui.pick = nil
            refresh(ui)
            -- Slate cannot focus the replacement button until the next layout pass.
            local replacement, origin = ui.panel, ui.ctx
            ExecuteInGameThreadWithDelay(50, function()
                if not current(ui, nil, origin) or ui.panel ~= replacement then
                    return
                end
                for _, cell in pairs(ui.cells or {}) do
                    if policy.origin(cell, pick) and valid(cell.button) then
                        pcall(function()
                            local inner = cell.button.WBP_PalInvisibleButton
                            local button = valid(inner) and inner or cell.button
                            button:SetUserFocus(ui.pc)
                        end)
                    end
                end
            end)
        end)
    end

    function picker.release(ui)
        editing(ui, false)
        picker.clear(ui)
        if ui.results then
            widgets.release(ui.results)
        end
        ui.results, ui.search, ui.popup, ui.options = nil, nil, nil, nil
        ui.headers, ui.popup_top = nil, nil
        ui.search_edge, ui.search_active = nil, nil
        ui.close_button, ui.close_art, ui.close_active = nil, nil, nil
    end

    local function header_button(ui, panel, key, title, x, y, width, height, action)
        local wash = rect(panel, rgb(0, 194, 248, 0.14), x, y, width, height, 2)
        if valid(wash) then
            pcall(function()
                wash:SetVisibility(1)
            end)
        end
        local header = {
            button = style.hit_area(panel, title, nil, x, y, width, height, action),
            wash = wash,
            strokes = {},
        }
        ui.headers[key] = header
        return header
    end

    ---@param filter SLib.PickerFilter
    local function checkbox(ui, panel, filter)
        local pick = ui.pick
        local y = pick.layout.footer
        local function toggle()
            if not current(ui, pick) or ui.results ~= panel then
                return
            end
            filter.checked = not filter.checked
            filter.changed(filter.checked)
            pick.page = 1
            picker.update(ui, true)
        end
        header_button(ui, panel, "filter", filter.title, 338, y, 174, 32, toggle)
        rect(panel, muted, 339, y + 7, 18, 18, 3)
        rect(panel, rgb(17, 30, 36), 340, y + 8, 16, 16, 3)
        if filter.checked then
            local icon = style.image_for(panel, "/Game/Pal/Texture/UI/IngameMenu/T_prt_CheckMark", focus)
            if not valid(add(panel.panel, icon, 339, y + 7, 18, 18, 4)) then
                rect(panel, focus, 342, y + 10, 12, 12, 4)
            end
        end
        label(panel, filter.title, 362, y, 150, 32, 11, white, true, true)
    end

    local function results(ui)
        local pick, lang = ui.pick, ui.lang
        local choices = policy.search(pick.choices, pick.query or "", pick.filter and pick.filter.checked)
        local layout, columns = pick.layout, policy.columns(pick)
        local pages = math.ceil(#choices / layout.count)
        pick.page = math.min(pick.page, math.max(1, pages))
        local panel = {
            panel = widgets.construct(ui.tree, "/Script/UMG.CanvasPanel"),
            tree = ui.tree,
            pc = ui.pc,
            font_source = ui.font_source,
            actions = {},
            options = {},
        }
        if not valid(add(ui.popup, panel.panel, 0, 0, WIDTH, layout.height, 5)) then
            return
        end
        pcall(function()
            panel.panel:SetVisibility(4)
        end)
        ui.results, ui.options = panel, panel.options
        local first = (pick.page - 1) * layout.count
        local background = native.card_style(ui.last)
        local hp = valid(ui.last) and safe(function()
            return ui.last.Gauge_HP
        end)
        local hunger = valid(ui.last) and safe(function()
            return ui.last.Gauge_Hunger
        end)
        for i = 1, layout.count do
            local row = choices[first + i]
            if not row then
                break
            end
            local pal, y = row.pal, 64 + (i - 1) * layout.pitch
            local hint, assign = policy.action(ui, pick, row)
            if assign then
                local action = assign
                assign = function()
                    if current(ui, pick) and ui.results == panel then
                        action()
                    end
                end
            end
            local height = layout.pitch - 6
            option(panel, pal.display_name, hint, 12, y, WIDTH - 24, height, assign, background, pal)
            style.portrait(panel, pal, 18, y + 5, height - 10)
            if policy.badge then
                policy.badge(panel, row, 18, y + 5, height - 10)
            end
            y = y + (height - 64) / 2
            local left = pick.passives and 14 + height or 76
            local name_width = pick.passives and 198 - left or 178
            label(
                panel,
                pal.display_name,
                left,
                y + 7,
                name_width,
                25,
                pick.passives and 13 or 15,
                not assign and muted or white,
                true
            )
            local detail = t(lang, "level", pal.level) .. "  ·  #" .. (pal.slot_index + 1)
            label(panel, detail, left, y + 33, name_width, 22, 12, muted, true, pick.passives)
            if pick.passives then
                passives(panel, pal.passives, y, lang, t)
            else
                gauge(panel, hp, 264, y + 11, row[columns[1].key], row[columns[1].key .. "_fraction"], speed)
                gauge(panel, hunger, 382, y + 11, row[columns[2].key], row[columns[2].key .. "_fraction"], reserve)
            end
        end
        if pick.filter then
            checkbox(ui, panel, pick.filter)
        end
        if pages == 0 then
            label(panel, t(lang, "none"), 12, layout.height / 2 - 16, WIDTH - 24, 32, 16, muted)
            return
        end
        -- Transparent row buttons don't reliably show Slate tooltips, especially on controller focus.
        panel.hint = widgets.text(panel.tree, "", 12, rgb(255, 143, 125), true)
        add(panel.panel, panel.hint, 14, layout.footer + 5, 150, 24, 4)
        label(panel, ("%d / %d"):format(pick.page, pages), 224, layout.footer, 72, 32, 14, white, false, true)
        local function page(title, x, step)
            local function change()
                if not current(ui, pick) or ui.results ~= panel then
                    return
                end
                pick.page = pick.page + step
                picker.update(ui, true)
            end
            local arrow = widgets.blueprint(ui.pc, "/Game/Pal/Blueprint/UI/UserInterface/Common/WBP_Common_NumArrow")
            if
                valid(arrow)
                and valid(safe(function()
                    return arrow.ArrowHover
                end))
                and valid(add(panel.panel, arrow, x + 13, layout.footer + 4, 16, 24, 3))
            then
                arrow:SetVisibility(3)
                if step > 0 then
                    arrow:SetRenderScale({ X = -1, Y = 1 })
                end
                local button = style.hit_area(panel, title, nil, x, layout.footer, 42, 32, change)
                panel.options[#panel.options + 1] = { button = button, frame = arrow, arrow = true }
            else
                add(panel.panel, widgets.button(panel, title, change), x, layout.footer, 42, 32, 5)
            end
        end
        if pick.page > 1 then
            page("<", 182, -1)
        end
        if pick.page < pages then
            page(">", 296, 1)
        end
    end

    function picker.update(ui, redraw)
        if not ui.pick or not valid(ui.popup) then
            return
        end
        local query = valid(ui.search)
                and safe(function()
                    return ui.search:GetText():ToString()
                end)
            or ""
        if query ~= (ui.pick.query or "") then
            ui.pick.query, ui.pick.page = query, 1
        elseif not redraw then
            return
        end
        picker.clear(ui)
        if ui.results then
            widgets.release(ui.results)
            pcall(function()
                ui.results.panel:RemoveFromParent()
            end)
        end
        results(ui)
    end

    local function view_tabs(ui, panel)
        local pick = ui.pick
        local x, width = 300, 90
        rect(panel, rgb(14, 27, 33, 0.72), x, 1, width * 2, 26, 1)
        local active = rect(panel, focus, x, 25, width, 2, 3)
        local function indicate()
            if valid(active) then
                pcall(function()
                    active:SetRenderTranslation({ X = pick.passives and width or 0, Y = 0 })
                end)
            end
        end
        local function tab(key, show_passives, left)
            local title = t(ui.lang, key)
            label(panel, title, left, 3, width, 22, 12, white)
            header_button(ui, panel, key, title, left, 1, width, 26, function()
                if not current(ui, pick) then
                    return
                end
                if pick.passives == show_passives then
                    return
                end
                pick.passives = show_passives
                indicate()
                picker.update(ui, true)
            end)
        end
        tab("box_stats", false, x)
        tab("box_passives", true, x + width)
        indicate()
    end

    local function sort_indicator(ui)
        for column, header in pairs(ui.headers) do
            for side, stroke in pairs(header.strokes) do
                if valid(stroke) then
                    pcall(function()
                        stroke:SetVisibility(column == ui.pick.column and 3 or 1)
                        stroke:SetRenderTransformAngle(side * (ui.pick.ascending and 45 or -45))
                    end)
                end
            end
        end
    end

    local function sort_header(ui, panel, column, title, x, width)
        local pick = ui.pick
        local function sort()
            if not current(ui, pick) then
                return
            end
            if pick.column == column then
                pick.ascending = not pick.ascending
            else
                pick.ascending = column == "name"
            end
            pick.column, pick.page = column, 1
            policy.sort(pick.choices, column, pick.ascending)
            sort_indicator(ui)
            picker.update(ui, true)
        end
        rect(panel, rgb(68, 95, 104, 0.27), x, 33, width, 27, 1)
        label(panel, title, x, 37, width - 14, 22, 11, muted, false, true)
        local header = header_button(ui, panel, column, title, x, 32, width, 29, sort)
        for _, side in ipairs({ -1, 1 }) do
            header.strokes[side] = rect(panel, focus, x + width - 13 + side * 2.5, 46, 8, 2, 4)
        end
    end

    local function popup_top(ui)
        local bounds = ui.bounds
        local center = bounds.center_y
            or safe(function()
                local w, h = ue.viewport(ui.layout_lib, ui.pc)
                local point = ue.canvas_point(ui.layout_lib, ui.pc, ui.slate, ui.canvas, { X = w / 2, Y = h / 2 })
                return point and point.Y or h / 2
            end)
            or 540
        return (center - bounds.y) / bounds.scale - ui.pick.layout.height / 2
    end

    function picker.align(ui)
        local top = popup_top(ui)
        if
            top ~= ui.popup_top
            and pcall(function()
                ui.popup.Slot:SetPosition({ X = 440, Y = top })
            end)
        then
            ui.popup_top = top
        end
    end

    function picker.draw(ui, refresh)
        local pick, lang = ui.pick, ui.lang
        local columns = policy.columns(pick)
        local camp = safe(function()
            return ui.screen.Canvas_PalCamp
        end)
        pick.layout = valid(camp) and safe(function()
            return camp:IsVisible()
        end) and CAMP or FULL
        local height = pick.layout.height
        local panel = {
            panel = widgets.construct(ui.tree, "/Script/UMG.CanvasPanel"),
            tree = ui.tree,
            pc = ui.pc,
            font_source = ui.font_source,
            actions = ui.actions,
            options = {},
        }
        ui.popup_top = popup_top(ui)
        if not valid(add(ui.panel, panel.panel, 440, ui.popup_top, WIDTH, height, 60)) then
            return
        end
        -- Keep gaps between choices from passing clicks to the Palbox grid underneath.
        pcall(function()
            panel.panel:SetVisibility(0)
        end)
        ui.popup = panel.panel
        native.dialog(panel, WIDTH, height)
        panel.head, panel.design = ui.head, { width = WIDTH, height = height }
        native.party_header(panel, "")
        local icon = policy.icon and policy.icon(panel, pick, 20, 14, white)
        label(panel, t(lang, "box_pick"), icon and 38 or 14, 3, 252, 24, 13, white, true)
        close_button(ui, panel, refresh)
        local search = widgets.construct(ui.tree, "/Script/UMG.EditableText")
        if valid(search) then
            ui.search_edge = rect(panel, search_edge, 12, 32, 158, 29, 6)
            rect(panel, rgb(17, 30, 36), 13, 33, 156, 27, 7)
            local preset = safe(function()
                return ui.screen.WBP_CommonButton_Preset.WidgetTree.RootWidget
            end)
            local source = native.child(native.child(preset, "Overlay_Default"), "Base")
            native.image(panel, source, 13, 33, 156, 27, 7)
            -- Set the Slate style before AddChildToCanvas constructs the editable widget.
            if valid(ui.font_source) then
                pcall(function()
                    local font = search.WidgetStyle.Font
                    font.FontObject = ui.font_source.Font.FontObject
                    font.TypefaceFontName = ui.font_source.Font.TypefaceFontName
                end)
            end
            pcall(function()
                search.WidgetStyle.Font.Size = 12
            end)
            pcall(function()
                local color = search.WidgetStyle.ColorAndOpacity
                color.SpecifiedColor = white
                color.ColorUseRule = 0
            end)
            pcall(function()
                search:SetClipping(1)
            end)
        end
        if valid(add(panel.panel, search, 18, 35, 146, 24, 8)) then
            ui.search = search
            pcall(function()
                search:SetHintText(FText(t(lang, "search")))
            end)
            if pick.query then
                pcall(function()
                    search:SetText(FText(pick.query))
                end)
            end
        end
        ui.headers = {}
        view_tabs(ui, panel)
        label(panel, t(lang, "box_sort"), 171, 38, 61, 22, 10, muted)
        sort_header(ui, panel, "name", t(lang, "box_name"), 232, 62)
        for i, column in ipairs(columns) do
            sort_header(ui, panel, column.key, t(lang, column.label), 297 + (i - 1) * 105, 102)
        end
        sort_indicator(ui)
        results(ui)
    end

    return picker
end

return { new = new }
